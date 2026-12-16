# Android Changelog

Android APK release history. QoL extension updates have their own changelog and can be installed independently. Build numbers are included where confirmed; older release notes sometimes describe a series of changes together, which is explicitly indicated rather than attributed to an unsupported individual version.

<!-- Maintenance standard: one authoritative Android Markdown file. Keep newest first, one ## release heading per version, ### categories only when useful, and concise user-facing bullets. Do not use unreleased or development headings; publication is verified from GitHub releases, not inferred from these notes. Use confirmed build codes, omit publication dates, preserve all history and limitations, keep extension-only changes in the separate extension changelog. The APK bundles this file automatically. -->

## v0.1.84+162

- Updated bundled QoL to v0.3.29 and reviewed native storage, optional modules, chat exports and generation evidence compatibility.
- Fixed the Android cog positioning dialog being obscured by the system navigation bar, with safe-area protection and scrolling for smaller screens.
- Preserved durable generation evidence verification, account isolation, storage safeguards and manual renderer recovery. Desktop-only checkpoint replacement remains unavailable on Android.

## v0.1.83+161

- Fix the in-app QoL update check rejecting the reviewed 0.3.27 optional loader. Verify updater, runtime and synchronization loader identities remain aligned.
- Add a regression check using the actual bundled loader, including rejection of altered source and missing module declarations. No change to installed settings or verification safeguards.

## v0.1.82+160

- Review QoL 0.3.27 source identities; preserve the new upstream exporter and native modal, opened-history and generation-evidence contracts. Native bulk collection writes and new desktop collection read-evidence automation remain unavailable on Android.
- Remove confirmed-dead chat and Options platform views without automatically recreating them; keep explicit recovery or reopen controls. Preserve admitted native write completion and do not replay uncertain writes.
- Defer hidden-view maintenance dispatch while backgrounded and release disposable record-count cache references on backgrounding and memory pressure. Preserve authoritative raw storage and pending revision evidence.
- Retain upstream thumbnail memory improvements. Native renderer memory and the cause of low-memory process exits remain unconfirmed; physical-device memory-survival verification is required.

## v0.1.81+159

- Review exact Core, Main, generation metadata and loader hashes; retain upstream Persona Manager, Toolkit compatibility, recovery cooldown and automation safeguards.
- Independently verify native ledger account admission and post-commit scope; explicitly distinguish durable acknowledgement from bounded cache retention.
- Commit admitted scoped model evidence before display-cache projection, preserving recovery on failures and recording bounded outcome counters including memory pressure. No new polling or generation workload.
- Physical-device diagnosis of repeated recovery notices and OS low-memory exits remains open.

## v0.1.80+158

- Preserve reviewed Android v0.3.24 startup, shared-state, native evidence and export adapters for QoL 0.3.25.
- Support durable replacement baselines and exact existing-entry reconciliation in native Lorebook checkpoints without new native entry writes or retrying uncertain saves.
- Retain upstream editor recovery and card-filter coalescing. Add native checkpoint regression coverage; live WebView verification remains required.

## v0.1.79+157

- Reviewed hash-gated Android adapters for QoL 0.3.24; preserve upstream bounded in-memory chat export rather than admitting an unreviewed checkpoint contract.
- Allow one extra foreground initial-settings admission retry per document; retain explicit failure categories and report startup phase, failure kind and retry counts.
- Hide native floating controls while the reviewed export modal is open; restore them on close or document replacement.
- Physical-device clipboard, Persona, export and memory-pressure acceptance checks remain required.

## v0.1.78+156

### Compatibility and stability
- Added reviewed QoL 0.3.23 capability declarations and retained foreground/account checks. Native collection writes, rendered Persona helper and portable evidence import remain unavailable. The new Options layout uses upstream navigation instead of older native lazy-navigation overrides.
- Bound startup fallback attempts per navigation, separate responsive documents from QoL readiness, and defer layout probes on listing routes. Probe timeouts do not trigger reloads.
- Added a small, revision-fenced serialized projection cache, cleared on mutations, backgrounding and memory pressure. No change to durable storage format or committed data.
- Reject changed saved export branches rather than treating an overlapping ID as a valid current history; require explicit fresh capture when native atomic branch replacement is unavailable. Label partial downloads and request confirmation.

### Diagnostics
- Added schema 2 compact existing QoL runtime/model/export counters, bounded retained Resource Timing summary, and timing of already observed generation activity. No additional polling, API requests or network interception. Developer compile-time opt-out DS_ANDROID_INSPECTOR_LITE=false.
- Stage the existing chronological, redacted log on a worker; automatically GZIP at 1 MiB, use existing native SAF SHA-256 readback delivery and retain previous text copy workflow. Renderer PSS remains unavailable independently of app-process PSS.
- Full Inspector network/operation attribution and physical-device overhead measurements remain pending; no advanced recorder or separate process.

