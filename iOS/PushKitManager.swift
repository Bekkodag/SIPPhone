// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// VoIP push (PushKit). This is what makes calls ring while the iPhone is locked or
// the app is suspended / killed: the SIP server (or a push gateway in front of it)
// sends an APNs push of type "voip" when an INVITE arrives for this user. iOS wakes
// the app, we immediately show the CallKit incoming UI, start PJSIP, re-REGISTER,
// and the server then forks the INVITE to the fresh registration.
//
// Expected payload (all keys optional except one of the caller keys):
//   {
//     "call_id":   "<SIP Call-ID of the INVITE>",   // used to match the INVITE
//     "uuid":      "<UUID for CallKit>",              // optional
//     "from_number" | "caller_id" | "from": "1001",
//     "from_name"   | "caller_name": "Alice",
//     "type": "call" | "cancel"
//   }
// See docs/PUSH_SERVER.md.

import Foundation
import PushKit
@preconcurrency import CallKit

@MainActor
final class PushKitManager: NSObject, PKPushRegistryDelegate {
    private let registry = PKPushRegistry(queue: .main)
    private weak var phone: PhoneManager?
    private weak var callKit: CallKitIntegration?

    init(phone: PhoneManager, callKit: CallKitIntegration) {
        self.phone = phone
        self.callKit = callKit
        super.init()
        registry.delegate = self
        registry.desiredPushTypes = [.voIP]
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didUpdate pushCredentials: PKPushCredentials, for type: PKPushType) {
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        MainActor.assumeIsolated { phone?.voipPushToken = token }
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        MainActor.assumeIsolated { phone?.voipPushToken = nil }
    }

    nonisolated func pushRegistry(_ registry: PKPushRegistry, didReceiveIncomingPushWith payload: PKPushPayload,
                                  for type: PKPushType, completion: @escaping () -> Void) {
        let dict = payload.dictionaryPayload
        MainActor.assumeIsolated { handle(dict, completion: completion) }
    }

    private func handle(_ raw: [AnyHashable: Any], completion: @escaping () -> Void) {
        // Some gateways nest the data (e.g. {"aps":{...}, "data":{...}}).
        var d: [String: Any] = [:]
        for (k, v) in raw { if let k = k as? String { d[k] = v } }
        if let nested = d["data"] as? [String: Any] { d.merge(nested) { a, _ in a } }

        func str(_ keys: String...) -> String? {
            for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } else if let v = d[k] as? NSNumber { return v.stringValue } }
            return nil
        }
        let callId = str("call_id", "call-id", "callid", "sip_call_id")
        let number = str("from_number", "caller_id", "from", "caller", "number") ?? "Noma'lum"
        let name = str("from_name", "caller_name", "display_name") ?? ""
        let isCancel = (str("type", "event") ?? "").lowercased() == "cancel"

        guard let phone, let callKit else { completion(); return }

        // Push for a call we already know (INVITE arrived first while the app was awake):
        // iOS still requires a report, so re-use that call's UUID.
        if let existing = phone.calls.first(where: { callId != nil && $0.sipCallId == callId }) {
            if isCancel { callKit.reportEnded(uuid: existing.uuid, reason: .remoteEnded) }
            callKit.reportIncoming(uuid: existing.uuid, number: existing.number, displayName: existing.displayName, video: existing.remoteOfferedVideo) { _ in completion() }
            return
        }

        let uuid = str("uuid").flatMap(UUID.init(uuidString:)) ?? UUID()
        let display = name.isEmpty ? (phone.contactName(for: number) ?? "") : name
        callKit.reportIncoming(uuid: uuid, number: number, displayName: display, video: false) { error in
            if isCancel {
                // Caller hung up before we answered: iOS still wants the call reported, end it at once.
                callKit.reportEnded(uuid: uuid, reason: .remoteEnded)
            } else if error == nil {
                phone.registerPushCall(uuid: uuid, sipCallId: callId, number: number)
            }
            completion()
        }
    }
}
