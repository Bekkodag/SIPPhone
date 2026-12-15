// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP lives in the Windows tray; on macOS the equivalent is a menu bar extra
// (status + quick actions) next to the regular window.

import SwiftUI
import AVFoundation
import AppKit

@MainActor
final class MacAppDelegate: NSObject, NSApplicationDelegate {
    let integration = DesktopCallIntegration()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let phone = PhoneManager.shared
        phone.integration = integration
        integration.phone = phone
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        LocalNotifier.requestAuthorization()
        phone.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// The engine shuts down on its own queue (never block the main thread on PJSUA).
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard PhoneManager.shared.engine.isRunning else { return .terminateNow }
        PhoneManager.shared.engine.shutdown { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    /// Handles sip:/tel: links (MicroSIP: command line "microsip.exe 123").
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            var s = url.absoluteString
            for p in ["sip:", "sips:", "tel:", "callto:"] where s.lowercased().hasPrefix(p) { s = String(s.dropFirst(p.count)) }
            s = s.replacingOccurrences(of: "//", with: "").removingPercentEncoding ?? s
            if !s.isEmpty { PhoneManager.shared.dial(s) }
        }
    }
}

@main
struct SIPPhoneMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var appDelegate
    @StateObject private var phone = PhoneManager.shared

    var body: some Scene {
        WindowGroup(Text(verbatim: "SIP-phone"), id: "main") {
            RootView()
                .environmentObject(phone)
                .frame(minWidth: 360, idealWidth: 400, minHeight: 640, idealHeight: 720)
                .tint(Theme.accent)
        }
        .defaultSize(width: 400, height: 720)
        .commands {
            CommandMenu("Qo'ng'iroq") {
                Button("Qayta terish") { phone.redial() }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Javob berish") { if let c = phone.calls.first(where: { $0.isRinging }) { phone.answer(c) } }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Tugatish") { if let c = phone.currentCall { phone.hangup(c) } }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                Divider()
                Button(phone.micMutedGlobal ? LocalizedStringKey("Mikrofonni yoqish") : LocalizedStringKey("Mikrofonni o'chirish")) { phone.toggleMute() }
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                Divider()
                Button("Qayta ro'yxatdan o'tish") { phone.refreshRegistration() }
            }
        }

        MenuBarExtra {
            MenuBarContent().environmentObject(phone)
        } label: {
            Image(systemName: phone.calls.isEmpty ? (phone.registration == .registered ? "phone.fill" : "phone") : "phone.connection.fill")
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var phone: PhoneManager
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(phone.registrationText)
        if phone.accounts.count > 1 {
            ForEach(phone.accounts) { acc in
                Text(verbatim: "  \(acc.title): \(acc.enabled ? (phone.accountStatus[acc.id]?.text ?? "") : String(localized: "O'chirilgan"))")
            }
        }
        if let ringing = phone.calls.first(where: { $0.isRinging }) {
            Divider()
            Text("Kiruvchi: \(ringing.displayName)")
            Button("Javob berish") { phone.answer(ringing) }
            Button("Rad etish") { phone.hangup(ringing) }
        } else if let c = phone.currentCall {
            Divider()
            Text("\(c.displayName) — \(c.stateText)")
            Button("Tugatish") { phone.hangup(c) }
        }
        Divider()
        Toggle("Bezovta qilmang (DND)", isOn: Binding(get: { phone.settings.dnd }, set: { _ in phone.toggleDND() }))
        Toggle("Avto javob (AA)", isOn: Binding(get: { phone.settings.aa }, set: { _ in phone.toggleAA() }))
        Button("Qayta terish") { phone.redial() }.disabled(phone.settings.lastCallNumber.isEmpty)
        Divider()
        Button("Oynani ochish") {
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Chiqish") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