## v0.1.77+155

### Native evidence and read-only recovery
- Added a private, account/conversation/message/timestamp-scoped historical generation model ledger. Preserve first observed labels, distinct model fields and contradictory evidence; acknowledge scoped recovery only after durable local storage. Historical lookup and native Chat Export consult the ledger without guessing missing models.
- Added account-scoped interrupted Favorites scan checkpoints, bounded paginated recovery and committed-history verification before clearing staged observations. This is historical metadata, not proof of current membership.
- Added read-only public-index lookup for Favorites recovery in bounded exact-ID batches; incomplete or malformed results cannot establish deletion or current membership.
- Added manual saved-Memories count refresh with bounded scoped pagination and approximate saved-text token size. Opted-in quality checks after normal foreground replies use private hashed comparison baselines; incomplete reads never imply removals. No raw Memory text storage, inferred capacity or generation-specific context claims.
- Added on-demand migration of already retained, exactly account-scoped model records and field-level settings provenance in native export recovery. Existing values take precedence; conflicts remain visible.
- Added an anonymous fixed-host Persona avatar image fallback with strict file-type, route, size and redirect restrictions. Rendered editor fallback remains unavailable.

### Known limitations
- Experimental native bulk collection mutations remain disabled; use the site's collection picker. Desktop Persona rendered helper fallback, imported historical model evidence and complete settings provenance for older/unscoped records still require separate implementation. New local evidence is not included in generic QoL cloud sync or backup exports. Live device verification is required.

## v0.1.76+154

### Compatibility
- Updated reviewed native compatibility for QoL 0.3.22, retaining strict storage restoration, document ownership, Opened history and optional module dependencies.
- Updated native Settings navigation and blocked-list status adapters while retaining older exact source adapters.
- Preserved native Chat Export and account-scoped model evidence; existing verified fields take precedence over recovered values.
- Enabled the context meter preference in the native metadata contract. Saved Memories count and desktop Persona helper fallbacks remain unavailable; no fabricated observations.
- Preserved shared Favorites and Later changes. Experimental bulk native collection assignment remains disabled on Android pending native lifecycle and device validation; use the site's collection picker. Desktop scan checkpoint recovery remains unavailable.

## v0.1.75+153

### Compatibility
- Updated native compatibility for the reviewed QoL 0.3.21 release. Preserved revision-aware shared storage, Opened history, protected conversations, native Chat Export and retained WebViews.
- Adapted the new Persona Reader dependency to the native document-bound optional module loader. Native backup remains limited to available editor evidence; desktop helper-tab and image-fetch fallbacks are unavailable.
- Preserved local Persona history, rule previews, storage safety improvements and mobile performance changes. Desktop-only cleanup continues to be isolated from Android.

### Data Safety
- Preserved strict restoration with the upstream strict-read changes, and revalidated native recovery acknowledgement against the bounded retained cache rather than a desktop ledger.
- Retained existing export evidence rules, including separate Toolkit labels and rejection of changing account identity. No missing model is guessed.
- Restored a single matching Android changelog copy while preserving historical release notes.

## v0.1.74+152

### Compatibility
- Adapted the reviewed QoL 0.3.20 source for native storage, retained WebViews, Opened history, Report Link Collector, Chat Export and lazy Settings. Earlier native adapters remain available for their reviewed source versions.
- Reused the upstream local Persona history and review UI, with the observed-account helper available independently of the desktop-only Your Stats dashboard.
- Adapted the rebuilt optional-module loader to the native document-bound module queue while keeping desktop startup admission out of Android.
- Preserved upstream mobile composer, rating-star and listing performance changes; desktop tab lifecycle remains desktop-only.

### Storage & Export
- Preserved account-scoped generation metadata on new observations and rejected mismatched account evidence. Existing unscoped history is not reassigned to another account.
- Integrated exact message timestamps and distinct model labels into native exports. Native recovery uses the bounded retained cache and exact scoped pending observations; a separate desktop-style historical ledger is not available on Android.
- Preserved strict revision checks, document ownership, native export streaming, existing checkpoints and recovery safeguards.

## v0.1.73+151

### Compatibility
- Updated native Android compatibility for QoL 0.3.19, preserving reviewed Chat Export, Report Link Collector, Opened history, lazy Settings and retained WebViews.
- Preserved the shared composer and automatic image changes while retaining foreground ownership and native request restrictions.

### Storage & Data Safety
- Retained revision-aware foreground restoration with stricter shared Settings reads, including rejection of malformed folder projections and incomplete or stale reads. Existing saved lists and recovery copies remain protected.

