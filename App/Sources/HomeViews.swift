import ScreenshotNoteLink
import SwiftUI

struct HomeView: View {
  @EnvironmentObject var model: AppModel
  /// The route from a reminder lives only in this navigation; a new navigation starts without it.
  @State private var route: RecordingRoute?
  /// Screen for App Store screenshots (-SNDemo -SNScreen …).
  @State private var shot: DemoScreen?
  @State private var shotTaken = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        MacStatusLink()
        RecordingBanner()
        NavigationLink {
          RemoteView()
        } label: {
          ActionCard(
            symbol: "viewfinder", title: "home.captureMacScreen",
            text: model.isConnected
              ? "home.pickDisplayPressShutter" : "home.shutterNeedsConnectedMac")
        }
        .disabled(!model.isConnected)
        NavigationLink {
          RecordSetupView()
        } label: {
          ActionCard(
            symbol: "iphone.radiowaves.left.and.right", title: "home.recordIPhoneScreen",
            text: "home.startRecordingTakeScreenshots")
        }
        .disabled(model.recording != nil || (model.activeMac == nil && !model.demo))
        SavedRecordingsList()
        QueueSummary()
      }
      .padding(.top, 8)
    }
    .screen()
    .navigationTitle("home.title")
    .toolbar {
      NavigationLink {
        SettingsView()
      } label: {
        Image(systemName: "gearshape")
      }
      .accessibilityLabel("settings.title")
    }
    .refreshable {
      await model.connectIfPossible(); await model.refreshLibrary()
    }
    .navigationDestination(item: $route) { route in
      RecordingView(reviewOnAppear: route == .review)
    }
    .navigationDestination(item: $shot) { screen in
      switch screen {
      case .remote: RemoteView()
      case .record: RecordSetupView()
      case .settings: SettingsView()
      }
    }
    .onAppear {
      takeRoute(); takeShot(); model.pruneSavedRecordings()
    }
    .onChange(of: model.demo) { _, _ in takeShot() }
    .onChange(of: model.recordingRoute) { _, _ in takeRoute() }
  }

  /// Only the first time, not after going back.
  func takeShot() {
    guard model.demo, !shotTaken, route == nil else { return }
    shotTaken = true
    shot = DemoScreen.requested
  }

  func takeRoute() {
    guard let next = model.recordingRoute else { return }
    model.recordingRoute = nil
    route = next
  }
}

/// Without a Mac the card leads to pairing.
struct MacStatusLink: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    if model.activeMac == nil, !model.demo {
      NavigationLink {
        FindMacView()
      } label: {
        MacStatusCard()
      }.buttonStyle(.plain)
    } else {
      MacStatusCard()
    }
  }
}

/// A running or ended recording; leads to its screen.
struct RecordingBanner: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    if let recording = model.recording {
      NavigationLink {
        RecordingView()
      } label: {
        Label(
          title(recording),
          systemImage: recording.endedAt != nil ? "stop.circle" : "record.circle"
        )
        .font(.headline).foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 54).background(Color.snHero, in: RoundedRectangle(cornerRadius: 14))
      }
    }
  }

  /// Only a recording from an older app has a session.
  func title(_ recording: RecordingState) -> LocalizedStringKey {
    switch (recording.endedAt != nil, recording.targetTitle.isEmpty) {
    case (true, true): return "home.recordingStoppedNoSession"
    case (true, false): return "home.recordingStoppedReview \(recording.targetTitle)"
    case (false, true): return "home.recordingRunning"
    case (false, false): return "home.recording \(recording.targetTitle)"
    }
  }
}

/// Recordings saved for later; each leads to its review, where the session is picked.
struct SavedRecordingsList: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    ForEach(model.savedRecordings) { saved in
      NavigationLink {
        ReviewView(saved: saved)
      } label: {
        Label(
          "home.savedRecording \(saved.assetIDs.count) \(saved.createdAt.formatted(date: .abbreviated, time: .shortened))",
          systemImage: "tray.full"
        )
        .font(.subheadline).foregroundStyle(Color.snText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 12))
      }
    }
  }
}

