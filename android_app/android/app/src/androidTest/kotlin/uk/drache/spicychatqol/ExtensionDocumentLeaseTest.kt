package uk.drache.spicychatqol

import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

@RunWith(AndroidJUnit4::class)
class ExtensionDocumentLeaseTest {
    @Test
    fun sameOriginSecondDocumentCannotReuseLease() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        var supported = false
        instrumentation.runOnMainSync { supported = ExtensionDocumentLease.supported() }
        assumeTrue("Required WebView features unavailable", supported)
        val first = CountDownLatch(1)
        val second = CountDownLatch(1)
        val base = "https://spicychat.ai/"
        var viewRef: WebView? = null
        var lease: ExtensionDocumentLease? = null
        var ownerCurrent = true
        try {
            instrumentation.runOnMainSync {
                val view = WebView(instrumentation.targetContext)
                viewRef = view
                view.webViewClient = object : WebViewClient() {
                    override fun shouldInterceptRequest(view: WebView, request: WebResourceRequest):
                        WebResourceResponse {
                        val data = "<html><body>Offline document test</body></html>".toByteArray()
                        return WebResourceResponse("text/html", "UTF-8", ByteArrayInputStream(data))
                    }
                    override fun onPageFinished(view: WebView, url: String) {
                        if (url == base + "one") first.countDown()
                        if (url == base + "two") second.countDown()
                    }
                }
                lease = ExtensionDocumentLease.attach(view, base + "one") { ownerCurrent }
                assertFalse(lease!!.current())
                view.loadUrl(base + "one")
            }
            assertTrue(first.await(15, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                assertTrue("Native committed document must be admitted", lease!!.current())
                viewRef!!.loadUrl(base + "two")
            }
            assertTrue(second.await(15, TimeUnit.SECONDS))
            instrumentation.runOnMainSync {
                assertFalse("Same-origin navigation must revoke the old lease", lease!!.current())
                ownerCurrent = false
                lease!!.retire()
                assertFalse(lease!!.current())
            }
        } finally {
            instrumentation.runOnMainSync {
                ownerCurrent = false
                try { lease?.close() } finally { viewRef?.destroy() }
            }
        }
    }
}
