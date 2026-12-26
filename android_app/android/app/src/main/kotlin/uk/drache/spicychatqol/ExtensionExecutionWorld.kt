package uk.drache.spicychatqol

import android.os.Looper
import android.webkit.WebView
import androidx.webkit.JavaScriptReplyProxy
import androidx.webkit.JavaScriptExecutionWorld
import androidx.webkit.ScriptHandler
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import java.util.UUID

/**
 * Native-owned, single-WebView execution world. No page-world fallback.
 *
 * This primitive is deliberately not connected to the production WebView,
 * package inventory, storage sessions or Flutter JavaScript handlers yet.
 * The only accepted message is a bounded, nonprivileged test probe.
 * The owner must register before loading a document, close on navigation,
 * disposal, renderer loss or safe-mode entry, and never pass unverified code.
 *
 * An execution world separates JS globals, not the shared DOM, site data,
 * network access or renderer resources. Removing registrations is revocation
 * of transport/future injection, not termination of already running JS.
 */
internal class ExtensionExecutionWorld private constructor(
    private val view: WebView,
    private val world: JavaScriptExecutionWorld,
    private val ownerCurrent: () -> Boolean,
    private val onProbe: () -> Unit,
) : AutoCloseable {
    private var closed = false
    private var handler: ScriptHandler? = null
    private var listenerRegistered = false
    private var confirmed = false
    private var probePeer: JavaScriptReplyProxy? = null

    companion object {
        private const val OBJECT_NAME = "__dsNativeExtensionProbe"
        private const val ORIGIN = "https://spicychat.ai"
        private const val MAX_SCRIPT_CHARS = 1024 * 1024

        private fun requireMainThread() {
            check(Looper.myLooper() == Looper.getMainLooper()) {
                "Extension worlds are owned by the Android main thread"
            }
        }

        fun supported(): Boolean = WebViewFeature.isFeatureSupported(
            WebViewFeature.JS_INJECTION_IN_FRAME_AND_WORLD
        )

        /**
         * Native-only registration. For the initial verification phase, use
         * app-authored probe scripts, not downloaded packages. This method
         * grants no storage, file, OAuth, network proxy or other native API.
         */
        fun register(
            view: WebView,
            reviewedScript: String,
            ownerCurrent: () -> Boolean,
            onProbe: () -> Unit,
        ): ExtensionExecutionWorld {
            requireMainThread()
            check(supported()) { "Native isolated execution worlds unavailable" }
            check(ownerCurrent()) { "WebView owner no longer current" }
            require(reviewedScript.isNotBlank() && reviewedScript.length <= MAX_SCRIPT_CHARS)
            val world = WebViewCompat.getExecutionWorld(
                view, "ds-extension-" + UUID.randomUUID().toString()
            )
            val binding = ExtensionExecutionWorld(view, world, ownerCurrent, onProbe)
            try {
                binding.install(reviewedScript)
                return binding
            } catch (error: Exception) {
                binding.close()
                throw error
            }
        }
    }

    private fun current(): Boolean = !closed && ownerCurrent()

    private fun install(script: String) {
        val origins = setOf(ORIGIN)
        WebViewCompat.addWebMessageListener(view, OBJECT_NAME, origins, world) {
            sourceView, message, sourceOrigin, isMainFrame, reply ->
            // Identity is the platform-owned world registration and callback,
            // never a repository ID, token or origin claimed in the payload.
            if (sourceView !== view || !isMainFrame || !current() ||
                sourceOrigin.scheme != "https" || sourceOrigin.host != "spicychat.ai" ||
                sourceOrigin.userInfo != null ||
                (sourceOrigin.port != -1 && sourceOrigin.port != 443)
            ) return@addWebMessageListener
            if (message.type != androidx.webkit.WebMessageCompat.TYPE_STRING) {
                return@addWebMessageListener
            }
            when (message.data) {
                "probe" -> if (!confirmed && probePeer == null) {
                    probePeer = reply
                    reply.postMessage("ack")
                }
                "confirmed" -> if (!confirmed && probePeer === reply) {
                    confirmed = true
                    onProbe()
                }
            }
        }
        listenerRegistered = true
        // WebKit origin rules also match subframes. Never run the supplied
        // script there; native message admission independently rejects them.
        handler = WebViewCompat.addJavaScriptOnEvent(
            view, "if (window.top === window) {\n" + script + "\n}",
            WebViewCompat.INJECTION_EVENT_DOCUMENT_START, origins, world
        )
    }

    override fun close() {
        requireMainThread()
        if (closed) return
        closed = true
        probePeer = null
        // Close the native admission gate before platform cleanup, even if
        // the renderer or view has already disappeared.
        try {
            handler?.remove()
        } finally {
            handler = null
            if (listenerRegistered) {
                listenerRegistered = false
                WebViewCompat.removeWebMessageListener(view, world, OBJECT_NAME)
            }
        }
    }
}
