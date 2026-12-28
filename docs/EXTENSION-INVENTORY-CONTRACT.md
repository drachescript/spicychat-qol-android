# Extension inventory contract — development only

The host uses an immutable GitHub repository ID plus normalized owner/repository, rather than allowing a renamed or recreated repository to inherit approval automatically. Package identity records version, pinned commit, SHA-256, host API version, and requested permissions. It is not proof that package bytes were checked.

The inventory is bounded (128 entries, 64 permissions per package), versioned and JSON-roundtrippable. An installed but disabled extension remains eligible for its own 12-hour update checks; an absent package has no update or execution eligibility. Source and permission changes require approval. A previous package cannot silently reacquire revoked permissions. Safe mode suppresses optional runtime eligibility without changing user preferences.

This commit introduces pure models and regression tests only. It does not store inventory on disk, fetch the official catalog, download packages, migrate current QoL, change the WebView bridge, grant permissions or activate any optional code. No official status is stored in self-supplied extension metadata. The official registry must be fetched and verified separately from the user-approved website source. Native authorizations must not rely on this JSON record alone.

Next: define verified registry and staged package boundaries; add durable storage with atomic writes and corruption recovery; add native manager controls; test real isolated execution contexts before offering installation. Existing QoL runtime remains active until replacement verification.

## Persistent metadata and catalogue cache

The dev-only snapshot store writes a checksummed envelope to an adjacent temporary directory, flushes it and atomically renames the file on Android. Serialized compare-and-swap writes prevent stale in-process screens from replacing newer snapshots. A previous snapshot can be inspected separately; corruption or a missing primary with a backup blocks writes and admission rather than silently restoring old approvals. No automatic write replay. This is single-app-isolate persistence, not a cross-process transactional database or an fsync-of-directory power-loss guarantee. Future package transactions must use the same writer and reconcile staged files independently.

The inventory store is separate from native QoL storage. The catalogue client uses only the fixed HTTPS registry URL, refuses redirects, has bounded response bytes and time, and revalidates using ETag when available. It persists verified schema bytes, revision, validation time and ETag together. A failed refresh cannot replace the last valid data. Cached display data is explicitly stale; a successful refresh is not a package or native permission grant. GitHub identity verification is still a separate mandatory admission gate. No polling, migration, startup cost or runtime registration is introduced by these services alone.
