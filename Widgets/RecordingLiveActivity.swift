import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct ScreenshotNoteWidgets: WidgetBundle {
  var body: some Widget {
    RecordingLiveActivity()
  }
}

/// „Nahrávám do relace X“ na zamčené obrazovce a v Dynamic Islandu.
struct RecordingLiveActivity: Widget {
  /// Klepnutí otevře nahrávání v appce.
  static let url = URL(string: "screenshotnote-link://recording")!
  static let accent = Color(red: 0.85, green: 0.80, blue: 1)
  static let record = Color(red: 0.90, green: 0.28, blue: 0.30)

  var body: some WidgetConfiguration {
    ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
      LockScreenView(context: context)
        .activityBackgroundTint(Color(red: 0.13, green: 0.11, blue: 0.21))
        .activitySystemActionForegroundColor(.white)
        .widgetURL(Self.url)
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          StatusDot(ended: context.state.endedAt != nil).padding(.leading, 4)
        }
        DynamicIslandExpandedRegion(.trailing) {
          Elapsed(state: context.state).font(.title3.monospacedDigit().weight(.semibold))
        }
        DynamicIslandExpandedRegion(.center) {
          Text(
            context.attributes.targetTitle.isEmpty
              ? String(localized: "liveActivity.sessionMac", defaultValue: "Session on the Mac")
              : context.attributes.targetTitle
          ).font(.headline).lineLimit(1)
        }
        DynamicIslandExpandedRegion(.bottom) {
          StopButton(ended: context.state.endedAt != nil)
        }
      } compactLeading: {
        StatusDot(ended: context.state.endedAt != nil)
      } compactTrailing: {
        Elapsed(state: context.state).monospacedDigit().minimumScaleFactor(0.7).frame(width: 64)
      } minimal: {
        StatusDot(ended: context.state.endedAt != nil)
      }
      .widgetURL(Self.url)
    }
  }
}

struct LockScreenView: View {
  let context: ActivityViewContext<RecordingActivityAttributes>

  var body: some View {
    let ended = context.state.endedAt != nil
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        StatusDot(ended: ended)
        Text(ended ? "liveActivity.recordingStopped" : "liveActivity.recordingSession").font(
          .subheadline.weight(.semibold))
        Spacer()
        Elapsed(state: context.state).font(.title3.monospacedDigit().weight(.bold))
      }
      Text(
        context.attributes.targetTitle.isEmpty
          ? String(localized: "liveActivity.sessionMac", defaultValue: "Session on the Mac")
          : context.attributes.targetTitle
      ).font(.headline).lineLimit(1)
      if ended {
        Text("liveActivity.openAppChooseWhat").font(.footnote).opacity(0.8)
      } else {
        StopButton(ended: false)
      }
    }
    .foregroundStyle(.white)
    .padding(16)
  }
}

/// Uplynulý čas; po ukončení stojí.
struct Elapsed: View {
  let state: RecordingActivityAttributes.ContentState

  var body: some View {
    if let ended = state.endedAt {
      // Stejný formát jako běžící časovač: m:ss, od hodiny h:mm:ss.
      let s = max(0, Int(ended.timeIntervalSince(state.startedAt)))
      Text(
        s >= 3600
          ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60))
    } else {
      Text(state.startedAt, style: .timer).multilineTextAlignment(.trailing)
    }
  }
}

struct StatusDot: View {
  let ended: Bool

  var body: some View {
    Image(systemName: ended ? "stop.circle.fill" : "record.circle")
      .foregroundStyle(ended ? RecordingLiveActivity.accent : RecordingLiveActivity.record)
      .accessibilityLabel(ended ? Text("liveActivity.stopped") : Text("liveActivity.recording"))
  }
}

/// Ukončí nahrávání; výběr a odeslání proběhne až v appce.
struct StopButton: View {
  let ended: Bool

  var body: some View {
    if !ended {
      Button(intent: StopRecordingIntent()) {
        Label("liveActivity.stop", systemImage: "stop.fill").font(.subheadline.weight(.semibold)).frame(
          maxWidth: .infinity)
      }
      .tint(RecordingLiveActivity.accent)
      .foregroundStyle(Color(red: 0.13, green: 0.11, blue: 0.21))
    }
  }
}
