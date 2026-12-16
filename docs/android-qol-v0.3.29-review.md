# QoL v0.3.29 Android release follow-up

The v0.1.84+162 release build from 234f4d9 passed validation, compilation and
signing, but publication was correctly blocked when the upstream stable
release changed from v0.3.28 to v0.3.29 during the build.

Exact reviewed upstream commit: 598e04df9b6a5cbdd1ef8d2845d88991b313534e. Compared against v0.3.28
(66be87db72ab1aeab732a4a0cd64047803640cd6). The upstream changes are limited
to chat export recovery, background checkpoint storage and release metadata.
The Android native/legacy in-memory exporter remains separate. The existing
native export modal insertion anchor is unchanged. Keep exact source hash
gating, explicit native version admissions, native storage/account safeguards,
and the final release freshness check. No bypass of validation or signing.
The new source and updated fixtures require a fresh complete GitHub Actions
validation and signed release build. Device verification remains outstanding.