struct MacStatusCard: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    Card {
      HStack(spacing: 12) {
        Image(systemName: "laptopcomputer").foregroundStyle(Color.snAccent)
          .frame(width: 40, height: 40).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 10))
        VStack(alignment: .leading, spacing: 2) {
          Text(
            model.demo
              ? DemoData.mac.macName
              : model.activeMac?.macName ?? String(localized: "home.noMac", defaultValue: "No Mac")
          ).font(
            .headline)
          Text(status).font(.footnote).foregroundStyle(color)
        }
        Spacer()
        if !model.demo, model.activeMac == nil {
          Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
        }
        if !model.demo, case .unavailable = model.connection {
          Button("common.tryAgain") { Task { await model.retryConnect() } }.font(.subheadline.weight(.semibold))
        }
      }
    }
  }

  var status: String {
    if model.demo { return String(localized: "common.demoNothingSent", defaultValue: "Demo, nothing is sent") }
    switch model.connection {
    case .noMac: return String(localized: "home.tapPair", defaultValue: "Tap to pair")
    case .searching: return String(localized: "home.searchingNearby", defaultValue: "Searching nearby…")
    case .connecting: return String(localized: "common.connecting", defaultValue: "Connecting…")
    case .connected: return String(localized: "home.connectedDirectLink", defaultValue: "Connected, direct link")
    case .unavailable(let reason): return reason
    }
  }

  var color: Color {
    model.isConnected
      ? .snSuccess : (model.connection == .searching || model.connection == .connecting ? .snMuted : .snWarning)
  }
}

/// Both actions look the same; neither is primary. An unavailable one is dimmed.
struct ActionCard: View {
  @Environment(\.isEnabled) private var isEnabled
  var symbol: String
  var title: LocalizedStringKey
  var text: LocalizedStringKey

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(Color.snAccent)
      Spacer(minLength: 24)
      Text(title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.leading)
      Text(text).font(.system(size: 15)).multilineTextAlignment(.leading).foregroundStyle(Color.snMuted)
    }
    .padding(24)
    .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
    .foregroundStyle(Color.snText)
    .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 20))
    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.snBorder))
    .opacity(isEnabled ? 1 : 0.55)
  }
}

struct QueueSummary: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    let waiting = model.queue.filter { $0.status != .delivered }
    NavigationLink {
      QueueView()
    } label: {
      Label(
        waiting.isEmpty
          ? "home.queueEmptyEverythingBeen"
          : "home.queue.summary \(waiting.reduce(0) { $0 + $1.assetIDs.count }) \(waiting.count)",
        systemImage: waiting.isEmpty ? "checkmark.circle" : "clock"
      )
      .font(.subheadline).foregroundStyle(waiting.isEmpty ? Color.snMuted : Color.snWarning)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 12))
    }
  }
}

struct RemoteView: View {
  @EnvironmentObject var model: AppModel
  @State private var displayID: UInt32?
  @State private var delay = 0
  @State private var series = RemoteSeries()
  @State private var cooling = false
  @State private var message: String?
  /// Finish is being sent; the shutter and Finish wait.
  @State private var finishing = false
  @State private var picking = false
  /// Display on which a region is being picked.
  @State private var regionDisplay: DisplayInfo?
  var canShoot: Bool { !cooling && !finishing && displayID != nil && series.target != nil }
  @State private var askSeries = false
  var openOnMac: SessionInfo? { model.library.sessions.first(where: \.isOpenOnMac) }
  var lockedToOpen: Bool { series.isLocked(to: openOnMac) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      RemoteTargetCard(title: series.title, locked: lockedToOpen, disabled: cooling || finishing) {
        if series.asksBeforeChange { askSeries = true } else { picking = true }
      }
      DisplayGrid(displays: model.displays, selection: $displayID)
      Spacer()
      Shutter(enabled: canShoot, dimmed: cooling || !canShoot, shoot: { shoot() }, pickRegion: pickRegion)
      if let message {
        Text(message).font(.footnote).foregroundStyle(Color.snMuted).multilineTextAlignment(.center).frame(
          maxWidth: .infinity)
      }
      Spacer()
      SeriesFooter(series: series, busy: cooling || finishing, finish: finish)
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("remote.captureMac")
    .fullScreenCover(item: $regionDisplay) { display in
      RegionPicker(display: display) { region in shoot(region: region, on: display.id) }
    }
    .navigationDestination(isPresented: $picking) {
      SessionPicker(selected: series.target) { ref, title in
        series.select(ref, title: title)
        clearSavedSeries()
        message = nil
      }
    }
    .confirmationDialog("remote.seriesProgress", isPresented: $askSeries, titleVisibility: .visible) {
      Button("remote.finishShowMac") { finish() }
      Button("remote.discardSeries", role: .destructive) {
        resetSeries()
        // The session open on the Mac stays the target after discarding; picking would overwrite it right back.
        followOpenSession()
        if !lockedToOpen { picking = true }
      }
      Button("common.cancel", role: .cancel) {}
    } message: {
      Text("remote.seriesShotsFinishDiscard \(series.shots) \(series.title)")
    }
    .toolbar { TimerMenu(delay: $delay) }
    .task { await refreshLoop(every: 30) { await model.refreshDisplays() } }
    .task { await refreshLoop(every: 4) { await model.refreshLibraryOnly() } }
    .onChange(of: model.library) { _, _ in followOpenSession() }
    .onChange(of: model.displays) { _, displays in
      // An empty list during a connection drop does not clear the selection.
      guard !displays.isEmpty else { return }
      if displayID == nil || !displays.contains(where: { $0.id == displayID }) { displayID = displays.first?.id }
    }
    .onAppear {
      displayID = displayID ?? model.displays.first?.id
      if series.shots == 0, !model.demo, let saved = RemoteSeriesState.load(macID: model.activeMacID) {
        series.restore(saved)
      }
      followOpenSession()
      series.useNewSessionIfUnset()
    }
  }

