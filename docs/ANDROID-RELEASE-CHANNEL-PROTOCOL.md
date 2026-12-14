# Development APK channel protocol

Stable remains the default. The dev branch contains the first pure Dart channel policy and extension-host planning contracts; these are not yet wired into the updater or runtime.

Proposed trusted website feeds:
- /android/development/manifest.json: channel=development, tag vX.Y.Z-dev.N.
- /android/development-return/manifest.json: channel=stable, tag vX.Y.Z-return.N, versionName X.Y.Z, returnCompatible=true.

Both use schemaVersion=1, available=true, packageId=uk.drache.spicychatqol, versionName, positive integer versionCode, tag, exact official GitHub APK URL, 64-hex SHA-256 and deviceCompatibilityVerified=true. Only release management may set verification flags after actual compatibility tests. This batch publishes neither endpoint nor APK.

The dedicated stable return APK must have a code higher than both installed development APK and candidate. Use the existing signing certificate, verify storage compatibility and coordinate globally increasing codes across normal releases, return builds and hotfixes. Ordinary stable checks must not consume the return feed. A returned user cannot re-enter dev until a newer eligible build exists. No downgrade/uninstall. Preserve the current installer SHA and package verification and verify signing, version identity, stale artifact handling and concurrent channel changes before integration.

Dev pushes run existing Android Validate. Stable workflow in dev rejects non-main manual dispatch. Stable-side changes require separate review before merging to main. No development publishing workflow with signing secrets is enabled. Future publication must verify exact validation SHA, signing, version code, package identity, release tag, digest and separate metadata. Explicit publication approval and on-device migration verification remain mandatory.

ExtensionHostPolicy provides only source identity, update eligibility, warning text, permission-change approval and deterministic feature ownership primitives. It does not authenticate the registry, grant permissions, isolate execution or launch community code. Those gates must be implemented and tested before installing arbitrary packages.

## Batch 2: channel integration
The selector and separate persisted check timestamps now live in dev. The installer re-resolves the selected channel before handoff and checks digest, tag, exact build identity and current eligibility. Strict native preflight checks package, versionName, increasing versionCode and signer equality; the Android installer remains the final authority. Return metadata must also enumerate verifiedReturnFromCodes, binding the return contract to the specific tested development build codes. No verified feed or return APK has been published; development switching remains unavailable until these exist. Main remains untouched. Dart analysis and regression CI passed at fb7ded4; physical-device verification remains pending.

## Batch 3: native compilation gate
Dev push validation now compiles a debug APK before sealing evidence. It does not upload an APK, use release signing secrets, publish a prerelease or update the website. Native Kotlin compilation and device tests are different gates; a debug build passing does not certify a signed channel migration. The Maintenance Engine 0.2.2-preview supports schema-2 branch-pinned candidates and retains schema-1 main-only behavior. Engine CI and Windows live verification are separate from Android validation.
