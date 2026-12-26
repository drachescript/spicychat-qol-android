# Standalone essentials — community feedback

Feedback received from Sama on December 15, 2026. This is a user report,
not a controlled reproduction, crash report, or verified cause analysis.

Observed benefits:
- Reliable in-app APK updates.
- Quick edit controls for bots and chats, without opening the three-dot menu.
- Configurable startup page (particularly starting directly in Chats).
- Fewer red errors during inactivity or loading.
- Fewer errors when sending and then generating in group chats.

Failure mode reported on other clients: after sending a long group-chat
message and immediately requesting another generation, a red error can make
the sent text inaccessible before it can be copied.

## Acceptance requirements for standalone parity

1. Retain native APK updates, startup page selection, and explicit recovery
   even with both optional extensions absent or disabled.
2. Extract direct chatbot and chat edit controls from reviewed QoL source.
   The My Creations shortcut is in content/my-chatbot-card-shortcuts.js.
   Keep owner-page/card-identity checks; do not fabricate edit authorization.
   Audit the existing chat edit action separately before extracting it.
   Use native actions or exact reviewed routes, no speculative writes,
   no network lookups, and no scanning unrelated pages.
3. Keep chat stability independent of optional extensions. First reproduce
   and classify loading, inactivity and group-generation failures using
   normal diagnostic evidence. Do not hide errors or reload healthy pages.
4. Design an opt-in bounded last-submission recovery buffer. Capture the
   exact text and conversation identity before an admitted native send
   clears the composer. Distinguish attempted, confirmed and uncertain
   outcomes. Do not mistake generation failures for failed message sends.
   Allow explicit copy and clear. Never auto-send, replay, or replace an
   existing draft. Keep it local, do not include message contents in
   diagnostics or telemetry, and do not store text from other chats under
   the active conversation. Start with session-only retention; persistence
   across process death needs separate privacy and durability review.
5. Cover regular and group chats, long Unicode messages, route changes,
   duplicate send attempts, failed/uncertain sends, subsequent generation
   failure, disabled features and existing draft preservation.

Do not add a new stress workload; use existing ordinary diagnostics.
These are development acceptance criteria, not claims of completed features.

## First extraction

The opt-in My Chatbots shortcut is implemented in the standalone preview,
using the existing QoL owner-page and card selectors with stricter UUID and
same-origin checks. It has bounded child-list work only on the exact owner
page, no periodic polling, no network calls and no full QoL runtime.
The master switch disables it; older standalone settings remain readable.
The separate chat edit shortcut and recovery buffer are still pending.
Device verification of SPA routing and card variants is required.

## Manual chat shortcuts and recovery extraction

Source pinned to QoL commit 1106be2f8abcb08a8f590b19b3c553e28404efc9:
content/message-options.js, content/saved-chat-actions.js,
content/failed-message-helper.js and content/composer-control.js.
Standalone preview now has opt-in native message Edit and saved-conversation
Change Title controls, and manual draft/last-send recovery. Native menu
ownership is checked conservatively; no API writes or automatic retries.
Recovery is sessionStorage only, limited to six records, 65,536 UTF-16
code units per record, six-hour validity, exact conversation route with
query, and explicit copy/restore/clear. No automatic restoration, no
replacement of an existing draft, no confirmation claim from a click or
Enter. New/unassigned conversations are not eligible until identity exists.
No persistent private-storage bridge. Process-death recovery and confirmed
send evidence are not implemented. Live native menu/route/composer variants,
regular/group chat and error-banner behavior still require device tests.

## Additional follow-up

The cog-position picker now uses a scroll-controlled bottom sheet, bottom
safe-area protection and scrollable content without changing its choices.
Widget fixtures simulate short screens, larger text and two bottom insets.
The manual recovery panel may offer copying even when a native error removes
the composer. Draft storage is coalesced; send captures remain synchronous.
The local session buffer is same-origin site-accessible, not encrypted or
app-private, and no process-restart durability is claimed. Drafts exceeding
65,536 UTF-16 code units are not captured. No additional settings introduced
for these fixes. Existing legacy QoL generation-evidence recovery is separate.
