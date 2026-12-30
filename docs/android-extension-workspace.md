# Optional extension workspace and recovery follow-up

The ordinary APK remains the production Android WebView host. QoL is optional;
disabling it preserves its data. Arbitrary XPI code is never evaluated in the
privileged Flutter WebView. The optional GeckoView companion has a separate
application ID, UID, profile, and login; it receives no native bridge, tokens,
drafts, or storage. Launch the companion separately from the Android launcher. Both projects build independently on GitHub.

The companion requires Android 8.0 (API 26) or newer and supports the official Firefox S.AI Toolkit distribution and local
Mozilla-signed Firefox XPIs (16 MiB import bound). Install and new permissions
require user approval; extension-declared data collection is denied. Explicit
enable/disable/update/remove and extension settings/actions are available. This
does not imply Chrome CRX support, identical desktop API coverage, or Toolkit
end-to-end compatibility. Third-party extensions can access and transmit data
within their own granted browser permissions. No telemetry integration is added.
Three normal live sessions maximum, plus a temporary toolbar popup only while
visible. Toolbar popups do not change the active browser tab; background
tabs requested by extensions do not take focus. Tab-scoped actions and basic
tabs.update/remove are supported. Only recognized first-party content routes
(without credentials, queries or fragments) are checkpointed on device.
The companion is not loaded by the production app.
A separate signed artifact can be built through the Main-only manual workflow.
Do not install a debug artifact as a production companion.

## Drafts and ordinary sync

Optional encrypted chat draft storage uses Android Keystore and atomic local
files, with exact verified native account and conversation identifiers. Manual
restore fills an empty composer only; it never sends a message. An independent
opt-in automatic restore checks the exact account and conversation and aborts
if the composer has been edited. A trusted native send click followed by an
observed empty composer suppresses automatic restoration without deleting the
encrypted backup; this is UI evidence, not a server receipt. A scoped,
confirmed Forget saved draft action deletes only that conversation's backup. No draft content
is logged or transferred. Durable capture requires verified QoL account evidence;
the native-only app retains its existing session draft behavior. Process death
before a debounced capture may lose the latest keystrokes.

The optional ordinary background sync window is bounded to 25 seconds on
departure while the same trusted WebView remains alive. The existing shared
policy, CAS, quarantine and receipt logic remains authoritative. It does not
wake the app, run a headless scanner, start new WebViews, or continue after
Android kills the process. A durable local intent survives termination and triggers a due-time check with
the verified foreground owner on reopening. A pending intent is not a receipt,
and partial, deferred or interrupted work retains it. Normal foreground
scheduling remains authoritative.
These are implementation changes, not physical-device verification.
