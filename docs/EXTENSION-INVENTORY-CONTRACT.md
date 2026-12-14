# Extension inventory contract — development only

The host uses an immutable GitHub repository ID plus normalized owner/repository, rather than allowing a renamed or recreated repository to inherit approval automatically. Package identity records version, pinned commit, SHA-256, host API version, and requested permissions. It is not proof that package bytes were checked.

The inventory is bounded (128 entries, 64 permissions per package), versioned and JSON-roundtrippable. An installed but disabled extension remains eligible for its own 12-hour update checks; an absent package has no update or execution eligibility. Source and permission changes require approval. A previous package cannot silently reacquire revoked permissions. Safe mode suppresses optional runtime eligibility without changing user preferences.

This commit introduces pure models and regression tests only. It does not store inventory on disk, fetch the official catalog, download packages, migrate current QoL, change the WebView bridge, grant permissions or activate any optional code. No official status is stored in self-supplied extension metadata. The official registry must be fetched and verified separately from the user-approved website source. Native authorizations must not rely on this JSON record alone.

Next: define verified registry and staged package boundaries; add durable storage with atomic writes and corruption recovery; add native manager controls; test real isolated execution contexts before offering installation. Existing QoL runtime remains active until replacement verification.