### Known Limitations
- Desktop-only Persona history and the historical model evidence ledger are not yet available natively. Existing native model metadata remains supported; unconfirmed history is not guessed.

## v0.1.72+150

### Compatibility
- Added Android compatibility for QoL 0.3.18 while preserving reviewed Chat Export, saved-list synchronization, protected conversations and retained WebView behavior.
- Kept on-demand Settings loading available with the updated QoL navigation, including the new release-note shortcuts to Settings controls.

### Performance & Data Safety
- Reduced unnecessary sorting of the local message metadata cache. Required removals of excess cached records are saved even when an update adds no new records. Existing model evidence remains prioritized; historical models are not guessed.

## v0.1.71+149

### Performance
- Restored on-demand loading for Android QoL Settings panels and deferred tools. Visiting one section no longer initializes every deferred panel. Saved settings for unopened panels are retained.
- Reduced unnecessary release-build work so future APK updates can be prepared more efficiently, while retaining validation and signing checks.

### Storage & Data Safety
- Improved Cloud Sync recovery: interrupted saved-list updates can finish after an app restart when the saved data still matches the recorded transaction. Conflicting or unreadable data is preserved instead of being replaced with an empty list.
- Added explicit Android confirmation for large selected removals from Blocked, Favorite history and Later when Cloud Sync for the affected list is off. Unselected entries and recovery copies are kept. This is a local change; re-enabling synchronization may bring cloud entries back.

### Cloud Sync
- Added adjustable upload delays for each saved-list category, with blocked bots prioritized by default. Pending list uploads resume while the app is active and respect service cooldowns.
- Added a manual-only automatic download interval and shorter automatic download intervals. Sync now remains available. General settings still use the existing upload timing; the separate desktop general-settings delay is not yet supported.

### Improvements
- Updated Android Chat Export to refresh verified short captures and append verified newer messages to larger captures without discarding the saved capture first. Native reported message totals are advisory, and missing or contradictory message IDs are checked.
- Added a separate offline Android release-notes screen with searchable, collapsible versions and categories. The QoL extension changelog remains accessible separately.

### Known Limitations
- Experimental retained WebViews can still encounter device memory pressure. No periodic automatic reloads were added.
- This release does not automatically restore saved bots lost before the storage-safety fixes, and large synced-list removals still need a dedicated cross-device confirmation flow.

## 0.1.70

APK: v0.1.70+148. Published: 2026-12-07 (UTC).

### Storage & Data Safety
- Fixed failed, cancelled or incomplete Cloud Sync reads being interpreted as empty lists. Incomplete list history, outdated writes and invalid saved-list entries are rejected.
- Protected the blocked-bot list and its compatibility copies from independent incorrect updates. Unexplained large reductions are quarantined; individual removals and explicit storage deletions still work.
- Retains the first available recovery copy before a saved list shrinks, without overwriting existing recovery copies or automatically restoring lost entries. Critical list and sync history writes must reach durable storage.

### Performance
- Resuming an unchanged tab avoids reloading all shared settings. Changed tabs request affected keys, with a full refresh available when necessary.
- Reduced unnecessary native storage work. App Log timing now distinguishes waiting for writes from preparing data.
- Health checks avoid overlapping and wait during observed generation, navigation, handoffs, Settings and storage restoration. Experimental retained WebViews, protected conversations and manual recovery remain supported, without periodic automatic reloads.
- Settings writes and removals now use one native request with confirmed change information.

### Compatibility
- Added Android compatibility for QoL 0.3.17, including Report Link Collector, automatic Persona rules, temporary Opened tracking and retained WebViews.
- Added optional Native Memories to normal and streamed Chat Export. Memories are read only for the current conversation, unavailable or incomplete results are identified, and censored exports omit Memories. Authentication credentials are excluded; Memory snapshots are not retained in the capture checkpoint.

### Known Limitations
- Existing missing bots are not automatically restored. Native streaming and saved capture checkpoints are preserved; automatic short-capture replacement is not part of this release.

## 0.1.69

APK: v0.1.69+147. Published: 2026-12-07 (UTC).

### Cloud Sync
- Added shared persistent cooldowns in the app and Settings for daily service limits, rate limits and server errors, including server-provided retry delays.
- Avoids unnecessary uploads when no saved lists changed. List-download progress is kept separate from settings-download progress, and incomplete cloud responses are rejected.

### Compatibility
- Added Android compatibility for QoL 0.3.16, including on-demand Story Reading Layout, creator bulk input and chat Lorebook suggestions.
- Supports the QoL extension's separate current and legacy changelogs.
- Preserved Report Link Collector, automatic Persona assignment, generation information, Memory folders, Context Keeper, temporary Opened tracking, Chat Export, saved generation observations and conversation protection.

