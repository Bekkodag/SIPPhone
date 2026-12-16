// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// PhoneManager is the Swift heart of the app, the counterpart of MicroSIP's CmainDlg
// minus the window code: it owns the SIP engine, applies the incoming-call rules from
// on_incoming_call / onIncomingCall (DND, busy, call waiting, max concurrent calls,
// forwarding, auto answer), keeps call history, contacts and messages, and publishes
// everything to SwiftUI.

import Foundation
import Combine
import Network
import Contacts
#if canImport(AVFoundation)
import AVFoundation
#endif

@MainActor
final class PhoneManager: NSObject, ObservableObject {
    static let shared = PhoneManager()

    // MARK: Published state
    @Published private(set) var accounts: [SIPAccount]
    @Published private(set) var defaultAccountId: String?
    /// Account chosen in the dialer for the next outgoing call (nil = default account).
    @Published var outgoingAccountId: String?
    @Published private(set) var accountStatus: [String: AccountStatus] = [:]
    @Published var settings: AppSettings
    /// Aggregate of all accounts, for the status bar (green only if every enabled account is registered).
    @Published private(set) var registration: SPRegistrationState = .none
    @Published private(set) var registrationText = String(localized: "Hisob sozlanmagan")
    @Published private(set) var calls: [ActiveCall] = []
    @Published var selectedCallId: Int?
    @Published private(set) var history: [CallRecord] = []
    @Published private(set) var contacts: [Contact] = []
    /// Device address book (iPhone / Mac Contacts), one row per phone number.
    @Published private(set) var systemContacts: [Contact] = []
    @Published private(set) var systemContactsAuthorized = SystemContacts.authorized
    private var systemNameIndex: [String: String] = [:]
    @Published private(set) var messages: [ChatMessage] = []
    @Published private(set) var presence: [String: Bool] = [:]
    @Published private(set) var voicemailCount = 0
    @Published var dialNumber = ""
    @Published var lastError: String?
    @Published var micLevel: Float = 1.0 { didSet { engine.microphoneLevel = micLevel } }
    @Published var speakerLevel: Float = 1.0 { didSet { engine.speakerLevel = speakerLevel } }
    @Published private(set) var micMutedGlobal = false
    @Published private(set) var speakerMutedGlobal = false
    /// iOS: audio goes to the loudspeaker instead of the earpiece.
    @Published private(set) var loudspeaker = false
    private var loudspeakerChosenByUser = false
    @Published var unreadMessages: Set<String> = []

    /// iOS VoIP push token (hex). Set by PushKitManager; triggers re-registration.
    @Published var voipPushToken: String? { didSet { if voipPushToken != oldValue { applyAccounts() } } }

    let engine = SPSipEngine.shared()
    var integration: CallIntegration?

    // MARK: Private state
    private var pendingPushCalls: [(uuid: UUID, sipCallId: String?, number: String, date: Date)] = []
    private var answerOnArrival: Set<UUID> = []
    private var declinedBeforeArrival: Set<UUID> = []
    private var timers: [Int: [Timer]] = [:]
    private var statsTimers: [Int: Timer] = [:]
    private var pathMonitor: NWPathMonitor?
    private var lastPath: String = ""
    private var networkWork: DispatchWorkItem?
    private var started = false
    /// Account id -> signature of the config last given to the engine.
    private var appliedSignatures: [String: String] = [:]
    /// Call events received before makeCall's completion delivered the call id.
    private var orphanCallInfos: [Int: SPCallInfo] = [:]
    /// Native video views pushed by the engine (UIView / NSView / NSWindow).
    @Published private(set) var remoteVideoViews: [Int: AnyObject] = [:]
    @Published private(set) var previewView: AnyObject?
    @Published private(set) var previewSize: CGSize = .zero
    @Published private(set) var remoteVideoSizes: [Int: CGSize] = [:]
    private var previewRequested = false
    /// "Kamerani tekshirish" screen is open.
    private var cameraTestActive = false

