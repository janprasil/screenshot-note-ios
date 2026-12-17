import Photos
import ScreenshotNoteLink
import SwiftUI

struct RecordingView: View {
  @EnvironmentObject var model: AppModel
  /// Z připomínky „Dokončit“ se otevře rovnou kontrola.
  var reviewOnAppear = false
  @State private var review = false
  @State private var reviewOpened = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      VStack(alignment: .leading, spacing: 18) {
        if let ended = model.recording?.endedAt {
          Label("Ukončeno v \(ended.formatted(date: .omitted, time: .shortened))", systemImage: "stop.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.snHeroCTA)
        } else {
          Label("Nahrávání běží", systemImage: "circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(
            Color.snRecord)
        }
        Text(elapsed(at: context.date)).font(.system(size: 64, weight: .bold).monospacedDigit())
        VStack(alignment: .leading, spacing: 2) {
          Text("Do relace").font(.footnote).opacity(0.75)
          Text(model.recording?.targetTitle ?? "").font(.title2.bold())
        }
        Text(
          model.recording?.endedAt != nil
            ? "Nahrávání jsi ukončil na zamčené obrazovce. Zkontroluj, co poslat do Macu. Když budeš pokračovat, započítají se i snímky pořízené mezitím."
            : "Teď můžeš appku zavřít a pořizovat screenshoty nebo záznamy obrazovky. Až skončíš, vrať se sem a nahrávání ukonči."
        )
        .font(.subheadline).opacity(0.8)
        .padding(16).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        Spacer()
        Button(model.recording?.endedAt != nil ? "Zkontrolovat" : "Ukončit a zkontrolovat") { review = true }
          .buttonStyle(PrimaryButton(fill: .snHeroCTA, text: .snHero))
        Button("Zrušit nahrávání") {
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
      // Po návratu z kontroly se znovu neotevře.
      if reviewOnAppear && !reviewOpened { reviewOpened = true; review = true }
    }
    .onDisappear { model.recordingScreens = max(0, model.recordingScreens - 1) }
  }

  func elapsed(at now: Date) -> String {
    // Ukončené nahrávání má čas zastavený.
    let end = model.recording?.endedAt ?? now
    let s = max(0, Int(end.timeIntervalSince(model.recording?.startedAt ?? end)))
    return s >= 3600
      ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}
