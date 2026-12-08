#!/bin/sh
# Balík ScreenshotNoteLink sdílí iPhone i Mac; UI frameworky do něj nepatří.
if grep -rnE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+(UIKit|AppKit|SwiftUI)\b' Sources/ScreenshotNoteLink; then
  echo "ScreenshotNoteLink must not import UIKit, AppKit or SwiftUI" >&2
  exit 1
fi
