// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: Dialer.cpp — number combo, 12-key pad, Call / Redial / Message buttons,
// DND / AA / FWD / voicemail toggles and microphone / speaker level sliders.

import SwiftUI

struct DialerView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var composing: String?
    @FocusState private var fieldFocused: Bool

    private let keys: [[(String, String)]] = [
        [("1", " "), ("2", "ABC"), ("3", "DEF")],
        [("4", "GHI"), ("5", "JKL"), ("6", "MNO")],
        [("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ")],
        [("*", ""), ("0", "+"), ("#", "")],
    ]

    var body: some View {
        GeometryReader { geo in
            let keySize = min(84, max(56, (min(geo.size.width, 420) - 96) / 3))
            ScrollView {
                VStack(spacing: 14) {
                    toggles
                    accountPicker
                    numberField
                    VStack(spacing: 12) {
                        ForEach(keys.indices, id: \.self) { r in
                            HStack(spacing: 22) {
                                ForEach(keys[r], id: \.0) { k in
                                    KeyButton(digit: k.0, letters: k.1, size: keySize) { press(k.0) } longPress: {
                                        if k.0 == "0" { phone.dialNumber.append("+") }
                                        if k.0 == "1" { phone.callVoicemail() }
                                    }
                                }
                            }
                        }
                    }
                    actionRow(keySize: keySize)
                    LevelsView().padding(.top, 4)
                }
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
        }
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Button("Yopish") { fieldFocused = false }
                Spacer()
                Button { fieldFocused = false; phone.dial() } label: { Label("Qo'ng'iroq", systemImage: "phone.fill") }
                    .tint(Theme.call)
            }
        }
        #endif
        .sheet(item: Binding(get: { composing.map { ComposeTarget(number: $0) } }, set: { composing = $0?.number })) { t in
            NavigationStack { ChatView(number: t.number) }
                #if os(macOS)
                .frame(minWidth: 380, minHeight: 480)
                #endif
        }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .dialerKey)) { n in
            if let d = n.object as? String { press(d) }
        }
        #endif
    }

    private var toggles: some View {
        HStack(spacing: 10) {
            ToggleChip(title: "DND", isOn: phone.settings.dnd, color: .red) { phone.toggleDND() }
            ToggleChip(title: "AA", isOn: phone.settings.aa, color: .green) { phone.toggleAA() }
            ToggleChip(title: "FWD", isOn: phone.settings.fwd, color: .orange) { phone.toggleFWD() }
                .disabled(phone.settings.forwardingNumber.isEmpty)
            if !phone.account.voicemailNumber.isEmpty {
                ToggleChip(title: phone.voicemailCount > 0 ? "VM \(phone.voicemailCount)" : "VM", isOn: phone.voicemailCount > 0, color: .blue) {
                    phone.callVoicemail()
                }
            }
        }
    }

    /// Shown only with more than one enabled account (MicroSIP: account menu).
    @ViewBuilder private var accountPicker: some View {
        let list = phone.enabledAccounts
        if list.count > 1 {
            Menu {
                ForEach(list) { acc in
                    Button {
                        phone.outgoingAccountId = acc.id
                    } label: {
                        if acc.id == phone.outgoingAccount.id { Label(acc.title, systemImage: "checkmark") } else { Text(acc.title) }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(Theme.color(for: phone.accountStatus[phone.outgoingAccount.id]?.state ?? .none)).frame(width: 8, height: 8)
                    Text(phone.outgoingAccount.title).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2)
                }
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(Theme.keyBackground))
            }
            .buttonStyle(.plain)
            .fixedSize()
        }
    }

    private var numberField: some View {
        HStack {
            TextField("Raqam yoki SIP manzil", text: $phone.dialNumber)
                .font(.system(size: 30, weight: .light, design: .rounded))
                .multilineTextAlignment(.center)
                .addressKeyboard()
                .focused($fieldFocused)
                .textFieldStyle(.plain)
                .submitLabel(.go)
                .onSubmit { phone.dial() }
                .minimumScaleFactor(0.5)
            if !phone.dialNumber.isEmpty {
                Button {
                    phone.dialNumber.removeLast()
                } label: { Image(systemName: "delete.left.fill").font(.title2).foregroundStyle(.secondary) }
                .buttonStyle(.plain)
                .simultaneousGesture(LongPressGesture().onEnded { _ in phone.dialNumber = "" })
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 52)
    }

    private func actionRow(keySize: CGFloat) -> some View {
        HStack(spacing: phone.settings.videoEnabled ? 14 : 22) {
            RoundButton(systemImage: "message.fill", size: keySize * 0.8) {
                if !phone.dialNumber.isEmpty { composing = phone.transformNumber(phone.dialNumber) }
            }
            .opacity(phone.settings.disableMessaging ? 0 : 1)
            .disabled(phone.settings.disableMessaging)
            if phone.settings.videoEnabled {
                RoundButton(systemImage: "video.fill", size: keySize * 0.8) { phone.dial(video: true) }
                    .help("Video qo'ng'iroq")
                    .accessibilityLabel("Video qo'ng'iroq")
            }
            Button { phone.dial() } label: {
                Image(systemName: "phone.fill").font(.system(size: keySize * 0.38))
                    .frame(width: keySize, height: keySize)
                    .background(Circle().fill(Theme.call)).foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: [])
            .accessibilityLabel("Qo'ng'iroq")
            RoundButton(systemImage: "arrow.uturn.backward", size: keySize * 0.8) { phone.redial() }
                .help("Qayta terish")
        }
        .padding(.top, 4)
    }

    private func press(_ d: String) {
        if let c = phone.currentCall, c.isConnected {
            phone.sendDTMF(d)
        } else if phone.settings.localDTMF {
            DTMFTonePlayer.shared.play(d)
        }
        phone.dialNumber.append(d)
    }
}

