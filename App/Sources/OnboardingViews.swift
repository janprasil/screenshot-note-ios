import ScreenshotNoteLink
import SwiftUI
import VisionKit

struct WelcomeView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      Text("Screenshoty z iPhonu rovnou do relace na Macu")
        .font(.system(size: 32, weight: .bold)).tracking(-0.8)
      Feature(
        symbol: "iphone", title: "Nahrávej testování",
        text: "Screenshoty a záznamy obrazovky tvé appky skončí v jedné relaci.")
      Feature(
        symbol: "viewfinder", title: "Vyfoť Mac na dálku",
        text: "Telefon jako spoušť, když nechceš sahat na klávesnici.")
      Feature(
        symbol: "lock", title: "Jen mezi tvými zařízeními",
        text: "Bez účtu a bez cloudu. iPhone mluví jen s tvým Macem.")
      Spacer()
      Text("Potřebuješ Screenshot Note pro Mac. Je zdarma.")
        .font(.footnote).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
      NavigationLink("Pokračovat") { LocalNetworkPrimerView() }
        .buttonStyle(PrimaryButton())
    }
    .padding(.top, 40).padding(.bottom, 12)
    .screen()
  }
}

struct Feature: View {
  var symbol: String
  var title: LocalizedStringKey
  var text: LocalizedStringKey

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: symbol)
        .font(.system(size: 20)).foregroundStyle(Color.snAccent)
        .frame(width: 40, height: 40).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 10))
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 16, weight: .semibold))
        Text(text).font(.system(size: 14)).foregroundStyle(Color.snMuted)
      }
    }
  }
}

struct LocalNetworkPrimerView: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      Image(systemName: "laptopcomputer.and.iphone")
        .font(.system(size: 64)).foregroundStyle(Color.snAccent)
        .frame(maxWidth: .infinity, minHeight: 180).background(
          Color.snSecondary, in: RoundedRectangle(cornerRadius: 20))
      Text("Najdeme tvůj Mac v okolí").font(.system(size: 30, weight: .bold))
      Text("iPhone se s Macem spojí přímo přes Wi‑Fi nebo bez ní, když jsou blízko u sebe. Nic nejde přes internet.")
        .foregroundStyle(Color.snMuted)
      Text("iOS se teď zeptá na přístup k místní síti. Bez něj Mac nenajdeme.")
        .foregroundStyle(Color.snMuted)
      Spacer()
      NavigationLink("Povolit a hledat") { FindMacView() }
        .buttonStyle(PrimaryButton())
        .simultaneousGesture(TapGesture().onEnded { model.startBrowsing() })
      Text("Změníš to kdykoli v Nastavení iOS › Soukromí › Místní síť.")
        .font(.footnote).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
    }
    .padding(.top, 24).padding(.bottom, 12)
    .screen()
  }
}

/// Macs the iPhone sees on the network; for another version it says which app to update.
struct NearbyMacs: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    if !model.discovered.isEmpty {
      Text("Macy v okolí").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
      ForEach(model.discovered) { mac in
        VStack(alignment: .leading, spacing: 4) {
          Label(mac.name, systemImage: "laptopcomputer")
          if let outdated = mac.outdated {
            Text(outdated.message).font(.footnote).foregroundStyle(Color.snDanger)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14).background(Color.snSurface, in: RoundedRectangle(cornerRadius: 12))
      }
    }
  }
}

