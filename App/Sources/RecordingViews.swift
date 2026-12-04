import Photos
import ScreenshotNoteLink
import SwiftUI

/// Výběr existující relace, nebo nové relace ve složce.
struct SessionPicker: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  var dismissOnPick = true
  var onPick: (SessionRef, String) -> Void
  @State private var mode = 0
  @State private var title = "Test \(Date().formatted(date: .abbreviated, time: .omitted))"
  @State private var folder: FolderInfo?

  var body: some View {
    List {
      Picker("Typ relace", selection: $mode) {
        Text("Existující relace").tag(0)
        Text("Nová relace").tag(1)
      }
      .pickerStyle(.segmented)
      .listRowBackground(Color.clear)

      if mode == 0 {
        ForEach(model.library.sessions.sorted { $0.updatedAt > $1.updatedAt }) { s in
          Button {
            onPick(.existing(id: s.id), s.title)
            if dismissOnPick { dismiss() }
          } label: {
            VStack(alignment: .leading) {
              Text(s.title).font(.headline)
              Text(path(s) + (s.isOpenOnMac ? " · otevřená na Macu" : "")).font(.footnote).foregroundStyle(Color.snMuted)
            }
          }
        }
      } else {
        Section("Název relace") { TextField("Název", text: $title) }
        Section("Složka") {
          Button { folder = nil } label: { row("Bez složky", depth: 0, selected: folder == nil) }
          ForEach(orderedFolders(), id: \.0.id) { f, depth in
            Button { folder = f } label: { row(f.name, depth: depth, selected: folder?.id == f.id) }
          }
        }
        Button("Použít") {
          let top = folder.map { $0.parentFolderID ?? $0.id }
          let sub = folder?.parentFolderID == nil ? nil : folder?.id
          onPick(.new(id: UUID(), title: title, folderID: top, subfolderID: sub), title)
          if dismissOnPick { dismiss() }
        }
        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .navigationTitle("Kam nahrávat?")
    .task { await model.refreshLibrary() }
  }

  func row(_ name: String, depth: Int, selected: Bool) -> some View {
    HStack {
      Image(systemName: "folder").foregroundStyle(Color.snAccent)
      Text(name).foregroundStyle(Color.snText)
      Spacer()
      if selected { Image(systemName: "checkmark").foregroundStyle(Color.snAccent) }
    }
    .padding(.leading, CGFloat(depth) * 24)
  }

  func orderedFolders() -> [(FolderInfo, Int)] {
    let tops = model.library.folders.filter { $0.parentFolderID == nil }.sorted { $0.name < $1.name }
    return tops.flatMap { top in
      [(top, 0)] + model.library.folders.filter { $0.parentFolderID == top.id }.sorted { $0.name < $1.name }.map { ($0, 1) }
    }
  }

  func path(_ s: SessionInfo) -> String {
    let names = [s.folderID, s.subfolderID].compactMap { id in model.library.folders.first { $0.id == id }?.name }
    return names.isEmpty ? "Bez složky" : names.joined(separator: " › ")
  }
}

struct RecordSetupView: View {
  @EnvironmentObject var model: AppModel
  @State private var askPhotos = false
  @State private var go = false

  var body: some View {
    SessionPicker(dismissOnPick: false) { ref, title in
      model.startRecording(target: ref, title: title)
      if CaptureLibrary.access == .full { go = true } else { askPhotos = true }
    }
    .navigationDestination(isPresented: $go) { RecordingView() }
    .sheet(isPresented: $askPhotos) { PhotosAccessView { askPhotos = false; go = true } }
  }
}

struct PhotosAccessView: View {
  var onDone: () -> Void
  @State private var access = CaptureLibrary.access

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(access == .limited ? "Vidíme jen vybrané fotky" : access == .denied ? "Bez Fotek nahrávání nejde" : "Přístup k Fotkám")
        .font(.system(size: 28, weight: .bold))
      Text(access == .undetermined
           ? "Po ukončení nahrávání vybereme z Fotek screenshoty a záznamy obrazovky z té doby. Zvol „Povolit plný přístup“, s výběrem jen některých fotek nové screenshoty neuvidíme."
           : "Nové screenshoty do výběru nepatří, takže je po nahrávání nenajdeme. Povol v Nastavení plný přístup.")
        .foregroundStyle(Color.snMuted)
      Spacer()
      Button(access == .undetermined ? "Pokračovat" : "Otevřít Nastavení") {
        if access == .undetermined {
          Task { access = await CaptureLibrary.requestAccess(); if access == .full { onDone() } }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
      .buttonStyle(PrimaryButton())
      Button("Teď ne") { onDone() }.frame(maxWidth: .infinity, minHeight: 44)
    }
    .padding(24)
    .background(Color.snBackground)
  }
}

struct RecordingView: View {
  @EnvironmentObject var model: AppModel
  @State private var review = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      VStack(alignment: .leading, spacing: 18) {
        Label("Nahrávání běží", systemImage: "circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.snRecord)
        Text(elapsed(at: context.date)).font(.system(size: 64, weight: .bold).monospacedDigit())
        VStack(alignment: .leading, spacing: 2) {
          Text("Do relace").font(.footnote).opacity(0.75)
          Text(model.recording?.targetTitle ?? "").font(.title2.bold())
        }
        Text("Teď přepni do své appky. Screenshot: boční tlačítko + zvýšení hlasitosti. Záznam obrazovky: Ovládací centrum. Tahle appka nemusí běžet.")
          .font(.subheadline).opacity(0.8)
          .padding(16).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        Spacer()
        Button("Ukončit a zkontrolovat") { review = true }
          .buttonStyle(PrimaryButton(fill: .snHeroCTA, text: .snHero))
        Button("Zrušit nahrávání") { model.cancelRecording(); model.popToRoot() }
          .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Color.snHeroCTA)
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color.snHero)
      .foregroundStyle(.white)
    }
    .navigationBarBackButtonHidden()
    .navigationDestination(isPresented: $review) { ReviewView() }
  }

  func elapsed(at now: Date) -> String {
    let s = Int(now.timeIntervalSince(model.recording?.startedAt ?? now))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct ReviewView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var assets: [PHAsset] = []
  @State private var excluded: Set<String> = []
  @State private var loaded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if loaded && assets.isEmpty {
        Text("Z nahrávání tu nic není").font(.system(size: 28, weight: .bold))
        Text("Ve Fotkách jsme nenašli žádný screenshot ani záznam obrazovky. Možná jsi ho v náhledu smazal, nebo appka vidí jen vybrané fotky.")
          .foregroundStyle(Color.snMuted)
        Spacer()
        Button("Pokračovat v nahrávání") { dismiss() }.buttonStyle(PrimaryButton())
        Button("Ukončit bez odeslání") { model.cancelRecording(); popToRoot() }.frame(maxWidth: .infinity, minHeight: 44)
      } else {
        Text("Odškrtni, co do relace nepatří, třeba soukromou zprávu.").foregroundStyle(Color.snMuted)
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(assets, id: \.localIdentifier) { a in
              Thumb(asset: a, on: !excluded.contains(a.localIdentifier))
                .onTapGesture { toggle(a.localIdentifier) }
            }
          }
        }
        let n = assets.count - excluded.count
        Button(n > 0 ? "Poslat \(n) z \(assets.count) do Macu" : "Nic není vybráno") {
          model.finishRecording(sending: assets.filter { !excluded.contains($0.localIdentifier) })
          popToRoot()
        }
        .buttonStyle(PrimaryButton())
        .disabled(n == 0)
        Button("Pokračovat v nahrávání") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
      }
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Co poslat?")
    .toolbar {
      if !assets.isEmpty {
        Button(excluded.isEmpty ? "Zrušit výběr" : "Vybrat vše") {
          excluded = excluded.isEmpty ? Set(assets.map(\.localIdentifier)) : []
        }
      }
    }
    .task {
      if CaptureLibrary.access == .undetermined { _ = await CaptureLibrary.requestAccess() }
      assets = model.capturesSinceStart()
      loaded = true
    }
  }

  func toggle(_ id: String) {
    if excluded.contains(id) { excluded.remove(id) } else { excluded.insert(id) }
  }

  func popToRoot() { model.popToRoot() }
}

