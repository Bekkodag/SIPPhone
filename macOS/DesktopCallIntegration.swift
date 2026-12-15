// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// macOS has no CallKit UI, so this plays the part of MicroSIP's RinginDlg / tray
// balloon: ringtone, Dock bounce, notification, and bringing the window forward.

import AppKit
import Foundation

@MainActor
final class DesktopCallIntegration: CallIntegration {
    weak var phone: PhoneManager?
    let manualAudioActivation = false
    private var ringing: Set<UUID> = []
    private var attentionRequest: Int?

    func requestStartCall(uuid: UUID, number: String, displayName: String, video: Bool) {
        phone?.performStartCall(uuid: uuid, number: number, displayName: displayName, video: video)
    }
    func requestAnswer(uuid: UUID) { stopRinging(uuid); phone?.performAnswer(uuid: uuid) }
    func requestEnd(uuid: UUID) { stopRinging(uuid); phone?.performEnd(uuid: uuid) }
    func requestHold(uuid: UUID, onHold: Bool) { phone?.performHold(uuid: uuid, onHold: onHold) }
    func requestMute(uuid: UUID, muted: Bool) { phone?.performMute(uuid: uuid, muted: muted) }
    func requestDTMF(uuid: UUID, digits: String) { phone?.performDTMF(uuid: uuid, digits: digits) }

    func reportVideo(uuid: UUID, hasVideo: Bool) {}

    func reportIncoming(uuid: UUID, number: String, displayName: String, video: Bool, completion: @escaping (Error?) -> Void) {
        ringing.insert(uuid)
        // Call waiting: a short beep instead of the full ringtone when already in a call.
        if (phone?.calls.filter { $0.isConnected }.isEmpty ?? true) { Ringer.shared.start() } else { NSSound.beep() }
        LocalNotifier.notifyIncomingCall(id: uuid.uuidString, from: displayName.isEmpty ? number : "\(displayName) (\(number))")
        attentionRequest = NSApp.requestUserAttention(.criticalRequest)
        if phone?.settings.bringToFrontOnIncoming ?? true {
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first(where: { $0.canBecomeMain })?.makeKeyAndOrderFront(nil)
        }
        completion(nil)
    }

    func reportOutgoingConnecting(uuid: UUID) {}
    func reportConnected(uuid: UUID, outgoing: Bool) { stopRinging(uuid) }

    func reportEnded(uuid: UUID, reason: CallEndReason) {
        let wasRinging = ringing.contains(uuid)
        stopRinging(uuid)
        if wasRinging, reason == .unanswered || reason == .remoteEnded,
           let c = phone?.calls.first(where: { $0.uuid == uuid }), c.connectedAt == nil, c.incoming {
            LocalNotifier.notifyMissedCall(from: c.displayName)
        }
    }

    func reportUpdated(uuid: UUID, number: String, displayName: String) {}

    private func stopRinging(_ uuid: UUID) {
        ringing.remove(uuid)
        LocalNotifier.remove(id: uuid.uuidString)
        if ringing.isEmpty {
            Ringer.shared.stop()
            if let r = attentionRequest { NSApp.cancelUserAttentionRequest(r); attentionRequest = nil }
        }
    }
}
