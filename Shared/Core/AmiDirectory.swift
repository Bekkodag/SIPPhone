// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// PBX directory over the Asterisk Manager Interface (AMI, TCP 5038), the way
// MicroSIP's "users directory" fills the contact list from the PBX.
//
// Read-only use: Login → PJSIPShowEndpoints (+ SIPpeers for chan_sip) →
// PJSIPShowEndpoint / SIPshowpeer for each extension's caller ID name →
// ExtensionStateList for presence → Logoff.
// Recommended FreePBX manager user: read = system,reporting  write = system,reporting,
// "permit" limited to your network.

import Foundation
import Network

struct PbxExtension: Equatable {
    var number: String
    var name: String
    var state: String      // "Idle", "InUse", "Unavailable", …
}

final class AmiDirectory {
    struct Config {
        var host: String
        var port: UInt16
        var user: String
        var secret: String
    }

    enum AmiError: LocalizedError {
        case connect(String), login(String), timeout
        var errorDescription: String? {
            switch self {
            case .connect(let s): return String(localized: "AMI ulanish xatosi: \(s)")
            case .login(let s): return String(localized: "AMI login xatosi: \(s)")
            case .timeout: return String(localized: "AMI javob bermadi (vaqt tugadi)")
            }
        }
    }

    private let cfg: Config
    private let queue = DispatchQueue(label: "sipphone.ami")
    private var conn: NWConnection?
    private var buffer = ""
    private var finished = false
    private var completion: ((Result<[PbxExtension], Error>) -> Void)?
    /// Keeps the instance alive until the exchange ends.
    private var keepAlive: AmiDirectory?

    // State of the exchange
    private var loggedIn = false
    private var pjsipEndpoints: [String] = []
    private var sipPeers: [String] = []
    private var names: [String: String] = [:]
    private var states: [String: String] = [:]
    private var pendingDetails = 0
    private var listsDone = 0        // PJSIPShowEndpoints, SIPpeers, ExtensionStateList

    init(_ cfg: Config) { self.cfg = cfg }

    /// Fetches the directory; `completion` runs on the main queue.
    static func fetch(_ cfg: Config, completion: @escaping (Result<[PbxExtension], Error>) -> Void) {
        let a = AmiDirectory(cfg)
        a.completion = { r in DispatchQueue.main.async { completion(r) } }
        a.start()
    }