    private override init() {
        accounts = SettingsStore.loadAccounts()
        defaultAccountId = SettingsStore.defaultAccountId
        settings = SettingsStore.loadSettings()
        super.init()
        engine.delegate = self
        #if os(iOS)
        // Plugging in / connecting a headset during a call takes the audio off the loudspeaker.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init) ?? .unknown
            guard reason == .newDeviceAvailable else { return }
            MainActor.assumeIsolated {
                guard let self, self.loudspeaker, AudioRoute.headsetConnected else { return }
                self.loudspeaker = false
                self.engine.speakerLevel = self.speakerLevel
                try? AVAudioSession.sharedInstance().setMode(.voiceChat)
                DiagLog.log("audio", "headset connected -> loudspeaker off")
            }
        }
        #endif
        reloadStores()
        NotificationCenter.default.addObserver(forName: .CNContactStoreDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.loadSystemContacts() }
        }
    }

    /// (Re)loads history, contacts and messages from SQLite. Called at launch and again
    /// when the app becomes active / the device is unlocked: a launch in the background
    /// before the first unlock after a reboot cannot read the (encrypted) database.
    func reloadStores() {
        let db = Database.shared
        db.reopenIfNeeded()
        guard db.isReadable else {
            DiagLog.log("db", "not readable yet (device locked since reboot?)")
            return
        }
        history = db.loadCalls()
        contacts = db.loadContacts()
        messages = db.loadMessages()
        DiagLog.log("db", "loaded contacts=\(contacts.count) calls=\(history.count) messages=\(messages.count)")
        if engine.isRunning { subscribePresence() }
    }

    // MARK: Lifecycle (MicroSIP: PJCreate / PJDestroy)

    func start() {
        guard !started else { return }
        started = true
        refreshPbxDirectory(force: true)
        if settings.showPhoneContacts {
            if SystemContacts.notDetermined { requestSystemContacts() } else { loadSystemContacts() }
        }
        restartEngine()
        startNetworkMonitor()
    }

    func restartEngine() {
        let cfg = SPEngineConfig()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        cfg.userAgent = settings.userAgent.isEmpty ? "SIP-phone/\(version)" : settings.userAgent
        cfg.stunServers = settings.enableSTUN ? settings.stun.split(whereSeparator: { ",; ".contains($0) }).map(String.init) : []
        cfg.nameservers = settings.dnsSrv ? settings.dnsSrvNs.split(whereSeparator: { ",; ".contains($0) }).map(String.init) : []
        cfg.audioCodecs = settings.audioCodecs
        cfg.vad = settings.vad
        cfg.echoCanceller = settings.echoCanceller
        cfg.rport = settings.rport
        cfg.sourcePort = settings.sourcePort
        cfg.rtpPortMin = settings.rtpPortMin
        cfg.rtpPortMax = settings.rtpPortMax
        cfg.logLevel = settings.enableLog ? 5 : 3
        cfg.logFilePath = settings.enableLog ? DiagLog.sipLogURL.path : nil
        cfg.manualAudioActivation = integration?.manualAudioActivation ?? false
        cfg.videoEnabled = settings.videoEnabled
        cfg.videoBitrateKbps = settings.videoBitrate
        cfg.videoHeight = settings.videoHD ? 720 : 480
        DiagLog.log("engine", "start \(DiagLog.deviceSummary) sipLog=\(settings.enableLog)")
        do {
            try engine.start(with: cfg)
            appliedSignatures = [:]
            #if os(iOS)
            engine.setCaptureOrientation(2) // PJMEDIA_ORIENT_ROTATE_90DEG: portrait UI
            #endif
            applyAccounts()
            subscribePresence()
        } catch {
            DiagLog.log("engine", "start FAILED: \(error.localizedDescription)")
            lastError = error.localizedDescription
            registrationText = String(localized: "Xato: \(error.localizedDescription)")
        }
    }

    /// The default account (first enabled one if none was chosen). Used for voicemail,
    /// dialing prefix and messages.
    var account: SIPAccount {
        accounts.first(where: { $0.id == defaultAccountId && $0.enabled })
            ?? accounts.first(where: { $0.enabled && $0.isConfigured })
            ?? accounts.first ?? SIPAccount()
    }

    var enabledAccounts: [SIPAccount] { accounts.filter { $0.enabled && $0.isConfigured } }

    /// Account the next outgoing call / message goes through.
    var outgoingAccount: SIPAccount {
        enabledAccounts.first(where: { $0.id == outgoingAccountId }) ?? account
    }

    func accountTitle(_ id: String) -> String {
        accounts.first(where: { $0.id == id })?.title ?? "IP"
    }

    /// Registers every enabled account (MicroSIP: PJAccountAdd, but for all accounts at once).
    /// Only accounts whose settings changed are re-created: deleting a PJSUA account
    /// hangs up its calls, so an edit to account B must not drop a call on account A.
    func applyAccounts() {
        guard engine.isRunning else { return }
        engine.defaultAccountKey = account.id
        var status = accountStatus
        let wanted = Set(enabledAccounts.map(\.id))
        for id in appliedSignatures.keys where !wanted.contains(id) {
            engine.removeAccount(withKey: id)
            appliedSignatures[id] = nil
        }
        for acc in accounts {
            guard acc.enabled, acc.isConfigured else {
                status[acc.id] = AccountStatus(state: .none, text: acc.isConfigured ? String(localized: "O'chirilgan") : String(localized: "To'liq sozlanmagan"))
                continue
            }
            let signature = accountSignature(acc)
            if appliedSignatures[acc.id] == signature { continue }
            appliedSignatures[acc.id] = signature
            status[acc.id] = AccountStatus(state: acc.server.isEmpty ? .registered : .registering,
                                           text: acc.server.isEmpty ? String(localized: "Serversiz (faqat chiquvchi)") : String(localized: "Ro'yxatdan o'tilmoqda…"))
            DiagLog.log("account", "apply \(acc.address) transport=\(acc.transport) push=\(voipPushToken != nil ? acc.pushMode.rawValue : "none")")
            let id = acc.id, address = acc.address
            engine.addOrUpdateAccount(engineConfig(acc), key: id) { [weak self] error in
                guard let self, let error else { return }
                self.appliedSignatures[id] = nil
                self.accountStatus[id] = AccountStatus(state: .failed, text: error.localizedDescription)
                self.updateAggregateStatus()
                DiagLog.log("account", "apply FAILED \(address): \(error.localizedDescription)")
            }
        }
        for id in status.keys where !accounts.contains(where: { $0.id == id }) { status[id] = nil }
        accountStatus = status
        updateAggregateStatus()
    }

    /// Everything that ends up in the PJSUA account config (password included, label excluded).
    private func accountSignature(_ a: SIPAccount) -> String {
        var copy = a
        copy.label = ""
        copy.amiEnabled = false; copy.amiHost = ""; copy.amiPort = 0; copy.amiUser = ""
        let data = (try? JSONEncoder().encode(copy)) ?? Data()
        return (String(data: data, encoding: .utf8) ?? "") + "|" + a.password + "|" + (voipPushToken ?? "")
    }

    private func engineConfig(_ account: SIPAccount) -> SPAccountConfig {
        let a = SPAccountConfig()
        a.displayName = account.displayName
        a.username = account.username
        a.domain = account.domain.isEmpty ? account.server : account.domain
        a.server = account.server
        a.proxy = account.proxy
        a.port = account.port
        a.authID = account.authID
        a.password = account.password
        a.transport = account.transport
        a.srtp = account.srtp
        a.publicAddr = account.publicAddr
        a.registerRefresh = account.registerRefresh
        a.keepAlive = account.keepAlive
        a.publish = account.publish
        a.ice = account.ice
        a.allowRewrite = account.allowRewrite
        a.disableSessionTimer = account.disableSessionTimer
        a.mwi = !account.voicemailNumber.isEmpty
        if let token = voipPushToken {
            switch account.pushMode {
            case .rfc8599: a.registerContactURIParams = Self.rfc8599Params(token: token)
            case .header: a.registerHeaders = ["X-Push-Token": token, "X-Push-Topic": Self.pushTopic, "X-Push-Env": Self.pushEnvironment]
            case .none: break
            }
        }
        return a
    }

    private func updateAggregateStatus() {
        let enabled = enabledAccounts
        guard !enabled.isEmpty else {
            registration = .none
            registrationText = accounts.isEmpty ? String(localized: "Hisob sozlanmagan") : String(localized: "Barcha hisoblar o'chirilgan")
            return
        }
        let states = enabled.map { accountStatus[$0.id]?.state ?? .none }
        let ok = states.filter { $0 == .registered }.count
        if ok == enabled.count { registration = .registered }
        else if states.contains(.failed) { registration = .failed }
        else if states.contains(.registering) { registration = .registering }
        else { registration = .unregistered }
        if enabled.count == 1, let a = enabled.first {
            let st = accountStatus[a.id]
            registrationText = st?.state == .registered ? String(localized: "\(a.title) — onlayn") : (st?.text ?? "")
        } else {
            let failed = enabled.filter { accountStatus[$0.id]?.state == .failed }.map { $0.title }
            registrationText = String(localized: "\(ok)/\(enabled.count) hisob onlayn") + (failed.isEmpty ? "" : " · " + String(localized: "xato: \(failed.joined(separator: ", "))"))
        }
    }

    static var pushTopic: String { (Bundle.main.bundleIdentifier ?? "app") + ".voip" }
    static var pushEnvironment: String {
        #if DEBUG
        return "sandbox"
        #else
        return "production"
        #endif
    }

    /// RFC 8599 Contact parameters. Debug builds talk to the APNs sandbox ("apns.dev",
    /// the convention used by Flexisip / Kamailio push gateways).
    static func rfc8599Params(token: String) -> String {
        let team = (Bundle.main.object(forInfoDictionaryKey: "AppIdentifierPrefix") as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let provider = pushEnvironment == "sandbox" ? "apns.dev" : "apns"
        let param = team.isEmpty ? pushTopic : "\(team).\(pushTopic)"
        return ";pn-provider=\(provider);pn-param=\(param);pn-prid=\(token)"
    }

    func saveAccount(_ a: SIPAccount) {
        if let i = accounts.firstIndex(where: { $0.id == a.id }) { accounts[i] = a } else { accounts.append(a) }
        if defaultAccountId == nil || !accounts.contains(where: { $0.id == defaultAccountId }) { defaultAccountId = a.id }
        persistAccounts()
    }

    func deleteAccount(_ id: String) {
        accounts.removeAll { $0.id == id }
        SettingsStore.deletePassword(accountId: id)
        if defaultAccountId == id { defaultAccountId = accounts.first?.id }
        if outgoingAccountId == id { outgoingAccountId = nil }
        persistAccounts()
    }

    func setDefaultAccount(_ id: String) {
        defaultAccountId = id
        persistAccounts()
    }

    func setAccountEnabled(_ id: String, _ on: Bool) {
        guard let i = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[i].enabled = on
        persistAccounts()
    }

    func moveAccounts(from: IndexSet, to: Int) {
        accounts.move(fromOffsets: from, toOffset: to)
        persistAccounts()
    }

    private func persistAccounts() {
        SettingsStore.saveAccounts(accounts)
        SettingsStore.defaultAccountId = defaultAccountId
        applyAccounts()
        refreshPbxDirectory(force: true)
    }

    func saveSettings(_ s: AppSettings, restart: Bool) {
        let old = settings
        settings = s
        SettingsStore.saveSettings(s)
        if old.showPhoneContacts != s.showPhoneContacts { loadSystemContacts() }
        if restart && calls.isEmpty && engineRelevantChanged(old, s) {
            restartEngine()
        } else if old.audioCodecs != s.audioCodecs {
            engine.applyAudioCodecOrder(s.audioCodecs)
        }
    }

    private func engineRelevantChanged(_ a: AppSettings, _ b: AppSettings) -> Bool {
        a.rport != b.rport || a.sourcePort != b.sourcePort || a.rtpPortMin != b.rtpPortMin || a.rtpPortMax != b.rtpPortMax ||
        a.enableSTUN != b.enableSTUN || a.stun != b.stun || a.dnsSrv != b.dnsSrv || a.dnsSrvNs != b.dnsSrvNs ||
        a.userAgent != b.userAgent || a.videoEnabled != b.videoEnabled || a.videoBitrate != b.videoBitrate || a.videoHD != b.videoHD || a.vad != b.vad || a.echoCanceller != b.echoCanceller || a.enableLog != b.enableLog
    }

    func refreshRegistration() {
        DiagLog.log("account", "refresh registration")
        if !engine.isRunning { restartEngine(); return }
        engine.refreshRegistration()
    }

    // MARK: Network (MicroSIP: OnTimerNetworkChange / NotifyUnicastIpAddressChange)

    private func startNetworkMonitor() {
        let m = NWPathMonitor()
        m.pathUpdateHandler = { [weak self] path in
            let sig = "\(path.status)-\(path.availableInterfaces.map { $0.name }.joined(separator: ","))"
            Task { @MainActor in self?.networkChanged(signature: sig, satisfied: path.status == .satisfied) }
        }
        m.start(queue: DispatchQueue(label: "sipphone.net"))
        pathMonitor = m
    }

    private func networkChanged(signature: String, satisfied: Bool) {
        defer { lastPath = signature }
        if lastPath != signature { DiagLog.log("network", "path \(signature)") }
        guard !lastPath.isEmpty, lastPath != signature, satisfied else { return }
        networkWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            DiagLog.log("network", "changed -> pjsua_handle_ip_change")
            self?.engine.handleNetworkChange()
        }
        networkWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    // MARK: Dialing (MicroSIP: CmainDlg::MakeCall / DialNumber)

    /// Applies dialing prefix and the simple MicroSIP dial-plan rules.
    func transformNumber(_ raw: String) -> String {
        var n = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.contains("@") || n.hasPrefix("sip:") { return n }
        n = n.filter { !" ()-".contains($0) }
        let prefix = outgoingAccount.dialingPrefix
        if !prefix.isEmpty, n.allSatisfy({ $0.isNumber || $0 == "+" }) {
            n = prefix + n
        }
        return n
    }

    func dial(_ raw: String? = nil, name: String = "", video: Bool = false) {
        let input = (raw ?? dialNumber).trimmingCharacters(in: .whitespaces)
        if input.isEmpty {
            // MicroSIP: Call button with an empty field redials the last number.
            if !settings.lastCallNumber.isEmpty { dialNumber = settings.lastCallNumber }
            return
        }
        guard engine.isRunning else { lastError = String(localized: "SIP engine ishlamayapti"); return }
        let number = transformNumber(input)
        settings.lastCallNumber = input
        SettingsStore.saveSettings(settings)
        let uuid = UUID()
        let display = name.isEmpty ? (contactName(for: number) ?? "") : name
        if let integration {
            integration.requestStartCall(uuid: uuid, number: number, displayName: display, video: video && settings.videoEnabled)
        } else {
            performStartCall(uuid: uuid, number: number, displayName: display, video: video && settings.videoEnabled)
        }
        dialNumber = ""
    }

    func redial() { dial(settings.lastCallNumber) }

    func callVoicemail() { if !account.voicemailNumber.isEmpty { dial(account.voicemailNumber, name: String(localized: "Ovozli pochta")) } }

    func callPickup(_ ext: String) { dial(settings.featureCodeCP + ext) }

    // MARK: perform* — executed by the platform integration (CallKit actions on iOS)

    /// Places the call on the engine queue; `completion(true)` once PJSUA accepted it.
    func performStartCall(uuid: UUID, number: String, displayName: String, video: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let via = outgoingAccount
        let viaKey: String? = via.enabled && via.isConfigured ? via.id : nil
        if video { CameraAccess.request() }
        engine.makeCall(number, headers: nil, accountKey: viaKey, video: video) { [weak self] cid, err in
            guard let self else { return }
            guard cid >= 0 else {
                self.lastError = err?.localizedDescription ?? String(localized: "Qo'ng'iroq qilib bo'lmadi")
                self.integration?.reportEnded(uuid: uuid, reason: .failed)
                completion?(false)
                return
            }
            var call = ActiveCall(id: cid, accountId: viaKey ?? "", uuid: uuid, sipCallId: "", number: number, name: displayName, incoming: false,
                                  state: .calling, stateText: String(localized: "Chaqirilmoqda…"), media: .none)
            call.wantsVideo = video
            self.calls.append(call)
            self.selectedCallId = cid
            self.updatePreview()
            self.integration?.reportOutgoingConnecting(uuid: uuid)
            if self.settings.autoRecording { self.startRecording(cid) }
            // Events that arrived before the call id was known.
            if let early = self.orphanCallInfos.removeValue(forKey: cid) { self.handleCallChanged(early) }
            completion?(true)
        }
    }

    @discardableResult
    func performAnswer(uuid: UUID) -> Bool {
        guard let idx = calls.firstIndex(where: { $0.uuid == uuid }) else {
            // Push-reported call whose INVITE has not arrived yet.
            answerOnArrival.insert(uuid)
            return true
        }
        calls[idx].answered = true
        cancelTimers(calls[idx].id)
        selectedCallId = calls[idx].id
        // MicroSIP puts other active calls on hold when answering a waiting call.
        for c in calls where c.id != calls[idx].id && c.isConnected && !c.onHold { performHold(uuid: c.uuid, onHold: true) }
        // Accept the offered video stream; our camera follows the user's choice.
        let video = settings.videoEnabled && calls[idx].remoteOfferedVideo
        if video && !settings.answerWithVideo { calls[idx].keepCameraOff = true }
        calls[idx].wantsVideo = video
        if video && !calls[idx].keepCameraOff { CameraAccess.request() }
        return engine.answerCall(calls[idx].id, code: 200, video: video)
    }

    @discardableResult
    func performEnd(uuid: UUID) -> Bool {
        guard let c = calls.first(where: { $0.uuid == uuid }) else {
            if pendingPushCalls.contains(where: { $0.uuid == uuid }) { declinedBeforeArrival.insert(uuid) }
            pendingPushCalls.removeAll { $0.uuid == uuid }
            answerOnArrival.remove(uuid)
            return true
        }
        let code = c.isRinging ? (settings.dnd ? 486 : 603) : 0
        return engine.hangupCall(c.id, code: code)
    }

    @discardableResult
    func performHold(uuid: UUID, onHold: Bool) -> Bool {
        guard let idx = calls.firstIndex(where: { $0.uuid == uuid }) else { return false }
        let ok = engine.setHold(onHold, callId: calls[idx].id)
        if ok { calls[idx].onHold = onHold }
        return ok
    }

    func performMute(uuid: UUID, muted: Bool) {
        for i in calls.indices { calls[i].muted = muted }
        micMutedGlobal = muted
        engine.microphoneMuted = muted
    }

    func performDTMF(uuid: UUID, digits: String) {
        guard let c = calls.first(where: { $0.uuid == uuid }) else { return }
        let method = SPDTMFMethod(rawValue: settings.dtmfMethod.rawValue) ?? .auto
        engine.sendDTMF(digits, callId: c.id, method: method)
        if settings.localDTMF { DTMFTonePlayer.shared.play(digits) }
    }

    // MARK: UI intents

    var currentCall: ActiveCall? {
        if let id = selectedCallId, let c = calls.first(where: { $0.id == id }) { return c }
        return calls.last
    }

    /// Answer a video call with or without our camera (video is still received).
    func answer(_ call: ActiveCall, withCamera: Bool) {
        if let i = calls.firstIndex(where: { $0.id == call.id }) { calls[i].keepCameraOff = !withCamera }
        answer(call)
    }

    func toggleCamera(_ call: ActiveCall) {
        let on = !call.videoTransmitting
        if on { CameraAccess.request() }
        if let i = calls.firstIndex(where: { $0.id == call.id }) { calls[i].keepCameraOff = !on }
        engine.setVideoTransmit(on, callId: call.id)
        if let i = calls.firstIndex(where: { $0.id == call.id }) {
            calls[i].videoTransmitting = on
            calls[i].wantsVideo = calls[i].wantsVideo || on
            calls[i].videoRevision += 1
        }
        updatePreview()
    }

    func switchCamera(_ call: ActiveCall) {
        engine.switchCamera(forCall: call.id)
        if let i = calls.firstIndex(where: { $0.id == call.id }) { calls[i].videoRevision += 1 }
    }

    func answer(_ call: ActiveCall) { integration?.requestAnswer(uuid: call.uuid) ?? { _ = performAnswer(uuid: call.uuid) }() }
    func hangup(_ call: ActiveCall) { integration?.requestEnd(uuid: call.uuid) ?? { _ = performEnd(uuid: call.uuid) }() }
    func hangupAll() { for c in calls { hangup(c) } }
    func toggleHold(_ call: ActiveCall) {
        if let integration { integration.requestHold(uuid: call.uuid, onHold: !call.onHold) } else { performHold(uuid: call.uuid, onHold: !call.onHold) }
    }
    func toggleMute() {
        let m = !micMutedGlobal
        if let c = currentCall, let integration { integration.requestMute(uuid: c.uuid, muted: m) } else if let c = currentCall { performMute(uuid: c.uuid, muted: m) } else {
            micMutedGlobal = m; engine.microphoneMuted = m
        }
    }
    /// Local camera preview is wanted for the camera test screen, while an outgoing
    /// video call rings, and while our camera is being sent.
    func updatePreview() {
        let want = cameraTestActive || calls.contains { c in
            c.state != .disconnected && !c.keepCameraOff && c.wantsVideo && (c.videoTransmitting || !c.hasVideo)
        }
        if want != previewRequested {
            previewRequested = want
            engine.requestPreview(want)
        }
    }

    func startCameraTest() { CameraAccess.request(); cameraTestActive = true; updatePreview() }
    func stopCameraTest() { cameraTestActive = false; updatePreview() }
    func switchCameraForTest() { engine.switchCamera(forCall: -1) }

    func toggleLoudspeaker() {
        loudspeakerChosenByUser = true
        setLoudspeaker(!loudspeaker)
    }

    func setLoudspeaker(_ on: Bool) {
        loudspeaker = on
        AudioRoute.setLoudspeaker(on)
        // No extra software gain: clipping on the loudspeaker defeats the echo canceller,
        // which then chops the outgoing voice. Loudness comes from the .videoChat mode.
        DiagLog.log("audio", "loudspeaker \(on)")
    }

    /// Re-applies the route after CallKit (re)activates the audio session.
    func reapplyAudioRoute() { if loudspeaker { AudioRoute.setLoudspeaker(true) } }

    func toggleSpeakerMute() { speakerMutedGlobal.toggle(); engine.speakerMuted = speakerMutedGlobal }
    func sendDTMF(_ digit: String) {
        guard let c = currentCall, c.isConnected else { return }
        if let integration { integration.requestDTMF(uuid: c.uuid, digits: digit) } else { performDTMF(uuid: c.uuid, digits: digit) }
    }
    func transfer(_ call: ActiveCall, to number: String) {
        if !settings.featureCodeBT.isEmpty {
            engine.sendDTMF(settings.featureCodeBT + transformNumber(number) + "#", callId: call.id, method: .RFC2833)
        } else {
            engine.transferCall(call.id, to: transformNumber(number))
        }
    }
    func attendedTransfer(_ call: ActiveCall, to other: ActiveCall) { engine.attendedTransferCall(call.id, toCall: other.id) }
    func conference() { engine.conferenceAll(); for i in calls.indices { calls[i].onHold = false } }
    func toggleRecording(_ call: ActiveCall) { call.recording ? stopRecording(call.id) : startRecording(call.id) }

    private func startRecording(_ callId: Int) {
        let dir = Self.recordingsDirectory
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmmss"
        let num = calls.first(where: { $0.id == callId })?.number.filter { $0.isLetter || $0.isNumber } ?? "call"
        let path = dir.appendingPathComponent("\(f.string(from: Date()))-\(num).wav").path
        if engine.startRecordingCall(callId, toFile: path), let i = calls.firstIndex(where: { $0.id == callId }) { calls[i].recording = true }
    }

    private func stopRecording(_ callId: Int) {
        engine.stopRecordingCall(callId)
        if let i = calls.firstIndex(where: { $0.id == callId }) { calls[i].recording = false }
    }

    static var recordingsDirectory: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Recordings")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    // DND / AA / FWD buttons (MicroSIP dialer toggles)
    func toggleDND() { settings.dnd.toggle(); SettingsStore.saveSettings(settings); engine.publishOnline(!settings.dnd) }
    func toggleAA() { settings.aa.toggle(); SettingsStore.saveSettings(settings) }
    func toggleFWD() { settings.fwd.toggle(); SettingsStore.saveSettings(settings) }

    // MARK: VoIP push (iOS)

    /// Called by PushKitManager *after* the call was reported to CallKit.
    func registerPushCall(uuid: UUID, sipCallId: String?, number: String) {
        DiagLog.log("push", "VoIP push call from=\(number) sipCallId=\(sipCallId ?? "-")")
        pendingPushCalls.append((uuid, sipCallId, number, Date()))
        if !engine.isRunning { restartEngine() } else { engine.handleNetworkChange(); engine.refreshRegistration() }
        // If the INVITE never shows up, stop ringing (otherwise the lock screen rings forever).
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.pendingPushCalls.contains(where: { $0.uuid == uuid }) else { return }
            self.pendingPushCalls.removeAll { $0.uuid == uuid }
            self.answerOnArrival.remove(uuid)
            self.integration?.reportEnded(uuid: uuid, reason: .failed)
        }
    }

    private func takePushUUID(for info: SPCallInfo) -> UUID? {
        pendingPushCalls.removeAll { Date().timeIntervalSince($0.date) > 60 }
        if let i = pendingPushCalls.firstIndex(where: { $0.sipCallId != nil && $0.sipCallId == info.sipCallId }) {
            return pendingPushCalls.remove(at: i).uuid
        }
        if let pushId = info.headers["X-Push-Call-Id"] ?? info.headers["X-Call-UUID"],
           let i = pendingPushCalls.firstIndex(where: { $0.uuid.uuidString.caseInsensitiveCompare(pushId) == .orderedSame || $0.sipCallId == pushId }) {
            return pendingPushCalls.remove(at: i).uuid
        }
        if let i = pendingPushCalls.firstIndex(where: { $0.sipCallId == nil || $0.number == info.remoteNumber }) {
            return pendingPushCalls.remove(at: i).uuid
        }
        return nil
    }

    // MARK: Helpers

    func contactName(for number: String) -> String? {
        let n = Self.normalize(number)
        guard !n.isEmpty else { return nil }
        if let own = contacts.first(where: { Self.normalize($0.number) == n || Self.normalize($0.phone) == n || Self.normalize($0.mobile) == n })?.displayName {
            return own
        }
        for list in pbxContacts.values {
            if let c = list.first(where: { $0.number == n }), !c.name.isEmpty { return c.name }
        }
        // Phone address book: compare the last 9 digits (+998 90 123 45 67 == 901234567).
        let key = SystemContacts.matchKey(n)
        return key.count >= 7 ? systemNameIndex[key] : nil
    }

    // MARK: PBX directory (AMI)

    /// PBX extensions per account id.
    @Published private(set) var pbxContacts: [String: [Contact]] = [:]
    @Published private(set) var pbxStatus: [String: String] = [:]
    private var pbxFetchedAt: Date?

    func refreshPbxDirectory(force: Bool = false) {
        if !force, let t = pbxFetchedAt, Date().timeIntervalSince(t) < 600 { return }
        pbxFetchedAt = Date()
        let wanted = accounts.filter { $0.enabled && $0.amiEnabled && !$0.amiUser.isEmpty }
        for id in pbxContacts.keys where !wanted.contains(where: { $0.id == id }) { pbxContacts[id] = nil }
        for acc in wanted { fetchPbx(acc) { _ in } }
    }

    /// Fetches one account's PBX directory; `done` gets the count or an error text.
    func fetchPbx(_ acc: SIPAccount, done: @escaping (Result<Int, Error>) -> Void) {
        let cfg = AmiDirectory.Config(host: acc.amiEffectiveHost, port: UInt16(clamping: acc.amiPort), user: acc.amiUser, secret: acc.amiSecret)
        AmiDirectory.fetch(cfg) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let exts):
                self.pbxContacts[acc.id] = exts.map { e in
                    var c = Contact()
                    c.id = "pbx:\(acc.id):\(e.number)"
                    c.name = e.name
                    c.number = e.number
                    c.comment = e.state
                    c.pbxAccountId = acc.id
                    return c
                }
                self.pbxStatus[acc.id] = String(localized: "\(exts.count) ta raqam")
                DiagLog.log("ami", "\(acc.title): \(exts.count) extensions")
                done(.success(exts.count))
            case .failure(let e):
                self.pbxStatus[acc.id] = e.localizedDescription
                DiagLog.log("ami", "\(acc.title): \(e.localizedDescription)")
                done(.failure(e))
            }
        }
    }

    /// Stores only the AMI fields of an account (used after a successful "Tekshirish",
    /// so the directory survives the next refresh even if the form was not saved).
    /// Does not touch the SIP registration.
    func saveAmiSettings(from a: SIPAccount) {
        guard let i = accounts.firstIndex(where: { $0.id == a.id }) else { return }
        accounts[i].amiEnabled = a.amiEnabled
        accounts[i].amiHost = a.amiHost
        accounts[i].amiPort = a.amiPort
        accounts[i].amiUser = a.amiUser
        accounts[i].amiSecret = a.amiSecret
        SettingsStore.saveAccounts(accounts)
        DiagLog.log("ami", "\(a.title): AMI settings saved")
    }

    /// Dial a PBX extension through the account it belongs to.
    func dialPbx(_ c: Contact, video: Bool = false) {
        if !c.pbxAccountId.isEmpty { outgoingAccountId = c.pbxAccountId }
        dial(c.number, name: c.name, video: video)
    }

    // MARK: Device address book

    func loadSystemContacts() {
        systemContactsAuthorized = SystemContacts.authorized
        guard settings.showPhoneContacts, systemContactsAuthorized else {
            systemContacts = []; systemNameIndex = [:]
            return
        }
        SystemContacts.load { [weak self] list in
            guard let self else { return }
            self.systemContacts = list
            var idx: [String: String] = [:]
            for c in list { let k = SystemContacts.matchKey(c.number); if k.count >= 7, idx[k] == nil { idx[k] = c.displayName } }
            self.systemNameIndex = idx
            DiagLog.log("contacts", "phone contacts=\(list.count)")
        }
    }

    func requestSystemContacts() {
        SystemContacts.requestAccess { [weak self] _ in self?.loadSystemContacts() }
    }

    static func normalize(_ s: String) -> String {
        var v = s
        if let at = v.firstIndex(of: "@") { v = String(v[..<at]) }
        if v.hasPrefix("sip:") { v.removeFirst(4) }
        return v.filter { $0.isNumber || $0.isLetter || $0 == "+" || $0 == "*" || $0 == "#" }
    }

    private func schedule(_ callId: Int, after seconds: Int, _ block: @escaping @MainActor () -> Void) {
        let t = Timer.scheduledTimer(withTimeInterval: TimeInterval(seconds), repeats: false) { _ in Task { @MainActor in block() } }
        timers[callId, default: []].append(t)
    }

    private func cancelTimers(_ callId: Int) {
        timers[callId]?.forEach { $0.invalidate() }
        timers[callId] = nil
    }

    // MARK: History

    func deleteHistory(_ r: CallRecord) { Database.shared.deleteCall(r.id); history.removeAll { $0.id == r.id } }
    func clearHistory() { Database.shared.deleteAllCalls(); history = [] }

    private func record(call: ActiveCall, info: SPCallInfo) {
        let type: CallType
        if call.incoming { type = call.connectedAt != nil ? .incoming : .missed } else { type = .outgoing }
        let dur = call.connectedAt.map { Int(Date().timeIntervalSince($0)) } ?? 0
        var r = CallRecord(callId: call.sipCallId.isEmpty ? UUID().uuidString : call.sipCallId, number: call.number,
                           name: call.name, type: type, time: call.startedAt, duration: dur,
                           info: [accounts.count > 1 && !call.accountId.isEmpty ? accountTitle(call.accountId) : "",
                                  info.lastStatusCode >= 300 ? "\(info.lastStatusCode) \(info.lastStatusText)" : ""]
                                  .filter { !$0.isEmpty }.joined(separator: " · "))
        r.id = Database.shared.upsertCall(r)
        history.removeAll { $0.callId == r.callId }
        history.insert(r, at: 0)
    }

    // MARK: Contacts

    func saveContact(_ c: Contact) {
        Database.shared.saveContact(c)
        if let i = contacts.firstIndex(where: { $0.id == c.id }) { contacts[i] = c } else { contacts.append(c) }
        contacts.sort { ($0.starred ? 0 : 1, $0.displayName.lowercased()) < ($1.starred ? 0 : 1, $1.displayName.lowercased()) }
        if c.presence { engine.subscribeBuddy(c.number) } else { engine.unsubscribeBuddy(c.number) }
    }

    func deleteContact(_ c: Contact) {
        Database.shared.deleteContact(c.id)
        contacts.removeAll { $0.id == c.id }
        engine.unsubscribeBuddy(c.number)
    }

    private func subscribePresence() { for c in contacts where c.presence { engine.subscribeBuddy(c.number) } }

    // MARK: Messages (MicroSIP: MessagesDlg)

    var conversations: [(number: String, last: ChatMessage)] {
        var last: [String: ChatMessage] = [:]
        for m in messages { last[m.number] = m }
        return last.map { ($0.key, $0.value) }.sorted { $0.last.time > $1.last.time }
    }

    func messages(with number: String) -> [ChatMessage] { messages.filter { $0.number == number } }

    func sendMessage(_ body: String, to raw: String) {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let number = transformNumber(raw)
        let via = outgoingAccount
        let token = engine.sendMessage(text, to: number, accountKey: via.isConfigured ? via.id : nil)
        var m = ChatMessage(number: number, incoming: false, body: text, time: Date(), status: token == nil ? .failed : .sending, token: token ?? "")
        m.id = Database.shared.insertMessage(m)
        messages.append(m)
    }

    func deleteConversation(_ number: String) {
        Database.shared.deleteConversation(number)
        messages.removeAll { $0.number == number }
    }
}

