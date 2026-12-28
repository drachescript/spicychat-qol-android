# Standalone Android and optional extensions — development track

Status: approved architectural direction; implementation and release gates are pending. Attribution: DragonScript/DragonGRaf.

## Branch and release policy
- `main` remains the stable APK and current QoL compatibility maintenance track; `dev` is the long-lived standalone host track.
- Retain the Android name, application ID `uk.drache.spicychatqol`, signing identity and existing user data.
- Stable remains the default. Add an explicit Android APK Stable / Development selector in stable Android, independent of every extension's channel.
- Development releases are signed GitHub prereleases, never the latest stable release. Proposed visible tags: `v0.2.0-dev.N`; final stable naming is decided at promotion. Do not allocate build codes yet.
- Separate stable and development metadata, artifacts, validation and publishing. Enforce branch restrictions for manual as well as automated release dispatch. Do not publish dev until release gates pass.
- Same-package installs require monotonically compatible versionCode values. Plan a verified forward-versioned stable return build when needed; never promise an ordinary downgrade or require data deletion. Validate stable/dev storage compatibility and backups before enabling switching.
- Keep Android changelog headings tied to concrete Android versions/builds, never temporary Unreleased/Candidate/Development headings. Keep architecture plans here.
- Maintenance Engine candidates must bind to exact branch, base commit, QoL source and validation identity. Keep regular stable maintenance and shared fixes independent; never apply a dev candidate to main.

## Product direction
The base app is a lightweight enhanced SpicyChat host, useful without any optional extension. Preserve existing installed QoL and user preferences on migration. Full DragonScript QoL and S.AI Toolkit (co-developed by DragonScript/DragonGRaf) are both optional, independent installs. No automatic Toolkit install. Uninstalled extensions incur no execution or update polling.

Built-in features should be route-scoped and individually configurable, with a master switch for website modifications. Essential candidates: keep typing during generation, drafts, Enter behavior, double-tap editing control, asterisk/backtick and formatting shortcuts, OOC presets, quick Copy/Edit, safe resend, scroll controls, basic interface cleanup, animated-image controls, conversation protection and diagnostics. Prefer static CSS and small JS modules; reuse native persistence and controls. Do not initialize the full QoL runtime. Evaluate costs and dependencies individually.

Blocking: bot ID, creator, tags, words/names, Not Interested, Quick Block, hide/dim, searchable management and manual unblock, across supported listings. Reuse compatible QoL lists and presets without duplicate copies. Match only available card/page data, incrementally, with bounded caches. No additional profile/Archive requests, inferred themes, automatic refill, continuous page rescans or automatic negative ratings. Advanced QoL management, Archive, research exports, automation and expensive modules remain optional. Other candidates (model shortcuts, basic Later, Recently Seen, Previously Chatted, local Persona rules, generation metadata display, filter presets, appearance and speaker controls) require measured dependency review.

## Host contract and official registry
- Generalize QolUpdateService verification, commit-pinned retrieval, staging and rollback; separate generic loader from hash-gated QoL-specific adapters in JsBundleService.
- Explicit extension identities, supported manifest/API version, declared capabilities, permission review, scoped resource/message routing and storage. Native authorization must bind to the actual execution context, not a claimed extension ID. Do not expose privileged bridges to arbitrary page code. Test isolation limits (DOM and same-origin page information may remain shared).
- Versioned supported/enabled/owner contract, no duplicate observers, interception, mutation or writes. Preserve authoritative QoL-compatible shared settings for explicitly shared features; keep Toolkit and community data isolated by default.
- Official registry authority is controlled by DragonScript/DragonGRaf in the website repository for spicychatqol.drache.uk, proposed URL https://spicychatqol.drache.uk/official-extensions.json. Registry entries cannot be self-declared by extensions or grant automatic installation/permissions. Review publishing access, authenticated transport, source identity, cached last verified registry, and signed-registry strategy. Official listing is contingent on verified support.
- Custom GitHub repositories are permitted after the host contract and safeguards are ready. Maintainers and users are responsible for unofficial extension compatibility. Support only explicitly compatible APIs/packages; not arbitrary Chrome/Firefox compatibility. Validate package paths, size, manifest, hashes, source identity and permissions; stage atomically. Require explicit approval for source changes and permission increases.
- Warning: "This extension is not officially supported or reviewed by DragonScript/DragonGRaf. Only install extensions from GitHub repositories and developers you trust. Untrusted or incompatible extensions may interfere with SpicyChat, conflict with other extensions, corrupt existing settings or data, compromise privacy, or cause performance and stability issues. Future updates can introduce additional risks. Install at your own risk." Require acknowledgement for initial unofficial install.
- Per installed extension, independent 12-hour automatic update eligibility, checked while active/on resume; disabled but installed extensions remain eligible unless automatic updates are disabled. Stable releases default, prereleases/main opt-in where supported. Uninstalled entries are not checked. No persistent background service solely for updates. Bounded concurrency and backoff, last-known-good recovery, safe mode, independent disable/rollback/uninstall and separately confirmed data deletion.