    private func start() {
        keepAlive = self
        guard let port = NWEndpoint.Port(rawValue: cfg.port) else { finish(.failure(AmiError.connect("port"))); return }
        let c = NWConnection(host: NWEndpoint.Host(cfg.host), port: port, using: .tcp)
        conn = c
        c.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready: self.receive()
            case .failed(let e): self.finish(.failure(AmiError.connect(e.localizedDescription)))
            case .waiting(let e): self.finish(.failure(AmiError.connect(e.localizedDescription)))
            default: break
            }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 20) { [weak self] in self?.finish(.failure(AmiError.timeout)) }
    }

    private func send(_ fields: [(String, String)]) {
        let text = fields.map { "\($0.0): \($0.1)" }.joined(separator: "\r\n") + "\r\n\r\n"
        conn?.send(content: text.data(using: .utf8), completion: .contentProcessed { _ in })
    }

    private func receive() {
        conn?.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, err in
            guard let self, !self.finished else { return }
            if let data, let s = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
                self.buffer += s
                self.process()
            }
            if let err { self.finish(.failure(AmiError.connect(err.localizedDescription))); return }
            if done { self.finish(.failure(AmiError.connect("closed"))); return }
            self.receive()
        }
    }

    private func process() {
        // Banner line ("Asterisk Call Manager/x.y") comes first, without a blank line.
        if !loggedIn, buffer.hasPrefix("Asterisk Call Manager"), let nl = buffer.range(of: "\r\n") {
            buffer.removeSubrange(buffer.startIndex..<nl.upperBound)
            send([("Action", "Login"), ("ActionID", "login"), ("Username", cfg.user), ("Secret", cfg.secret), ("Events", "off")])
        }
        while let r = buffer.range(of: "\r\n\r\n") {
            let block = String(buffer[buffer.startIndex..<r.lowerBound])
            buffer.removeSubrange(buffer.startIndex..<r.upperBound)
            var m: [String: String] = [:]
            for line in block.components(separatedBy: "\r\n") {
                guard let c = line.firstIndex(of: ":") else { continue }
                m[String(line[..<c]).trimmingCharacters(in: .whitespaces)] = String(line[line.index(after: c)...]).trimmingCharacters(in: .whitespaces)
            }
            handle(m)
        }
    }

    private func handle(_ m: [String: String]) {
        let id = m["ActionID"] ?? ""
        let resp = m["Response"], ev = m["Event"]
        if id == "login" && resp != nil {
            guard resp == "Success" else { finish(.failure(AmiError.login(m["Message"] ?? "?"))); return }
            loggedIn = true
            send([("Action", "PJSIPShowEndpoints"), ("ActionID", "pjlist")])
            send([("Action", "SIPpeers"), ("ActionID", "siplist")])
            send([("Action", "ExtensionStateList"), ("ActionID", "states")])
            return
        }
        switch (id, ev, resp) {
        case ("pjlist", "EndpointList"?, _):
            if let n = m["ObjectName"], Self.isExtension(n) { pjsipEndpoints.append(n) }
        case ("siplist", "PeerEntry"?, _):
            if let n = m["ObjectName"], Self.isExtension(n) { sipPeers.append(n) }
        case ("states", "ExtensionStatus"?, _):
            if let e = m["Exten"], Self.isExtension(e) { states[e] = m["StatusText"] ?? m["Status"] ?? "" }
        case ("pjlist", "EndpointListComplete"?, _), ("siplist", "PeerlistComplete"?, _), ("states", "ExtensionStateListComplete"?, _):
            listComplete()
        case ("pjlist", nil, "Error"?), ("siplist", nil, "Error"?), ("states", nil, "Error"?):
            listComplete()   // module not loaded / no permission: skip this source
        case (let i, "EndpointDetail"?, _) where i.hasPrefix("pj:"):
            if let cid = m["Callerid"] { names[String(i.dropFirst(3))] = Self.callerName(cid) }
        case (let i, nil, let r?) where i.hasPrefix("sip:"):
            if r == "Success", let cid = m["Callerid"] { names[String(i.dropFirst(4))] = Self.callerName(cid) }
            detailDone()
        case (let i, "EndpointDetailComplete"?, _) where i.hasPrefix("pj:"):
            detailDone()
        case (let i, nil, "Error"?) where i.hasPrefix("pj:"):
            detailDone()
        default:
            break
        }
    }

    private func listComplete() {
        listsDone += 1
        guard listsDone == 3 else { return }
        let all = pjsipEndpoints.map { ("pj:", "PJSIPShowEndpoint", "Endpoint", $0) } + sipPeers.map { ("sip:", "SIPshowpeer", "Peer", $0) }
        pendingDetails = all.count
        if all.isEmpty { done(); return }
        for (prefix, action, key, ext) in all { send([("Action", action), ("ActionID", prefix + ext), (key, ext)]) }
    }

    private func detailDone() {
        pendingDetails -= 1
        if pendingDetails <= 0 { done() }
    }

    private func done() {
        let exts = Array(Set(pjsipEndpoints + sipPeers)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let list = exts.map { PbxExtension(number: $0, name: names[$0] ?? "", state: states[$0] ?? "") }
        send([("Action", "Logoff")])
        finish(.success(list))
    }

    private func finish(_ r: Result<[PbxExtension], Error>) {
        queue.async { [weak self] in
            guard let self, !self.finished else { return }
            self.finished = true
            self.conn?.stateUpdateHandler = nil
            self.conn?.cancel()
            self.completion?(r)
            self.completion = nil
            self.keepAlive = nil
        }
    }

    /// FreePBX extensions are numeric (trunks / dongles / "anonymous" are skipped).
    static func isExtension(_ s: String) -> Bool { !s.isEmpty && s.count <= 8 && s.allSatisfy(\.isNumber) }

    /// `"Bekzod Eliboyev" <772>` → `Bekzod Eliboyev`
    static func callerName(_ cid: String) -> String {
        var s = cid
        if let lt = s.firstIndex(of: "<") { s = String(s[..<lt]) }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "\" ").union(.whitespaces))
    }
}
