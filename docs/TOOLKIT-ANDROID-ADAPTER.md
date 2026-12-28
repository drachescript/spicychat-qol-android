# S.AI Toolkit Android adapter — pinned source audit

Source inspected: OnyxMizuna/SAI-Toolkit repository ID 1091065264, version 1.3.4, commit 999d5db253ee399898a09677c69e93d2a9b11beb. Chromium MV3 and Firefox MV2 manifests use storage-wrapper.js and content.js at document_start on spicychat.ai, main frame only. Both declare storage, unlimitedStorage, identity, alarms and tabs. Chrome uses a background service worker; Firefox a background script. Neither publishes the Android native package manifest. Keep both planned in the official registry.

## Compatibility surface and admission

- Storage wrapper requires runtime.id, storage.local.get/set/remove/clear/getBytesInUse, and storage.onChanged. The native namespace and storage session are only foundations. Implement reviewed async default-value behavior, bounded per-key operations and change events restricted to the same repository. Do not expose full QoL settings or unrestricted unlimitedStorage.
- content.js loads extension resources with runtime.getURL; page-context.js, xhr-intercept.js and bridge.js use postMessage; some page scripts access chrome.storage.local. Separate DOM-facing code from extension-private authority. Page messages and a caller-supplied extension ID cannot authenticate native access. Resolve only manifest-listed resources, no file:// access or broad native bridge.
- background.js owns runtime.onMessage/onConnect/onInstalled, tabs.query/create/remove/sendMessage and tab event listeners, alarms.create/clear/onAlarm, identity.getRedirectURL/launchWebAuthFlow. Do not emulate a browser background worker in every WebView. Use a single native scoped dispatcher, foreground event-driven scheduling and explicit tab operations; no hidden WebView or polling keepalive.
- Background message families: settings/ping, Drive synchronization/authentication/list/revoke/upload/download/delete, and stats get/put/delete/import/export/prune/clear. The inspected background and bridge use IndexedDB. Stats require separate bounded durable storage, not bulk JSON projection through the chat renderer.
- Google OAuth and Drive backup are separately consented capabilities. Do not reuse browser OAuth redirect identity blindly, expose tokens to SpicyChat page context, silently request access or implement destructive Drive operations without explicit review.
- page-context and xhr-intercept modify the page/network path. Review each interception alongside QoL, define a single owner per overlapping feature, and prove no duplicate writes or fetch/XHR wrappers. Isolated JS execution does not hide DOM data shared with other scripts.
- Popup options and the resource/iframe bridge need native routes or dedicated isolated extension contexts. Review page dependencies before mapping existing UI. Native file export remains separately bounded and integrity checked.

## Implementation order

1. Validate native package install/rollback/disabled state and per-repository storage transactions.
2. Implement a host-owned execution identity for the actual supported Android WebView API; test frame/navigation/revocation boundaries. The current Dart session is not this execution identity.
3. Port and test storage and resource APIs with small reviewed Toolkit fixtures; use fail-closed capability checks.
4. Port scoped runtime messaging and feature ownership, then stats storage and native options/export.
5. Implement approved optional Google authentication/Drive sync and alarm/tab capabilities with explicit permissions.
6. Review and pin a Toolkit Android-compatible package, test actual device installation and all four configurations (neither, QoL only, Toolkit only, both), then explicitly promote registry support.

No desktop script injection, package activation, adapter implementation, OAuth connection, Toolkit repository change or support promotion is performed by this audit. The audited version is the exact pinned source, not a claim that future Toolkit versions share these interfaces.
