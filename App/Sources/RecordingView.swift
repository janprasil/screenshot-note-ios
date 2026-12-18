import Photos
import ScreenshotNoteLink
import SwiftUI

struct RecordingView: View {
  @EnvironmentObject var model: AppModel
  /// The "Finish" reminder opens the review directly.
  var reviewOnAppear = false
  @State private var review = false
  @State private var reviewOpened = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      VStack(alignment: .leading, spacing: 18) {
        if let ended = model.recording?.endedAt {
          Label("record.stopped \(ended.formatted(date: .omitted, time: .shortened))", systemImage: "stop.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.snHeroCTA)
        } else {
          Label("record.recording", systemImage: "circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(
            Color.snRecord)
        }
        Text(elapsed(at: context.date)).font(.system(size: 64, weight: .bold).monospacedDigit())
        // Only a recording from an older app has its session already picked.
        if let title = model.recording?.targetTitle, !title.isEmpty {
          VStack(alignment: .leading, spacing: 2) {
            Text("common.session").font(.footnote).opacity(0.75)
            Text(title).font(.title2.bold())
          }
        }
        Text(
          model.recording?.endedAt != nil
            ? "record.stoppedRecordingLockScreen"
            : "record.canCloseAppNow"
        )
        .font(.subheadline).opacity(0.8)
        .padding(16).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        Spacer()
        Button(model.recording?.endedAt != nil ? "record.review" : "record.stopReview") { review = true }
          .buttonStyle(PrimaryButton(fill: .snHeroCTA, text: .snHero))
        Button("record.cancelRecording") {
          model.cancelRecording(); model.popToRoot()
        }
        .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Color.snHeroCTA)
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color.snHero)
      .foregroundStyle(.white)
    }
    .navigationBarBackButtonHidden()
    .navigationDestination(isPresented: $review) { ReviewView() }
    .onAppear {
      model.recordingScreens += 1
      // Not opened again after returning from the review.
      if reviewOnAppear && !reviewOpened { reviewOpened = true; review = true }
    }
    .onDisappear { model.recordingScreens = max(0, model.recordingScreens - 1) }
  }

  func elapsed(at now: Date) -> String {
    // A stopped recording has its time stopped.
    let end = model.recording?.endedAt ?? now
    let s = max(0, Int(end.timeIntervalSince(model.recording?.startedAt ?? end)))
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}
