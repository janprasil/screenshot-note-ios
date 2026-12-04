import ScreenshotNoteLink
import SwiftUI
import VisionKit

struct WelcomeView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      Text("Screenshoty z iPhonu rovnou do relace na Macu")
        .font(.system(size: 32, weight: .bold)).tracking(-0.8)
      Feature(symbol: "iphone", title: "Nahrávej testování", text: "Screenshoty a záznamy obrazovky tvé appky skončí v jedné relaci.")
      Feature(symbol: "viewfinder", title: "Vyfoť Mac na dálku", text: "Telefon jako spoušť, když nechceš sahat na klávesnici.")
      Feature(symbol: "lock", title: "Jen mezi tvými zařízeními", text: "Bez účtu a bez cloudu. iPhone mluví jen s tvým Macem.")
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
  var title: String
  var text: String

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
        .frame(maxWidth: .infinity, minHeight: 180).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 20))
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

struct FindMacView: View {
  @EnvironmentObject var model: AppModel
  @State private var scanning = false
  @State private var pasted = ""
  @State private var invite: PairingInvite?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("Spárovat s Macem").font(.system(size: 28, weight: .bold))
        Text("Na Macu otevři Screenshot Note › Nastavení › iPhone a naskenuj kód, který se tam zobrazí.")
          .foregroundStyle(Color.snMuted)
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
          QRScanner { url in
            // Skener hlásí stejný kód opakovaně; každá pozvánka se zkusí jen jednou.
            guard invite == nil, let i = PairingInvite(url: url), !model.usedInvites.contains(i.inviteID) else { return }
            invite = i
          }
            .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 20))
        } else {
          Card {
            VStack(alignment: .leading, spacing: 8) {
              Text("Skener tu není k dispozici").font(.headline)
              Text("Naskenuj kód Fotoaparátem, nebo vlož odkaz z Macu.").foregroundStyle(Color.snMuted)
              TextField("screenshotnote-link://pair…", text: $pasted)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
              Button("Spárovat") { invite = URL(string: pasted).flatMap(PairingInvite.init(url:)) }
                .disabled(URL(string: pasted).flatMap(PairingInvite.init(url:)) == nil)
            }
          }
        }
        Label("Spojení je šifrované a jde jen mezi tímto iPhonem a Macem. Do cloudu nahrává až Mac.", systemImage: "lock")
          .font(.footnote).foregroundStyle(Color.snMuted)
        if !model.discovered.isEmpty {
          Text("Macy v okolí").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
          ForEach(model.discovered) { mac in
            Label(mac.name, systemImage: "laptopcomputer").frame(maxWidth: .infinity, alignment: .leading)
              .padding(14).background(Color.snSurface, in: RoundedRectangle(cornerRadius: 12))
          }
        }
        Button("Vyzkoušet ukázku bez Macu") { model.enterDemo() }
          .frame(maxWidth: .infinity, minHeight: 44)
      }
      .padding(.top, 8)
    }
    .screen()
    .sheet(item: $invite) { PairingView(invite: $0) }
  }
}

struct QRScanner: UIViewControllerRepresentable {
  var onURL: (URL) -> Void

  func makeUIViewController(context: Context) -> DataScannerViewController {
    let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced, isHighlightingEnabled: true)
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
  @State private var error: String?

  var body: some View {
    VStack(spacing: 18) {
      Text("Párování s \(invite.macName)").font(.title2.bold())
      if let code = model.pairingCode {
        Text("Zkontroluj, že Mac ukazuje stejný kód, a potvrď párování na Macu.")
          .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
        Text(code).font(.system(size: 40, weight: .semibold).monospacedDigit()).tracking(4).foregroundStyle(Color.snAccent)
      } else if let error {
        Text(error).foregroundStyle(Color.snDanger).multilineTextAlignment(.center)
      } else {
        ProgressView("Hledám Mac…")
      }
      Button("Zrušit") { dismiss() }
    }
    .padding(24)
    .presentationDetents([.medium])
    .task {
      // Stejná pozvánka podruhé: párování už proběhlo, nebo kód neplatí.
      guard !model.usedInvites.contains(invite.inviteID) else {
        if model.pairedMacs.contains(where: { $0.macID == invite.macID }) { dismiss() } else { error = message(for: .inviteUsed) }
        return
      }
      do {
        try await model.pair(with: invite)
        model.onboarded = true
        dismiss()
      } catch PhoneLinkError.rejected(let code) {
        error = message(for: code)
      } catch PhoneLinkError.timeout {
        self.error = "Mac se nepodařilo najít. Měj obě zařízení blízko u sebe a appku na Macu spuštěnou."
      } catch is CancellationError {
      } catch {
        // TLS odmítnutí: Mac už tuhle pozvánku nezná.
        self.error = "Kód už neplatí. Na Macu zobraz nový."
      }
    }
  }

  func message(for code: LinkErrorCode) -> String {
    switch code {
    case .inviteExpired: return "Kód vypršel. Na Macu zobraz nový."
    case .inviteUsed: return "Kód už byl použitý. Na Macu zobraz nový."
    case .pairingDeclined: return "Párování na Macu odmítnuto."
    default: return "Párování se nepovedlo."
    }
  }
}
