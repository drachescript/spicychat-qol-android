package uk.drache.spicychatqol

import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import android.webkit.RenderProcessGoneDetail
import androidx.webkit.ScriptHandler
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.UUID

/** Optional, native-owned single WebView. No page-world or privileged bridge. */
internal class NativeExtensionViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        NativeExtensionView(context, messenger, viewId, args as? Map<*, *> ?: emptyMap<Any, Any>())
}

private class NativeExtensionView(
    context: Context, messenger: BinaryMessenger, id: Int, args: Map<*, *>
) : PlatformView {
    private val view = WebView(context)
    private val channel = MethodChannel(messenger, "uk.drache.spicychatqol/extension_view/$id")
    private val handlers = mutableListOf<ScriptHandler>()
    private var dead = false
    private var disposed = false
    private var initialUrl: String? = null

    private fun https(uri: Uri) = uri.scheme == "https" && uri.userInfo == null &&
        (uri.port == -1 || uri.port == 443)
    private fun site(uri: Uri) = https(uri) &&
        (uri.host == "spicychat.ai" || uri.host?.endsWith(".spicychat.ai") == true)
    private fun allowed(uri: Uri): Boolean {
        if (!https(uri)) return false
        val host = uri.host ?: return false
        fun domain(name: String) = host == name || host.endsWith(".$name")
        return site(uri) || domain("kinde.com") || domain("accounts.google.com") ||
            domain("apple.com") || (domain("discord.com") && uri.path?.contains("oauth2") == true)
    }

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "ready" -> {
                    val url = initialUrl
                    initialUrl = null
                    if (!dead && !disposed && url != null) view.loadUrl(url)
                    result.success(!dead && !disposed)
                }
                "back" -> {
                    if (!dead && !disposed && view.canGoBack()) view.goBack()
                    result.success(null)
                }
                "pause" -> {
                    if (!dead && !disposed) view.onPause()
                    result.success(null)
                }
                "resume" -> {
                    if (!dead && !disposed) view.onResume()
                    result.success(null)
                }
                "revoke" -> {
                    // A removed document-start registration does not stop JS
                    // already running; destroying the view is the revocation.
                    dispose()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        try {
            check(ExtensionExecutionWorld.supported())
            val scripts = (args["scripts"] as? List<*>) ?: error("Missing scripts")
            require(scripts.size in 1..9 && scripts.all { it is String && it.length <= 1024 * 1024 })
            require(scripts.sumOf { (it as String).length } <= 3 * 1024 * 1024)
            val start = Uri.parse(args["url"] as? String ?: "https://spicychat.ai/")
            require(site(start))
            view.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = android.webkit.WebSettings.MIXED_CONTENT_NEVER_ALLOW
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                setSupportZoom(args["zoom"] == true)
                builtInZoomControls = args["zoom"] == true
                displayZoomControls = false
                mediaPlaybackRequiresUserGesture = false
            }
            view.webChromeClient = WebChromeClient()
            view.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean {
                    if (!request.isForMainFrame) return !https(request.url)
                    if (disposed || dead) return true
                    if (allowed(request.url)) return false
                    if (https(request.url) && request.hasGesture()) {
                        try {
                            context.startActivity(Intent(Intent.ACTION_VIEW, request.url)
                                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                        } catch (_: Exception) {}
                    }
                    return true
                }
                override fun onPageStarted(v: WebView, url: String?, favicon: Bitmap?) {
                    if (!dead && !disposed) channel.invokeMethod("route", null)
                }
                override fun doUpdateVisitedHistory(v: WebView, url: String?, isReload: Boolean) {
                    if (!dead && !disposed) {
                        channel.invokeMethod("route", if (url != null && site(Uri.parse(url))) url else null)
                    }
                }
                override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                    dead = true
                    channel.invokeMethod("rendererGone", detail.didCrash())
                    return true
                }
            }
            // Each approved package has a distinct WebKit-owned world. Scripts
            // remain registered across documents but only run at the exact
            // trusted top-level origin; no script falls back to the page world.
            for (raw in scripts) {
                val world = WebViewCompat.getExecutionWorld(view, "ds-package-" + UUID.randomUUID())
                handlers += WebViewCompat.addJavaScriptOnEvent(
                    view, "if(window.top===window){\n" + (raw as String) + "\n}",
                    WebViewCompat.INJECTION_EVENT_DOCUMENT_START, setOf("https://spicychat.ai"), world
                )
            }
            initialUrl = start.toString()
        } catch (_: Exception) {
            dead = true
            handlers.forEach { try { it.remove() } catch (_: Exception) {} }
            handlers.clear()
            // The ready handshake reports failure without loading a page.
        }
    }

    override fun getView() = view
    override fun dispose() {
        if (disposed) return
        disposed = true
        channel.setMethodCallHandler(null)
        handlers.forEach { try { it.remove() } catch (_: Exception) {} }
        handlers.clear()
        try {
            view.stopLoading()
            (view.parent as? android.view.ViewGroup)?.removeView(view)
            view.destroy()
        } catch (_: Exception) {}
    }
}
