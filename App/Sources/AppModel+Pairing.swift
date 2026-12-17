import Network
import ScreenshotNoteLink
import SwiftUI

// Pairing with a Mac from an invite, and forgetting a paired Mac.
extension AppModel {
  /// Spáruje iPhone s Macem z pozvánky. Mac se stejným ID nahradí jen s `allowReplace`; nový Mac se aktivním stane,
  /// jen když žádný aktivní není. Klíč se uloží až po potvrzení kódu na iPhonu i na Macu.
  @discardableResult func pair(with invite: PairingInvite, allowReplace: Bool) async throws -> PairedMac {
    if PairingTrust.existing(for: invite, in: pairedMacs) != nil && !allowReplace {
      throw PhoneLinkError.rejected(.pairingDeclined)
    }
    // Kód patří jen k tomuto pokusu.
    pairingCode = nil
    codeShown = false
    defer { pairingCode = nil; answerCode(false) }
    usedInvites.insert(invite.inviteID)
    startBrowsing()
    let mac: PairedMac
    do {
      mac = try await pairWithFirstGenuineMac(invite)
    } catch let error where !codeShown && (error.linkDisposition.triesNext || error.linkDisposition == .cancelled) {
      // Žádná služba pozvánku neověřila: stejný kód jde zkusit znovu.
      usedInvites.remove(invite.inviteID)
      throw error
    }
    let result = PairingTrust.apply(mac, to: pairedMacs, active: activeMacID, allowReplace: allowReplace)
    guard result.saved else { throw PhoneLinkError.rejected(.pairingDeclined) }
    pairedMacs = result.paired
    PairedMacStore.save(pairedMacs)
    // Skutečný Mac ukázku ukončí.
    exitDemo(resetNavigation: false)
    // Dávky pro nahrazený klíč nikam neodejdou; uživatel je uvidí ve frontě.
    if activeMacID == mac.macID { dropSession() } else if result.active != activeMacID { activeMacID = result.active }
    // Párování je hotové hned; Mac po něm restartuje listener, připojení doběhne na pozadí.
    resetRetries()
    Task { await connectIfPossible() }
    return mac
  }

  /// Tries the services that announce the invite's Mac until one pairs.
  private func pairWithFirstGenuineMac(_ invite: PairingInvite) async throws -> PairedMac {
    // Podvržená služba se stejným ID neprojde TLS s tajemstvím pozvánky; zkusí se další, i nalezená až během pokusu.
    let deadline = Date().addingTimeInterval(LinkTiming.pairDiscoveryTimeout)
    var tried: Set<NWEndpoint> = []
    var last: Error = PhoneLinkError.timeout
    while true {
      // Každá nalezená služba se zkusí, i když pokus o pomalý podvrh přesáhne termín hledání. Počet je omezený,
      // aby stále nové podvrhy párování neprotáhly až do vypršení pozvánky.
      guard tried.count < PairingTrust.maxPairingCandidates,
        let found = PairingTrust.candidates(for: invite.macID, in: discovered).first(where: {
          !tried.contains($0.endpoint)
        })
      else {
        guard Date() < deadline else { throw last }
        try await Task.sleep(nanoseconds: 300_000_000)
        continue
      }
      tried.insert(found.endpoint)
      do {
        return try await phone.pair(invite: invite, endpoint: found.endpoint) { code in await self.askCode(code) }
      } catch let error where !codeShown && error.linkDisposition.triesNext {
        // Po zobrazení kódu už jde o skutečný Mac a rozhodnutí uživatele; nic dalšího se nezkouší.
        last = error
      }
    }
  }

  /// Ukáže kód a počká, až ho uživatel na iPhonu potvrdí nebo odmítne; zrušené párování dotaz zavře.
  private func askCode(_ code: String) async -> Bool {
    let prompt = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { c in
        answerCode(false)
        codeAnswer = c
        codePrompt = prompt
        codeShown = true
        pairingCode = code
      }
    } onCancel: {
      // Zavře jen svůj dotaz, ne novější.
      Task { @MainActor [weak self] in
        guard let self, self.codePrompt == prompt else { return }
        self.pairingCode = nil
        self.answerCode(false)
      }
    }
  }

  /// Odpověď z obrazovky párování: kód na iPhonu sedí s Macem.
  func answerCode(_ matches: Bool) {
    let c = codeAnswer
    codeAnswer = nil
    c?.resume(returning: matches)
  }

  /// `clearQueue` smaže dávky, které se právě neposílají. Bez něj fronta zůstane:
  /// po novém spárování téhož Macu (stejný klíč) dávky odejdou.
  func forget(_ mac: PairedMac, clearQueue: Bool = false) {
    pairedMacs.removeAll { $0.macID == mac.macID }
    PairedMacStore.save(pairedMacs)
    if activeMacID == mac.macID { activeMacID = pairedMacs.first?.macID }
    if clearQueue {
      queue.removeAll { $0.status != .sending }
      saveQueue()
    }
    // Rozpracovaná série odebraného Macu už nemá kam jít.
    if FileStore.load(RemoteSeriesState.file, as: RemoteSeriesState.self)?.macID == mac.macID {
      FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file)
    }
  }
}