## 0.1.68

APK: v0.1.68+146. Published: 2026-12-05 (UTC).

### New Features
- Enabled Report Link Collector on supported Android listings and creator pages. Collected links are saved without duplicates and can be copied, refreshed or cleared in Settings. No reports are automatically submitted.
- Updated automatic Persona assignment for tags, whole words in names and titles, exact chatbot IDs, combined conditions and exclusions. Manual choices and existing conversations remain protected, and interrupted assignment can resume when returning to a retained tab.
- Added Persona rule suggestions from locally saved Persona descriptions. Desktop history-dependent suggestions and last-used Persona history are not supported on Android in this version.

### Compatibility
- Added Android support for QoL 0.3.15, including improved confirmation of saved generation information and preservation of response-engine observations.
- Clarified optional synchronization and feature telemetry in the privacy policy and FAQ.

## 0.1.67

APK: v0.1.67+145. Published: 2026-12-04 (UTC).

### New Features
- Added Android support for conversation-specific Memory folders and conflict-aware Context Keeper storage.
- Updated Chat Export to include supported Story Clocks, Story Moments, journals and Rulebook information without replacing saved capture checkpoints or native streaming.
- Improved merging of generation information while preserving previously recorded model evidence and unrelated messages.

### Compatibility
- Added Android support for QoL 0.3.14, including retained WebViews, temporary Opened tracking and protected conversations without resetting saved data.
- Browser-extension store review reminders remain unavailable on Android; community and feedback links remain available.

## 0.1.66

APK: v0.1.66+144. Published: 2026-12-03 (UTC).

### Compatibility
- Added compatibility for shared QoL 0.3.13.
- Added native temporary Opened tracking based on Android chat-tab routes rather than desktop browser tabs.

### Improvements
- Distinguished a temporarily open bot from permanent Opened history; opening a chat alone does not permanently mark it as opened.
- Promoted Opened history only when supported interaction evidence is confirmed, including a user message, greeting save, manual mark or verified existing history.
- Preserved original Opened metadata and respected blocked or ignored bots, disabled tracking and foreground ownership restrictions.

### Navigation & Tabs
- Removed temporary membership when the last corresponding native chat tab closes and deduplicated membership across tabs.
- Reused the reviewed native exporter and quota engine while extending protected conversation and retained WebView compatibility.

## 0.1.65

### Storage & Data Safety
- Extended compatibility for the reviewed shared QoL runtime and native private-storage interfaces.
- Added reliability checks for exact conversation identity, storage validation, protected tab limits and safe cleanup behavior.

### Navigation & Tabs
- Added Android-native protected conversation support for the saved-tab and retained WebView policies.

### Improvements
- Prevented ordinary cleanup, tab-budget pruning and bulk closing from discarding protected conversations, while retaining explicit manual close and necessary memory-pressure handling.
- Distinguished an unavailable protection preference from a confirmed empty protected-conversation list.

### Diagnostics
- Added bounded Android chat-list pagination diagnostics without depending on the Inspector extension or introducing extra network requests.

## 0.1.64

### Navigation & Tabs
- Improved native shared-storage coordination between Android QoL Options and main/retained WebViews.

### Improvements
- Added in-flight read sharing for identical projections, bounded projection concurrency and revision checks that reject stale reads.
- Prevented a cancelled consumer from cancelling another still-valid read or reporting a failed projection as confirmed missing data.
- Improved generation research deduplication using exact attempt or response evidence rather than timestamps or reused request keys alone.

### Storage & Data Safety
- Improved confirmed deletion handling during foreground restoration, retaining the conservative native refresh fallback where required.
- Added reliability checks for storage ordering, read cancellation, projection failures and foreground acknowledgement.

## 0.1.63

APK: v0.1.63+141. Published: 2026-12-02 (UTC).

### Storage & Data Safety
- Updated the native Chat Export adapter and private-storage version support for newer shared QoL releases.
- Preserved native generation/checkpoint work when a chat moves between temporary and saved conversation routes.

### Navigation & Tabs
- Improved retained WebView handoff with compact key-only storage invalidations before foreground ownership changes.
- Avoided sending fabricated storage change values to retained runtimes and kept foreground restoration checks document-bound.

### Improvements
- Bound generation and export activity hints to the correct document, tab, lifecycle epoch and expiry window.
- Added reliability checks for lifecycle handoff, activity evidence, background completion and stale observations.

## 0.1.62

