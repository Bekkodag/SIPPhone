// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// Diagnostic log: one file per day in Documents/Logs (visible in the iOS Files app
// under "On My iPhone → SIPPhone", and shareable from Settings → Diagnostika).
// Records app lifecycle, background keep-alive, audio session, registration,
// calls and network changes, so "calls stopped arriving at HH:MM" can be traced.

import Foundation
#if canImport(UIKit)
import UIKit
#endif

final class DiagLog {
    static let shared = DiagLog()
    private let queue = DispatchQueue(label: "sipphone.diaglog")
    private var handle: FileHandle?
    private var currentDay = ""
    private let dayFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f }()
    private let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"; return f }()

    static var directory: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// The PJSIP (SIP signalling) log, written when "SIP log yozish" is on.
    static var sipLogURL: URL { directory.appendingPathComponent("sip-pjsip.log") }

    static func log(_ category: String, _ message: String) { shared.write(category, message) }

    private func write(_ category: String, _ message: String) {
        let now = Date()
        queue.async {
            let day = self.dayFmt.string(from: now)
            if day != self.currentDay || self.handle == nil {
                try? self.handle?.close()
                let url = DiagLog.directory.appendingPathComponent("sipphone-\(day).log")
                if !FileManager.default.fileExists(atPath: url.path) {
                    FileManager.default.createFile(atPath: url.path, contents: nil,
                                                   attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
                }
                self.handle = try? FileHandle(forWritingTo: url)
                _ = try? self.handle?.seekToEnd()
                self.currentDay = day
                self.prune()
            }
            let line = "\(self.timeFmt.string(from: now)) [\(category)] \(message)\n"
            if let d = line.data(using: .utf8) { try? self.handle?.write(contentsOf: d) }
            #if DEBUG
            NSLog("%@", line)
            #endif
        }
    }

    /// Keep the last 7 days.
    private func prune() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: DiagLog.directory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-7 * 86400)
        for f in files where f.lastPathComponent.hasPrefix("sipphone-") {
            if let m = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, m < cutoff {
                try? fm.removeItem(at: f)
            }
        }
    }

    static func allLogFiles() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "log" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func tail(lines: Int = 300) -> String {
        guard let f = allLogFiles().first(where: { $0.lastPathComponent.hasPrefix("sipphone-") }),
              let s = try? String(contentsOf: f, encoding: .utf8) else { return "" }
        return s.split(separator: "\n", omittingEmptySubsequences: false).suffix(lines).joined(separator: "\n")
    }

    static var deviceSummary: String {
        var parts: [String] = []
        let info = Bundle.main.infoDictionary
        parts.append("app=\(info?["CFBundleShortVersionString"] as? String ?? "?")(\(info?["CFBundleVersion"] as? String ?? "?"))")
        #if canImport(UIKit) && os(iOS)
        parts.append("ios=\(UIDevice.current.systemVersion)")
        parts.append("lowPower=\(ProcessInfo.processInfo.isLowPowerModeEnabled)")
        #endif
        return parts.joined(separator: " ")
    }
}
