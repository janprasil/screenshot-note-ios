#!/bin/sh
# Balík ScreenshotNoteLink sdílí iPhone i Mac; UI frameworky do něj nepatří.
# Zachytí i atributy s argumenty (@_spi(X)) a importy konkrétního symbolu (import struct SwiftUI.Color).
if grep -rnE '^[[:space:]]*(@[A-Za-z_]+(\([^)]*\))?[[:space:]]+)*import[[:space:]]+((typealias|struct|class|enum|protocol|let|var|func)[[:space:]]+)?(UIKit|AppKit|SwiftUI)\b' Sources/ScreenshotNoteLink; then
  echo "ScreenshotNoteLink must not import UIKit, AppKit or SwiftUI" >&2
  exit 1
fi
