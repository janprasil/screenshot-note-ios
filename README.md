# Screenshot Note for iPhone

Companion app for [Screenshot Note](https://github.com/janprasil/screenshot-note) on the Mac.

- **Remote trigger:** take a screenshot of a Mac display from the phone. Shots go into a session silently; "Finish" opens the session on the Mac.
- **Recording into a session:** start recording, test your app and take screenshots or screen recordings, then stop. The app picks them from Photos, you review them, and they are sent to one session on the Mac.

The phone talks only to a paired Mac, directly over the local network or peer-to-peer Wi‑Fi. There is no account and no cloud on the phone; the Mac app does any uploading.

## Layout
- `Sources/ScreenshotNoteLink`: shared protocol used by the iOS app and the Mac app (framing, pairing, TLS-PSK transport, delivery rules for deferred batches).
- `Sources/snlink-demo-mac`, `Sources/snlink-demo-phone`: development stand-ins for the Mac and the phone.
- `App`: the iOS app (SwiftUI). The Xcode project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen).

## Build
```sh
swift test                      # protocol tests, including a real TLS loopback
brew install xcodegen
xcodegen generate
open ScreenshotNoteIOS.xcodeproj
```

## App Store
Listing texts, review notes, export compliance and the TestFlight steps are in `docs/app-store.md`. `scripts/app-store-screenshots.sh` captures the demo screens in Czech and English.

## Versioning
The Mac app depends on `ScreenshotNoteLink` by version tag (`X.Y.Z`, created from `main` after merge; see `CHANGELOG.md`). The package stays free of UIKit, AppKit and SwiftUI (`scripts/check-package-imports.sh`, run in CI). When the protocol versions differ, both apps say which one to update.

## Try it without the Mac app
```sh
swift run snlink-demo-mac       # prints a pairing QR code, receives into ./received
```
Scan the QR code with the iPhone app (or the Camera app), confirm the code in the terminal with `y`. Type `help` for commands such as `trash <session>` to try the edge cases.

## Known gaps in the Mac demo
`snlink-demo-mac` is a test stand-in. The Mac app must also: keep device keys in the Keychain, treat persistence failures as delivery failures, bound the per-connection receive queue, expire abandoned staging files, and serialize listener restarts.

## Security
- Pairing: a QR code with a one-time secret valid for 5 minutes opens a TLS connection keyed by that secret. Both devices exchange ephemeral X25519 keys; the device key is derived from that exchange and the secret and never crosses the network.
- Both devices show a 6-digit code derived from the secret, both nonces and both ephemeral keys; the Mac user confirms it. The Mac activates the new key before it tells the phone pairing succeeded.
- Connections use TLS 1.2 `ECDHE-PSK-CHACHA20-POLY1305` (forward secrecy; Network.framework has no TLS 1.3 PSK). The phone also proves its identity with an HMAC over a fresh challenge.
- Removing a phone on the Mac deletes its key and closes its open connections at once.
- The Mac validates every batch header (extension allowlist, sizes, digests), accepts only contiguous chunks within the declared size, verifies digests before publishing anything and replays the stored result when a delivered batch is sent again. File paths come from session IDs, never from names sent by the phone.

## License
MIT
