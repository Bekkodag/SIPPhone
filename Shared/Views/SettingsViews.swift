// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: AccountDlg.cpp (account), SettingsDlg.cpp (settings),
// FeatureCodesDlg.cpp (feature codes), AAOptionsDlg.cpp (auto answer).

import SwiftUI

struct SettingsRootView: View {
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(phone.accounts) { acc in
                        NavigationLink { AccountView(existing: acc) } label: { AccountRow(account: acc) }
                            .swipeActions {
                                Button(role: .destructive) { phone.deleteAccount(acc.id) } label: { Label("O'chirish", systemImage: "trash") }
                                if acc.id != phone.account.id {
                                    Button { phone.setDefaultAccount(acc.id) } label: { Label("Asosiy", systemImage: "star") }.tint(.yellow)
                                }
                            }
                            .contextMenu {
                                if acc.id != phone.account.id {
                                    Button { phone.setDefaultAccount(acc.id) } label: { Label("Asosiy hisob qilish", systemImage: "star") }
                                }
                                Button { phone.setAccountEnabled(acc.id, !acc.enabled) } label: {
                                    Label(acc.enabled ? LocalizedStringKey("O'chirish (vaqtincha)") : LocalizedStringKey("Yoqish"), systemImage: acc.enabled ? "pause.circle" : "play.circle")
                                }
                                Button(role: .destructive) { phone.deleteAccount(acc.id) } label: { Label("Hisobni o'chirish", systemImage: "trash") }
                            }
                    }
                    .onMove { phone.moveAccounts(from: $0, to: $1) }
                    NavigationLink { AccountView(existing: nil) } label: {
                        Label("Hisob qo'shish", systemImage: "plus.circle.fill")
                    }
                } header: {
                    Text("SIP hisoblar")
                } footer: {
                    if phone.accounts.count > 1 {
                        Text("Barcha yoqilgan hisoblar bir vaqtda ulanadi va qo'ng'iroq qabul qiladi. ⭐ — chiquvchi qo'ng'iroqlar uchun asosiy hisob (terish ekranida boshqasini tanlash mumkin).")
                    }
                }
                Section {
                    NavigationLink { CallHandlingView() } label: { Label("Qo'ng'iroqlarni boshqarish", systemImage: "phone.badge.waveform") }
                    NavigationLink { AudioSettingsView() } label: { Label("Audio va kodeklar", systemImage: "waveform") }
                    NavigationLink { NetworkSettingsView() } label: { Label("Tarmoq", systemImage: "network") }
                    NavigationLink { FeatureCodesView() } label: { Label("Xizmat kodlari", systemImage: "number") }
                }
                Section {
                    NavigationLink { DiagnosticsView() } label: { Label("Diagnostika (loglar)", systemImage: "stethoscope") }
                    NavigationLink { AboutView() } label: { Label("Dastur haqida", systemImage: "info.circle") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Sozlamalar")
        }
    }
}

struct AccountRow: View {
    @EnvironmentObject var phone: PhoneManager
    let account: SIPAccount

    var body: some View {
        let st = phone.accountStatus[account.id]
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                Avatar(text: String(account.title.prefix(1)).uppercased(), size: 40)
                Circle().fill(account.enabled ? Theme.color(for: st?.state ?? .none) : .gray)
                    .frame(width: 12, height: 12).overlay(Circle().stroke(.background, lineWidth: 2))
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(account.title).font(.headline).lineLimit(1)
                    if account.id == phone.account.id && phone.accounts.count > 1 {
                        Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow)
                    }
                }
                if !account.label.isEmpty || !account.displayName.isEmpty {
                    Text(account.address).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(account.enabled ? (st?.text ?? "") : String(localized: "O'chirilgan")).font(.caption)
                    .foregroundStyle(account.enabled ? Theme.color(for: st?.state ?? .none) : .secondary).lineLimit(2)
            }
        }
    }
}

struct AccountView: View {
    @EnvironmentObject var phone: PhoneManager
    @Environment(\.dismiss) private var dismiss
    /// nil = new account
    let existing: SIPAccount?
    @State private var a = SIPAccount()
    @State private var loaded = false
    @State private var showPassword = false
    @State private var makeDefault = false
    @State private var amiResult = ""