## Implementation sequence / release gates
1. Branch foundation and safe channel protocol; retain current stable maintenance. Lock release dispatch to intended branch and validate exact commits.
2. Address generation evidence persistence, memory-pressure exits, diagnostics and remaining reliability verification. Establish performance baseline.
3. Extension identity, capability ownership, native permission and isolation contract; verify recovery before introducing third-party code.
4. Extract essential built-in modules in measured, route-scoped batches. Preserve shared settings and avoid full-runtime initialization.
5. Generalize updater and native Extensions & Add-ons UI; make full QoL optional and preserve existing installation migration.
6. Verify Toolkit incrementally, including background/storage/export constraints; test all four configurations (neither, QoL only, Toolkit only, both).
7. Implement controlled website registry and community repository installation after isolation, permission, rollback and safe-mode gates pass. Publish developer contract and test fixtures.
8. Validate cold/warm starts, long chats, large blocked lists, multiple WebViews, memory pressure, lifecycle, migrations, update switching, and long sessions. Measure CPU, PSS, renderer stalls, injection, storage, worker and diagnostics costs; compare with stable.

Keep compact chronological Inspector-inspired exports (.txt / .txt.gz). Record active extensions, ownership, compatibility, timings, failure/recovery and bounded counters without additional routine polling. Never treat a synthetic test as physical-device verification.

No runtime implementation or prerelease publication is authorized by this document alone; use validated, reviewed changes and explicit publication steps.

## First independently runnable host path

A development-only opt-in preference selects the standalone host at process startup, before allocating legacy QoL settings, downloaded bundle or assembled assets. It has one WebView and native settings, APK update/return controls, extension catalogue, persisted native zoom/start-page behavior, bounded foreground APK checks and manual recovery after a confirmed renderer exit. The initial shell did not initialize optional code, expose custom JavaScript handlers or poll extension updates; the December 24 candidate extends this path as described below. The original runtime is still the default and remains available on the next user-controlled restart; changing the mode never reloads a live page or clears settings, cookies, packages or data. This is a starting shell, not feature parity. Native auth, page navigation, actual memory survival, storage isolation and stable return must be verified on device before promoting. Additional lightweight chat/appearance extraction and physical-device qualification remain pending.

## First lightweight built-ins and native storage namespace

Standalone-only preferences expose a master switch and the exact reviewed 0.3.27 CSS selectors for hiding the native Persona pill and reply rating button. No browser extension code, mutation observer, interval, profile request or native message bridge is initialized. Changes apply at the next user-controlled restart. This does not yet migrate shared QoL settings; native preview keys are independent until a shared-feature migration is reviewed. CSS display changes retain native handlers and page state.

Per-extension JSON storage is implemented as a native-side bounded, checksummed namespace keyed by numeric repository ID and canonical-name digest, with compare-and-swap writes, a 1 MiB quota and bounded keys/depth/complexity. The namespace is not an execution credential and is not wired to any page JavaScript. No arbitrary extension can request another extension's identity. A real isolated runtime must derive authorization independently before exposing storage. Toolkit's statistics/large storage and optional OAuth will need additional reviewed capabilities rather than automatic unlimitedStorage access.


## December 24 consolidated candidate

The standalone manager now supports verified commit-pinned, disabled-by-default
packages, explicit enablement, update review, rollback and uninstall retaining
data; safe mode and foreground-only update discovery. The optional runtime uses
a single native WebView and separate WebKit-owned execution worlds, no fallback
to page-world injection. The running subset is content scripts/styles requiring
no privileged native permission. The live scoped-storage bridge and arbitrary
browser extension adapters remain unimplemented, including Toolkit and the
unreleased QoL baseline. Existing full QoL remains available as its separate
runtime.

The opt-in built-in blocker matches exact bot IDs and available names, creators,
tags and literal words on supported card listings, with local hide/dim and
current-chat quick block. Local rules are editable; inherited QoL lists are
read-only, with a pending transaction guard. No automatic rating, refill,
research requests or saved-list changes. The existing QoL path owns any
mutations and reconciliation of inherited lists.
