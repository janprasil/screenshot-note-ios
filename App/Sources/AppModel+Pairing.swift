import Network
import ScreenshotNoteLink
import SwiftUI

// Pairing with a Mac from an invite, and forgetting a paired Mac.
extension AppModel {
  /// Pairs the iPhone with a Mac from an invite. Replaces a Mac with the same ID only with `allowReplace`; a new Mac
  /// becomes active only when none is. The key is saved only after the code is confirmed on both the iPhone and the
  /// Mac.
  @discardableResult func pair(with invite: PairingInvite, allowReplace: Bool) async throws -> PairedMac {
    if PairingTrust.existing(for: invite, in: pairedMacs) != nil && !allowReplace {
      throw PhoneLinkError.rejected(.pairingDeclined)
    }
    // The code belongs to this attempt only.
    pairingCode = nil
    codeShown = false
    defer { pairingCode = nil; answerCode(false) }
    usedInvites.insert(invite.inviteID)
    startBrowsing()
    let mac: PairedMac
    do {
      mac = try await pairWithFirstGenuineMac(invite)
    } catch let error where !codeShown && (error.linkDisposition.triesNext || error.linkDisposition == .cancelled) {
      // No service verified the invite: the same code can be tried again.
      usedInvites.remove(invite.inviteID)
      throw error
    }
    let result = PairingTrust.apply(mac, to: pairedMacs, active: activeMacID, allowReplace: allowReplace)
    guard result.saved else { throw PhoneLinkError.rejected(.pairingDeclined) }
    pairedMacs = result.paired
    PairedMacStore.save(pairedMacs)
    // A real Mac ends the demo.
    exitDemo(resetNavigation: false)
    // Batches for the replaced key go nowhere; the user sees them in the queue.
    if activeMacID == mac.macID { dropSession() } else if result.active != activeMacID { activeMacID = result.active }
    // Pairing is done right away; the Mac restarts its listener afterwards, connecting finishes in the background.
    resetRetries()
    Task { await connectIfPossible() }
    return mac
  }

  /// Tries the services that announce the invite's Mac until one pairs.
  private func pairWithFirstGenuineMac(_ invite: PairingInvite) async throws -> PairedMac {
    // A fake service with the same ID fails TLS with the invite secret; the next one is tried, even one found during
    // the attempt.
    let deadline = Date().addingTimeInterval(LinkTiming.pairDiscoveryTimeout)
    var tried: Set<NWEndpoint> = []
    var last: Error = PhoneLinkError.timeout
    while true {
      // Every service found is tried, even when an attempt at a slow fake runs past the discovery deadline. The count
      // is
      // limited so that ever new fakes cannot drag pairing out until the invite expires.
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
        // Once the code is shown, it is the real Mac and the user's decision; nothing else is tried.
        last = error
      }
    }
  }

  /// Shows the code and waits until the user confirms or declines it on the iPhone; cancelled pairing closes the
  /// prompt.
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
      // Closes only its own prompt, not a newer one.
      Task { @MainActor [weak self] in
        guard let self, self.codePrompt == prompt else { return }
        self.pairingCode = nil
        self.answerCode(false)
      }
    }
  }

  /// Answer from the pairing screen: the code on the iPhone matches the Mac.
  func answerCode(_ matches: Bool) {
    let c = codeAnswer
    codeAnswer = nil
    c?.resume(returning: matches)
  }

  /// `clearQueue` deletes batches that are not being sent. Without it the queue stays:
  /// after pairing the same Mac again (same key) the batches are sent.
  func forget(_ mac: PairedMac, clearQueue: Bool = false) {
    pairedMacs.removeAll { $0.macID == mac.macID }
    PairedMacStore.save(pairedMacs)
    if activeMacID == mac.macID { activeMacID = pairedMacs.first?.macID }
    if clearQueue {
      queue.removeAll { $0.status != .sending }
      saveQueue()
    }
    // A series in progress for a removed Mac has nowhere to go.
    if FileStore.load(RemoteSeriesState.file, as: RemoteSeriesState.self)?.macID == mac.macID {
      FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file)
    }
  }
}
