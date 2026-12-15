// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP's main window: a tab control (Dialer | Calls | Contacts), a status bar
// with the registration state, and a separate call / messages window. Here the
// same structure is one SwiftUI tree shared verbatim by iOS and macOS.

import SwiftUI

enum MainTab: Hashable { case dialer, calls, contacts, messages, settings }

struct RootView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var tab: MainTab = .dialer
    @State private var showCall = true

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
            StatusBarView()
            TabView(selection: $tab) {
                DialerView()
                    .tabItem { Label("Terish", systemImage: "circle.grid.3x3.fill") }
                    .tag(MainTab.dialer)
                CallsView()
                    .tabItem { Label("Qo'ng'iroqlar", systemImage: "clock.fill") }
                    .tag(MainTab.calls)
                ContactsView()
                    .tabItem { Label("Kontaktlar", systemImage: "person.crop.circle.fill") }
                    .tag(MainTab.contacts)
                if !phone.settings.disableMessaging {
                    MessagesView()
                        .tabItem { Label("Xabarlar", systemImage: "bubble.left.and.bubble.right.fill") }
                        .badge(phone.unreadMessages.count)
                        .tag(MainTab.messages)
                }
                SettingsRootView()
                    .tabItem { Label("Sozlamalar", systemImage: "gearshape.fill") }
                    .tag(MainTab.settings)
            }
            }

            if !phone.calls.isEmpty && showCall {
                CallView(minimize: { showCall = false })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .zIndex(1)
            }
        }
        .overlay(alignment: .top) {
            if !phone.calls.isEmpty && !showCall {
                ReturnToCallBar { withAnimation { showCall = true } }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: phone.calls.isEmpty)
        .onChange(of: phone.calls.count) { count in
            if count > 0 { showCall = true }
        }
        .alert("Xato", isPresented: Binding(get: { phone.lastError != nil }, set: { if !$0 { phone.lastError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(phone.lastError ?? "") }
    }
}

/// MicroSIP status bar: coloured icon + account / registration text.
struct StatusBarView: View {
    @EnvironmentObject var phone: PhoneManager

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(phone.accounts) { acc in
                    let st = phone.accountStatus[acc.id]
                    Text(verbatim: "\(acc.title): \(acc.enabled ? (st?.text ?? "") : String(localized: "O'chirilgan"))")
                }
                if phone.accounts.isEmpty { Text("Hisob yo'q") }
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(Theme.color(for: phone.registration)).frame(width: 9, height: 9)
                    Text(phone.registrationText).font(.footnote).lineLimit(1)
                }
                .foregroundStyle(.primary)
            }
            .buttonStyle(.plain)
            .fixedSize(horizontal: false, vertical: true)
            Spacer()
            if phone.settings.dnd { Badge(text: "DND", color: .red) }
            if phone.settings.aa { Badge(text: "AA", color: .green) }
            if phone.settings.fwd { Badge(text: "FWD", color: .orange) }
            if phone.voicemailCount > 0 {
                Label("\(phone.voicemailCount)", systemImage: "recordingtape").font(.footnote).foregroundStyle(.orange)
            }
            Button { phone.refreshRegistration() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Qayta ro'yxatdan o'tish")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(.bar)
    }
}

struct Badge: View {
    let text: String
    let color: Color
    var body: some View {
        Text(text).font(.caption2.bold()).padding(.horizontal, 5).padding(.vertical, 2)
            .background(color.opacity(0.18), in: Capsule()).foregroundStyle(color)
    }
}

struct ReturnToCallBar: View {
    @EnvironmentObject var phone: PhoneManager
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: "phone.fill")
                Text(phone.currentCall?.displayName ?? "")
                Spacer()
                if let c = phone.currentCall, let at = c.connectedAt {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(formatDuration(Int(ctx.date.timeIntervalSince(at)))).monospacedDigit()
                    }
                } else {
                    Text(phone.currentCall?.stateText ?? "")
                }
            }
            .font(.callout.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Theme.call)
        }
        .buttonStyle(.plain)
    }
}