// MARK: - SPSipEngineDelegate

extension PhoneManager: SPSipEngineDelegate {

    nonisolated func sipEngine(_ engine: SPSipEngine, registrationChanged state: SPRegistrationState, account key: String, code: Int, reason: String) {
        MainActor.assumeIsolated {
            let old = accountStatus[key]
            let text: String
            switch state {
            case .registered: text = String(localized: "Onlayn")
            case .registering: text = String(localized: "Ro'yxatdan o'tilmoqda…")
            case .unregistered: text = String(localized: "Ro'yxatdan chiqildi")
            case .failed: text = String(localized: "Xato \(code): \(reason)")
            default: text = String(localized: "O'chirilgan")
            }
            if old?.state != state || state == .failed {
                DiagLog.log("register", "\(accountTitle(key)) state=\(state.rawValue) code=\(code) \(reason)")
            }
            accountStatus[key] = AccountStatus(state: state, text: text, code: code)
            updateAggregateStatus()
        }
    }

    /// MicroSIP: on_incoming_call + CmainDlg::onIncomingCall.
    nonisolated func sipEngine(_ engine: SPSipEngine, incomingCall info: SPCallInfo) {
        MainActor.assumeIsolated { handleIncoming(info) }
    }

    private func handleIncoming(_ info: SPCallInfo) {
        let cid = info.callId
        orphanCallInfos[cid] = nil
        DiagLog.log("call", "INCOMING id=\(cid) to=\(accountTitle(info.accountKey)) from=\(info.remoteNumber) sipCallId=\(info.sipCallId) existing=\(calls.count)")
        let pushUUID = takePushUUID(for: info)
        if let u = pushUUID, declinedBeforeArrival.remove(u) != nil {
            engine.hangupCall(cid, code: 603)
            return
        }
        let others = calls.filter { $0.state != .disconnected }
        // Already in call with this contact / call waiting / max concurrent calls.
        var reject: Int? = nil
        if others.contains(where: { Self.normalize($0.number) == Self.normalize(info.remoteNumber) && !$0.incoming }) {
            reject = 486
        } else if (!settings.callWaiting && !others.isEmpty) || (settings.maxConcurrentCalls > 0 && others.count >= settings.maxConcurrentCalls) {
            reject = 486
        } else if settings.denyIncoming == .all || (settings.denyIncoming == .button && settings.dnd) {
            reject = 486
        }
        if let code = reject {
            DiagLog.log("call", "rejected id=\(cid) code=\(code) dnd=\(settings.dnd)")
            engine.hangupCall(cid, code: code)
            let name = info.remoteName.isEmpty ? (contactName(for: info.remoteNumber) ?? "") : info.remoteName
            let call = ActiveCall(id: cid, accountId: info.accountKey, uuid: pushUUID ?? UUID(), sipCallId: info.sipCallId, number: info.remoteNumber, name: name,
                                  incoming: true, state: .disconnected, stateText: "", media: .none)
            record(call: call, info: info)
            if let u = pushUUID { integration?.reportEnded(uuid: u, reason: .declinedElsewhere) }
            return
        }

        // Forwarding: immediate, or after forwardingDelay seconds.
        let fwdOn = !settings.forwardingNumber.isEmpty && (settings.forwarding == .all || (settings.forwarding == .button && settings.fwd))
        if fwdOn && settings.forwardingDelay <= 0 && pushUUID == nil {
            engine.redirectCall(cid, to: transformNumber(settings.forwardingNumber))
            return
        }

        let name = info.remoteName.isEmpty ? (contactName(for: info.remoteNumber) ?? "") : (contactName(for: info.remoteNumber) ?? info.remoteName)
        let uuid = pushUUID ?? UUID()
        var call = ActiveCall(id: cid, accountId: info.accountKey, uuid: uuid, sipCallId: info.sipCallId, number: info.remoteNumber, name: name, incoming: true,
                              state: .incoming, stateText: String(localized: "Kiruvchi qo'ng'iroq"), media: .none)
        call.remoteOfferedVideo = info.remoteOfferedVideo && settings.videoEnabled
        calls.append(call)
        if selectedCallId == nil || calls.count == 1 { selectedCallId = cid }

        if pushUUID != nil {
            integration?.reportUpdated(uuid: uuid, number: call.number, displayName: call.displayName)
        } else {
            integration?.reportIncoming(uuid: uuid, number: call.number, displayName: call.displayName, video: call.remoteOfferedVideo) { [weak self] error in
                if error != nil { self?.engine.hangupCall(cid, code: 486) }
            }
        }

        if answerOnArrival.remove(uuid) != nil {
            performAnswer(uuid: uuid)
            return
        }
        if fwdOn && settings.forwardingDelay > 0 {
            schedule(cid, after: settings.forwardingDelay) { [weak self] in
                guard let self, let c = self.calls.first(where: { $0.id == cid }), c.isRinging else { return }
                self.engine.redirectCall(cid, to: self.transformNumber(self.settings.forwardingNumber))
            }
        }
        // Auto answer (header "Call-Info: answer-after" is honoured by the X- header map as well).
        let headerAA = info.headers.contains { $0.key.lowercased() == "x-auto-answer" && ["1", "true"].contains($0.value.lowercased()) }
        if settings.autoAnswer == .all || (settings.autoAnswer == .button && settings.aa) || headerAA {
            let delay = max(0, settings.autoAnswerDelay)
            if delay == 0 { answer(call) } else {
                schedule(cid, after: delay) { [weak self] in
                    guard let self, let c = self.calls.first(where: { $0.id == cid }), c.isRinging else { return }
                    self.answer(c)
                }
            }
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, callChanged info: SPCallInfo) {
        MainActor.assumeIsolated { handleCallChanged(info) }
    }

    private func handleCallChanged(_ info: SPCallInfo) {
        guard let idx = calls.firstIndex(where: { $0.id == info.callId }) else {
            if info.state != .disconnected { orphanCallInfos[info.callId] = info } else { orphanCallInfos[info.callId] = nil }
            return
        }
        var c = calls[idx]
        let wasConnected = c.isConnected
        c.state = info.state
        if !info.sipCallId.isEmpty { c.sipCallId = info.sipCallId }
        c.secure = info.secureMedia
        if !info.codec.isEmpty { c.codec = info.codec }
        switch info.state {
        case .calling: c.stateText = String(localized: "Chaqirilmoqda…")
        case .early: c.stateText = info.incoming ? String(localized: "Kiruvchi qo'ng'iroq") : (info.lastStatusCode == 183 ? String(localized: "Ulanmoqda…") : String(localized: "Jiringlamoqda…"))
        case .connecting: c.stateText = String(localized: "Ulanmoqda…")
        case .confirmed:
            c.stateText = String(localized: "Ulangan")
            if c.connectedAt == nil { c.connectedAt = Date() }
            c.answered = true
        case .disconnected:
            c.stateText = info.lastStatusCode >= 300 ? "\(info.lastStatusCode) \(info.lastStatusText)" : String(localized: "Tugadi")
        default: break
        }
        calls[idx] = c

        if info.state == .confirmed && !wasConnected {
            let cid = c.id
            let t = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.calls.contains(where: { $0.id == cid && $0.isConnected }) else { return }
                    self.engine.callStats(cid) { line in if !line.isEmpty { DiagLog.log("stats", "call \(cid) \(line)") } }
                }
            }
            statsTimers[cid] = t
            DiagLog.log("call", "CONNECTED id=\(c.id) codec=\(c.codec)")
            integration?.reportConnected(uuid: c.uuid, outgoing: !c.incoming)
            cancelTimers(c.id)
            if settings.autoHangUpTime > 0 {
                let cid = c.id
                schedule(cid, after: settings.autoHangUpTime) { [weak self] in
                    if let c = self?.calls.first(where: { $0.id == cid }) { self?.hangup(c) }
                }
            }
        }
        if info.state == .disconnected {
            statsTimers.removeValue(forKey: c.id)?.invalidate()
            DiagLog.log("call", "ENDED id=\(c.id) \(c.incoming ? "in" : "out") \(c.number) code=\(info.lastStatusCode) \(info.lastStatusText) connected=\(c.connectedAt != nil)")
            cancelTimers(c.id)
            record(call: c, info: info)
            let reason: CallEndReason
            if c.connectedAt != nil { reason = .remoteEnded }
            else if c.incoming { reason = info.lastStatusCode == 487 ? .unanswered : .remoteEnded }
            else { reason = info.lastStatusCode >= 400 ? .failed : .remoteEnded }
            integration?.reportEnded(uuid: c.uuid, reason: reason)
            let cid = c.id
            // Keep the "ended" state visible briefly, like MicroSIP's call window.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self else { return }
                self.calls.removeAll { $0.id == cid && $0.state == .disconnected }
                if self.selectedCallId == cid { self.selectedCallId = self.calls.last?.id }
                self.remoteVideoViews[cid] = nil
                if self.calls.isEmpty {
                    self.loudspeaker = false; self.loudspeakerChosenByUser = false
                    self.engine.speakerLevel = self.speakerLevel
                    self.micMutedGlobal = false; self.engine.microphoneMuted = false
                    self.updatePreview()
                }
            }
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, videoChanged info: SPCallInfo) {
        MainActor.assumeIsolated {
            guard let idx = calls.firstIndex(where: { $0.id == info.callId }) else { return }
            let had = calls[idx].hasVideo
            calls[idx].hasVideo = info.hasVideo
            calls[idx].videoTransmitting = info.videoTransmitting
            calls[idx].remoteOfferedVideo = calls[idx].remoteOfferedVideo || info.remoteOfferedVideo
            calls[idx].videoRevision += 1
            if let v = info.remoteVideoView as AnyObject? { remoteVideoViews[info.callId] = v } else { remoteVideoViews[info.callId] = nil }
            remoteVideoSizes[info.callId] = info.remoteVideoSize
            updatePreview()
            if calls[idx].keepCameraOff && info.videoTransmitting {
                engine.setVideoTransmit(false, callId: info.callId)
                calls[idx].videoTransmitting = false
            }
            // Video calls default to the loudspeaker, like FaceTime.
            if info.hasVideo && !had && !loudspeakerChosenByUser && !loudspeaker && !AudioRoute.headsetConnected { setLoudspeaker(true) }
            if had != info.hasVideo {
                DiagLog.log("video", "call \(info.callId) video=\(info.hasVideo) tx=\(info.videoTransmitting)")
                integration?.reportVideo(uuid: calls[idx].uuid, hasVideo: info.hasVideo)
            }
            updatePreview()
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, previewView view: Any?, size: CGSize) {
        MainActor.assumeIsolated { previewView = view as AnyObject?; previewSize = size }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, mediaChanged info: SPCallInfo) {
        MainActor.assumeIsolated {
            guard let idx = calls.firstIndex(where: { $0.id == info.callId }) else { return }
            calls[idx].media = info.mediaState
            calls[idx].onHold = info.mediaState == .localHold
            calls[idx].secure = info.secureMedia
            if !info.codec.isEmpty { calls[idx].codec = info.codec }
            if info.mediaState == .remoteHold { calls[idx].stateText = String(localized: "Suhbatdosh kutishga qo'ydi") }
            else if info.mediaState == .localHold { calls[idx].stateText = String(localized: "Kutishda") }
            else if calls[idx].isConnected { calls[idx].stateText = String(localized: "Ulangan") }
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, messageFrom from: String, name: String, body: String, contentType: String) {
        MainActor.assumeIsolated {
            guard !settings.disableMessaging else { return }
            var m = ChatMessage(number: from, incoming: true, body: body, time: Date(), status: .received)
            m.id = Database.shared.insertMessage(m)
            messages.append(m)
            unreadMessages.insert(from)
            LocalNotifier.notifyMessage(from: contactName(for: from) ?? (name.isEmpty ? from : name), body: body)
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, messageStatusTo to: String, token: String, code: Int, reason: String) {
        MainActor.assumeIsolated {
            let status: ChatMessage.Status = code / 100 == 2 ? .sent : .failed
            Database.shared.updateMessageStatus(token: token, status: status)
            if let i = messages.firstIndex(where: { $0.token == token }) { messages[i].status = status }
        }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, mwiNew newMessages: Int, old oldMessages: Int) {
        MainActor.assumeIsolated { voicemailCount = newMessages }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, buddy uri: String, online: Bool, status: String) {
        MainActor.assumeIsolated { presence[Self.normalize(uri)] = online }
    }

    nonisolated func sipEngine(_ engine: SPSipEngine, transferStatus callId: Int, code: Int, reason: String, final: Bool) {
        MainActor.assumeIsolated {
            if let i = calls.firstIndex(where: { $0.id == callId }) {
                calls[i].stateText = final ? (code / 100 == 2 ? String(localized: "O'tkazildi") : String(localized: "O'tkazish xatosi: \(code)")) : String(localized: "O'tkazilmoqda… \(code)")
            }
        }
    }
}
