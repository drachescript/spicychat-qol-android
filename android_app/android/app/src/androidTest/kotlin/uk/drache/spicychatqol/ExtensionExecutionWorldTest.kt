package uk.drache.spicychatqol

import android.webkit.WebView
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

@RunWith(AndroidJUnit4::class)
class ExtensionExecutionWorldTest {
    @Test
    fun platformSeparatesWorldsAndPageAndRevokesTransport() {
        val instrumentation = InstrumentationRegistry.getInstrumentation()
        var supported = false
        instrumentation.runOnMainSync { supported = ExtensionExecutionWorld.supported() }
        assumeTrue("Installed Android WebView lacks isolated worlds", supported)
        val confirmed = CountDownLatch(2)
        val aCount = AtomicInteger()
        val bCount = AtomicInteger()
        val pageValue = AtomicReference<String>()
        val pageDone = CountDownLatch(1)
        var viewRef: WebView? = null
        var a: ExtensionExecutionWorld? = null
        var b: ExtensionExecutionWorld? = null
        var ownerCurrent = true
        val probe = """
            globalThis.dsWorldMarker = 'A';
            __dsNativeExtensionProbe.onmessage = function(event) {
              if (event.data === 'ack' && globalThis.dsWorldMarker === 'A') {
                __dsNativeExtensionProbe.postMessage('confirmed');
              }
            };
            __dsNativeExtensionProbe.postMessage('probe');
        """.trimIndent()
        try {
            instrumentation.runOnMainSync {
                val view = WebView(instrumentation.targetContext)
                viewRef = view
                view.settings.javaScriptEnabled = true
                view.settings.allowFileAccess = false
                view.settings.allowContentAccess = false
                a = ExtensionExecutionWorld.register(view, probe, { ownerCurrent }) {
                    aCount.incrementAndGet()
                    confirmed.countDown()
                }
                b = ExtensionExecutionWorld.register(
                    view, probe.replace("'A'", "'B'"), { ownerCurrent }
                ) {
                    bCount.incrementAndGet()
                    confirmed.countDown()
                }
                // No network: a synthetic document with the exact test origin.
                view.loadDataWithBaseURL(
                    "https://spicychat.ai/", "<html><body>World test</body></html>",
                    "text/html", "UTF-8", null
                )
            }
            assertTrue("Both isolated worlds must receive their own replies",
                confirmed.await(15, TimeUnit.SECONDS))
            assertEquals(1, aCount.get())
            assertEquals(1, bCount.get())
            instrumentation.runOnMainSync {
                viewRef!!.evaluateJavascript(
                    "typeof globalThis.dsWorldMarker + ':' + typeof globalThis.__dsNativeExtensionProbe"
                ) {
                    pageValue.set(it)
                    pageDone.countDown()
                }
            }
            assertTrue(pageDone.await(10, TimeUnit.SECONDS))
            assertEquals("\"undefined:undefined\"", pageValue.get())
            instrumentation.runOnMainSync {
                ownerCurrent = false
                a?.close()
                b?.close()
                // Revocation is idempotent and leaves no future registration.
                a?.close()
                b?.close()
            }
        } finally {
            instrumentation.runOnMainSync {
                ownerCurrent = false
                try { a?.close() } finally {
                    try { b?.close() } finally {
                        viewRef?.destroy()
                    }
                }
            }
        }
    }
}