### Navigation & Tabs
- Expanded experimental Android chat tabs with an Adaptive multi-WebView host alongside the lightweight mode.
- Added a bounded retained-renderer budget and distinguished saved chat tabs from live WebView instances.
- Preserved observed generation and checkpoint work in retained views where supported, while limiting background operations to reviewed native interfaces.
- Added reliability checks for renderer limits, background operation restrictions and retained work observations.

### Storage & Data Safety
- Added foreground ownership handoff and shared-storage mutation draining before another live WebView becomes active.
- Updated native Chat Export and private storage compatibility, including safe retries for transient local database reads without repeating generation requests.

### Improvements
- Added memory-pressure and unsupported-version fallback behavior without automatically reloading healthy chats.

## 0.1.61

### Storage & Data Safety
- Improved Android storage and runtime diagnostics, including timed storage projections and separate reporting of stale or cancelled reads.
- Scoped generic storage reads to the current document so normal same-document SPA navigation does not unnecessarily invalidate them.
- Updated native private-storage compatibility and added tests for process-exit evidence, foreground read timing and tab anchor validation.

### Diagnostics
- Added bounded process-exit history with deduplication across app startups and protection against reused process IDs.

### Navigation & Tabs
- Improved native tab anchor persistence, tab identity checks and saved-tab restoration.

## 0.1.60

### Compatibility
- Added compatibility for shared QoL 0.3.6 and 0.3.7, including an updated native Chat Export adapter.

### Improvements
- Updated generation quota research to support the newer recovery evidence and schema while retaining existing observations and saved exports.
- Improved Android saved chat-tab identity, temporary-to-saved conversation resolution and atomic tab restoration.

### Navigation & Tabs
- Preserved the selected tab when applying saved-tab limits and prevented stale title updates from targeting another chat.

### Cloud Sync
- Kept the desktop-only Your Stats dashboard and idle worker unavailable on Android without resetting synchronized preferences.

### Storage & Data Safety
- Added reliability checks for tab restoration, native route identity and private-storage scope validation.

## 0.1.59

### Storage & Data Safety
- Added compatibility for shared QoL 0.3.5 while preserving the existing native export, quota and private-storage data.

### Improvements
- Added Android support for the public optimization guide using a fixed endpoint, validated editor routes and bounded responses.
- Prevented duplicate guide downloads and rejected malformed, oversized or unverified guide content.
- Improved QoL asset verification with worker-side validation and a bounded process-local cache of already verified content.
- Kept full source verification for downloaded updates and added regression tests for guide and asset validation.

## 0.1.58

### Storage & Data Safety
- Added compatibility for shared QoL 0.3.4 using the reviewed native quota, storage and export interfaces.
- Added reliability checks for Options route ownership, pending writes, close behavior and reviewed private-storage versions.

### Improvements
- Improved Android QoL Options close handling so read-only visits do not trigger a full main-WebView refresh.
- Waited for admitted Settings writes to settle before requesting the required refresh, including partially failed operations.

### Cloud Sync
- Added a native guard for desktop-only SpicyChat Creator Tools (SCT) connections and requests, while retaining synchronized desktop preferences.

## 0.1.57

### Storage & Data Safety
- Added compatibility for shared QoL 0.3.3 with a native private-storage engine for generation quota research and Chat Export captures.
- Added Android-native Chat Export checkpoints and streaming file delivery, preserving captured history without requiring desktop browser downloads or background workers.
- Added reliability checks for trusted conversation scope, unsupported versions and native streaming/checkpoint behavior.

### Improvements
- Bound quota observations and export operations to trusted saved conversations, active documents and reviewed runtime versions.
- Added explicit Settings maintenance for supported private stores without automatically enumerating or clearing saved captures.

### Cloud Sync
- Kept generation research, export captures and ordinary synchronized QoL preferences separate.

## 0.1.56

### Updates & Installation
- Added compatibility for shared QoL 0.3.2 and aligned Android bundle validation with the public QoL release numbering.

### Storage & Data Safety
- Improved large native storage reads and writes by moving substantial JSON projection work off the Flutter UI isolate.
- Updated Android QoL Options to use the same native large-storage interfaces without requiring a relay through the main WebView.
- Kept unsupported Inspector requests out of Android Settings and added storage merge regression tests.

### Improvements
- Added native large-store reads, explicit replacements and record-level merging/removal for supported QoL data.
- Preserved unrelated records and metadata when updating individual entries and rejected malformed store replacements before writing.

### Diagnostics
- Improved durable large-file replacement and memory-pressure diagnostics, including historical Android process-exit information.

## 0.1.55

### Storage & Data Safety
- Added compatibility for shared QoL 0.3.1, including private native Lorebook import and backup job checkpoints.
- Improved native storage timing diagnostics and standardized App Log timestamps in UTC for correlation with QoL reports.