struct FindMacView: View {
  @EnvironmentObject var model: AppModel
  @State private var scanning = false
  @State private var pasted = ""
  @State private var invite: PairingInvite?
  @State private var source: PairingSource = .scanner
  @Environment(\.dismiss) private var dismissFind
  /// Kód z Macu jiné verze: kterou appku aktualizovat.
  @State private var notice: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Spárovat s Macem").font(.system(size: 28, weight: .bold))
        Text("Na Macu otevři Screenshot Note › Nastavení › iPhone a naskenuj kód, který se tam zobrazí.")
          .foregroundStyle(Color.snMuted)
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
          QRScanner { url in
            // Skener hlásí stejný kód opakovaně; každá pozvánka se zkusí jen jednou.
            guard invite == nil else { return }
            if let outdated = LinkOutdated.of(inviteURL: url) { notice = outdated.message; return }
            guard let i = PairingInvite(url: url), !model.usedInvites.contains(i.inviteID) else { return }
            notice = nil
            source = .scanner
            invite = i
          }
          .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 20))
        } else {
          Card {
            VStack(alignment: .leading, spacing: 8) {
              Text("Skener tu není k dispozici").font(.headline)
              Text("Naskenuj kód Fotoaparátem, nebo vlož odkaz z Macu.").foregroundStyle(Color.snMuted)
              TextField("https://screenshotnote.com/pair#…", text: $pasted)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
              Button("Spárovat") {
                guard let url = URL(string: pasted) else { return }
                if let outdated = LinkOutdated.of(inviteURL: url) {
                  notice = outdated.message
                } else {
                  notice = nil; source = .link; invite = PairingInvite(url: url)
                }
              }
              .disabled(
                URL(string: pasted).map { PairingInvite(url: $0) == nil && LinkOutdated.of(inviteURL: $0) == nil }
                  ?? true)
            }
          }
        }
        if let notice {
          Label(notice, systemImage: "exclamationmark.triangle").foregroundStyle(Color.snDanger)
        }
        Label(
          "Spojení je šifrované a jde jen mezi tímto iPhonem a Macem. Do cloudu nahrává až Mac.", systemImage: "lock"
        )
        .font(.footnote).foregroundStyle(Color.snMuted)
        NearbyMacs()
        // Hlavně pro App Review; běžný uživatel páruje.
        Button("Vyzkoušet ukázku bez Macu") { model.enterDemo() }
          .font(.footnote).foregroundStyle(Color.snMuted)
          .frame(maxWidth: .infinity, minHeight: 44)
          .padding(.top, 24)
      }
      .padding(.top, 8)
    }
    .screen()
    // Po spárování se vrátí tam, odkud přidávání Macu začalo.
    .sheet(item: $invite) { PairingView(invite: $0, source: source, onDone: { dismissFind() }) }
  }
}

struct QRScanner: UIViewControllerRepresentable {
  var onURL: (URL) -> Void

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let vc = DataScannerViewController(
      recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, isHighlightingEnabled: true)
    vc.delegate = context.coordinator
    try? vc.startScanning()
    return vc
  }

  func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

  func makeCoordinator() -> Coordinator { Coordinator(onURL: onURL) }

  final class Coordinator: NSObject, DataScannerViewControllerDelegate {
    let onURL: (URL) -> Void
    init(onURL: @escaping (URL) -> Void) { self.onURL = onURL }

    func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
      for case .barcode(let code) in items {
        if let s = code.payloadStringValue, let url = URL(string: s) { onURL(url) }
      }
    }
  }
}

struct PairingView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  let invite: PairingInvite
  var source: PairingSource = .scanner
  var onDone: () -> Void = {}
  @State private var error: String?
  /// Název spárovaného Macu po úspěchu.
  @State private var paired: String?
  /// Uživatel souhlasil s párováním (u odkazu a u Macu, který už je spárovaný).
  @State private var consented = false
  /// Kód na iPhonu potvrzený, čeká se na Mac.
  @State private var codeConfirmed = false
  /// Mac se stejným ID spárovaný už před otevřením; párování by ho nahradilo.
  @State private var existing: PairedMac?

  /// The screen the sheet shows.
  enum Step: Equatable {
    case done(macName: String)
    case consent
    case pairing

    static func of(paired: String?, needsConsent: Bool, consented: Bool) -> Step {
      if let paired { return .done(macName: paired) }
      return needsConsent && !consented ? .consent : .pairing
    }
  }

  private func needsConsent(_ existing: PairedMac?) -> Bool { PairingTrust.needsConsent(source) || existing != nil }

  var body: some View {
    VStack(spacing: 18) {
      switch Step.of(paired: paired, needsConsent: needsConsent(existing), consented: consented) {
      case .done(let macName):
        PairedStep(macName: macName) { dismiss() }
      case .consent:
        ConsentStep(macName: invite.macName, existing: existing, consent: { consented = true }, cancel: { dismiss() })
      case .pairing:
        CodeStep(
          macName: invite.macName, code: model.pairingCode, error: error, confirmed: $codeConfirmed,
          answer: model.answerCode, cancel: { dismiss() })
      }
    }
    .padding(24)
    // Velká tlačítka se do poloviny obrazovky nevejdou.
    .presentationDetents([.fraction(0.65), .large])
    // Pod otevřeným sheetem by se upozornění z kořene appky neukázalo.
    .alert(
      model.versionNotice ?? "",
      isPresented: Binding(get: { model.versionNotice != nil }, set: { if !$0 { model.versionNotice = nil } })
    ) {
      Button("OK", role: .cancel) {}
    }
    // Úspěch platí i při zavření tažením; onboarding končí až po zavření, jinak by kořen appky sheet zrušil.
    .onDisappear { if paired != nil { model.onboarded = true; onDone() } else { model.answerCode(false) } }
    .onAppear { existing = PairingTrust.existing(for: invite, in: model.pairedMacs) }
    .task(id: consented) { await startPairing() }
  }

  private func startPairing() async {
    let existing = PairingTrust.existing(for: invite, in: model.pairedMacs)
    guard !needsConsent(existing) || consented else { return }
    // Stejná pozvánka podruhé: párování už proběhlo, nebo kód neplatí.
    guard !model.usedInvites.contains(invite.inviteID) else {
      if model.pairedMacs.contains(where: { $0.macID == invite.macID }) && !consented {
        dismiss()
      } else {
        error = LinkErrorCode.inviteUsed.message
      }
      return
    }
    do {
      let mac = try await model.pair(with: invite, allowReplace: consented && existing != nil)
      // Sheet mezitím zavřený: onDisappear už proběhl, onboarding dokončí tady.
      if Task.isCancelled { model.onboarded = true } else { paired = mac.macName }
    } catch {
      if let message = Self.message(for: error, inviteUsed: model.usedInvites.contains(invite.inviteID)) {
        self.error = message
      }
    }
  }

  /// What the sheet says after pairing failed. Nil: cancelled, nothing to show.
  static func message(for error: Error, inviteUsed: Bool) -> String? {
    switch error {
    case PhoneLinkError.rejected(let code): return code.message
    case PhoneLinkError.outdated(let outdated): return outdated.message
    case PhoneLinkError.timeout:
      return String(localized: "Mac se nepodařilo najít. Měj obě zařízení blízko u sebe a appku na Macu spuštěnou.")
    case let error where error.linkDisposition == .cancelled: return nil
    default:
      // Bez zobrazeného kódu pozvánka zůstává platná (žádná služba ji neověřila); po kódu je spotřebovaná.
      return inviteUsed
        ? String(localized: "Kód už neplatí. Na Macu zobraz nový.")
        : String(localized: "Mac se nepodařilo ověřit. Zkus kód znovu, nebo na Macu zobraz nový.")
    }
  }
}

