import Photos
import ScreenshotNoteLink
import SwiftUI

/// Start of the recording: now, or up to an hour back when someone forgot to turn it on.
struct StartPointView: View {
  @EnvironmentObject var model: AppModel
  let target: SessionRef
  let title: String
  @State private var minutesBack = 0
  @State private var found: (shots: Int, recordings: Int) = (0, 0)
  @State private var go = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(spacing: 20) {
        VStack(spacing: 6) {
          Text("record.start.recordFromWhen").font(.system(size: 28, weight: .bold))
          Text("record.start.forgotStartRecordingTurn")
            .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
        }
        RewindDial(minutes: $minutesBack)
          .frame(width: 260, height: 260)
          .padding(.vertical, 4)
        VStack(spacing: 4) {
          Text(
            minutesBack == 0
              ? "record.start.fromNow"
              : "record.start.fromTime \(start(at: context.date).formatted(date: .omitted, time: .shortened))"
          )
          .font(.title2.bold())
          Text(foundText).font(.subheadline).foregroundStyle(Color.snMuted)
        }
        HStack(spacing: 8) {
          ForEach([0, 5, 15, 30, 60], id: \.self) { m in
            Button(m == 0 ? "record.start.now" : "record.start.minutesBack \(m)") {
              withAnimation(.snappy) { minutesBack = m }
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 10).frame(height: 32)
            .background(minutesBack == m ? Color.snAccent : Color.snSecondary, in: Capsule())
            .foregroundStyle(minutesBack == m ? Color.white : Color.snText)
          }
        }
        Spacer()
        Button(minutesBack == 0 ? "record.start.startRecording" : "common.continueRecording") {
          model.startRecording(target: target, title: title, startedAt: start(at: Date()))
          go = true
        }
        .buttonStyle(PrimaryButton())
      }
      .padding(.top, 8)
    }
    .screen()
    .navigationDestination(isPresented: $go) { RecordingView() }
    .task(id: minutesBack) { count() }
  }

  func start(at now: Date) -> Date { now.addingTimeInterval(-Double(minutesBack) * 60) }

  var foundText: String {
    guard minutesBack > 0 else {
      return String(localized: "record.start.everythingFromNowCounts", defaultValue: "Everything from now on counts.")
    }
    if found.shots + found.recordings == 0 {
      return String(
        localized: "record.start.nothingPhotosFromTime", defaultValue: "There's nothing in Photos from that time.")
    }
    var parts: [String] = []
    if found.shots > 0 {
      parts.append(String(localized: "record.start.screenshots", defaultValue: "\(found.shots) screenshots"))
    }
    if found.recordings > 0 {
      parts.append(
        String(localized: "record.start.screenRecordings", defaultValue: "\(found.recordings) screen recordings"))
    }
    let list = parts.formatted(.list(type: .and))
    return String(localized: "record.start.alreadyIncludes", defaultValue: "This already includes \(list).")
  }

  func count() {
    guard minutesBack > 0, CaptureLibrary.access == .full else { found = (0, 0); return }
    let assets = CaptureLibrary.captures(from: start(at: Date()), to: Date())
    let recordings = assets.filter { CaptureLibrary.kind(of: $0) == .screenRecording }.count
    found = (assets.count - recordings, recordings)
  }
}