  /// A display connected later appears and the session open on the Mac changes often; refreshes while the screen
  /// is open. The Mac captures every display for the previews; no refresh during a shot.
  func refreshLoop(every seconds: UInt64, _ refresh: () async -> Void) async {
    while !Task.isCancelled {
      if !cooling && !finishing { await refresh() }
      try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
    }
  }

  func followOpenSession() {
    if series.follow(open: openOnMac) { clearSavedSeries() }
  }

  func pickRegion() {
    guard canShoot, let display = model.displays.first(where: { $0.id == displayID }) else { return }
    regionDisplay = display
  }

  /// `on`: the display the region was drawn on; the display selection may have changed meanwhile.
  func shoot(region: CaptureRegion? = nil, on regionDisplayID: UInt32? = nil) {
    guard canShoot, let displayID = regionDisplayID ?? displayID, let target = series.target else { return }
    // Series and target apply from the press; changing the selection during the countdown does not change them.
    let seriesID = series.id
    cooling = true
    series.finished = false
    Task {
      if delay > 0 {
        message = String(localized: "remote.capturingS", defaultValue: "Capturing in \(delay) s…")
        try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
      }
      async let cooldown: Void = {
        try? await Task.sleep(nanoseconds: UInt64(minimumCaptureInterval * 1_000_000_000))
      }()
      do {
        let result = try await model.capture(
          displayID: displayID, seriesID: seriesID, target: target, index: series.shots, region: region)
        if let result { show(series.apply(result, seriesID: seriesID, wantedRegion: region != nil), on: displayID) }
      } catch {
        message = String(
          localized: "remote.macDidNotRespond", defaultValue: "The Mac didn't respond. Check that it's on and nearby.")
      }
      await cooldown
      cooling = false
    }
  }

  private func show(_ outcome: RemoteSeries.ShotOutcome, on displayID: UInt32) {
    switch outcome {
    case .ignored: break
    case .failed(let failure):
      message = failure.message
      // Disconnected display: the selection moves to a display the Mac still has.
      if failure == .displayGone, !model.displays.contains(where: { $0.id == displayID }) {
        self.displayID = model.displays.first?.id
      }
    case .added(let regionIgnored):
      message =
        regionIgnored && !model.demo
        ? String(
          localized: "remote.macCapturedWholeScreen",
          defaultValue: "The Mac captured the whole screen. A newer Screenshot Note on the Mac can capture a region.")
        : nil
      saveSeries()
    }
  }

  func finish() {
    // The ID is captured now; the Task would otherwise read the new series ID.
    let done = series.id
    message = nil
    finishing = true
    Task {
      defer { finishing = false }
      if await model.finishSeries(done) {
        guard series.finish(done) else { return }
        clearSavedSeries()
        // The Mac opens the series in a window; next shots go into it.
        await model.refreshLibraryOnly()
      } else {
        // The series stays; Finish can be tried again.
        message = String(
          localized: "remote.macDidNotReceive",
          defaultValue: "The Mac didn't receive Finish. Check the connection and try again.")
      }
    }
  }

  func resetSeries() {
    series.reset()
    clearSavedSeries()
  }

  /// The demo does not delete the real series in progress.
  func clearSavedSeries() {
    if !model.demo { FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file) }
  }

  func saveSeries() {
    guard !model.demo, let macID = model.activeMacID, let state = series.state(macID: macID) else { return }
    FileStore.save(state, as: RemoteSeriesState.file, protection: .completeFileProtection)
  }
}

/// Target of the series: the session open on the Mac, or the picked one.
struct RemoteTargetCard: View {
  let title: String
  let locked: Bool
  let disabled: Bool
  let change: () -> Void

  var body: some View {
    Card {
      HStack {
        Image(systemName: "folder").foregroundStyle(Color.snAccent)
        VStack(alignment: .leading) {
          Text(locked ? "remote.sessionOpenMac" : "common.session").font(.caption).foregroundStyle(Color.snMuted)
          (title.isEmpty ? Text("remote.chooseSession") : Text(verbatim: title)).font(.headline)
        }
        Spacer()
        if !locked {
          Button("remote.change", action: change).disabled(disabled)
        }
      }
    }
  }
}

