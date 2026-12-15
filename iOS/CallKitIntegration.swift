// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// CallKit integration: gives SIP calls the native iOS call UI, including the
// full-screen incoming-call UI on the lock screen, Recents, Bluetooth / CarPlay
// buttons and proper audio session handling.

import Foundation
@preconcurrency import CallKit
import AVFoundation
import UIKit

@MainActor
final class CallKitIntegration: NSObject, CallIntegration {
    weak var phone: PhoneManager?
    let manualAudioActivation = true

    private let provider: CXProvider
    private let controller = CXCallController()
    /// Calls CallKit refused to show (not blocked, just unavailable): handled without CallKit.
    private var fallback: Set<UUID> = []
    /// The iOS Simulator has no in-call UI host, so callservicesd disconnects every CallKit
    /// call at once. There, calls bypass CallKit and use the app's own call screen.
    #if targetEnvironment(simulator)
    private let bypassCallKit = true
    #else
    private let bypassCallKit = false
    #endif

    override init() {
        let cfg = CXProviderConfiguration()
        cfg.supportsVideo = true
        cfg.maximumCallGroups = 2
        cfg.maximumCallsPerCallGroup = 1
        cfg.supportedHandleTypes = [.phoneNumber, .generic]
        cfg.includesCallsInRecents = true
        if let icon = UIImage(systemName: "phone.circle.fill")?.pngData() { cfg.iconTemplateImageData = icon }
        provider = CXProvider(configuration: cfg)
        super.init()
        provider.setDelegate(self, queue: nil) // main queue
    }

    private func handle(_ number: String) -> CXHandle {
        let digits = number.filter { $0.isNumber || $0 == "+" }
        return CXHandle(type: digits.count == number.count && !digits.isEmpty ? .phoneNumber : .generic, value: number)
    }

    private func update(number: String, displayName: String, video: Bool = false) -> CXCallUpdate {
        let u = CXCallUpdate()
        u.remoteHandle = handle(number)
        u.localizedCallerName = displayName.isEmpty ? number : displayName
        u.hasVideo = video
        u.supportsHolding = true
        u.supportsDTMF = true
        u.supportsGrouping = false
        u.supportsUngrouping = false
        return u
    }

    /// Configured before CallKit activates the session (Apple's SpeakerBox sample does the same).
    private func configureAudioSession() {
        BackgroundKeepAlive.shared.callStarted()
        let s = AVAudioSession.sharedInstance()
        // .voiceChat keeps Apple's echo cancellation / AGC; the earpiece/loudspeaker
        // choice is made with overrideOutputAudioPort (AudioRoute).
        // HFP only: A2DP headphones are output-only, iOS would then keep the iPhone's own
        // microphone and the other side hears you "from far away".
        try? s.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
        try? s.setPreferredSampleRate(16000)
        try? s.setPreferredIOBufferDuration(0.02)
    }

