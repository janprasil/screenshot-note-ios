# Changelog

Releases of the `ScreenshotNoteLink` package, tagged `X.Y.Z` from `main`. Every protocol change gets an entry; an incompatible message change also raises `linkProtocolVersion`.

## Unreleased
- `LiveActivityPlan`: which Live Activity to end, update or start for the current recording (replaces one ended by the iOS 8-hour limit), unit-tested.
- `RecordingReminder`: when to remind about a long recording (every 2 hours from the start, never sooner than a minute ahead), unit-tested.
- `RewindDialMath`: the start-point dial's drag and VoiceOver math (0–60 minutes back, no jump across zero), now unit-tested.

## 0.1.0 (protocol 1)
- First tagged release: framing, pairing (QR invite, six-digit verification code, X25519 device key), TLS-PSK transport, Bonjour and peer-to-peer discovery, delivery rules for deferred batches, receive budget.
- Version mismatch: the Mac sends its protocol version with `versionMismatch` (`error(_:macVersion:)`, older peers ignore it). `LinkOutdated` tells which app to update; `PhoneLinkError.outdated` carries it.
- The protocol version from an invite URL and from Bonjour TXT is readable even when unsupported: `PairingInvite.protocolVersion(of:)`, `DiscoveredMac.version`.
