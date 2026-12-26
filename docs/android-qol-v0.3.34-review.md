# Android QoL v0.3.34 compatibility review

Android baseline: d6b7a32a50be804f17de3801f663b6cbbf85606d (includes subsequent release hotfixes).
QoL baseline: v0.3.34 release and audited option-ownership follow-up,
0c49b2a3b9b22cd344cd3faae965f93d905de305.

- Review and extend exact-version and source-blob compatibility guards rather than
  admitting future unreviewed versions. Use the existing pinned bundle updater.
- Preserve native account relay, scanner scheduling/roles, private For You
  transport, export checkpoints and Android generation evidence adapters.
  Retain alternative-message evidence for the updated shared export.
- Support opt-in encrypted Persona Library transport using existing scanner
  account verification, encrypted chunks, revision checks and durable scoped
  storage. Receiver imports into an inbox only; no native Persona mutation.
  Avatar sharing requires separate consent. Existing private data is retained.
- Large saved-list removals remain quarantined; the existing diagnostic audit
  is read-only. No reset, reconciliation approval or telemetry is added.
- Desktop helper-tab Bulk Research and browser ZIP merge are not enabled on
  Android. Rendered-editor automated Persona backup is not supported by the
  Android host. Toolkit work is excluded.

Local verification: JavaScript syntax, optional-loader fixture against exact
upstream source, private scanner and Persona encryption/consent tests in both
bridges, export adapter and interruption/clone isolation tests, account relay,
read-only quarantine and mobile-density fixtures. These are automated tests,
not a physical-device result. Full source synchronization, Flutter analyzer,
complete Flutter suite and native debug APK compilation must pass in the
Maintenance Engine before installation. Test real account authentication,
receive-only transfers, Persona inbox/avatars, alternative export data,
WebView recovery and data persistence on a physical device before promotion.

December 24 rebase: keep the committed release fixes. RP config, evidence and staged analysis prefixes are excluded from ordinary cloud sync and native full backups, with durable native storage and explicit local deletion. QoL v0.3.35 source was not yet published on the pinned upstream; its UI, scanner and keyboard behavior cannot be reviewed against this release.
