import ScreenshotNoteLink
import SwiftUI
import VisionKit

struct WelcomeView: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 22) {
      Text("onboarding.iphoneScreenshotsStraightSession")
        .font(.system(size: 32, weight: .bold)).tracking(-0.8)
      Feature(
        symbol: "iphone", title: "onboarding.recordTesting",
        text: "onboarding.screenshotsScreenRecordingsApp")
      Feature(
        symbol: "viewfinder", title: "onboarding.captureMacRemotely",
        text: "onboarding.phoneShutterWhenNot")
      Feature(
        symbol: "lock", title: "onboarding.betweenDevices",
        text: "onboarding.noAccountNoCloud")
      Spacer()
      Text("onboarding.needScreenshotNoteMac")
        .font(.footnote).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
      NavigationLink("common.continue") { LocalNetworkPrimerView() }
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
      Text("onboarding.weFindMacNearby").font(.system(size: 30, weight: .bold))
      Text("onboarding.iphoneConnectsMacDirectly")
        .foregroundStyle(Color.snMuted)
      Text("onboarding.iosNowAskLocal")
        .foregroundStyle(Color.snMuted)
      Spacer()
      NavigationLink("onboarding.allowSearch") { FindMacView() }
        .buttonStyle(PrimaryButton())
        .simultaneousGesture(TapGesture().onEnded { model.startBrowsing() })
      Text("onboarding.canChangeAnytimeIOS")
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
      Text("pairing.find.macsNearby").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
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
  /// Code from a Mac of another version: which app to update.
  @State private var notice: String?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 16) {
        Text("pairing.find.pairMac").font(.system(size: 28, weight: .bold))
        Text("pairing.find.macOpenScreenshotNote")
          .foregroundStyle(Color.snMuted)
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
          QRScanner { url in
            // The scanner reports the same code repeatedly; each invite is tried only once.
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
              Text("pairing.find.scannerNotAvailable").font(.headline)
              Text("pairing.find.scanCodeCameraPaste").foregroundStyle(Color.snMuted)
              TextField("pairing.find.linkPlaceholder", text: $pasted)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
              Button("pairing.pair") {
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
          "pairing.find.connectionEncryptedRunsBetween", systemImage: "lock"
        )
        .font(.footnote).foregroundStyle(Color.snMuted)
        NearbyMacs()
        // Mainly for App Review; regular users pair.
        Button("pairing.find.tryDemoWithoutMac") { model.enterDemo() }
          .font(.footnote).foregroundStyle(Color.snMuted)
          .frame(maxWidth: .infinity, minHeight: 44)
          .padding(.top, 24)
      }
      .padding(.top, 8)
    }
    .screen()
    // After pairing it returns to where adding a Mac started.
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
  /// Name of the paired Mac after success.
  @State private var paired: String?
  /// The user agreed to pairing (for a link and for a Mac that is already paired).
  @State private var consented = false
  /// Code confirmed on the iPhone, waiting for the Mac.
  @State private var codeConfirmed = false
  /// A Mac with the same ID paired before the sheet opened; pairing would replace it.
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
    // The large buttons do not fit into half the screen.
    .presentationDetents([.fraction(0.65), .large])
    // Under an open sheet an alert from the app root would not show.
    .alert(
      model.versionNotice ?? "",
      isPresented: Binding(get: { model.versionNotice != nil }, set: { if !$0 { model.versionNotice = nil } })
    ) {
      Button("common.ok", role: .cancel) {}
    }
    // Success also counts when the sheet is dragged away; onboarding ends only after it closes, otherwise the app root
    // would dismiss the sheet.
    .onDisappear { if paired != nil { model.onboarded = true; onDone() } else { model.answerCode(false) } }
    .onAppear { existing = PairingTrust.existing(for: invite, in: model.pairedMacs) }
    .task(id: consented) { await startPairing() }
  }

  private func startPairing() async {
    let existing = PairingTrust.existing(for: invite, in: model.pairedMacs)
    guard !needsConsent(existing) || consented else { return }
    // The same invite a second time: pairing already happened, or the code is invalid.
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
      // Sheet closed meanwhile: onDisappear already ran, so onboarding finishes here.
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
      return String(
        localized: "pairing.couldNotFindMac",
        defaultValue: "Couldn't find the Mac. Keep both devices close and the Mac app running.")
    case let error where error.linkDisposition == .cancelled: return nil
    default:
      // Without a shown code the invite stays valid (no service verified it); after the code it is used up.
      return inviteUsed
        ? String(
          localized: "pairing.codeNoLongerValid",
          defaultValue: "The code is no longer valid. Show a new one on your Mac.")
        : String(
          localized: "pairing.macCouldNotVerified",
          defaultValue: "The Mac could not be verified. Try the code again, or show a new one on your Mac.")
    }
  }
}

struct PairedStep: View {
  let macName: String
  let done: () -> Void

  var body: some View {
    Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(Color.snAccent)
    Text("pairing.pairedWith \(macName)").font(.title2.bold()).multilineTextAlignment(.center)
    Text("pairing.iphoneConnectsMacOwn")
      .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
    Button("pairing.done", action: done).buttonStyle(PrimaryButton())
  }
}

struct ConsentStep: View {
  let macName: String
  /// Mac with the same ID that pairing replaces.
  let existing: PairedMac?
  let consent: () -> Void
  let cancel: () -> Void

  var body: some View {
    Text("pairing.consent.title \(macName)").font(.title2.bold()).multilineTextAlignment(.center)
    if let existing {
      Text(
        "pairing.macAlreadyPairedPairing \(existing.macName)"
      )
      .multilineTextAlignment(.center).foregroundStyle(Color.snDanger)
    } else {
      Text(
        "pairing.continueIfShowedCode"
      )
      .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
    }
    Button(existing == nil ? "pairing.pair" : "pairing.replacePair", action: consent).buttonStyle(PrimaryButton())
    Button("common.cancel", role: .cancel, action: cancel).frame(maxWidth: .infinity, minHeight: 44)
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
    Text("pairing.pairingWith \(macName)").font(.title2.bold())
    if let code {
      Text(confirmed ? "pairing.confirmPairingMacToo" : "pairing.macMustShowSame")
        .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
      Text(code).font(.system(size: 40, weight: .semibold).monospacedDigit()).tracking(4).foregroundStyle(
        Color.snAccent)
      if !confirmed {
        // Large buttons with spacing: a slip here pairs or cancels.
        VStack(spacing: 12) {
          Button("pairing.codeMatches") {
            confirmed = true
            answer(true)
          }.buttonStyle(PrimaryButton())
          Button("pairing.notMatch", role: .destructive) { answer(false) }.buttonStyle(SecondaryButton(tint: .snDanger))
        }
      }
    } else if let error {
      Text(error).foregroundStyle(Color.snDanger).multilineTextAlignment(.center)
    } else {
      ProgressView("pairing.lookingMac")
    }
    Button("common.cancel", action: cancel).frame(maxWidth: .infinity, minHeight: 44).padding(.top, 4)
  }
}