### Improvements
- Preserved unresolved Lorebook write attempts across app restarts and required confirmed receipts rather than automatically repeating uncertain writes.
- Improved native Back and same-document SPA navigation tracking, including bounded repair behavior.
- Added native Lorebook job regression tests for restart recovery, scope validation and conflicting operations.

### Navigation & Tabs
- Scoped Lorebook jobs to trusted editor routes, current documents and the correct account; retained complete backups across interrupted replacement attempts.

### Compatibility
- Kept desktop-only SCT functionality unavailable on Android while preserving its saved preferences.

## 0.1.54

- Updated Android Cloud Sync to match the shared QoL 0.3.0 synchronization interval preferences.
- Supported the shared 3-, 6-, 12- and 24-hour interval choices, with the 12-hour default.
- Rechecked automatic synchronization scheduling when Android QoL Options closes after a relevant change.
- Preserved account, visibility, automatic-sync and existing synchronization ownership checks.

## 0.1.53

- Added native record-count reporting for the Android QoL storage overview.
- Counted records in supported large stores on a worker isolate and returned summary numbers rather than loading complete records into Settings.
- Cached only counts associated with the current raw stored values and invalidated them when the underlying data changed.
- Kept count inspection read-only, without migrating, rewriting or clearing stored QoL data.

## 0.1.52

- Improved the Android renderer-loss notice and manual recovery controls.
- Separated renderer death from notice dismissal and prevented a queued recovery banner from appearing over Android or QoL Settings.
- Avoided querying or stopping an already-dead controller during manual recovery.
- Preserved explicit recovery behavior rather than silently recreating healthy chats or discarding unfinished work.

## 0.1.51

- Improved Android diagnostic relay handling, including passive browser Long Task observations and native failure categories.
- Improved diagnostic Promise handling between the live WebView and Android QoL Options.
- Added cleanup of updater-owned APK cache files after Android confirms installation of the replacement version.
- Preserved user Downloads, QoL files, chat data and unconfirmed installer handoffs during update cleanup.

## 0.1.50

- Added a read-only Cloud Sync storage inspection action to both Android bridges, without making synchronization writes or exposing account credentials.
- Improved startup injection recovery with a bounded, event-driven fallback for a document that becomes ready without another normal load-stop event.
- Distinguished successful JavaScript evaluation from confirmed QoL runtime readiness.
- Preserved trusted document and navigation checks during startup recovery.

## 0.1.49

### Improvements
- Expanded Android optional-module loading so newly published, compatible QoL modules can be used without requiring a new APK for every module addition.
- Improved deferred script handling and verified support-file loading in the inlined Android QoL Options page.
- Published an additional same-version Android hotfix build with internal build number 127.

### Compatibility
- Required downloaded modules to be declared by the reviewed manifest/loader, verified by hash and screened for unsupported desktop APIs.

### Navigation & Tabs
- Retained conservative rejection of modules requiring unsupported browser capabilities.

## 0.1.48

- Improved native Open Options handling for both Promise-based and callback-based shared QoL calls.
- Added bounded native runtime metrics, privacy-conscious network failure categories and timing information for QoL bundle loading and hash verification.
- Improved native bridge epoch and startup-readiness tracking, and corrected Android Command Palette JavaScript compatibility.
- Added automatic VirusTotal scanning for newly published signed Android APKs and updated local build and scanning documentation.

## 0.1.47

- Added compatibility for the shared QoL 0.2.89 exact-count functionality using available, verified in-page SpicyChat data instead of desktop background lookups.
- Added Android-specific compatibility information to user-initiated App Log exports without recording private URLs or chat content.
- Improved downloaded module compatibility reporting while preserving the existing Android capability restrictions.

## 0.1.46

### Diagnostics
- Added a confirmation before clearing the Android App Log, enabled by default.
- Added a setting to turn the Clear App Log confirmation on or off without affecting other app data.

### Improvements
- Added individual visibility switches for 14 shortcuts in the Android cog-wheel menu.
- Kept Android Settings, QoL Options and Recover Black Screen accessible even when the optional shortcuts are hidden.
- Added Show all cog shortcuts to restore the normal menu without resetting other settings.
- Gave the two chat-scrolling checks separate Quick and Detailed labels.
- Added the updated Android app privacy policy.

### Compatibility
- Saved cog-menu preferences locally on Android without changing desktop QoL settings.

## 0.1.45

### Compatibility
- Added compatibility for the new on-demand features introduced in shared QoL 0.2.86 and 0.2.87.
- Improved Chat Nudges compatibility without depending on its desktop background-sync handler.
- Kept desktop-only Bulk Research Export helpers and Archive Community Themes background lookups disabled where Android lacks the required browser worker.

