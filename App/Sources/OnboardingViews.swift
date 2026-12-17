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

  private var needsConsent: Bool { PairingTrust.needsConsent(source) || existing != nil }

  var body: some View {
    VStack(spacing: 18) {
      if let paired {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Color.snAccent)
        Text("Spárováno s \(paired)").font(.title2.bold()).multilineTextAlignment(.center)
        Text("iPhone se k Macu připojí sám, když jsou poblíž.")
          .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
        Button("Hotovo") { dismiss() }.buttonStyle(PrimaryButton())
      } else if needsConsent && !consented {
        Text("Spárovat s \(invite.macName)?").font(.title2.bold()).multilineTextAlignment(.center)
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
        Button(existing == nil ? "Spárovat" : "Nahradit a spárovat") { consented = true }.buttonStyle(PrimaryButton())
        Button("Zrušit", role: .cancel) { dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
      } else {
        Text("Párování s \(invite.macName)").font(.title2.bold())
        if let code = model.pairingCode {
          Text(codeConfirmed ? "Potvrď párování i na Macu." : "Mac musí ukazovat stejný kód. Sedí?")
            .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
          Text(code).font(.system(size: 40, weight: .semibold).monospacedDigit()).tracking(4).foregroundStyle(
            Color.snAccent)
          if !codeConfirmed {
            // Velká tlačítka s odstupem: překlep tady páruje nebo ruší.
            VStack(spacing: 12) {
              Button("Kód se shoduje") {
                codeConfirmed = true; model.answerCode(true)
              }.buttonStyle(PrimaryButton())
              Button("Neshoduje se", role: .destructive) { model.answerCode(false) }.buttonStyle(
                SecondaryButton(tint: .snDanger))
            }
          }
        } else if let error {
          Text(error).foregroundStyle(Color.snDanger).multilineTextAlignment(.center)
        } else {
          ProgressView("Hledám Mac…")
        }
        Button("Zrušit") { dismiss() }.frame(maxWidth: .infinity, minHeight: 44).padding(.top, 4)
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
    .task(id: consented) {
      let existing = PairingTrust.existing(for: invite, in: model.pairedMacs)
      guard !(PairingTrust.needsConsent(source) || existing != nil) || consented else { return }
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
      } catch PhoneLinkError.rejected(let code) {
        error = code.message
      } catch PhoneLinkError.outdated(let outdated) {
        error = outdated.message
      } catch PhoneLinkError.timeout {
        self.error = String(
          localized: "Mac se nepodařilo najít. Měj obě zařízení blízko u sebe a appku na Macu spuštěnou.")
      } catch let error where error.linkDisposition == .cancelled {
      } catch {
        // Bez zobrazeného kódu pozvánka zůstává platná (žádná služba ji neověřila); po kódu je spotřebovaná.
        self.error =
          model.usedInvites.contains(invite.inviteID)
          ? String(localized: "Kód už neplatí. Na Macu zobraz nový.")
          : String(localized: "Mac se nepodařilo ověřit. Zkus kód znovu, nebo na Macu zobraz nový.")
      }
    }
  }
}
