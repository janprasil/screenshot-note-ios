# Changelog

Releases of the `ScreenshotNoteLink` package, tagged `X.Y.Z` from `main`. Every protocol change gets an entry; an incompatible message change also raises `linkProtocolVersion`.

## 0.2.1 (protocol 1)
- `PhoneSession` reads with a receive budget. Frames waiting in the inbox are counted by wire size and hold at most 8 MiB; older ones are dropped, and replies nobody took are dropped after a minute, so reading never stalls. New `LinkConnection.onSizedFrame` and `processed(size:)` release frames in any order. A `chunk` frame from the Mac closes the session (the phone never receives batch data).
- `LinkThumbnail.image(_:)`: thumbnails from the Mac are decoded only as PNG or JPEG up to 256 KiB, downscaled to at most 640 px; images larger than 4096 px a side or 16 MP (read from the header) are rejected before decoding.

## 0.2.0 (protocol 1)
- Pairing invite is a universal link `https://screenshotnote.com/pair#…`; the secret stays in the fragment. `PairingInvite.legacyURL` and parsing of the old custom-scheme form remain for the in-app scanner.
- `PhoneLink.pair(invite:endpoint:confirm:)`: the phone confirms the verification code too; the device key is returned only after both sides confirm. New `LinkMessage.pairConfirmed` (phone → Mac) and `pairFinished` (Mac → phone): the Mac stores the new key only after the phone confirms, the phone stores it only after `pairFinished`; otherwise both keep the previous key. Not compatible with 0.1 on either side (unknown message cases fail to decode); fine while the iOS app is unreleased, pair both with 0.2.
- `PhoneLink.connect(to:candidates:)` tries every discovered service with the same Mac ID; `PhoneLinkError.unverified` when none passes TLS.
- `PairingTrust`: consent for invites opened from a link, no silent replacement of a paired Mac, a new Mac is not activated over an active one, queued batches are bound to the Mac's key (`PairedMac.keyID`).
- `LinkListener` limits connections that have not finished TLS (`HandshakeLimits`: per address, total, timeout), so idle connections cannot take slots of paired devices.
- `LiveActivityPlan`: which Live Activity to end, update or start for the current recording (replaces one ended by the iOS 8-hour limit), unit-tested.
- `RecordingReminder`: when to remind about a long recording (every 2 hours from the start, never sooner than a minute ahead), unit-tested.
- `RewindDialMath`: the start-point dial's drag and VoiceOver math (0–60 minutes back, no jump across zero), now unit-tested.

## 0.1.0 (protocol 1)
- First tagged release: framing, pairing (QR invite, six-digit verification code, X25519 device key), TLS-PSK transport, Bonjour and peer-to-peer discovery, delivery rules for deferred batches, receive budget.
- Version mismatch: the Mac sends its protocol version with `versionMismatch` (`error(_:macVersion:)`, older peers ignore it). `LinkOutdated` tells which app to update; `PhoneLinkError.outdated` carries it.
- The protocol version from an invite URL and from Bonjour TXT is readable even when unsupported: `PairingInvite.protocolVersion(of:)`, `DiscoveredMac.version`.
