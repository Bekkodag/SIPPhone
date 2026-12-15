// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// Swift counterparts of MicroSIP's data structures:
//   struct Account        (global.h)          → SIPAccount
//   struct AccountSettings (settings.h)       → AppSettings
//   class Call            (Domain/Call.h)     → CallRecord
//   class Contact         (Domain/Contact.h)  → Contact
//   MessagesDlg history                       → ChatMessage

import Foundation

struct SIPAccount: Codable, Equatable, Identifiable, Hashable {
    /// Stable key: used by the engine, the Keychain entry and call records.
    var id = UUID().uuidString
    /// MicroSIP registers one account at a time; here every enabled account is online at once.
    var enabled = true
    var label = ""
    var server = ""            // SIP server / registrar (host[:port])
    var proxy = ""
    var username = ""
    var domain = ""
    var port = 0
    var authID = ""
    var password = ""          // stored in Keychain, never in UserDefaults
    var displayName = ""
    var dialingPrefix = ""
    var dialPlan = ""
    var hideCID = false
    var voicemailNumber = ""
    var srtp = ""              // "", "optional", "mandatory"
    var transport = "udp"      // udp | tcp | tls
    var publicAddr = ""
    var registerRefresh = 300
    var keepAlive = 15
    var publish = false
    var ice = false
    var allowRewrite = true
    var disableSessionTimer = false
    /// iOS only: how the VoIP push token is handed to the SIP server.
    var pushMode: PushMode = .rfc8599
    // PBX directory over Asterisk AMI (MicroSIP: users directory)
    var amiEnabled = false
    var amiHost = ""               // empty = same host as the SIP server
    var amiPort = 5038
    var amiUser = ""
    var amiSecret = ""             // Keychain, never in UserDefaults

    /// Host to use for AMI: explicit, else the SIP server without its port.
    var amiEffectiveHost: String {
        if !amiHost.isEmpty { return amiHost }
        let h = server.isEmpty ? domain : server
        return h.split(separator: ":").first.map(String.init) ?? h
    }

    enum PushMode: String, Codable, CaseIterable, Identifiable {
        case none, rfc8599, header
        var id: String { rawValue }
        var title: String {
            switch self {
            case .none: return String(localized: "O'chirilgan")
            case .rfc8599: return String(localized: "RFC 8599 (Contact parametrlari)")
            case .header: return String(localized: "X-Push-Token sarlavhasi")
            }
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, enabled, label, server, proxy, username, domain, port, authID, displayName, dialingPrefix, dialPlan, hideCID,
             voicemailNumber, srtp, transport, publicAddr, registerRefresh, keepAlive, publish, ice, allowRewrite,
             disableSessionTimer, pushMode, amiEnabled, amiHost, amiPort, amiUser
    }

    var isConfigured: Bool { !username.isEmpty && !(server.isEmpty && domain.isEmpty) }

    /// "101@pbx.example.uz"
    var address: String {
        let host = domain.isEmpty ? server : domain
        return host.isEmpty ? username : "\(username)@\(host)"
    }

    /// MicroSIP shows "label", then display name, then username in the title bar.
    var title: String {
        if !label.isEmpty { return label }
        if !displayName.isEmpty { return displayName }
        return address
    }
}

enum DTMFMethod: Int, Codable, CaseIterable, Identifiable {
    case auto = 0, inband = 1, rfc2833 = 2, sipInfo = 3
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .auto: return String(localized: "Avto")
        case .inband: return "In-band"
        case .rfc2833: return "RFC 2833"
        case .sipInfo: return "SIP INFO"
        }
    }
}

/// MicroSIP "denyIncoming" / "autoAnswer" / "forwarding" use the same small vocabulary.
enum RuleMode: String, Codable, CaseIterable, Identifiable {
    case button, all, none
    var id: String { rawValue }
    var title: String {
        switch self {
        case .button: return String(localized: "Tugma orqali")
        case .all: return String(localized: "Hamma qo'ng'iroqlar")
        case .none: return String(localized: "O'chiq")
        }
    }
}

/// Registration status of one account, shown in the status bar and the accounts list.
struct AccountStatus: Equatable {
    var state: SPRegistrationState = .none
    var text = String(localized: "O'chirilgan")
    var code = 0
}

/// Decodes `T`, falling back to its defaults for keys an older app version did not save.
func decodeLenient<T: Codable>(_ type: T.Type, from data: Data, defaults: T) -> T? {
    if let v = try? JSONDecoder().decode(T.self, from: data) { return v }
    guard let base = try? JSONSerialization.jsonObject(with: JSONEncoder().encode(defaults)) as? [String: Any],
          let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let merged = try? JSONSerialization.data(withJSONObject: base.merging(saved) { _, new in new }) else { return nil }
    return try? JSONDecoder().decode(T.self, from: merged)
}

