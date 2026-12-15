// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: RinginDlg (incoming popup: Answer / Decline / Transfer) and the call
// tabs of MessagesDlg (Hold / Transfer / Conference / Record / End, DTMF keypad).
// On iOS the lock-screen UI is CallKit's; this screen is shown when the app is open.

import SwiftUI

struct CallView: View {
    @EnvironmentObject var phone: PhoneManager
    var minimize: () -> Void
    @State private var showKeypad = false
    @State private var transferTarget: ActiveCall?
    @State private var dtmfEntered = ""
    /// Video calls: tap the video to hide / show the controls.
    @State private var videoControlsVisible = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.10, green: 0.13, blue: 0.20), Color(red: 0.03, green: 0.04, blue: 0.07)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if let call = phone.currentCall {
                let showVideo = call.hasVideo && !call.isRinging && !showKeypad && call.state != .disconnected
                // Outgoing video call still ringing: show ourselves full screen.
                let showSelf = !call.incoming && call.wantsVideo && !call.hasVideo && !call.keepCameraOff && call.state != .disconnected && !showKeypad
                if showSelf {
                    CallVideoView(callId: call.id, preview: true, revision: call.videoRevision)
                        .ignoresSafeArea()
                        .opacity(0.9)
                    Color.black.opacity(0.25).ignoresSafeArea().allowsHitTesting(false)
                }
                if showVideo {
                    CallVideoView(callId: call.id, preview: false, revision: call.videoRevision)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { videoControlsVisible.toggle() } }
                    if videoControlsVisible {
                        LinearGradient(colors: [.black.opacity(0.5), .clear, .clear, .clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom)
                            .ignoresSafeArea()
                            .allowsHitTesting(false)
                    }
                }
                if showVideo && call.videoTransmitting {
                    CallVideoView(callId: call.id, preview: true, revision: call.videoRevision)
                        .frame(width: pipSize.width, height: pipSize.height)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.35), lineWidth: 1))
                        .padding(.top, videoControlsVisible ? 60 : 16).padding(.trailing, 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if showVideo && !videoControlsVisible {
                    EmptyView()
                } else {
                VStack(spacing: 0) {
                    topBar
                    if phone.calls.count > 1 { linesBar }
                    if showVideo {
                        compactHeader(call).padding(.top, 4)
                        Spacer()
                        videoControls(call)
                        Spacer(minLength: 8)
                    } else {
                        Spacer(minLength: 12)
                        header(call)
                        Spacer(minLength: 12)
                    }
                    if showVideo {
                        EmptyView()
                    } else if call.isRinging {
                        incomingControls(call)
                    } else if showKeypad {
                        keypad(call)
                    } else {
                        controls(call)
                    }
                    if !showVideo { Spacer(minLength: 20) }
                }
                .padding(.bottom, showVideo ? 8 : 24)
                .foregroundStyle(.white)
                .frame(maxWidth: 520)
                .transition(.opacity)
                }
            }
        }
        .sheet(item: $transferTarget) { call in
            TransferSheet(call: call)
                #if os(macOS)
                .frame(minWidth: 360, minHeight: 420)
                #endif
        }
    }

    private var topBar: some View {
        HStack {
            Button(action: minimize) { Image(systemName: "chevron.down").font(.title3.weight(.semibold)) }
                .buttonStyle(.plain).padding()
                .help("Kichraytirish")
            Spacer()
        }
    }

    /// MicroSIP shows each line as a tab in the call window.
    private var linesBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(phone.calls) { c in
                    Button { phone.selectedCallId = c.id } label: {
                        HStack(spacing: 6) {
                            Image(systemName: c.onHold ? "pause.circle.fill" : (c.isRinging ? "phone.arrow.down.left.fill" : "phone.fill"))
                            Text(c.displayName).lineLimit(1)
                        }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(c.id == phone.currentCall?.id ? Color.white.opacity(0.3) : Color.white.opacity(0.1)))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal)
        }
    }

    /// Name and timer over the remote video.
    private func compactHeader(_ call: ActiveCall) -> some View {
        VStack(spacing: 4) {
            Text(call.displayName).font(.title3.weight(.semibold)).lineLimit(1)
            if let at = call.connectedAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(formatDuration(Int(ctx.date.timeIntervalSince(at)))).monospacedDigit()
                }.font(.callout).foregroundStyle(.white.opacity(0.85))
            }
        }
        .shadow(radius: 4)
    }

    private func header(_ call: ActiveCall) -> some View {
        VStack(spacing: 10) {
            Avatar(text: initials(call.displayName), size: 96)
            Text(call.displayName).font(.system(size: 30, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
            if !call.name.isEmpty { Text(call.number).font(.callout).foregroundStyle(.white.opacity(0.7)) }
            if phone.accounts.count > 1 && !call.accountId.isEmpty {
                Label(phone.accountTitle(call.accountId), systemImage: call.incoming ? "arrow.down.right" : "arrow.up.right")
                    .font(.caption).padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.12)))
            }
            HStack(spacing: 6) {
                if call.secure { Image(systemName: "lock.fill").font(.caption) }
                if call.recording { Circle().fill(.red).frame(width: 8, height: 8) }
                if let at = call.connectedAt, call.state != .disconnected {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(call.onHold ? String(localized: "Kutishda · \(formatDuration(Int(ctx.date.timeIntervalSince(at))))") : formatDuration(Int(ctx.date.timeIntervalSince(at))))
                            .monospacedDigit()
                    }
                } else {
                    Text(call.stateText)
                }
            }
            .font(.callout).foregroundStyle(.white.opacity(0.8))
            if !call.codec.isEmpty && call.isConnected {
                Text(call.codec).font(.caption2).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.horizontal)
    }

    private func incomingControls(_ call: ActiveCall) -> some View {
        VStack(spacing: 28) {
            HStack(spacing: 40) {
                RoundButton(systemImage: "arrowshape.turn.up.right.fill", title: "O'tkazish", tint: .white.opacity(0.15), foreground: .white, size: 56) {
                    transferTarget = call
                }
                if !phone.settings.disableMessaging {
                    RoundButton(systemImage: "message.fill", title: "Xabar", tint: .white.opacity(0.15), foreground: .white, size: 56) {
                        phone.sendMessage(String(localized: "Hozir gaplasha olmayman, keyinroq qo'ng'iroq qilaman."), to: call.number)
                        phone.hangup(call)
                    }
                }
            }
            if call.remoteOfferedVideo {
                Label("Video qo'ng'iroq", systemImage: "video.fill").font(.callout.weight(.medium))
                HStack(spacing: 36) {
                    bigButton(systemImage: "phone.down.fill", color: Theme.end, title: "Rad etish") { phone.hangup(call) }
                        .keyboardShortcut(.escape, modifiers: [])
                    bigButton(systemImage: "phone.fill", color: Theme.call, title: "Kamerasiz") { phone.answer(call, withCamera: false) }
                    bigButton(systemImage: "video.fill", color: Theme.call, title: "Video bilan") { phone.answer(call, withCamera: true) }
                        .keyboardShortcut(.return, modifiers: [])
                }
            } else {
                HStack(spacing: 80) {
                    bigButton(systemImage: "phone.down.fill", color: Theme.end, title: "Rad etish") { phone.hangup(call) }
                        .keyboardShortcut(.escape, modifiers: [])
                    bigButton(systemImage: "phone.fill", color: Theme.call, title: "Javob berish") { phone.answer(call) }
                        .keyboardShortcut(.return, modifiers: [])
                }
            }
        }
    }

    /// Self-view box follows the camera's aspect ratio so the whole picture is visible.
    private var pipSize: CGSize {
        let v = phone.previewSize
        guard v.width > 0, v.height > 0 else { return CGSize(width: 112, height: 150) }
        return v.width > v.height ? CGSize(width: 160, height: 160 * v.height / v.width)
                                  : CGSize(width: 112, height: min(200, 112 * v.height / v.width))
    }

    /// One compact row over the video (FaceTime-like); the rest sits in the "…" menu.
    private func videoControls(_ call: ActiveCall) -> some View {
        let s: CGFloat = 52
        return HStack(spacing: 14) {
            RoundButton(systemImage: phone.micMutedGlobal ? "mic.slash.fill" : "mic.fill", tint: .black.opacity(0.35), foreground: .white,
                        size: s, active: phone.micMutedGlobal) { phone.toggleMute() }
            #if os(iOS)
            RoundButton(systemImage: "speaker.wave.3.fill", tint: .black.opacity(0.35), foreground: .white, size: s, active: phone.loudspeaker) {
                phone.toggleLoudspeaker()
            }
            #endif
            RoundButton(systemImage: call.videoTransmitting ? "video.fill" : "video.slash.fill", tint: .black.opacity(0.35), foreground: .white,
                        size: s, active: !call.videoTransmitting) { phone.toggleCamera(call) }
            RoundButton(systemImage: "arrow.triangle.2.circlepath.camera.fill", tint: .black.opacity(0.35), foreground: .white, size: s) {
                phone.switchCamera(call)
            }.disabled(!call.videoTransmitting)
            Menu {
                Button { phone.toggleHold(call) } label: { Label(call.onHold ? "Davom" : "Kutish", systemImage: "pause") }
                Button { transferTarget = call } label: { Label("O'tkazish", systemImage: "arrowshape.turn.up.right") }
                Button { showKeypad = true } label: { Label("Klaviatura", systemImage: "circle.grid.3x3") }
                if phone.settings.recordingButton {
                    Button { phone.toggleRecording(call) } label: { Label("Yozish", systemImage: "record.circle") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: s * 0.36, weight: .bold))
                    .frame(width: s, height: s).background(Circle().fill(.black.opacity(0.35))).foregroundStyle(.white)
            }
            .menuStyle(.button).buttonStyle(.plain)
            Button { phone.hangup(call) } label: {
                Image(systemName: "phone.down.fill").font(.system(size: s * 0.4, weight: .semibold))
                    .frame(width: s, height: s).background(Circle().fill(Theme.end)).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.escape, modifiers: [])
        }
        .padding(.horizontal, 8)
    }

    private func controls(_ call: ActiveCall) -> some View {
        let disabled = !call.isConnected
        return VStack(spacing: 26) {
            Grid(horizontalSpacing: 28, verticalSpacing: 22) {
                GridRow {
                    RoundButton(systemImage: phone.micMutedGlobal ? "mic.slash.fill" : "mic.fill", title: "Ovozsiz",
                                tint: .white.opacity(0.15), foreground: .white, active: phone.micMutedGlobal) { phone.toggleMute() }
                    RoundButton(systemImage: "circle.grid.3x3.fill", title: "Klaviatura", tint: .white.opacity(0.15), foreground: .white) {
                        showKeypad = true
                    }.disabled(disabled)
                    #if os(iOS)
                    RoundButton(systemImage: "speaker.wave.3.fill", title: "Karnay",
                                tint: .white.opacity(0.15), foreground: .white, active: phone.loudspeaker) { phone.toggleLoudspeaker() }
                    #else
                    RoundButton(systemImage: phone.speakerMutedGlobal ? "speaker.slash.fill" : "speaker.wave.2.fill", title: "Dinamik",
                                tint: .white.opacity(0.15), foreground: .white, active: phone.speakerMutedGlobal) { phone.toggleSpeakerMute() }
                    #endif
                }
                GridRow {
                    RoundButton(systemImage: call.onHold ? "play.fill" : "pause.fill", title: call.onHold ? "Davom" : "Kutish",
                                tint: .white.opacity(0.15), foreground: .white, active: call.onHold) { phone.toggleHold(call) }
                        .disabled(disabled)
                    RoundButton(systemImage: "arrowshape.turn.up.right.fill", title: "O'tkazish", tint: .white.opacity(0.15), foreground: .white) {
                        transferTarget = call
                    }.disabled(disabled)
                    if phone.calls.count > 1 {
                        RoundButton(systemImage: "person.3.fill", title: "Konferensiya", tint: .white.opacity(0.15), foreground: .white) {
                            phone.conference()
                        }
                    } else if phone.settings.recordingButton {
                        RoundButton(systemImage: "record.circle", title: "Yozish", tint: .white.opacity(0.15), foreground: .white, active: call.recording) {
                            phone.toggleRecording(call)
                        }.disabled(disabled)
                    } else {
                        Color.clear.frame(width: 64, height: 64)
                    }
                }
                if phone.settings.videoEnabled {
                    GridRow {
                        RoundButton(systemImage: call.videoTransmitting ? "video.fill" : "video.slash.fill", title: "Kamera",
                                    tint: .white.opacity(0.15), foreground: .white, active: call.videoTransmitting) { phone.toggleCamera(call) }
                            .disabled(disabled)
                        RoundButton(systemImage: "arrow.triangle.2.circlepath.camera.fill", title: "Almashtirish",
                                    tint: .white.opacity(0.15), foreground: .white) { phone.switchCamera(call) }
                            .disabled(disabled || !call.videoTransmitting)
                        Color.clear.frame(width: 64, height: 64)
                    }
                }
            }
            bigButton(systemImage: "phone.down.fill", color: Theme.end, title: nil) { phone.hangup(call) }
                .keyboardShortcut(.escape, modifiers: [])
        }
    }

    private func keypad(_ call: ActiveCall) -> some View {
        let keys = [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"], ["*", "0", "#"]]
        return VStack(spacing: 14) {
            Text(dtmfEntered.isEmpty ? " " : dtmfEntered).font(.title2.monospacedDigit()).lineLimit(1)
            ForEach(keys, id: \.self) { row in
                HStack(spacing: 22) {
                    ForEach(row, id: \.self) { k in
                        Button { dtmfEntered.append(k); phone.sendDTMF(k) } label: {
                            Text(k).font(.system(size: 30, design: .rounded)).frame(width: 70, height: 70)
                                .background(Circle().fill(.white.opacity(0.15)))
                        }.buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 60) {
                Button("Yopish") { showKeypad = false; dtmfEntered = "" }.buttonStyle(.plain)
                bigButton(systemImage: "phone.down.fill", color: Theme.end, title: nil) { phone.hangup(call) }
                Color.clear.frame(width: 50)
            }
        }
    }

    private func bigButton(systemImage: String, color: Color, title: LocalizedStringKey?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: systemImage).font(.system(size: 30, weight: .semibold))
                    .frame(width: 74, height: 74).background(Circle().fill(color)).foregroundStyle(.white)
                if let title { Text(title).font(.caption).foregroundStyle(.white.opacity(0.85)) }
            }
        }.buttonStyle(.plain)
    }

    private func initials(_ s: String) -> String {
        let parts = s.split(separator: " ").prefix(2).compactMap { $0.first }.map(String.init).joined()
        return parts.isEmpty ? "#" : parts.uppercased()
    }
}

/// MicroSIP: Transfer.cpp — blind transfer to a number or contact, or attended
/// transfer to another active line.
struct TransferSheet: View {
    @EnvironmentObject var phone: PhoneManager
    @Environment(\.dismiss) private var dismiss
    let call: ActiveCall
    @State private var number = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Raqamga o'tkazish") {
                    TextField("Raqam", text: $number).phoneKeyboard()
                    Button("O'tkazish") { phone.transfer(call, to: number); dismiss() }.disabled(number.isEmpty)
                }
                let others = phone.calls.filter { $0.id != call.id && $0.isConnected }
                if !others.isEmpty {
                    Section("Faol liniyaga ulash (attended)") {
                        ForEach(others) { o in
                            Button(o.displayName) { phone.attendedTransfer(call, to: o); dismiss() }
                        }
                    }
                }
                if !phone.contacts.isEmpty {
                    Section("Kontaktlar") {
                        ForEach(phone.contacts) { c in
                            Button { phone.transfer(call, to: c.number); dismiss() } label: {
                                HStack { Text(c.displayName); Spacer(); Text(c.number).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("O'tkazish")
            .inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Bekor") { dismiss() } } }
        }
    }
}
