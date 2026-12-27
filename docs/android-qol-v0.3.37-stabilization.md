# QoL v0.3.37 Android stabilization candidate

Main is pinned to d6b7a32a50be804f17de3801f663b6cbbf85606d and the shared release to f25d901faf3d69f147cd772c74839447f771f9b6. The updater mirrors the exact released assets. This is a candidate, not a published APK.

- Reuse reviewed Dev release verification, atomic bundle rollback, native storage reconciliation, and privacy boundaries; no Toolkit or experimental standalone host promotion.
- Separate APK channel preference; Stable/main by default. Development artifacts must satisfy the signed release contract and Android installer confirmation.
- Native explicit block/unblock mutations use the authoritative list/ledger compare-and-set; sync receipts describe this device's confirmed operations, not another device's download. Quarantine stays active; review suspicious removals using the read-only audit.
- Foreground authenticated WebView relays private scanner operations. Receive-only excludes native scan work; ordinary sync is independent. Existing scanner v1 and For You v1/v2 remain supported; existing authenticated scanner v2/For You v3 record shards are decoded and updated without forced migration or unchanged ciphertext uploads. Manual format-conversion UI contracts are not yet verified.
- RP configuration, evidence and unfinished stages are local-only; preserve existing storage, export checkpoints and keys. Archive transfer is restricted to public metadata.
- Android HTTPS links are validated and confirmed before loading; share intake is available. No domain verification is claimed.
- Local source-level and mocked tests are not physical Android results. Actual signed production update, bidirectional desktop/mobile list receipts, quarantine provenance, encrypted sync, active renderer recovery, and Android link handling still require device verification. No user data was accessed or reset.

## Revision 2 — encrypted format conversion and lifecycle scheduling

Explicit scanner v1 ↔ v2 and private For You v1/v2 ↔ v3 conversion, authenticated decoded reads and incremental record writes now use the released transport contract. Conversions authenticate the existing snapshot, compare the exact manifest and revision, and require live account and independent consent. Scanner receive-only cannot upload or convert; explicit legacy recovery is the only permitted downgrade. Native vault AAD is scoped to the actual protocol and account, including legacy chunks, Persona library and authenticated record shards. For You enrollment verifies an existing encrypted snapshot before replacing its key; snapshot receipt requires a readback digest of persisted profiles and reviews. Large snapshots use chunking before the native vault size bound.

The automatic foreground runtime uses independent persistent deadlines for ordinary sync, scanner sync and For You; due cloud work runs before local scanning. A suspended process cannot guarantee a WebView timer. Resume, navigation and restored storage re-evaluate due work promptly, without an unnecessary reload or a second native scanner. No background native worker is authorized to decrypt or apply private data in the absence of a verified live SpicyChat session; true OS-level no-WebView synchronization is not enabled. Device testing remains required.

## Revision 3 — local validation policy

Functional fixture filenames and CRLF-safe source parsing. Native APK compilation runs on GitHub Actions only; the Maintenance Engine performs local source and test validation without compiling APKs. Local validation is not a native build receipt.
