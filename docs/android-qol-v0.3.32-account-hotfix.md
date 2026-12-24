# Android QoL 0.3.32 account and performance hotfix

Baseline: Android v0.1.87, QoL v0.3.32 (unchanged upstream release).
The December 20 Android log/support report indicates account verification failure
with My Chats open behind Options, heavy raw storage projections, a previous
low-memory process exit, costly Options assembly and repeated premium cleanup.
Latest reported renderer exits were zero. A successful export receipt is not
proof of persistent checkpoint support.

- Verify the active authenticated MAIN-world account without desktop Your Stats
  readiness or a synthetic tab search. Use a document-bound native relay, scoped
  cached identity for the encryption vault, and the existing shared research
  lock. No bearer token is returned. No healthy page is reloaded.
- Coalesce verification, bound automatic retries to status requests, allow
  explicit refresh, and never use an old preference or cloud account as proof
  of native identity. Role, interval and private encryption settings are kept.
- Isolate malformed list projections and invalid upload journal rows by category.
  Existing mass-removal guard is unchanged. An audit must compare both devices'
  actual membership and journals; no automatic repair of 4,821 removals.
- Canonicalize projection requests and reuse only bounded immutable responses
  under the existing storage revision/pressure fences. Clear byte-count cache
  on background or memory pressure. Durable storage files are unchanged.
- Assemble Options scripts in one ordered pass, retaining existing script
  order, adapters and error handling. Throttle only the broad text-based
  premium sweep on the pinned upstream file; direct selectors still run.
- Exact v0.3.32 export streaming and watchdog behavior stay as previously
  validated. Durable checkpoint support, raw store eviction, full Options
  laziness, page-scale and native-memory tuning require additional verification;
  no unsupported compatibility entry is enabled.

Validation: Node fixtures exercise native-account event relay, stale document
rejection, shared research lock, cache-only verification, encryption, receive-only
enforcement, account mismatch, For You conflict handling, quarantine and export
chunk/offset guards. Full Flutter analyzer/tests and native APK build must run
through Maintenance Engine locally. Physical-device verification is outstanding.
No telemetry, settings reset, private-data deletion or Toolkit work.