struct AppSettings: Codable, Equatable {
    // Audio
    var audioCodecs: [String] = ["opus/48000/2", "G722/16000/1", "PCMA/8000/1", "PCMU/8000/1"]
    var vad = false
    var echoCanceller = true
    var dtmfMethod: DTMFMethod = .auto
    var localDTMF = true
    // Network
    var rport = true
    var sourcePort = 0
    var rtpPortMin = 0
    var rtpPortMax = 0
    var enableSTUN = false
    var stun = ""
    var dnsSrv = false
    var dnsSrvNs = ""
    var userAgent = ""
    // Call handling
    var dnd = false                 // MicroSIP: DND button
    var denyIncoming: RuleMode = .button
    var aa = false                  // MicroSIP: AA button
    var autoAnswer: RuleMode = .button
    var autoAnswerDelay = 0
    var fwd = false                 // MicroSIP: FWD button
    var forwarding: RuleMode = .button
    var forwardingNumber = ""
    var forwardingDelay = 0
    var callWaiting = true
    var maxConcurrentCalls = 4
    var autoHangUpTime = 0
    var autoRecording = false
    var recordingButton = true
    var disableMessaging = false
    // Feature codes (MicroSIP: FeatureCodesDlg)
    var featureCodeCP = "**"        // call pickup
    var featureCodeBT = ""          // blind transfer
    var featureCodeAT = ""          // attended transfer
    // Misc
    var enableLog = false
    var bringToFrontOnIncoming = true
    /// iOS without a paid developer account (no VoIP push): keep the app alive in the
    /// background so calls still ring on the lock screen. See iOS/BackgroundKeepAlive.swift.
    var backgroundKeepAlive = true
    /// Show the iPhone / Mac address book in Contacts and use it for caller names.
    var showPhoneContacts = true
    // Video (MicroSIP: disableVideo / videoBitrate)
    var videoEnabled = true
    /// Answer video calls with the camera on (otherwise video is received only).
    var answerWithVideo = true
    var videoBitrate = 1536
    var videoHD = true                 // 1280x720 (else 640x480)
    var lastCallNumber = ""
}

enum CallType: Int, Codable {
    case outgoing = 0, incoming = 1, missed = 2, autoEnded = 3
}

struct CallRecord: Identifiable, Equatable, Hashable {
    var id: Int64 = 0
    var callId: String
    var number: String
    var name: String
    var type: CallType
    var time: Date
    var duration: Int
    var info: String = ""

    var displayName: String { name.isEmpty ? number : name }
}

struct Contact: Identifiable, Codable, Equatable, Hashable {
    var id: String = UUID().uuidString
    var name = ""
    var number = ""
    var firstname = ""
    var lastname = ""
    var phone = ""
    var mobile = ""
    var email = ""
    var address = ""
    var city = ""
    var state = ""
    var zip = ""
    var comment = ""
    var starred = false
    var presence = false            // subscribe to presence (BLF)
    /// From the device address book (read-only, not stored in the app database).
    var isSystem = false
    /// From the PBX directory of this account (AMI), read-only.
    var pbxAccountId = ""

    var displayName: String {
        if !name.isEmpty { return name }
        let full = [firstname, lastname].filter { !$0.isEmpty }.joined(separator: " ")
        return full.isEmpty ? number : full
    }

    var initials: String {
        let parts = displayName.split(separator: " ").prefix(2)
        let s = parts.compactMap { $0.first }.map(String.init).joined()
        return s.isEmpty ? "#" : s.uppercased()
    }
}

struct ChatMessage: Identifiable, Equatable, Hashable {
    enum Status: Int { case sending = 0, sent = 1, failed = 2, received = 3 }
    var id: Int64 = 0
    var number: String
    var incoming: Bool
    var body: String
    var time: Date
    var status: Status
    var token: String = ""
}

/// Live state of one call, as shown in the call screen.
struct ActiveCall: Identifiable, Equatable {
    let id: Int                        // pjsua call id
    var accountId = ""                 // SIPAccount.id ("" = direct IP call)
    var uuid: UUID                     // CallKit UUID
    var sipCallId: String
    var number: String
    var name: String
    var incoming: Bool
    var state: SPCallState
    var stateText: String
    var media: SPMediaState
    var connectedAt: Date?
    var startedAt = Date()
    var onHold = false
    var muted = false
    var recording = false
    var secure = false
    var codec = ""
    var answered = false
    // Video
    var wantsVideo = false             // outgoing video call / answered with video
    var hasVideo = false               // video stream negotiated
    var videoTransmitting = false      // our camera is being sent
    var remoteOfferedVideo = false
    var keepCameraOff = false          // answered "video without my camera"
    var videoRevision = 0              // bumped when the renderer changes; views re-attach

    var displayName: String { name.isEmpty ? number : name }
    var isRinging: Bool { incoming && (state == .incoming || state == .early) && !answered }
    var isConnected: Bool { state == .confirmed }
}
