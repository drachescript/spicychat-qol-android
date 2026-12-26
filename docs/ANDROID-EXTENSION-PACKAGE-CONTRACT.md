# Android native extension package contract — development foundation

The standalone host will accept an explicit android-extension.json format, not an arbitrary desktop browser manifest. Schema 1 requires repository, immutable numeric repositoryId, version, exact hostApi, permissions, files (path, bytes, sha256), ordered contentScripts and styles. The pinned GitHub commit and independently verified manifest SHA-256 are external evidence, not claims inside the package. The manifest digest commits to every file digest. The current stager uses individual commit-pinned HTTPS files instead of archive extraction.

Limits: 256 KiB manifest, 512 files, 8 MiB per file and 32 MiB total, three-minute staging deadline, sequential file retrieval, safe relative paths with case-folded uniqueness and file/directory collision checks. Verify GitHub source identity before and after staging, hash every file before writing and read back hashes before returning staged evidence. Failed staging is not an installation. Uncommitted directories are never searched or executed. There is no automatic replay or activation.

Native permission support is provided by a trusted caller, not by extension metadata. The initial staging foundation was not connected to installation UI or a WebView. The December 24 Dev candidate integrates the bounded subset described below. Transactions must independently reverify manifest, file bytes, registry freshness, source identity, approval, current storage and compatibility before atomic inventory activation. Resolve package lifecycle recovery and orphan staging cleanup before enabling downloads.

QoL and Toolkit do not currently publish this Android manifest. Their compatibility adapters must be built/reviewed separately; planned registry entries do not authorize installation. The generic package contract is preparation for approved and community packages, not support for arbitrary browser extensions.

## Disabled package transactions and update discovery

Verified staging directories can be moved into immutable package paths, followed by readback of the exact manifest and all declared files, and an atomic compare-and-swap inventory update. The install operation requires exact candidate approval, an independently verified repository, and a fresh catalogue; planned/blocked official identities cannot be admitted as unofficial. New and updated packages are disabled. Explicit rollback verifies the previous package and requires approval of its exact identity; uninstall clears the installed pointer and approval while retaining user data. Package directories orphaned by failed inventory writes are not executable. Physical garbage collection and cross-operation package directory coordination remain future work; no package deletion is attempted on rollback/uninstall.

Update discovery uses the installed entry's selected channel: stable latest release, latest published prerelease among a bounded ten-release response, or the exact main branch ref. Pin the commit and manifest digest; verify source before and after, recheck refs, reject incompatible declarations. A differing package is a review candidate, not proof of a newer semantic version. A foreground-driven single-flight coordinator checks one eligible installed extension per invocation, including disabled installed extensions. Automatic checks require the per-entry 12-hour interval; failures impose process-local 30-minute cooldown without advancing success timestamps. Manual checks may bypass the automatic interval for installed packages. There is no timer or automatic installation in these services. The December 24 candidate integrates the foreground checker and native manager. Durable retry state and channel-specific production promotion remain pending.

The native-only storage session requires an authenticated current-context predicate from a trusted host adapter and exact active enabled package plus storage.local approval. It verifies stored bytes before opening and checks current inventory, safe mode and revocation for each operation. Admitted mutations may finish after context loss; the eventual adapter must discard stale replies, not replay writes. The session does not register a JavaScript handler and no existing WebView can authenticate to it yet. The package test fixture constructs a temporary enabled inventory solely to test this boundary.


## Standalone host admission (December 24 Dev candidate)

The manager can explicitly review an immutable commit and manifest digest,
stage and verify every file, install disabled, enable an approved package,
check updates, roll back disabled, uninstall without deleting retained data,
and select safe mode. Startup re-verifies the enabled package bytes and
runtime entry points. A supported native WebKit provider is mandatory;
each package has its own document-start world at the exact SpicyChat
top-level HTTPS origin. No page-world fallback or privileged bridge.
The existing website's DOM and web APIs are shared and the user must trust
the extension author. The executable API 1 subset requires no native
permissions. The storage session described above is still native-only and
not exposed to package code. Content scripts/styles are bounded to 1 MiB
per package, 2 MiB combined optional source and eight active packages.
Foreground update metadata checks use the existing interval and never
activate a package. Explicit restart applies package changes; no automatic
WebView reload or release promotion. Physical-device verification remains
required for the new native renderer path, authentication and isolation.