    var body: some View {
        Form {
            Section("Hisob") {
                TextField("Nom (label)", text: $a.label)
                TextField("SIP server", text: $a.server).plainTextInput()
                TextField("SIP proxy", text: $a.proxy).plainTextInput()
                TextField("Foydalanuvchi (username)", text: $a.username).plainTextInput()
                TextField("Domen", text: $a.domain).plainTextInput()
                TextField("Login (Auth ID)", text: $a.authID).plainTextInput()
                HStack {
                    if showPassword { TextField("Parol", text: $a.password).plainTextInput() } else { SecureField("Parol", text: $a.password) }
                    Button { showPassword.toggle() } label: { Image(systemName: showPassword ? "eye.slash" : "eye") }.buttonStyle(.borderless)
                }
                TextField("Ko'rinadigan ism", text: $a.displayName)
                TextField("Ovozli pochta raqami", text: $a.voicemailNumber).phoneKeyboard()
                TextField("Terish prefiksi", text: $a.dialingPrefix).phoneKeyboard()
            }
            Section {
                Toggle("PBX'dan raqamlarni olish (AMI)", isOn: $a.amiEnabled)
                if a.amiEnabled {
                    TextField("AMI host", text: $a.amiHost, prompt: Text(a.amiEffectiveHost.isEmpty ? "pbx.example.uz" : a.amiEffectiveHost)).plainTextInput()
                    NumberField(title: "AMI port", value: $a.amiPort, range: 1...65535)
                    TextField("AMI login", text: $a.amiUser).plainTextInput()
                    SecureField("AMI parol", text: $a.amiSecret)
                    Button {
                        amiResult = String(localized: "Tekshirilmoqda…")
                        phone.fetchPbx(a) { r in
                            switch r {
                            case .success(let n):
                                amiResult = String(localized: "✓ \(n) ta raqam topildi")
                                phone.saveAmiSettings(from: a)
                            case .failure(let e): amiResult = "✗ " + e.localizedDescription
                            }
                        }
                    } label: { Label("Tekshirish", systemImage: "checkmark.circle") }
                    .disabled(a.amiUser.isEmpty || a.amiSecret.isEmpty)
                    if !amiResult.isEmpty { Text(amiResult).font(.caption).foregroundStyle(.secondary) }
                }
            } header: { Text("PBX ma'lumotnomasi") } footer: {
                Text("FreePBX: Settings → Asterisk Manager Users → yangi foydalanuvchi; Read va Write: system, reporting; Permit: faqat sizning tarmog'ingiz. Parol telefonda Keychain'da saqlanadi.")
            }
            Section("Ulanish") {
                Picker("Transport", selection: $a.transport) {
                    Text("UDP").tag("udp"); Text("TCP").tag("tcp"); Text("TLS").tag("tls")
                }
                Picker("Media shifrlash (SRTP)", selection: $a.srtp) {
                    Text("O'chiq").tag(""); Text("Ixtiyoriy").tag("optional"); Text("Majburiy").tag("mandatory")
                }
                NumberField(title: "Port", value: $a.port, placeholder: "standart (5060)", range: 0...65535)
                TextField("Ommaviy manzil (public address)", text: $a.publicAddr).plainTextInput()
                NumberField(title: "Ro'yxatdan o'tish (s)", value: $a.registerRefresh, range: 60...86400)
                NumberField(title: "Keep-alive (s)", value: $a.keepAlive, placeholder: "0 = o'chiq", range: 0...3600)
                Toggle("Holatni e'lon qilish (PUBLISH)", isOn: $a.publish)
                Toggle("ICE", isOn: $a.ice)
                Toggle("IP qayta yozish (NAT)", isOn: $a.allowRewrite)
                Toggle("Session timer o'chirilsin", isOn: $a.disableSessionTimer)
            }
            #if os(iOS)
            Section {
                Picker("Push usuli", selection: $a.pushMode) {
                    ForEach(SIPAccount.PushMode.allCases) { Text($0.title).tag($0) }
                }
                if let t = phone.voipPushToken {
                    Text(t).font(.caption2.monospaced()).textSelection(.enabled).lineLimit(2)
                } else {
                    Text("VoIP push token hali olinmagan").font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Qulflangan ekranda qo'ng'iroq (VoIP push)") } footer: {
                Text("Telefon qulflangan yoki ilova yopiq bo'lganda qo'ng'iroq kelishi uchun SIP server APNs VoIP push yuborishi kerak. docs/PUSH_SERVER.md ga qarang.")
            }
            #endif
            Section {
                Toggle("Hisob yoqilgan", isOn: $a.enabled)
                if phone.accounts.count > 1 || existing == nil && !phone.accounts.isEmpty {
                    Toggle("Asosiy hisob (chiquvchi qo'ng'iroqlar)", isOn: $makeDefault)
                }
            }
            Section {
                Button("Saqlash va ulanish") {
                    phone.saveAccount(a)
                    if makeDefault { phone.setDefaultAccount(a.id) }
                    dismiss()
                }
                .disabled(a.username.isEmpty || (a.server.isEmpty && a.domain.isEmpty))
                if existing != nil {
                    Button("Hisobni o'chirish", role: .destructive) { phone.deleteAccount(a.id); dismiss() }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(existing == nil ? LocalizedStringKey("Yangi hisob") : LocalizedStringKey("SIP hisob"))
        .onAppear {
            if !loaded {
                a = existing ?? SIPAccount()
                makeDefault = existing.map { $0.id == phone.account.id } ?? phone.accounts.isEmpty
                loaded = true
            }
        }
    }
}

struct CallHandlingView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var s = AppSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section("Bezovta qilmang (DND)") {
                Picker("Kiruvchi qo'ng'iroqlarni rad etish", selection: $s.denyIncoming) {
                    ForEach(RuleMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("DND yoqilgan", isOn: $s.dnd)
            }
            Section("Avtomatik javob (AA)") {
                Picker("Rejim", selection: $s.autoAnswer) { ForEach(RuleMode.allCases) { Text($0.title).tag($0) } }
                Toggle("AA yoqilgan", isOn: $s.aa)
                NumberField(title: "Kechikish (s)", value: $s.autoAnswerDelay, range: 0...600)
            }
            Section("Yo'naltirish (FWD)") {
                Picker("Rejim", selection: $s.forwarding) { ForEach(RuleMode.allCases) { Text($0.title).tag($0) } }
                TextField("Yo'naltirish raqami", text: $s.forwardingNumber).phoneKeyboard()
                NumberField(title: "Kechikish (s)", value: $s.forwardingDelay, range: 0...600)
                Toggle("FWD yoqilgan", isOn: $s.fwd)
            }
            Section("Umumiy") {
                Toggle("Qo'ng'iroq kutish (call waiting)", isOn: $s.callWaiting)
                Stepper("Bir vaqtda maks. qo'ng'iroq: \(s.maxConcurrentCalls)", value: $s.maxConcurrentCalls, in: 1...8)
                NumberField(title: "Avto tugatish (s)", value: $s.autoHangUpTime, placeholder: "0 = o'chiq", range: 0...86400)
                Toggle("Qo'ng'iroqlarni avtomatik yozish", isOn: $s.autoRecording)
                Toggle("Yozish tugmasi", isOn: $s.recordingButton)
                Toggle("Xabarlarni o'chirish", isOn: $s.disableMessaging)
                Toggle("Telefon kontaktlarini ko'rsatish", isOn: $s.showPhoneContacts)
                #if os(macOS)
                Toggle("Kiruvchi qo'ng'iroqda oynani oldinga chiqarish", isOn: $s.bringToFrontOnIncoming)
                #endif
            }
            #if os(iOS)
            Section {
                Toggle("Fonda doimiy ulanish", isOn: $s.backgroundKeepAlive)
            } header: { Text("Qulflangan ekranda qo'ng'iroq") } footer: {
                Text("Pullik Apple Developer hisobisiz (push yo'q) qo'ng'iroqlar telefon qulflanganda ham kelishi uchun ilova fonda ishlab turadi. Batareya biroz ko'proq sarflanadi. Ilovani ilovalar ro'yxatidan surib yopsangiz, qo'ng'iroq kelmaydi.")
            }
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle("Qo'ng'iroqlar")
        .onAppear { if !loaded { s = phone.settings; loaded = true } }
        .onDisappear { phone.saveSettings(s, restart: false) }
        .onChange(of: s.backgroundKeepAlive) { _ in phone.saveSettings(s, restart: false) }
    }
}

struct AudioSettingsView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var s = AppSettings()
    @State private var loaded = false
    @State private var available: [String] = []

    var body: some View {
        Form {
            Section {
                ForEach(s.audioCodecs, id: \.self) { c in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                        Text(c)
                        Spacer()
                        Button { move(c, -1) } label: { Image(systemName: "chevron.up") }.buttonStyle(.borderless)
                        Button { move(c, 1) } label: { Image(systemName: "chevron.down") }.buttonStyle(.borderless)
                        Button { s.audioCodecs.removeAll { $0 == c } } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.red) }.buttonStyle(.borderless)
                    }
                }
            } header: { Text("Yoqilgan kodeklar (ustuvorlik tartibida)") }
            let disabled = available.filter { !s.audioCodecs.contains($0) }
            if !disabled.isEmpty {
                Section("O'chirilgan kodeklar") {
                    ForEach(disabled, id: \.self) { c in
                        HStack {
                            Text(c).foregroundStyle(.secondary)
                            Spacer()
                            Button { s.audioCodecs.append(c) } label: { Image(systemName: "plus.circle.fill").foregroundStyle(.green) }.buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Video") {
                Toggle("Video qo'ng'iroqlar", isOn: $s.videoEnabled)
                Toggle("Video qo'ng'iroqqa kamera bilan javob berish", isOn: $s.answerWithVideo).disabled(!s.videoEnabled)
                Toggle("HD video (1280×720)", isOn: $s.videoHD).disabled(!s.videoEnabled)
                NavigationLink { CameraTestView() } label: { Label("Kamerani tekshirish", systemImage: "person.crop.square.badge.camera") }
                    .disabled(!s.videoEnabled)
                NumberField(title: "Video bitreyt (kbit/s)", value: $s.videoBitrate, range: 128...6000).disabled(!s.videoEnabled)
            }
            Section("Ishlov berish") {
                Toggle("Echo cancellation", isOn: $s.echoCanceller)
                Toggle("VAD (sukunatni aniqlash)", isOn: $s.vad)
                Picker("DTMF usuli", selection: $s.dtmfMethod) { ForEach(DTMFMethod.allCases) { Text($0.title).tag($0) } }
                Toggle("Tugma bosilganda DTMF tovushi", isOn: $s.localDTMF)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Audio")
        .onAppear {
            if !loaded { s = phone.settings; loaded = true }
            phone.engine.availableAudioCodecs { list in available = list.map { $0.codecId } }
        }
        .onDisappear { phone.saveSettings(s, restart: true) }
    }

    private func move(_ c: String, _ d: Int) {
        guard let i = s.audioCodecs.firstIndex(of: c) else { return }
        let j = i + d
        guard j >= 0, j < s.audioCodecs.count else { return }
        s.audioCodecs.swapAt(i, j)
    }
}

struct NetworkSettingsView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var s = AppSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section("NAT") {
                Toggle("STUN", isOn: $s.enableSTUN)
                TextField("STUN serverlar (vergul bilan)", text: $s.stun).plainTextInput()
                Toggle("rport", isOn: $s.rport)
            }
            Section("DNS") {
                Toggle("DNS SRV", isOn: $s.dnsSrv)
                TextField("Nameserverlar", text: $s.dnsSrvNs).plainTextInput()
            }
            Section("Portlar") {
                NumberField(title: "SIP manba porti", value: $s.sourcePort, placeholder: "avto (5060)", range: 0...65535)
                NumberField(title: "RTP port min", value: $s.rtpPortMin, placeholder: "avto", range: 0...65535)
                NumberField(title: "RTP port max", value: $s.rtpPortMax, placeholder: "avto", range: 0...65535)
            }
            Section("Boshqa") {
                TextField("User-Agent", text: $s.userAgent).plainTextInput()
                Toggle("SIP log yozish", isOn: $s.enableLog)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Tarmoq")
        .onAppear { if !loaded { s = phone.settings; loaded = true } }
        .onDisappear { phone.saveSettings(s, restart: true) }
    }
}

struct FeatureCodesView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var s = AppSettings()
    @State private var loaded = false
    @State private var pickup = ""

    var body: some View {
        Form {
            Section(footer: Text("Masalan Asterisk uchun: pickup **, blind transfer ##, attended transfer *2")) {
                TextField("Call pickup", text: $s.featureCodeCP)
                TextField("Blind transfer (DTMF)", text: $s.featureCodeBT)
                TextField("Attended transfer (DTMF)", text: $s.featureCodeAT)
            }
            Section("Qo'ng'iroqni ilib olish") {
                TextField("Ichki raqam", text: $pickup).phoneKeyboard()
                Button("Pickup") { phone.callPickup(pickup) }.disabled(pickup.isEmpty)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Xizmat kodlari")
        .onAppear { if !loaded { s = phone.settings; loaded = true } }
        .onDisappear { phone.saveSettings(s, restart: false) }
    }
}

struct AboutView: View {
    static let authorURL = URL(string: "https://github.com/Bekkodag")!
    static let repoURL = URL(string: "https://github.com/Bekkodag/SIPPhone")!
    static let issuesURL = URL(string: "https://github.com/Bekkodag/SIPPhone/issues")!

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: "phone.circle.fill").font(.system(size: 48)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: "SIP-phone").font(.title2.bold())
                        Text("Versiya \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · PJSIP 2.18")
                            .foregroundStyle(.secondary)
                    }
                }
                Text("macOS va iOS uchun ochiq kodli SIP softfon.")
            }
            Section("Muallif") {
                Text(verbatim: "Bek")
                Link(destination: Self.authorURL) { Label("GitHub: @Bekkodag", systemImage: "person.crop.circle") }
                Link(destination: Self.repoURL) { Label("Manba kodi", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: Self.issuesURL) { Label("Xato yoki taklif yuborish", systemImage: "exclamationmark.bubble") }
            }
            Section("Litsenziya") {
                Text("GNU General Public License v2 (yoki undan keyingi). MicroSIP g'oyalari asosida yozilgan; PJSIP (© Teluu Inc.) va Opus kutubxonalaridan foydalanadi.")
                    .font(.callout)
                Link("GPL v2 matni", destination: URL(string: "https://www.gnu.org/licenses/old-licenses/gpl-2.0.html")!)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Dastur haqida")
    }
}

/// Shows the diagnostic log and lets the user share it (e.g. send it to a developer).
struct DiagnosticsView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var text = ""
    @State private var files: [URL] = []

    var body: some View {
        List {
            Section {
                Toggle("SIP (PJSIP) batafsil log", isOn: Binding(get: { phone.settings.enableLog }, set: { v in
                    var s = phone.settings; s.enableLog = v; phone.saveSettings(s, restart: true)
                }))
                ForEach(files, id: \.self) { f in
                    ShareLink(item: f) { Label(f.lastPathComponent, systemImage: "square.and.arrow.up") }
                }
            } footer: {
                Text("Loglar oxirgi 7 kun saqlanadi. iPhone'da: Fayllar → Mening iPhone'imda → SIP-phone → Logs.")
            }
            Section("Oxirgi yozuvlar") {
                Text(text.isEmpty ? String(localized: "Log bo'sh") : text)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Diagnostika")
        .toolbar { ToolbarItem { Button { reload() } label: { Image(systemName: "arrow.clockwise") } } }
        .onAppear(perform: reload)
    }

    private func reload() {
        files = DiagLog.allLogFiles()
        text = DiagLog.tail(lines: 200)
    }
}

/// A number typed by hand (ports, seconds). 0 shows the placeholder.
struct NumberField: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    var placeholder: LocalizedStringKey? = nil
    var range: ClosedRange<Int> = 0...Int.max
    @State private var text = ""

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField(placeholder ?? "0", text: $text)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 160)
                #if os(iOS)
                .keyboardType(.numberPad)
                #endif
                .onChange(of: text) { t in
                    let digits = t.filter(\.isNumber)
                    if digits != t { text = digits; return }
                    let v = Int(digits) ?? 0
                    value = min(max(v, range.lowerBound), range.upperBound)
                }
        }
        .onAppear { text = value == 0 && placeholder != nil ? "" : String(value) }
    }
}
