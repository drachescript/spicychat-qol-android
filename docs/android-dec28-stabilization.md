# December 28 Android stabilization

Based on the reported APK 0.1.91 / QoL 0.3.37 diagnostics. Retain the pinned upstream runtime and existing update, private sync, security, channel and link handling contracts.

- Explicit native blocked-list changes now clone the journal before editing it; the CAS expectation remains unchanged. A divergent historical baseline is retained, with only the explicitly selected operation added or removed. The native mass-shrink guard remains in force. Verify list, mirrors, index and journal before acknowledging.
- Native typed conflicts survive Options messaging; native mass-removal quarantine remains scope-local. Device preference saves require readback. Suppress the duplicate legacy sync dropdown on the reviewed shared registry if the modern panel exists.
- Pause main sync admission before waiting for queued work to settle when opening Options. Bound the wait, retain document ownership fences and release ownership on exit.
- Admit full and cold/large storage projections before materializing their snapshots, share the snapshot work across identical requests and clear expendable raw/cache data when Options closes. Completed cache hits report unknown key count rather than an invented count. Lifecycle counters explicitly distinguish host-session scope.
- The existing cloud-storage inspection provides primary/mirror/cloud counts, proposed removals, journal discrepancies and pending parts. Use this inspection before individually reviewing or re-blocking/unblocking disputed records. Do not reset or approve thousands of removals.

Validation: mocked JS regressions cover explicit add/remove with a divergent baseline, immutable CAS expectations and failed journal acknowledgement. The shared scanner, encrypted data, RP local-only policies and existing recovery/watchdog bounds are not replaced. Physical device sync, DNS conditions, renderer/OS memory attribution, and the user's existing quarantine need live verification; no claim that those are resolved. The newest raw support exports were not available locally; the user-provided December 28 diagnostic summary is the evidence for the reported counts. Shared mobile-listing cleanup is assigned to desktop QoL 0.3.38.

The Options diagnostic relay now reports actual lightweight/full probe attempts and independently obtains an ID-free native tab inventory without evaluating dormant pages. Unavailable native inventory is not an empty list. Mocked coverage distinguishes an unavailable or initializing renderer from one returning a full snapshot.