### Improvements
- Expanded support for optional chat, Persona, Lorebook, editor, filtering and Rulebook tools without loading every feature at startup.
- Added Android-native Archive Blocking Presets with a cached catalog, six-hour refresh interval and an offline fallback.
- Updated the Android runtime-message bridge to handle both Promise-based and callback-based requests.
- Added stricter checks for downloaded QoL modules before activating an update.
- Rechecked already-downloaded QoL bundles after an Android app update to catch incompatible module changes.
- Limited simultaneous optional-module requests to help keep the WebView responsive.

### Updates & Installation
- Updated extension-to-Android build checks to use the same optional-module policy as the app updater.

## 0.1.44

### Performance
- Reduced unnecessary WebView health and layout checks after short app switches when the page is healthy.
- Reduced repeated tab-state writes and limited temporary scroll-position history.

### Improvements
- Improved startup by reading QoL JavaScript and stylesheets in small concurrent batches while preserving their injection order.
- Preserved existing chat drafts, tab state and manual renderer recovery rather than automatically discarding or reloading pages.

### Diagnostics
- Reduced duplicate page-load, title-refresh and diagnostic work.
- Batched routine App Log writes while keeping error and recovery information available.

### Updates & Installation
- Changed Android APK releases to wait for successful validation of the exact commit being published.

### Compatibility
- Added checks that stop an Android build if the shared QoL optional-loader contract changes unexpectedly.

## 0.1.43

### Improvements
- Added an Android bridge for QoL features that load only when their page and settings need them.
- Added a reviewed allowlist for optional JavaScript modules instead of allowing arbitrary files to run.
- Checked the active WebView, trusted page URL and document token before loading a module.
- Added a second document check before evaluating an optional module to avoid injecting into a reloaded page.
- Preserved manual recovery after renderer loss so the app does not silently recreate a chat with an unfinished draft.

### Compatibility
- Adjusted desktop dynamic imports to work through Android's native WebView bridge.
- Kept unsupported desktop background-worker features separate from Android-compatible tools.

## 0.1.42

- Improved WebView and shared QoL bundle integration.
- Improved Android-specific compatibility handling around the Options screen and page recovery.
- Added an Android toolchain-check helper for local builds.
- Improved release and validation workflow checks.

## 0.1.41

- Improved Android message long-press actions and their interaction with the native WebView.
- Updated Android Settings and native controls for newer mobile layouts.
- Continued chat interaction and recovery improvements without changing saved conversations.

## 0.1.40

- Updated the in-page JavaScript bridge for newer shared QoL behavior.
- Updated the Android Options bridge to match those runtime changes.

## 0.1.39

- Improved the Android Options bridge and its communication with the active chat WebView.
- Refined WebView integration and compatibility with shared QoL.

## 0.1.38

- Expanded the Android JavaScript bundle loader for newer shared QoL functionality.
- Continued separating Android-specific behavior from normal extension updates.

## 0.1.37

- Improved native export confirmation and account detection for shared QoL synchronization.

### Shared history for v0.1.33 through v0.1.37
- Improved native Android file handling, including verified save and export behavior.
- Improved communication between the Android Options screen and the live SpicyChat page.
- Updated WebView recovery, diagnostics and runtime compatibility handling.
- Continued support for newer shared QoL files without requiring a separate implementation of each browser feature.

## 0.1.36

- Improved verified text-file downloads on Android.

## 0.1.35

- Improved Android Transfer downloads with verified file delivery instead of trusting a file-picker response.

## 0.1.34

- Moved native export writing and verification off the UI thread; preserved safeguards against overlapping saves.

## 0.1.33

- Improved native file exports by verifying that the selected destination actually contains the saved data; blocked simultaneous save dialogs.

## 0.1.32

- Reduced storage overhead by reading key names without transferring full backups, and improved ordered storage writes between Android views.

### Shared history for v0.1.28 through v0.1.32
- Improved Android App Log storage, diagnostics and support exports.
- Improved native file saving and the Android-to-JavaScript bridge.
- Updated the Android Options screen and its support for shared QoL tools.
- Improved reliability when navigating between chats and handling WebView events.

## 0.1.31

- Reduced storage bridge round trips and batched routine App Log writes.

## 0.1.30

- Added passive renderer-stall diagnostics without extra active WebView probes.

## 0.1.29

- Fixed Android loading of the verified Archive cover image and kept unsupported desktop writer actions unavailable.

## 0.1.28

- Improved the Android Settings interface and added an experimental option to follow development QoL updates instead of stable releases.

## 0.1.27

- Improved Android runtime compatibility, touch handling and native WebView integration.