struct DisplayGrid: View {
  let displays: [DisplayInfo]
  @Binding var selection: UInt32?

  var body: some View {
    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
      ForEach(displays) { d in
        Button {
          selection = d.id
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            DisplayPreview(data: d.thumbnail)
            Text(d.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(d.width) × \(d.height)").font(.caption).foregroundStyle(Color.snMuted)
          }
          .padding(12).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 14))
          .overlay(
            RoundedRectangle(cornerRadius: 14).stroke(
              selection == d.id ? Color.snPrimary : Color.snBorder, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == d.id ? .isSelected : [])
      }
    }
  }
}

/// A tap shoots the whole display, a long press opens the region picker.
struct Shutter: View {
  let enabled: Bool
  let dimmed: Bool
  let shoot: () -> Void
  let pickRegion: () -> Void

  var body: some View {
    Image(systemName: "viewfinder").font(.system(size: 44)).foregroundStyle(.white)
      .frame(width: 132, height: 132).background(Color.snPrimary, in: Circle())
      .overlay(Circle().stroke(Color.snHeroCTA, lineWidth: 6))
      .contentShape(Circle())
      .onTapGesture { shoot() }
      .onLongPressGesture(minimumDuration: 0.45) { pickRegion() }
      .allowsHitTesting(enabled)
      .opacity(dimmed ? 0.55 : 1)
      .frame(maxWidth: .infinity)
      .accessibilityElement()
      .accessibilityAddTraits(.isButton)
      .accessibilityLabel("remote.captureSelectedDisplay")
      .accessibilityAction { shoot() }
      .accessibilityAction(named: "remote.captureRegion") { pickRegion() }
    Text("remote.holdRegion").font(.caption).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
  }
}

/// Thumbnails and shot count of the series, the state after Finish, and the Finish button.
struct SeriesFooter: View {
  let series: RemoteSeries
  let busy: Bool
  let finish: () -> Void

  var body: some View {
    if series.shots > 0 {
      HStack(spacing: 10) {
        HStack(spacing: -14) {
          ForEach(Array(series.thumbs.enumerated()), id: \.offset) { _, thumb in
            ShotThumbnail(image: thumb.image)
          }
        }
        Text("remote.shotsStillHiddenMac \(series.shots)")
          .font(.subheadline).foregroundStyle(Color.snMuted)
          .padding(.leading, series.thumbs.isEmpty ? 0 : 14)
      }
      .accessibilityElement(children: .combine)
    }
    if series.finished {
      Text("remote.seriesWaitingMacReview").font(.subheadline).foregroundStyle(Color.snSuccess).frame(
        maxWidth: .infinity)
    }
    Button("remote.finishShowMac", action: finish)
      .buttonStyle(
        PrimaryButton(fill: series.shots > 0 ? .snHero : .snSecondary, text: series.shots > 0 ? .white : .snMuted)
      )
      // A shot in flight belongs to this series; Finish waits for it.
      .disabled(series.shots == 0 || busy)
  }
}

struct TimerMenu: View {
  @Binding var delay: Int

  var body: some View {
    Menu {
      Picker("remote.timer", selection: $delay) {
        Text("remote.immediately").tag(0)
        Text("remote.timerIn3Seconds").tag(3)
        Text("remote.timerIn5Seconds").tag(5)
      }
    } label: {
      Label(delay == 0 ? "remote.timer" : "remote.timerSecondsShort \(delay)", systemImage: "timer")
        .labelStyle(.titleAndIcon)
    }
    .accessibilityLabel(delay == 0 ? Text("remote.timerOff") : Text("remote.timerSeconds \(delay)"))
  }
}

/// Display preview from the Mac; an icon without one.
struct DisplayPreview: View {
  let data: Data?
  /// Decoded previews; the display list redraws often.
  private static let cache = NSCache<NSData, UIImage>()
  private var image: UIImage? {
    guard let data else { return nil }
    if let hit = Self.cache.object(forKey: data as NSData) { return hit }
    guard let decoded = LinkThumbnail.image(data).map({ UIImage(cgImage: $0) }) else { return nil }
    Self.cache.setObject(decoded, forKey: data as NSData)
    return decoded
  }
  var body: some View {
    if let image {
      Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        .frame(height: 56).frame(maxWidth: .infinity).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    } else {
      Image(systemName: "display").font(.title2).frame(height: 56)
    }
  }
}

/// Small preview of the shot taken, under the shutter.
struct ShotThumbnail: View {
  let image: UIImage
  var body: some View {
    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
      .frame(width: 44, height: 30).clipped()
      .clipShape(RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 2))
      .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
      .accessibilityHidden(true)
  }
}
