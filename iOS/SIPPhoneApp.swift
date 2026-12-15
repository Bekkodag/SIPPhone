// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.

import SwiftUI
import AVFoundation
import UIKit

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    let callKit = CallKitIntegration()
    var pushKit: PushKitManager?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        DiagLog.log("app", "launch background=\(application.applicationState == .background) options=\(launchOptions?.keys.map { $0.rawValue } ?? [])")
        let phone = PhoneManager.shared
        phone.integration = callKit
        callKit.phone = phone
        // PushKit must be set up on every launch, including background launches caused by a VoIP push.
        pushKit = PushKitManager(phone: phone, callKit: callKit)
        phone.start()
        BackgroundKeepAlive.shared.setEnabled(phone.settings.backgroundKeepAlive)
        AVAudioSession.sharedInstance().requestRecordPermission { _ in }
        LocalNotifier.requestAuthorization()
        return true
    }

    func applicationDidReceiveMemoryWarning(_ application: UIApplication) { DiagLog.log("app", "MEMORY WARNING") }
    func applicationWillTerminate(_ application: UIApplication) { DiagLog.log("app", "will terminate") }
    func applicationProtectedDataWillBecomeUnavailable(_ application: UIApplication) { DiagLog.log("app", "device locked") }
    func applicationProtectedDataDidBecomeAvailable(_ application: UIApplication) {
        DiagLog.log("app", "device unlocked")
        if PhoneManager.shared.contacts.isEmpty || PhoneManager.shared.history.isEmpty { PhoneManager.shared.reloadStores() }
    }
}

@main
struct SIPPhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var phone = PhoneManager.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(phone)
                .tint(Theme.accent)
                .onChange(of: phone.settings.backgroundKeepAlive) { on in BackgroundKeepAlive.shared.setEnabled(on) }
        }
        .onChange(of: scenePhase) { phase in
            DiagLog.log("app", "scene \(phase == .active ? "active" : phase == .background ? "background" : "inactive")")
            switch phase {
            case .active:
                if phone.contacts.isEmpty || phone.history.isEmpty { phone.reloadStores() }
                if phone.systemContacts.isEmpty { phone.loadSystemContacts() }
                phone.refreshPbxDirectory()
                // Sockets may have died while suspended: refresh transports and registration.
                if phone.calls.isEmpty {
                    phone.engine.handleNetworkChange()
                    phone.refreshRegistration()
                }
            case .background:
                BackgroundKeepAlive.shared.resumeIfNeeded()
            default:
                break
            }
        }
    }
}
