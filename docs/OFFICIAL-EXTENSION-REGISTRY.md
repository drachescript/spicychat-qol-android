# Official extension registry — development contract (v1)

Canonical source: https://spicychatqol.drache.uk/official-extensions.json
Schema: https://spicychatqol.drache.uk/official-extensions.schema.json
Authority: DragonScript/DragonGRaf, through the SpicyChat QoL website repository. The website is the only authority for this support classification; neither GitHub extension metadata nor local inventory may grant it.

## Wire format

- `schemaVersion`: integer 1; reject unknown versions.
- `registryRevision`: positive safe integer, increased by the website maintainer for every content revision. Reject older revisions and conflicting content with an already verified revision.
- `maintainer`: exact string `DragonScript/DragonGRaf`.
- `extensions`: array of at most 128 records. Reject duplicate IDs, repository IDs or normalized repository names.
- Each record has `id` (stable display/catalogue key, not a security identity), `name`, `description`, `repository` (lowercase owner/repo as in ExtensionSource.identity), `repositoryId` (positive safe integer as in ExtensionInventoryEntry), `sourceUrl` (HTTPS github.com URL that normalizes to that same repository), `support` (`official` or `approved-collaborator`), `status` (`planned`, `supported`, `temporarily-unavailable`, or `discontinued`), and `optional` (always true).
- `installationChannels` and `updateChannels`: unique arrays of ExtensionUpdateChannel names (`stable`, `prerelease`, `main`). For planned entries these are intended channels, not available operations. Initially only stable is listed for both extensions; widen only after channel-specific validation.
- `androidHostCompatibility`: object containing `validatedHostApis` (unique integers 1–100000, matching exact host API, not an inferred minimum) and `minimumAndroidSdk` (integer >= 1 or null until validated). Empty validatedHostApis means no Android host is approved; a supported record requires at least one validated host API, a known minimum SDK and nonempty installation/update channels.

## Admission and caching

Fetch only the hardcoded HTTPS registry URL in ExtensionHostPolicy; no cross-origin redirects or extension-provided registry URLs. Validate the entire response, cap the response size (256 KiB), reject duplicate JSON keys and invalid/unknown v1 fields, and compare repository IDs and names with GitHub before trusting a record for managed installation or update. Name casing is normalized using ExtensionSource. A renamed or recreated repository does not inherit support automatically. Retain last verified bytes, revision, fetch timestamp and HTTP validators atomically in app-private storage; failed fetches, bad schema, rollback and conflicting revisions must not overwrite the cache. A 304 from the canonical endpoint may revalidate the previously verified content. Show stale cached data with its last verified time; require freshly validated registry data (including a valid conditional response) before a new managed installation or update. Cached catalogue data alone never authorizes runtime or permissions. Missing registry entries receive no official classification. Unknown source identity or invalid metadata fails closed.

Only supported entries with validated exact host API, Android SDK and selected channel may be offered managed installation/update, and only after separate package verification and user approval. Planned, temporarily unavailable and discontinued entries do not offer managed installation/update. A status change or missing record never silently installs, enables, uninstalls, disables or grants permissions to an existing package; show the status and handle runtime revocation separately through host policy. A custom GitHub source remains unofficial unless the verified registry explicitly includes its exact identity; it must not bypass a blocked listed identity. Apply the existing unofficial warning and normal admission checks. Registry inclusion does not grant any native bridge or permission, nor prove package bytes safe. Preserve commit, checksum, host API and permission checks from the inventory contract and Safe Mode behavior. Installed-extension update checks retain their independent 12-hour cadence and user settings.

Initial entries: dragonscript.qol (repositoryId 1293013876; drachescript/spicychat-qol-extension; official) and onyxmizuna.toolkit (repositoryId 1091065264; onyxmizuna/sai-toolkit; approved-collaborator). Both planned, no validated host APIs, minimum SDK unknown. Do not promote without Android integration validation and an explicit website registry edit.

This is a coordination document, not a fetcher, installer, parser, cache implementation or runtime authorization. Existing Android APK and shared QoL update manifests and loaders are independent and unchanged.

## Parser implementation

The dev branch now contains a pure bounded parser for the v1 website catalogue and a test fixture copied from website commit 030c8b2fcc0d925362d0403d68bab62863e548f4. The parser checks exact fields, decoded duplicate JSON keys at all nesting levels, identities, supported status requirements, channels and host API/SDK bounds. The same revision must be byte-identical (including whitespace); a formatting change requires a revision bump. Compatibility matching accepts an independently verified repository identity and is not installation admission.

The parser does not fetch from the website, authenticate GitHub identity, store the last-verified cache or activate packages. The next batch must implement bounded network access, atomic cache persistence and stale/fresh status. The website catalogue is still planned-only; no existing user settings or runtime ownership change.
