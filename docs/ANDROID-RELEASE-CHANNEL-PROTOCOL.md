# Development APK channel protocol

Stable remains the default. The dev branch contains the first pure Dart channel policy and extension-host planning contracts; these are not yet wired into the updater or runtime.

Proposed trusted website feeds:
- /android/development/manifest.json: channel=development, tag vX.Y.Z-dev.N.
- /android/development-return/manifest.json: channel=stable, tag vX.Y.Z-return.N, versionName X.Y.Z, returnCompatible=true.

Both use schemaVersion=1, available=true, packageId=uk.drache.spicychatqol, versionName, positive integer versionCode, tag, exact official GitHub APK URL, 64-hex SHA-256 and deviceCompatibilityVerified=true. Only release management may set verification flags after actual compatibility tests. This batch publishes neither endpoint nor APK.

The dedicated stable return APK must have a code higher than both installed development APK and candidate. Use the existing signing certificate, verify storage compatibility and coordinate globally increasing codes across normal releases, return builds and hotfixes. Ordinary stable checks must not consume the return feed. A returned user cannot re-enter dev until a newer eligible build exists. No downgrade/uninstall. Preserve the current installer SHA and package verification and verify signing, version identity, stale artifact handling and concurrent channel changes before integration.

Dev pushes run existing Android Validate. Stable workflow in dev rejects non-main manual dispatch. Stable-side changes require separate review before merging to main. No development publishing workflow with signing secrets is enabled. Future publication must verify exact validation SHA, signing, version code, package identity, release tag, digest and separate metadata. Explicit publication approval and on-device migration verification remain mandatory.

ExtensionHostPolicy provides only source identity, update eligibility, warning text, permission-change approval and deterministic feature ownership primitives. It does not authenticate the registry, grant permissions, isolate execution or launch community code. Those gates must be implemented and tested before installing arbitrary packages.