struct PairedStep: View {
  let macName: String
  let done: () -> Void

  var body: some View {
    Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Color.snAccent)
    Text("Spárováno s \(macName)").font(.title2.bold()).multilineTextAlignment(.center)
    Text("iPhone se k Macu připojí sám, když jsou poblíž.")
      .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
    Button("Hotovo", action: done).buttonStyle(PrimaryButton())
  }
}

struct ConsentStep: View {
  let macName: String
  /// Mac se stejným ID, který párování nahradí.
  let existing: PairedMac?
  let consent: () -> Void
  let cancel: () -> Void

  var body: some View {
    Text("Spárovat s \(macName)?").font(.title2.bold()).multilineTextAlignment(.center)
    if let existing {
      Text(
        "Mac „\(existing.macName)“ už je spárovaný. Párování ho nahradí. Pokračuj, jen když jsi kód právě zobrazil na svém Macu."
      )
      .multilineTextAlignment(.center).foregroundStyle(Color.snDanger)
    } else {
      Text(
        "Pokračuj, jen když jsi kód právě zobrazil na svém Macu. Spárovaný Mac dostává screenshoty z tohoto iPhonu."
      )
      .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
    }
    Button(existing == nil ? "Spárovat" : "Nahradit a spárovat", action: consent).buttonStyle(PrimaryButton())
    Button("Zrušit", role: .cancel, action: cancel).frame(maxWidth: .infinity, minHeight: 44)
  }
}

/// Looking for the Mac, the code to confirm, or an error.
struct CodeStep: View {
  let macName: String
  let code: String?
  let error: String?
  @Binding var confirmed: Bool
  let answer: (Bool) -> Void
  let cancel: () -> Void

  var body: some View {
    Text("Párování s \(macName)").font(.title2.bold())
    if let code {
      Text(confirmed ? "Potvrď párování i na Macu." : "Mac musí ukazovat stejný kód. Sedí?")
        .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
      Text(code).font(.system(size: 40, weight: .semibold).monospacedDigit()).tracking(4).foregroundStyle(
        Color.snAccent)
      if !confirmed {
        // Velká tlačítka s odstupem: překlep tady páruje nebo ruší.
        VStack(spacing: 12) {
          Button("Kód se shoduje") {
            confirmed = true
            answer(true)
          }.buttonStyle(PrimaryButton())
          Button("Neshoduje se", role: .destructive) { answer(false) }.buttonStyle(SecondaryButton(tint: .snDanger))
        }
      }
    } else if let error {
      Text(error).foregroundStyle(Color.snDanger).multilineTextAlignment(.center)
    } else {
      ProgressView("Hledám Mac…")
    }
    Button("Zrušit", action: cancel).frame(maxWidth: .infinity, minHeight: 44).padding(.top, 4)
  }
}
