// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: MessagesDlg.cpp — SIP MESSAGE (RFC 3428) chat, one conversation per number.

import SwiftUI

struct MessagesView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var newNumber = ""
    @State private var showNew = false
    @State private var path: [ChatTarget] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(phone.conversations, id: \.number) { conv in
                    NavigationLink(value: ChatTarget(number: conv.number)) {
                        HStack(spacing: 12) {
                            Avatar(text: String((phone.contactName(for: conv.number) ?? conv.number).prefix(1)).uppercased(), size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(phone.contactName(for: conv.number) ?? conv.number).font(.body.weight(.medium))
                                    if phone.unreadMessages.contains(conv.number) { Circle().fill(Theme.accent).frame(width: 8, height: 8) }
                                }
                                Text(conv.last.body).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(conv.last.time, style: .time).font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { phone.deleteConversation(conv.number) } label: { Label("O'chirish", systemImage: "trash") }
                    }
                    .contextMenu {
                        Button(role: .destructive) { phone.deleteConversation(conv.number) } label: { Label("O'chirish", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if phone.conversations.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Xabarlar yo'q").foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Xabarlar")
            .navigationDestination(for: ChatTarget.self) { t in ChatView(number: t.number) }
            .toolbar {
                ToolbarItem { Button { showNew = true } label: { Image(systemName: "square.and.pencil") } }
            }
            .alert("Yangi xabar", isPresented: $showNew) {
                TextField("Raqam", text: $newNumber)
                Button("Bekor", role: .cancel) { newNumber = "" }
                Button("Ochish") {
                    let n = phone.transformNumber(newNumber)
                    newNumber = ""
                    if !n.isEmpty { path.append(ChatTarget(number: n)) }
                }
            }
        }
    }
}

struct ChatView: View {
    @EnvironmentObject var phone: PhoneManager
    let number: String
    @State private var text = ""

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(phone.messages(with: number)) { m in
                            Bubble(message: m).id(m.id)
                        }
                    }.padding(12)
                }
                .onAppear {
                    phone.unreadMessages.remove(number)
                    if let last = phone.messages(with: number).last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
                .onChange(of: phone.messages.count) { _ in
                    phone.unreadMessages.remove(number)
                    if let last = phone.messages(with: number).last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            Divider()
            HStack(spacing: 8) {
                TextField("Xabar", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title) }
                    .buttonStyle(.plain).foregroundStyle(Theme.accent)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.padding(10)
        }
        .navigationTitle(phone.contactName(for: number) ?? number)
        .inlineTitle()
        .toolbar {
            ToolbarItem {
                Button { phone.dial(number) } label: { Image(systemName: "phone.fill") }
            }
        }
    }

    private func send() {
        phone.sendMessage(text, to: number)
        text = ""
    }
}

private struct Bubble: View {
    let message: ChatMessage

    var body: some View {
        HStack {
            if !message.incoming { Spacer(minLength: 40) }
            VStack(alignment: message.incoming ? .leading : .trailing, spacing: 2) {
                Text(message.body)
                    .textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 16).fill(message.incoming ? Theme.keyBackground : Theme.accent))
                    .foregroundStyle(message.incoming ? Color.primary : Color.white)
                HStack(spacing: 4) {
                    Text(message.time, style: .time)
                    if !message.incoming {
                        switch message.status {
                        case .sending: Image(systemName: "clock")
                        case .sent: Image(systemName: "checkmark")
                        case .failed: Image(systemName: "exclamationmark.circle").foregroundStyle(.red)
                        case .received: EmptyView()
                        }
                    }
                }.font(.caption2).foregroundStyle(.secondary)
            }
            if message.incoming { Spacer(minLength: 40) }
        }
    }
}