    private func request(_ action: CXAction) {
        controller.request(CXTransaction(action: action)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                guard let self else { return }
                // Error 4 (unknownCallUUID): CallKit already forgot the call, e.g. the other
                // side hung up a moment before the button was pressed. Not a user error:
                // do the SIP part directly and stay quiet.
                if (error as NSError).domain == CXErrorDomainRequestTransaction,
                   (error as NSError).code == CXErrorCodeRequestTransactionError.Code.unknownCallUUID.rawValue {
                    DiagLog.log("callkit", "\(type(of: action)) for unknown call — handled without CallKit")
                    if let end = action as? CXEndCallAction { self.phone?.performEnd(uuid: end.callUUID) }
                    else if let hold = action as? CXSetHeldCallAction { self.phone?.performHold(uuid: hold.callUUID, onHold: hold.isOnHold) }
                    else if let mute = action as? CXSetMutedCallAction { self.phone?.performMute(uuid: mute.callUUID, muted: mute.isMuted) }
                    else if let answer = action as? CXAnswerCallAction { self.phone?.performAnswer(uuid: answer.callUUID) }
                    return
                }
                DiagLog.log("callkit", "request \(type(of: action)) failed: \(error.localizedDescription)")
                self.phone?.lastError = "CallKit: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Requests (user intents)

    func requestStartCall(uuid: UUID, number: String, displayName: String, video: Bool) {
        if bypassCallKit {
            fallback.insert(uuid)
            configureAudioSession()
            try? AVAudioSession.sharedInstance().setActive(true)
            phone?.performStartCall(uuid: uuid, number: number, displayName: displayName, video: video) { [weak self] ok in
                if ok { self?.phone?.engine.activateAudio() }
            }
            return
        }
        let a = CXStartCallAction(call: uuid, handle: handle(number))
        a.contactIdentifier = displayName.isEmpty ? nil : displayName
        a.isVideo = video
        request(a)
    }
    func requestAnswer(uuid: UUID) {
        guard !fallback.contains(uuid) else {
            configureAudioSession()
            try? AVAudioSession.sharedInstance().setActive(true)
            phone?.performAnswer(uuid: uuid)
            phone?.engine.activateAudio()
            LocalNotifier.remove(id: uuid.uuidString)
            return
        }
        request(CXAnswerCallAction(call: uuid))
    }
    func requestEnd(uuid: UUID) {
        guard !fallback.contains(uuid) else { phone?.performEnd(uuid: uuid); return }
        request(CXEndCallAction(call: uuid))
    }
    func requestHold(uuid: UUID, onHold: Bool) {
        guard !fallback.contains(uuid) else { phone?.performHold(uuid: uuid, onHold: onHold); return }
        request(CXSetHeldCallAction(call: uuid, onHold: onHold))
    }
    func requestMute(uuid: UUID, muted: Bool) {
        guard !fallback.contains(uuid) else { phone?.performMute(uuid: uuid, muted: muted); return }
        request(CXSetMutedCallAction(call: uuid, muted: muted))
    }
    func requestDTMF(uuid: UUID, digits: String) {
        guard !fallback.contains(uuid) else { phone?.performDTMF(uuid: uuid, digits: digits); return }
        request(CXPlayDTMFCallAction(call: uuid, digits: digits, type: .singleTone))
    }

    // MARK: Reports

    func reportVideo(uuid: UUID, hasVideo: Bool) {
        guard !fallback.contains(uuid), let c = phone?.calls.first(where: { $0.uuid == uuid }) else { return }
        provider.reportCall(with: uuid, updated: update(number: c.number, displayName: c.displayName, video: hasVideo))
    }

    func reportIncoming(uuid: UUID, number: String, displayName: String, video: Bool, completion: @escaping (Error?) -> Void) {
        DiagLog.log("callkit", "reportNewIncomingCall \(number)")
        configureAudioSession()
        if bypassCallKit {
            fallback.insert(uuid)
            LocalNotifier.notifyIncomingCall(id: uuid.uuidString, from: displayName.isEmpty ? number : displayName)
            completion(nil)
            return
        }
        provider.reportNewIncomingCall(with: uuid, update: update(number: number, displayName: displayName, video: video)) { error in
            Task { @MainActor in
                // Blocked / Focus-filtered callers are rejected; any other CallKit failure
                // (e.g. CallKit unavailable in the region) falls back to the in-app call screen.
                if let error { DiagLog.log("callkit", "report error: \(error.localizedDescription)") }
                if let e = error as? CXErrorCodeIncomingCallError,
                   [.filteredByDoNotDisturb, .filteredByBlockList, .callUUIDAlreadyExists].contains(e.code) {
                    completion(error)
                } else {
                    if error != nil {
                        self.fallback.insert(uuid)
                        LocalNotifier.notifyIncomingCall(id: uuid.uuidString, from: displayName.isEmpty ? number : displayName)
                    }
                    completion(nil)
                }
            }
        }
    }

    func reportOutgoingConnecting(uuid: UUID) {
        guard !fallback.contains(uuid) else { return }
        provider.reportOutgoingCall(with: uuid, startedConnectingAt: nil)
    }

    func reportConnected(uuid: UUID, outgoing: Bool) {
        if outgoing && !fallback.contains(uuid) { provider.reportOutgoingCall(with: uuid, connectedAt: nil) }
    }

    func reportEnded(uuid: UUID, reason: CallEndReason) {
        defer {
            if phone?.calls.allSatisfy({ $0.uuid == uuid || $0.state == .disconnected }) ?? true {
                BackgroundKeepAlive.shared.callEnded()
            }
        }
        if fallback.remove(uuid) != nil {
            LocalNotifier.remove(id: uuid.uuidString)
            if phone?.calls.allSatisfy({ $0.uuid == uuid }) ?? true {
                phone?.engine.deactivateAudio()
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            return
        }
        let r: CXCallEndedReason
        switch reason {
        case .failed: r = .failed
        case .unanswered: r = .unanswered
        case .answeredElsewhere: r = .answeredElsewhere
        case .declinedElsewhere: r = .declinedElsewhere
        case .remoteEnded, .local: r = .remoteEnded
        }
        provider.reportCall(with: uuid, endedAt: nil, reason: r)
    }

    func reportUpdated(uuid: UUID, number: String, displayName: String) {
        guard !fallback.contains(uuid) else { return }
        provider.reportCall(with: uuid, updated: update(number: number, displayName: displayName))
    }
}

extension CallKitIntegration: CXProviderDelegate {
    nonisolated func providerDidReset(_ provider: CXProvider) {
        MainActor.assumeIsolated { phone?.engine.hangupAll() }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated {
            configureAudioSession()
            let name = action.contactIdentifier ?? ""
            guard let phone else { action.fail(); return }
            phone.performStartCall(uuid: action.callUUID, number: action.handle.value, displayName: name, video: action.isVideo) { [weak self] ok in
                guard let self else { return }
                if ok {
                    provider.reportCall(with: action.callUUID, updated: self.update(number: action.handle.value, displayName: name, video: action.isVideo))
                    action.fulfill()
                } else {
                    action.fail()
                }
            }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated {
            DiagLog.log("callkit", "answer action")
            configureAudioSession()
            if phone?.performAnswer(uuid: action.callUUID) == true { action.fulfill() } else { action.fail() }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated {
            DiagLog.log("callkit", "end action")
            _ = phone?.performEnd(uuid: action.callUUID)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetHeldCallAction) {
        MainActor.assumeIsolated {
            if phone?.performHold(uuid: action.callUUID, onHold: action.isOnHold) == true { action.fulfill() } else { action.fail() }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated {
            phone?.performMute(uuid: action.callUUID, muted: action.isMuted)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXPlayDTMFCallAction) {
        MainActor.assumeIsolated {
            phone?.performDTMF(uuid: action.callUUID, digits: action.digits)
            action.fulfill()
        }
    }

    nonisolated func provider(_ provider: CXProvider, timedOutPerforming action: CXAction) {
        action.fail()
    }

    nonisolated func provider(_ provider: CXProvider, didActivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            DiagLog.log("callkit", "audio activated")
            phone?.engine.activateAudio()
            phone?.reapplyAudioRoute()
        }
    }

    nonisolated func provider(_ provider: CXProvider, didDeactivate audioSession: AVAudioSession) {
        MainActor.assumeIsolated {
            DiagLog.log("callkit", "audio deactivated")
            phone?.engine.deactivateAudio()
            BackgroundKeepAlive.shared.resumeIfNeeded(from: "callkit-deactivated")
        }
    }
}
