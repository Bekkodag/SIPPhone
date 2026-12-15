// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// Synthesised tones, so the app ships no third-party audio assets:
//   * DTMF feedback when pressing keypad buttons in a call (MicroSIP: localDTMF)
//   * ringtone on macOS (on iOS CallKit plays the system ringtone)

import Foundation
import AVFoundation
import UserNotifications

enum ToneSynth {
    /// Builds a 16-bit mono WAV from a list of (frequencies, duration) segments.
    static func wav(segments: [(freqs: [Double], seconds: Double)], sampleRate: Double = 16000, volume: Double = 0.35) -> Data {
        var samples: [Int16] = []
        for seg in segments {
            let n = Int(seg.seconds * sampleRate)
            for i in 0..<n {
                let t = Double(i) / sampleRate
                var v = 0.0
                for f in seg.freqs { v += sin(2 * .pi * f * t) }
                if !seg.freqs.isEmpty { v /= Double(seg.freqs.count) }
                // 5 ms fade in/out to avoid clicks
                let fade = min(1.0, Double(min(i, n - i)) / (0.005 * sampleRate))
                samples.append(Int16(max(-1, min(1, v * volume * fade)) * Double(Int16.max)))
            }
        }
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let dataSize = UInt32(samples.count * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + dataSize); d.append("WAVE".data(using: .ascii)!)
        d.append("fmt ".data(using: .ascii)!); u32(16); u16(1); u16(1); u32(UInt32(sampleRate)); u32(UInt32(sampleRate) * 2); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(dataSize)
        samples.withUnsafeBufferPointer { d.append(Data(buffer: $0)) }
        return d
    }

    static let dtmf: [Character: [Double]] = [
        "1": [697, 1209], "2": [697, 1336], "3": [697, 1477], "A": [697, 1633],
        "4": [770, 1209], "5": [770, 1336], "6": [770, 1477], "B": [770, 1633],
        "7": [852, 1209], "8": [852, 1336], "9": [852, 1477], "C": [852, 1633],
        "*": [941, 1209], "0": [941, 1336], "#": [941, 1477], "D": [941, 1633],
    ]
}

@MainActor
final class DTMFTonePlayer {
    static let shared = DTMFTonePlayer()
    private var cache: [Character: Data] = [:]
    private var players: [AVAudioPlayer] = []

    func play(_ digits: String) {
        for ch in digits.uppercased() {
            guard let f = ToneSynth.dtmf[ch] else { continue }
            let data = cache[ch] ?? ToneSynth.wav(segments: [(f, 0.12)])
            cache[ch] = data
            if let p = try? AVAudioPlayer(data: data) {
                p.volume = 0.5
                p.play()
                players.append(p)
                if players.count > 8 { players.removeFirst() }
            }
        }
    }
}

@MainActor
final class Ringer {
    static let shared = Ringer()
    private var player: AVAudioPlayer?

    /// Classic double ring: 400+450 Hz, 0.4 s on / 0.2 s off / 0.4 s on / 2 s off.
    private lazy var ringData: Data = ToneSynth.wav(segments: [
        ([400, 450], 0.4), ([], 0.2), ([400, 450], 0.4), ([], 2.0),
    ], volume: 0.5)

    func start() {
        guard player == nil else { return }
        player = try? AVAudioPlayer(data: ringData)
        player?.numberOfLoops = -1
        player?.play()
    }

    func stop() {
        player?.stop()
        player = nil
    }
}

enum LocalNotifier {
    static func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    static func notifyMessage(from: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = from
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    static func notifyIncomingCall(id: String, from: String) {
        let c = UNMutableNotificationContent()
        c.title = String(localized: "Kiruvchi qo'ng'iroq")
        c.body = from
        c.sound = .default
        c.categoryIdentifier = "INCOMING_CALL"
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    static func notifyMissedCall(from: String) {
        let c = UNMutableNotificationContent()
        c.title = String(localized: "O'tkazib yuborilgan qo'ng'iroq")
        c.body = from
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    static func remove(id: String) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}

/// Camera permission for video calls (Info.plist: NSCameraUsageDescription).
enum CameraAccess {
    static func request() {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        }
    }
}

/// Earpiece ↔ loudspeaker (iOS). macOS has no earpiece, so it is a no-op there.
enum AudioRoute {
    static func setLoudspeaker(_ on: Bool) {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        do {
            // .videoChat is Apple's speakerphone tuning (louder, echo-cancelled for the
            // loudspeaker); .voiceChat is tuned for the earpiece / headset.
            try s.setMode(on ? .videoChat : .voiceChat)
            try s.overrideOutputAudioPort(on ? .speaker : .none)
        } catch {
            DiagLog.log("audio", "speaker override failed: \(error.localizedDescription)")
        }
        #endif
    }

    /// A headset (wired / Bluetooth / AirPods) is the current output.
    static var headsetConnected: Bool {
        #if os(iOS)
        let headsetPorts: [AVAudioSession.Port] = [.headphones, .bluetoothHFP, .bluetoothA2DP, .bluetoothLE, .headsetMic, .carAudio, .usbAudio]
        return AVAudioSession.sharedInstance().currentRoute.outputs.contains { headsetPorts.contains($0.portType) }
        #else
        return false
        #endif
    }
}