struct Thumb: View {
  let asset: PHAsset
  let on: Bool
  @State private var image: UIImage?

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.snSecondary
      if let image { Image(uiImage: image).resizable().scaledToFill() }
      Image(systemName: on ? "checkmark.circle.fill" : "circle")
        .font(.title3).foregroundStyle(on ? Color.snPrimary : Color.white).background(Circle().fill(Color.white).padding(2)).padding(5)
      if asset.mediaType == .video {
        Label(duration, systemImage: "play.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white)
          .padding(.horizontal, 6).padding(.vertical, 2).background(Color.snHero.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(5)
      }
    }
    .frame(height: 168)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.snPrimary : Color.snBorder, lineWidth: 2))
    .opacity(on ? 1 : 0.5)
    .accessibilityElement()
    .accessibilityLabel(asset.mediaType == .video ? "Záznam obrazovky" : "Screenshot")
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .task { image = await CaptureLibrary.thumbnail(asset, size: CGSize(width: 240, height: 500)) }
  }

  var duration: String {
    let s = Int(asset.duration.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct QueueView: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    List {
      if let p = model.sendProgress {
        Section("Odesílám") {
          ProgressView(value: Double(p.sent), total: Double(max(p.total, 1)))
          Text("Nech appku otevřenou, dokud přenos neskončí. Když ji zavřeš, naváže se tam, kde přestal.")
            .font(.footnote).foregroundStyle(Color.snMuted)
        }
      }
      ForEach(model.queue.reversed()) { b in
        VStack(alignment: .leading, spacing: 4) {
          Text("\(b.targetTitle) · \(b.assetIDs.count) položek").font(.headline)
          Text(describe(b)).font(.footnote).foregroundStyle(b.result?.notices.isEmpty == false || b.status == .failed ? Color.snWarning : Color.snMuted)
        }
      }
      if model.queue.isEmpty { Text("Fronta je prázdná.").foregroundStyle(Color.snMuted) }
    }
    .navigationTitle("Odesílání")
    .toolbar { Button("Vyčistit hotové") { model.clearDelivered() } }
    .refreshable { await model.flushQueue() }
  }

  func describe(_ b: QueuedBatch) -> String {
    switch b.status {
    case .waiting: return model.activeMac?.macID == b.macID ? "Čeká, až bude Mac nablízku a appka otevřená." : "Pro jiný Mac, ten teď není připojený."
    case .sending: return "Odesílá se…"
    case .failed: return b.result?.failure == .unknownSession ? "Mac relaci nezná. Vyber jinou." : "Nepodařilo se doručit."
    case .delivered:
      guard let r = b.result else { return "Doručeno." }
      var parts = ["Doručeno \(r.delivered)"]
      if r.notices.contains(.sessionWasTrashed) { parts.append("relace byla v koši, Mac založil novou") }
      if r.notices.contains(.folderMissing) { parts.append("složka chybí, relace je v kořeni") }
      if r.skippedDuplicates > 0 { parts.append("\(r.skippedDuplicates) už na Macu bylo") }
      if r.notices.contains(.itemsMissingOnPhone) { parts.append("některé položky už ve Fotkách nejsou") }
      return parts.joined(separator: ", ") + "."
    }
  }
}

struct SettingsView: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    List {
      Section("Macy") {
        ForEach(model.pairedMacs) { mac in
          HStack {
            Text(mac.macName)
            Spacer()
            if mac.macID == model.activeMacID { Text(model.connection == .connected ? "Připojeno" : "Vybraný").foregroundStyle(Color.snMuted) }
          }
          .contentShape(Rectangle())
          .onTapGesture { model.activeMacID = mac.macID; Task { await model.connectIfPossible() } }
          .swipeActions { Button("Odebrat", role: .destructive) { model.forget(mac) } }
        }
        NavigationLink("Přidat Mac") { FindMacView() }
      }
      Section("O aplikaci") {
        Button("Vyzkoušet ukázku") { model.enterDemo() }
        Link("Ochrana osobních údajů", destination: URL(string: "https://screenshotnote.com")!)
        Link("Podmínky použití", destination: URL(string: "https://screenshotnote.com")!)
        Link("Podpora a zpětná vazba", destination: URL(string: "https://screenshotnote.com")!)
      }
      Section {
        Text("Screenshot Note pro iPhone \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
          .font(.footnote).foregroundStyle(Color.snMuted)
      }
    }
    .navigationTitle("Nastavení")
  }
}
