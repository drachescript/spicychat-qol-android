# QoL v0.3.33 — Android sync reliability

Base: Android v0.1.88, commit 6b12a0f6425c5fa3d24caeb05520fc283346a08f. Apply this host patch separately from the extension patch. The APK's bundled extension version remains unchanged until the actual v0.3.33 assets are installed and bundle integrity is regenerated.

## Changes

- Add the missing trusted main-tab messaging relay and admit the exact v0.3.33 version at existing reviewed bridge gates. Preserve route, account and foreground checks.
- Return an explicit native compare-conflict code. Re-read the authoritative list and ledger and retry at most twice after the initial attempt. Do not retry uncertain writes, quarantine, authentication failures or a stale document.
- Verify the committed file envelope for cloud list/ledger transactions and scanner configuration writes; do not acknowledge a memory-only scanner preset. Native transaction recovery remains in place, and JSON object key order is not itself a conflict.
- Require primary and granular blocked-list evidence to agree before journaling removals or uploading blocked-list operations. Include the relevant primary and mirror snapshots in the local compare-and-set. Existing large-removal quarantine remains active. Do not clear or replay the quarantined 4,810 removals; reconcile the authoritative desktop and phone states explicitly.
- Confirm the stored receiver preset and disabled scan mode, pause a currently queued/running job, and attempt an immediate encrypted receive when linked and unpaused. Existing per-request scanner guards reject receiver devices. Permit progressive uploads of committed scanner evidence on producer/both devices.
- Auto-AFK audit: the desktop background tab-discard module is not loaded by the inspected Android bridge; native tab descriptors report discarded=false. No direct Auto-AFK reload path was found in the inspected host. Renderer recovery, app lifecycle and manual refresh remain distinct; no recovery protection is removed.

## Verification checklist

The two JavaScript bridges pass syntax checks and existing private sync fixtures for encryption, receiver mode, account mismatch and conflict. The export and native account relay fixtures also pass against the pinned v0.3.32 and v0.3.33 source; mock transport tests cover authenticated chunk encryption, incomplete snapshot rejection, wrong-kind AAD and conflict handling. Flutter/Dart and physical Android verification are not available in this workspace.

Before releasing: install the actual v0.3.33 bundle, regenerate its manifest/integrity data, run Flutter analysis and full host fixtures, select Phone: receive only on an authenticated linked device, restart, confirm role and disabled scanner persist, receive a PC checkpoint during a running scan, and verify zero native scanner requests. Test simultaneous settings/list changes and confirm two bounded conflict retries without unconfirmed or quarantined replay. Inspect renderer/lifecycle diagnostics if Home or Chats still reload unexpectedly.

## Additional host changes and limitations

- Pin v0.3.33 (8e3c12c397c2838154e8528dc226d78f9fad822f); admit its exact export, optional-loader and native-account source adapters while retaining old versions.
- Support small private For You V1 and encrypted chunked V2 snapshots with revision-checked writes, explicit consent and account/device binding. Run the shared automatic reconciler from the existing visible scheduler; do not create a new background worker.
- Honor selected supported scanner tasks in manual commands and retain durable scanner work/checkpoint file acknowledgements. Record unsupported deep-history/public metadata tasks as partial, not completed. Full desktop scanner parity and incremental deep history recovery remain outstanding.
- Record the latest successful renderer probe in local stall diagnostics; keep automatic destructive watchdog recovery suppressed. Existing extra text-selection Copy setting is retained. No telemetry.
- Physical verification, battery/lifecycle behavior, Favorites latency, memory profiling, and exact mobile UI behavior remain outstanding. Do not promote dev to stable on the strength of these mocked tests alone.

Revision 2: reviewed the v0.3.33 core restoration anchors and the three matching loader gates (runtime, in-app updater, PowerShell sync). Both restoration fixtures and the optional-module fixture pass against v0.3.32 and v0.3.33, including Persona dependencies. Also reviewed the updated main, Favorites recovery and generation metadata adapter anchors; the Favorites journal now uses the shared capability gate directly.
