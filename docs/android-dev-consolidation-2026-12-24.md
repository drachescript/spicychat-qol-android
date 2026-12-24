# December 24 Main → Dev consolidation

Baseline: merge commit a04ac8550126d8d2903943e04b3a73bd4a10227a
(Main d6b7a32, Dev 5e7d963). The local three-way tree was identical to the
GitHub merge tree. The candidate applies the previously Windows-validated
v0.3.34 Android compatibility revision onto that exact baseline; the full
validation must be repeated against Dev. QoL source is pinned to
0c49b2a3b9b22cd344cd3faae965f93d905de305 (v0.3.34). No Toolkit or v0.3.35.

Additional changes:
- Evict large durable For You usage, Persona library/inbox/images and compact
  native evidence from the raw in-memory cache under pressure; count cold
  storage one record at a time off the main isolate without repopulating cache.
- Limit backup import rollback to keys actually written. Private Persona
  records, scanner checkpoints unrelated to the import and RP-local entries
  are not snapshotted or rewritten as collateral rollback work.
- Prevent standalone preference edits until the stored preferences are read,
  avoiding an early tap overriding existing preferences.

The merged baseline retains Main's compatibility, exact account identity,
encrypted private scanner/For You sync, receive-only gating, export and
checkpoint recovery, Copy setting, device privacy and saved-list quarantine,
alongside Dev's opt-in standalone host and release separation. Source
presence and automated fixtures do not establish physical-device reliability.

Before stable promotion, test authenticated scanner transfers with both
devices, blocked-list quarantine reconciliation without approving mass
removals, app/renderer restart recovery and exports, tab switching, keyboard
insets and Story Mode, conversation clone/create identity, Persona and
Favorites behavior, standalone-to-QoL restart and memory measurements.
Revision 2 adds the standalone package-management UI, exact commit-pinned
installation and review, disabled-by-default activation, manual update/rollback,
12-hour foreground metadata checks, uninstall retaining local data, safe mode,
and a single native WebView with separate WebKit worlds for approved packages.
Only native manifest API 1 packages without privileged permissions are admitted.
There is no fallback to a page-world extension, and no bridge to legacy QoL
storage or credentials. A world shares the site's DOM and ordinary web APIs:
it is not a security sandbox against an untrusted author. Native scoped-storage
session primitives are not yet exposed through the live WebView; arbitrary
browser manifests and packages requesting native grants are deliberately refused.

Standalone blocking adds local, opt-in IDs, names, words, tags, creators and
Not Interested rules; hide/dim, exact-current-chat quick block and editable
local rules. Existing QoL lists can be read without copying or changing them.
A pending recovery journal blocks inherited reads. No ratings, native profile
calls, scans, cloud reconciliation or automatic removals are initiated.
The lightweight matching uses only available card fields and literal rules;
full QoL matcher/management parity and real-device card selector coverage
are not established. Preferences/package changes take effect on a user
restart; changed package inventories retire the active optional WebView.

All lint findings from the previous local report are addressed in source.
The candidate must pass the full pinned Flutter analyzer, test suite,
stable QoL bundle synchronization and native Android build before sealing.
No new telemetry or automatic transfer of private data is introduced by
the host. Toolkit and QoL v0.3.35 remain excluded.
