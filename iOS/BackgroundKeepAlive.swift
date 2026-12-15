// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// "Always connected" mode for personal installs WITHOUT a paid Apple Developer account.
//
// A free Apple ID ("Personal Team") cannot use Push Notifications, so VoIP push
// (PushKit) is unavailable. Instead the app keeps itself running in the background
// by playing inaudible audio (UIBackgroundModes = audio, mixed with other apps).
// The SIP socket stays open, an incoming INVITE arrives as usual and is reported
// to CallKit, so the phone rings on the lock screen like a normal call.
//
// Cost: somewhat higher battery use. Not acceptable for the App Store, fine for
// a personal sideloaded build. If the user force-quits the app (swipes it away)
// or iOS kills it, calls stop arriving until the app is opened again.
//
// Every call (even a missed one) hands the audio session to CallKit, which stops
// our player. It must be restarted afterwards, otherwise iOS suspends the app a
// few seconds later and later calls never arrive. A watchdog re-checks every 20 s.

import AVFoundation
import UIKit

@MainActor
final class BackgroundKeepAlive {
    static let shared = BackgroundKeepAlive()

    private var player: AVAudioPlayer?
    private(set) var enabled = false
    private var callActive = false
    private var watchdog: Timer?
    private var lastState = ""

    private lazy var silence: Data = ToneSynth.wav(segments: [([], 2.0)], sampleRate: 8000, volume: 0)

    private init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt ?? 0
            let began = AVAudioSession.InterruptionType(rawValue: raw) == .began
            let reason = (n.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt).map { " reason=\($0)" } ?? ""
            MainActor.assumeIsolated {
                DiagLog.log("audio", "interruption \(began ? "BEGAN" : "ENDED")\(reason)")
                if !began { self?.resumeIfNeeded(from: "interruption-ended") }
            }
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                DiagLog.log("audio", "media services were RESET")
                self?.player = nil
                self?.resumeIfNeeded(from: "media-reset")
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            let r = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            let out = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
            DiagLog.log("audio", "route change reason=\(r) outputs=\(out)")
        }
    }

    func setEnabled(_ on: Bool) {
        enabled = on
        DiagLog.log("keepalive", on ? "ENABLED" : "DISABLED")
        if on {
            resumeIfNeeded(from: "enable")
            startWatchdog()
        } else {
            watchdog?.invalidate(); watchdog = nil
            stop()
        }
    }

    /// CallKit owns the audio session during a call; pause around it.
    func callStarted() {
        guard !callActive else { return }
        callActive = true
        DiagLog.log("keepalive", "paused for call")
        player?.pause()
    }

    func callEnded() {
        guard callActive else { return }
        callActive = false
        DiagLog.log("keepalive", "call ended, resuming")
        // CallKit deactivates its session asynchronously: try now and again a bit later.
        for delay in [0.5, 2.0, 5.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.resumeIfNeeded(from: "after-call+\(delay)s") }
        }
    }

    func resumeIfNeeded(from origin: String = "") {
        guard enabled, !callActive else { return }
        let s = AVAudioSession.sharedInstance()
        do {
            if s.category != .playback || !s.categoryOptions.contains(.mixWithOthers) {
                try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try s.setActive(true)
        } catch {
            DiagLog.log("keepalive", "audio session activate FAILED (\(origin)): \(error.localizedDescription)")
        }
        if player == nil {
            player = try? AVAudioPlayer(data: silence)
            player?.numberOfLoops = -1
            player?.volume = 0
        }
        if player?.isPlaying != true {
            let ok = player?.play() ?? false
            DiagLog.log("keepalive", "player start (\(origin)) -> \(ok ? "playing" : "FAILED")")
        }
    }

    private func startWatchdog() {
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    /// Runs only while the app is alive, so the log also shows when iOS suspended it
    /// (the heartbeat lines simply stop).
    private func tick() {
        let playing = player?.isPlaying == true
        let app = UIApplication.shared.applicationState
        let appState = app == .active ? "active" : (app == .background ? "background" : "inactive")
        let phone = PhoneManager.shared
        let state = "app=\(appState) player=\(playing ? "on" : "OFF") call=\(callActive) reg=\(phone.registration.rawValue) bgTime=\(Int(min(UIApplication.shared.backgroundTimeRemaining, 99999)))"
        // Log every 5 minutes, or immediately when something changed.
        let minute = Calendar.current.component(.minute, from: Date())
        if state != lastState || (minute % 5 == 0 && Calendar.current.component(.second, from: Date()) < 20) {
            DiagLog.log("heartbeat", state)
            lastState = state
        }
        if enabled && !callActive && !playing && phone.calls.isEmpty {
            resumeIfNeeded(from: "watchdog")
        }
    }

    private func stop() {
        player?.stop()
        player = nil
    }
}
