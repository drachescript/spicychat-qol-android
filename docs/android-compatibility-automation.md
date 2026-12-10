# Android stable QoL compatibility review

The existing 21 version gates are centralized in 16 exact feature sets; no version beyond the released 0.3.19 is admitted. All native fingerprint checks and runtime safeguards remain unchanged. The initial reviewed APK identity is Android v0.1.73 (ff81e177), published QoL v0.3.19 (9db8b0ea), with exact APK/package hashes in tools/android_reviewed_release.json.

The read-only reusable workflow verifies the published stable tag, resolved commit, release identity, SHA-256 checksums, archive structure and eight selected source paths in each archive. It compares the entire Git tree with the reviewed source. This is not a full packaged source attestation or a device certification.

- A: exact already-published APK input; no additional APK requested.
- B: next-version-only source clone; a review-only registry diff may be proposed. Actual candidate build and manual approval are required.
- C: explicit additional native requirements; native review required.
- D: all other changed, rebuilt, stale-baseline or uncertain identities; review required.
- Failed identity or package verification stops the workflow, without runtime changes.

QoL may call the read-only workflow after publication using a pinned reviewer commit. Android also reconciles the latest stable release once daily (08:23 UTC) or on manual dispatch. This is deliberately low frequency: no cross-repository write credential is introduced. Android owns the write job with its existing Actions token, stores immutable receipts under the separate compatibility-evidence branch, and creates a draft evidence-only PR for B/C/D. Exact A and already-reviewed notifications do not create duplicate PRs. Closed reviews are respected. Review branches never contain active version registrations or code patches, only evidence and optional review-only.diff.

Manual approval remains mandatory for registry changes and APK publication. No version bump or release hotfix is requested by this rollout. The current installed APK updater behavior is unchanged; these workflows do not provide a remote runtime kill switch. After approving and publishing a new APK, update the reviewed release identity and pinned reviewer workflow source together, with actual package evidence; until then changed APK identity requires review. Do not merge lab synthetic 0.3.20 patches.

Rollback: restore the pre-compatibility-automation backup branches via a reviewed revert; disable the new workflows if needed. The ordinary optimized release and validation pipelines retain their original signing and publication gates.

## Release validation handoff

Android Validate now resolves the published stable `qol-stable-release/v1` event, checks out its exact commit, runs existing Android checks, verifies both published ZIPs and selected source files using the existing review helpers, and seals the Android commit, run/attempt, QoL tree and manifest fingerprint. Stable Release downloads only the artifact from its corresponding successful push validation and checks the live identity before checkout and immediately before publication. A moved tag or replacement asset requires new validation. This is not device certification or automatic baseline approval. The transport uses the existing GH_TOKEN for API reads, never forwards it to public asset downloads, and applies bounded retries (four attempts, 120-second per-request budget) to transient read failures. No new credentials.

## Reviewed baseline refresh (Android v0.1.74)

The exact published APK at `5512cb5a797fdbcf72f668be4f733d2081855ad1` bundles QoL `b7804331855e495c1ee0ef56efc3dd583a1dbd94` (v0.3.20). The sealed validation handoff, package archive comparisons, APK bytes and nine embedded source/native adapter comparisons passed in [verification run 48219359543](https://github.com/drachescript/spicychat-qol-android/actions/runs/48219359543). The new reviewed identity is metadata only; no new native admission, version change, device certification or APK publication. Previous review evidence remains immutable. QoL 0.3.21 requires a separate review.

## Android v0.1.75 reviewed baseline

Actual published APK and sealed validation handoff verified in [48614400941](https://github.com/drachescript/spicychat-qol-android/actions/runs/48614400941). Exact bundled QoL v0.3.21, 10 embedded comparisons, no runtime admission or APK publication.
