# Native isolated execution worlds

Development-only implementation, not a supported extension runtime.

AndroidX WebKit 1.16.0 exposes real browser execution worlds and same-world
message listeners. The app already requires Android API 24, so this dependency
does not intentionally increase minSdk. Availability still depends on the
installed WebView provider; check JS_INJECTION_IN_FRAME_AND_WORLD at runtime.
Never fall back to page-world injection or flutter_inappwebview's simulated
content-world mechanism for native privileges.

References:
- https://developer.android.com/reference/androidx/webkit/WebViewCompat
- https://developer.android.com/reference/androidx/webkit/JavaScriptExecutionWorld
- https://developer.android.com/jetpack/androidx/releases/webkit

ExtensionExecutionWorld registers a unique native-owned world and one
nonprivileged probe endpoint in a supplied native WebView. It uses exact
HTTPS origin rules and independently rejects subframes. It can execute
app-reviewed JS on document start and reply in the originating world.
No package is enabled or executed by the app through this primitive yet.
No native storage session is opened; the probe cannot access private APIs.

The existing Flutter standalone WebView is not changed. Its actual native
view ownership must be integrated explicitly (no hierarchy search, JS
reported ID, or legacy bridge). The owner must register before load,
invalidate before navigation and on renderer loss, safe mode and disposal.
The current owner predicate is not sufficient proof of a particular document;
the production adapter must establish document-lifetime identity and reject
stale callbacks/replies, including same-origin navigation and BFCache.
Removing listeners/scripts does not terminate already-running JS.
Never reuse this probe as privileged authorization.

Device instrumentation verifies two worlds receive their own round-trip
probe replies and cannot leak globals or the bridge to the page world.
A provider without the feature skips the test; a skip is not validation.
CI compiles the instrumentation APK but does not execute it or publish it.
Before production activation, add and execute negative cases for subframes,
cross-origin navigation, redirects, same-origin navigation, stale replies,
safe mode, package changes, renderer loss, and cross-world/page spoofing.
Use a single live WebView, no background view, and no polling.

## First native document lease

ExtensionDocumentLease uses native NavigationListener events rather than a
page-reported URL or ID. It admits one app-initiated exact-origin committed
document on an unused explicitly owned WebView and permanently retires on
any subsequent navigation, redirect, eviction or explicit owner invalidation.
The probe also binds acknowledgement to the exact platform reply proxy.
This is deliberately conservative: no SPA re-admission or BFCache support,
no production owner integration, and no privileged authorization. The new
offline instrumentation test covers same-origin second-document revocation.
The existing compilation gate applies; actual device execution is still due.
