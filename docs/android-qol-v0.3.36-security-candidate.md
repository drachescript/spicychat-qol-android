# Android v0.3.36 security and reliability candidate

Target: Dev 463bc35d8eb62d230fbf1daf00d3e04a2aa767b7; reviewed Main d6b7a32a50be804f17de3801f663b6cbbf85606d. Desktop source v0.3.36 (55b32975fde90dcc8f9f3cc371aed7d0c3dc3e03). No Toolkit changes.

## Changes and limitations

- A1: stage immutable hotfix APK/checksum names and verify digest and size before publishing metadata. Preserve all old APKs, including the original canonical URL. The update.json pointer is still replaced and can temporarily be absent; release-note links identify new immutable artifacts. No live release mutation tested.
- A2/E5: independently reconcile ordinary settings from an account/device/consent-bound acknowledged snapshot, compare native revision/index/affected values, retain conflicts and require explicit directional reconciliation. Saved-list quarantine remains independent. Unknown baselines with unacknowledged edits require explicit choice. Multi-key ordinary settings writes are serialized and checked but not crash-atomic.
- A3: preflight list integrity for native multi-key writes and full backup import before replacing data. Full cross-store restore is not yet atomic.
- A4: serialize working-bundle recovery and retain verified active bundle on repeated recovery.
- A5: retain an interrupted verified export's source in app-private no-backup storage and offer explicit retry to a new destination or discard. No automatic modification of an old destination. Native process death/provider behavior requires device verification.
- A6: baseline already persists the alternative reply marker; verify on-device.
- E2: restrict Android Archive uploads to fresh explicitly public observed identity metadata, excluding merged definition and history fields. Full public field provenance remains desktop work.
- E8: require native manual Lorebook deletion instead of automatic confirmation.
- E9: disable remote-preservation-based local archive cleanup until whole-record recovery can be proven; explicit destructive actions remain user-controlled.
- E6: baseline strict read rejection protects missing projections; additional regression fixture aligned to the current cache-preserving semantics.
- E1, E3, E4, E7, E10–E14: not comprehensively resolved by this candidate. Existing account and list protections, scanner checkpoints, tab protection and export safeguards remain; shared desktop/runtime work and physical verification still required.
- Dev channel: try retained candidate-code recovery manifest if latest fails its reciprocal contract.
- Engine already has bounded transient test-runner retry. No production release, signing changes, Toolkit changes, or telemetry.

## Evidence

Local Flutter analysis clean; 155 tests passed; 29 Python tests passed; 389 JavaScript files checked; native bridge, private sync, export, restore, optional loader, storage, standalone and ordinary settings fixtures passed. No APK built here. GitHub build, native instrumentation/device scenarios, actual Main/Dev switching, release-feed availability, real sync conflict and scanner lifecycle tests remain required.