private struct ComposeTarget: Identifiable { let number: String; var id: String { number } }

struct KeyButton: View {
    let digit: String
    let letters: String
    var size: CGFloat = 76
    let action: () -> Void
    var longPress: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            Text(digit).font(.system(size: size * 0.4, weight: .regular, design: .rounded))
            Text(letters.isEmpty ? " " : letters).font(.system(size: size * 0.13, weight: .semibold)).foregroundStyle(.secondary)
        }
        .frame(width: size, height: size)
        .background(Circle().fill(Theme.keyBackground))
        .contentShape(Circle())
        .onTapGesture(perform: action)
        .onLongPressGesture(minimumDuration: 0.6) { longPress?() }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(digit)
    }
}

struct ToggleChip: View {
    let title: String
    let isOn: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.caption.bold()).padding(.horizontal, 12).padding(.vertical, 6)
                .background(Capsule().fill(isOn ? color : Theme.keyBackground))
                .foregroundStyle(isOn ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

/// MicroSIP: microphone / speaker sliders with mute buttons (LevelsSliderCtrl).
struct LevelsView: View {
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Button { phone.toggleMute() } label: {
                    Image(systemName: phone.micMutedGlobal ? "mic.slash.fill" : "mic.fill").frame(width: 22)
                        .foregroundStyle(phone.micMutedGlobal ? .red : .secondary)
                }.buttonStyle(.plain)
                Slider(value: $phone.micLevel, in: 0...2)
            }
            HStack {
                Button { phone.toggleSpeakerMute() } label: {
                    Image(systemName: phone.speakerMutedGlobal ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 22)
                        .foregroundStyle(phone.speakerMutedGlobal ? .red : .secondary)
                }.buttonStyle(.plain)
                Slider(value: $phone.speakerLevel, in: 0...2)
            }
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 420)
    }
}

extension Notification.Name {
    static let dialerKey = Notification.Name("sipphone.dialerKey")
}