### Shared history for v0.1.8 through v0.1.27
- Continued Android WebView reliability, navigation and chat interaction improvements.
- Expanded the native bridge for shared QoL storage, files, imports and exports.
- Improved Android Options compatibility as the desktop extension added new features.
- Improved app diagnostics, support information and recovery behavior.
- Continued updates to native controls, long-press actions and mobile layout compatibility.

## 0.1.26

- Continued native WebView reliability improvements.

## 0.1.25

- Continued native WebView reliability improvements.

## 0.1.24

- Updated native WebView behavior and navigation.

## 0.1.23

- Improved saved-list Cloud Sync on Android, including blocked bot names and ID-only synchronization without uploading private chat text or archived bot copies.

## 0.1.22

- Improved Android compatibility for optional QoL modules and Settings startup, preventing some pages from getting stuck during initialization.

## 0.1.21

- Updated independent QoL downloads to support the newer modular Settings layout.

## 0.1.20

- Improved WebView recovery under renderer pressure and reduced unnecessary page scans.

## 0.1.19

- Improved long message editing on small screens, keeping Save and Cancel accessible and reducing repeated layout work while typing.

## 0.1.18

- Updated Android long-press actions, composer controls and WebView integration.

## 0.1.17

- Updated chat composer controls.

## 0.1.16

- Corrected Android microphone permission integration.

## 0.1.15

- Improved the Android fallback integration with shared QoL chat, composer and runtime compatibility.

## 0.1.14

- Updated native WebView behavior. A same-version hotfix was also published as build 88.

## 0.1.13

- Updated Android Cloud Sync and the native storage bridge, alongside message long-press improvements.

## 0.1.12

- Updated Android message long-press compatibility and the packaged QoL fallback.

## 0.1.11

- Improved Android APK update and installer integration, including the system file provider.

## 0.1.10

- Refined Android message long-press controls. A same-version hotfix was also published as build 83.

## 0.1.9

- Updated message long-press behavior and compatibility with the packaged QoL runtime.

## 0.1.8

- Updated the Android message long-press controls.

## 0.1.7

- Continued cleanup of the native Android cog and mobile control placement.
- Improved Android-specific message long-press and clipboard behavior.
- Added automatic website update-manifest synchronization after successful Android APK releases.

## 0.1.6

### Improvements
- Fixed Android Options becoming stuck on Version loading when an incompatible helper could not initialize.
- Added same-visible-version APK hotfix builds with a higher internal Android version code.
- Continued Android clipboard and cog improvements.

### Updates & Installation
- Improved the shared QoL bundle loader and updater.
- Updated the local release helper to continue from the newest published version code.

### Navigation & Tabs
- Kept the normal APK filename for a new hotfix and allowed the previous build to be retained as an `_old` file.

## 0.1.5

### Updates & Installation
- Added the shared QoL updater so compatible extension changes can be installed without replacing the Android APK.
- Added separate Android APK update checks and a manual Check for updates now action.

### Improvements
- Added automatic 12-hour checks and a manual Check QoL updates now action.
- Improved Android Options loading for newer extension files and dependencies.

### Cloud Sync
- Improved extension-to-Android asset synchronization without overwriting Android-only loader behavior.

## 0.1.4

- Improved WebView reliability, navigation and page recovery.
- Improved communication between the native Android controls and the SpicyChat page.
- Continued work on the cog, Focus Mode, clipboard support and mobile interactions.
- Reduced unnecessary Android-side work while browsing long chats.

## 0.1.3

- Improved Android update detection and release metadata handling.
- Improved WebView navigation and recovery.
- Improved Android build synchronization and native bridge compatibility.

## 0.1.2

### Updates & Installation
- Added native Android APK update checking.

### Improvements
- Added installed-version, last-check and update-status information to Android Settings.
- Added manual update checks that bypass the automatic-check timer.
- Exposed native Android app-version details through the Flutter bridge.
- Improved startup and update handling.

## 0.1.1

- Improved the GitHub Actions Android release workflow.
- Added the local release_next_android helper for preparing new versions.
- Improved Android diagnostics and compatibility with the shared QoL runtime.
- Updated the packaged QoL fallback files.

## 0.1.0

### Updates & Installation
- Released the first public SpicyChat QoL Android APK.
- Added a signed APK, checksum and update metadata.

### Improvements
- Added a persistent SpicyChat WebView with login and session support.
- Added Android-compatible file saving, imports, exports and backups.
- Added native quick controls, message long-press actions and clipboard support.

### Compatibility
- Included the shared QoL runtime with Android-specific native bridges.

### Storage & Data Safety
- Added diagnostics, page recovery, storage compatibility and mobile media controls.

### Navigation & Tabs
- Added experimental lightweight Android chat tabs, disabled by default.
