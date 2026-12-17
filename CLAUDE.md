# Screenshot Note for iPhone

Read `README.md` first.

## Layout
- `Sources/ScreenshotNoteLink`: shared protocol; the Mac app will depend on it. Keep it free of UIKit/AppKit.
- `App/Sources`: SwiftUI app. `AppModel` holds connection, pairing, recording and the queue, one extension file per area (`AppModel+Connection` …). Rules without UI live in plain types (`RemoteSeries`, `QueuedBatch` extensions) so they can be tested.
- `App/Tests`: app unit tests (`xcodebuild test -scheme ScreenshotNote -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO`).
- `project.yml`: XcodeGen spec; the `.xcodeproj` is generated and not committed.

## Rules
- Sessions and folders are referenced by ID, never by name. Delivery decisions live in `DeliveryResolver` and are unit tested.
- Keep at least `minimumCaptureInterval` between remote shots on both sides.
- Run `swift test` after protocol changes; build the app with `xcodebuild -scheme ScreenshotNote -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`.
- Comments: English, short sentences (checked by `scripts/check-localization.py`).
- Style: `.swift-format` (shared with the Mac app), checked in CI. Fix with `swift format -i -r Package.swift App Sources Tests Widgets scripts`. `git config blame.ignoreRevsFile .git-blame-ignore-revs` hides the formatting commit from blame.
- UI text: English is the source and fallback, Czech is a translation, both in String Catalogs (`App/Resources/*.xcstrings`, `Widgets/Localizable.xcstrings`). Keys are semantic `area.name` in lower camel case, like the Mac app (`home.queue.summary`, `queue.status.sending`); same English text with another meaning gets its own key. SwiftUI takes the key (`Text("remote.timer")`, with arguments `Text("pairing.pairedWith \(name)")`, catalog key `pairing.pairedWith %@`); text built as `String` uses `String(localized: "key", defaultValue: "English text")`. Add every new key with `en` and `cs`.
- A sentence is one key (a format string), never glued from translated pieces. Lists use `.formatted(.list(type: .and))`, counts use plural variations. `scripts/check-localization.py` (CI) checks the keys, that each `defaultValue` is the catalog's English text, that en and cs use the same format specifiers, and that no literal passed to a SwiftUI text API (`Text(`, `Button(` …) or reading as a sentence is a plain string. A word that stays the same in every language gets `// not localized: <why>` in its call.
