package uk.drache.spicychatqol

import android.net.Uri
import android.os.Looper
import android.webkit.WebView
import androidx.webkit.Navigation
import androidx.webkit.NavigationListener
import androidx.webkit.Page
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

/**
 * Conservative one-document native navigation lease. Register only on a
 * newly created, explicitly owned WebView before its first loadUrl.
 * No privileged bridge is connected. This is not a general SPA runtime.
 *
 * Every later navigation, redirect, error, eviction, or owner invalidation
 * permanently retires this lease. Never rearm it for another document.
 */
internal class ExtensionDocumentLease private constructor(
    private val view: WebView,
    private val expectedUrl: String,
    private val ownerCurrent: () -> Boolean,
) : NavigationListener, AutoCloseable {
    private var navigation: Navigation? = null
    private var page: Page? = null
    private var retired = false
    private var registered = false

    companion object {
        private fun requireMain() {
            check(Looper.myLooper() == Looper.getMainLooper())
        }

        fun supported(): Boolean =
            WebViewFeature.isFeatureSupported(WebViewFeature.NAVIGATION_LISTENER) &&
                ExtensionExecutionWorld.supported()

        fun attach(view: WebView, expectedUrl: String, ownerCurrent: () -> Boolean):
            ExtensionDocumentLease {
            requireMain()
            check(supported() && ownerCurrent())
            val uri = Uri.parse(expectedUrl)
            require(uri.scheme == "https" && uri.host == "spicychat.ai" &&
                uri.userInfo == null && (uri.port == -1 || uri.port == 443))
            check(view.url == null || view.url == "about:blank") {
                "Document lease requires an unused native WebView"
            }
            val lease = ExtensionDocumentLease(view, expectedUrl, ownerCurrent)
            WebViewCompat.addNavigationListener(view, lease)
            lease.registered = true
            return lease
        }
    }

    override fun onNavigationStarted(navigation: Navigation) {
        requireMain()
        if (retired) return
        if (!ownerCurrent() || this.navigation != null ||
            navigation.url != expectedUrl || navigation.wasInitiatedByPage() ||
            navigation.isSameDocument || navigation.isReload || navigation.isHistory ||
            navigation.isRestore) {
            retire()
            return
        }
        this.navigation = navigation
    }

    override fun onNavigationRedirected(navigation: Navigation) {
        requireMain()
        retire()
    }

    override fun onNavigationCompleted(navigation: Navigation) {
        requireMain()
        if (retired) return
        if (!ownerCurrent() || this.navigation !== navigation ||
            !navigation.didCommit() || navigation.didCommitErrorPage() ||
            navigation.url != expectedUrl || navigation.page == null || page != null) {
            retire()
            return
        }
        page = navigation.page
    }

    // This 1.16 callback is available on NAVIGATION_LISTENER providers.
    @Suppress("DEPRECATION", "OVERRIDE_DEPRECATION")
    override fun onPageDeleted(page: Page) {
        requireMain()
        if (this.page == page) retire()
    }

    /** Call only on the main thread, before admission AND before any reply. */
    fun current(): Boolean {
        requireMain()
        if (!retired && !ownerCurrent()) retire()
        return !retired && page != null
    }

    /** Called immediately on safe mode, disposal, owner or renderer loss. */
    fun retire() {
        requireMain()
        retired = true
        navigation = null
        page = null
    }

    override fun close() {
        retire()
        if (registered) {
            registered = false
            WebViewCompat.removeNavigationListener(view, this)
        }
    }
}
