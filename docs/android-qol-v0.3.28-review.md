# Android compatibility candidate — QoL v0.3.28

Pinned Android main: b73f9aaeda5bfd54c84c0c4eafd607e7bad6f586
Pinned public QoL release: 66be87db72ab1aeab732a4a0cd64047803640cd6 (v0.3.28)

Review scope: compare the exact v0.3.27 and v0.3.28 source commits. Extend only
existing explicit Android contract gates, retain prior accepted versions,
and preserve fail-closed loader checks and exact reviewed adapter anchors.
The loader's demand changes are additive for summary, collections and
Lorebook organizer. Existing desktop exclusions remain unchanged. Core
card-filter changes do not change the strict restoration anchors; the Main
change is creator-profile quiet-start routing. Generation loader change is
notification-only and does not replace durable ledger acknowledgement.
Opened-history organizer evidence and bulk collection assignments retain
their Android guards. Report collector preserves its native dispatch
adapter while retaining upstream weak-map reuse and reduced writes.
The new native export progress/cancel UI and partial-export guards remain
upstream; no wholesale exporter replacement. Preserve existing cache and
ledger authority, account verification, document ownership, and manual
renderer recovery. The native cog sheet is taken from the already CI-tested
dev implementation without importing the standalone host or extension
runtime. Existing saved preferences are not reset.

The Maintenance Engine must validate all 31 stages against these exact
pins before installation. No APK version bump or publication is performed
by this candidate. Device validation is still required for memory, Home
cards, export and generation recovery. Card density remains a separate
QoL extraction task; do not enable desktop card-workflow wholesale.
The reason for pending durable acknowledgement remains unproven; do not
treat a cache-only reply as a durable ledger commit.
