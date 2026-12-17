#!/bin/sh
# The ScreenshotNoteLink package is shared by the iPhone and the Mac; UI frameworks do not belong in it.
# Also catches attributes with arguments (@_spi(X)) and imports of a single symbol (import struct SwiftUI.Color).
if grep -rnE '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?(UIKit|AppKit|SwiftUI)\b' Sources/ScreenshotNoteLink; then
  echo "ScreenshotNoteLink must not import UIKit, AppKit or SwiftUI" >&2
  exit 1
fi
