# APK channel release readiness

Stable APK v0.1.91 (169) is published. Development remains a separate preview. The selector and reciprocal channel policy are already present in both source branches; no public Development feed is enabled.

Stable release publication now has a shared build-code reservation guard and checks the verified current stable release code. It runs before compilation and immediately before publication; a collision fails closed. Manual stable workflow dispatch is restricted to main. Existing stable APK assets and version remain unchanged by this infrastructure-only change.

The development draft pipeline must use a trusted maintainer reservation, separately approved signing environment, exact successful validation handoffs and matching QoL versions. It must not expose signed draft APKs through public Actions artifacts. A draft is not a publication or a device-test receipt. The existing preview planner requires the guard in a newly published exact-tag stable source and that source in dev ancestry. Do not enable the preview variable or reserve codes before those conditions and signing approval are met.

Acceptance remains physical Android stable → signed development → signed stable return → ordinary stable update, including cancellation, settings, lists/tombstones, login, checkpoints, keys, drafts, and dev-only state. Test actual two-way cloud receipts independently of scanner settings, receive-only download and encrypted snapshot conversion. Do not set deviceCompatibilityVerified or sameCodeSwitchVerified without the matching device acceptance evidence. No automatic domain association is claimed; Toolkit is excluded. No telemetry is added.
