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
- Comments: short sentences.
- Style: `.swift-format` (shared with the Mac app), checked in CI. Fix with `swift format -i -r Package.swift App Sources Tests Widgets scripts`. `git config blame.ignoreRevsFile .git-blame-ignore-revs` hides the formatting commit from blame.
- UI text is Czech (source) and English in String Catalogs (`App/Resources/*.xcstrings`, `Widgets/Localizable.xcstrings`). Text built as `String` must use `String(localized:)`; counts use plural variations. Refresh keys with `xcodebuild -exportLocalizations` and translate new ones.
