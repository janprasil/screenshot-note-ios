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

## Try it without the Mac app
```sh
swift run snlink-demo-mac       # prints a pairing QR code, receives into ./received
```
Scan the QR code with the iPhone app (or the Camera app), confirm the code in the terminal with `y`. Type `help` for commands such as `trash <session>` to try the edge cases.

## Security
- Pairing: a QR code with a one-time secret valid for 5 minutes. Both devices show a 6-digit code derived from the secret and per-device nonces; the Mac user confirms.
- After pairing each phone has its own 256-bit key. Connections use TLS 1.2 with a pre-shared key and the phone proves its identity with an HMAC over a fresh challenge.
- Removing a phone on the Mac deletes its key; the phone can no longer connect.

## License
MIT
