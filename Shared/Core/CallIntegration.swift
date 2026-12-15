// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// The platform layer between PhoneManager and the OS:
//   iOS   → CallKitIntegration (CXProvider / CXCallController, lock-screen UI)
//   macOS → DesktopCallIntegration (ringtone, notification, in-app incoming window)
//
// PhoneManager never touches CallKit directly. User actions go through request*()
// so that on iOS they become CXActions; the integration then calls back perform*()
// on PhoneManager, which talks to the SIP engine.

import Foundation

enum CallEndReason {
    case remoteEnded, failed, unanswered, answeredElsewhere, declinedElsewhere, local
}

@MainActor
protocol CallIntegration: AnyObject {
    var phone: PhoneManager? { get set }

    /// Engine configuration tweaks for the platform (iOS opens the sound device manually).
    var manualAudioActivation: Bool { get }

    // Outgoing user intents
    func requestStartCall(uuid: UUID, number: String, displayName: String, video: Bool)
    func requestAnswer(uuid: UUID)
    func requestEnd(uuid: UUID)
    func requestHold(uuid: UUID, onHold: Bool)
    func requestMute(uuid: UUID, muted: Bool)
    func requestDTMF(uuid: UUID, digits: String)

    // Reports from the SIP side
    func reportIncoming(uuid: UUID, number: String, displayName: String, video: Bool, completion: @escaping (Error?) -> Void)
    func reportVideo(uuid: UUID, hasVideo: Bool)
    func reportOutgoingConnecting(uuid: UUID)
    func reportConnected(uuid: UUID, outgoing: Bool)
    func reportEnded(uuid: UUID, reason: CallEndReason)
    func reportUpdated(uuid: UUID, number: String, displayName: String)
}
