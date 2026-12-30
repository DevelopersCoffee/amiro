# sharing

Owns the on-wire identity and discovery payloads plus URI codecs the app,
NFC, and QR layers share.

**Primary link (Share tab today):** `amiro://encounter?d=<base64url(payload)>`
with optional `&c=<base64url(contact card)>`. Built by
`encodeEncounterUri` / parsed by `decodeEncounterUri` in
`lib/src/encounter_qr.dart` (`AmiroSharingPayload`, `ContactCard`).

**Legacy profile link:** `amiro://share?d=<base64url(json)>` via
`buildShareUri` / `parseShareUri` in `lib/src/share_payload_codec.dart`
(`SharedProfile`). Still accepted on receive (`app/lib/sharing/scan_result.dart`)
but no longer emitted for new shares.

**NDEF helpers (decode only):** `lib/src/ndef_encounter.dart` — `ndefRecordText`
and `amiroLinkTextFromNdef` turn NFC Forum text/URI records into the first
`amiro://` link without platform plugins. Android HCE **encodes** matching
NDEF bytes in Kotlin (`AmiroHceService.buildNdefTextMessage`). Unused Dart
encoders/helpers were removed in PR #101 (`encodeNdefTextPayload`,
`webShareUriContainsNoPii`).

Wired from `app/lib/sharing/` (identity card, QR scan, NFC receive, deep
links).

**Published web profile (optional):** `https://id.amiro.app/u/<token>` —
opaque server-minted token (not the identity id), built with
`buildWebShareUri` / `generateWebShareToken` in `lib/src/web_share_link.dart`.
Publish UI is gated behind `AMIRO_WEB_SHARE_PUBLISH_ENABLED` (default off).
See `docs/protocols/web-profile.md` and `workers/web-profile/`.
