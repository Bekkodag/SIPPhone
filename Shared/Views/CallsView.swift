// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: Calls.cpp — call log with incoming / outgoing / missed icons, search,
// call / message / add-to-contacts / delete actions.

import SwiftUI

struct CallsView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var search = ""
    @State private var missedOnly = false
    @State private var newContact: Contact?
    @State private var confirmClear = false
    @State private var chat: ChatTarget?

    private var filtered: [CallRecord] {
        phone.history.filter { r in
            (!missedOnly || r.type == .missed) &&
            (search.isEmpty || r.number.localizedCaseInsensitiveContains(search) || r.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { r in
                    CallRow(record: r)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { phone.dial(r.number, name: r.name) }
                        .contextMenu {
                            Button { phone.dial(r.number, name: r.name) } label: { Label("Qo'ng'iroq", systemImage: "phone") }
                            if phone.settings.videoEnabled { Button { phone.dial(r.number, name: r.name, video: true) } label: { Label("Video qo'ng'iroq", systemImage: "video") } }
                            if !phone.settings.disableMessaging {
                                Button { chat = ChatTarget(number: r.number) } label: { Label("Xabar", systemImage: "message") }
                            }
                            Button { newContact = Contact(name: r.name, number: r.number) } label: { Label("Kontaktga qo'shish", systemImage: "person.badge.plus") }
                            Button { copy(r.number) } label: { Label("Nusxa olish", systemImage: "doc.on.doc") }
                            Divider()
                            Button(role: .destructive) { phone.deleteHistory(r) } label: { Label("O'chirish", systemImage: "trash") }
                        }
                        .swipeActions {
                            Button(role: .destructive) { phone.deleteHistory(r) } label: { Label("O'chirish", systemImage: "trash") }
                        }
                }
            }
            .overlay {
                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "clock").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Qo'ng'iroqlar tarixi bo'sh").foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "Qidirish")
            .navigationTitle("Qo'ng'iroqlar")
            .toolbar {
                ToolbarItem {
                    Picker("", selection: $missedOnly) {
                        Text("Hammasi").tag(false)
                        Text("Javobsiz").tag(true)
                    }.pickerStyle(.segmented)
                }
                ToolbarItem {
                    Button { confirmClear = true } label: { Image(systemName: "trash") }.disabled(phone.history.isEmpty)
                }
            }
            .confirmationDialog("Butun tarix o'chirilsinmi?", isPresented: $confirmClear) {
                Button("Hammasini o'chirish", role: .destructive) { phone.clearHistory() }
            }
            .sheet(item: $chat) { t in
                NavigationStack { ChatView(number: t.number) }
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 480)
                    #endif
            }
            .sheet(item: $newContact) { c in
                ContactEditView(contact: c, isNew: true)
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 460)
                    #endif
            }
        }
    }

    private func copy(_ s: String) {
        #if os(iOS)
        UIPasteboard.general.string = s
        #else
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(s, forType: .string)
        #endif
    }
}

struct CallRow: View {
    @EnvironmentObject var phone: PhoneManager
    let record: CallRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(record.displayName).font(.body.weight(.medium)).foregroundStyle(record.type == .missed ? .red : .primary).lineLimit(1)
                HStack(spacing: 6) {
                    if !record.name.isEmpty { Text(record.number) }
                    if record.duration > 0 { Text(formatDuration(record.duration)) }
                    if !record.info.isEmpty { Text(record.info) }
                }.font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(record.time, format: Date.FormatStyle(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
            Button { phone.dial(record.number, name: record.name) } label: { Image(systemName: "phone.fill").foregroundStyle(Theme.call) }
                .buttonStyle(.borderless)
        }
        .padding(.vertical, 2)
    }

    private var icon: String {
        switch record.type {
        case .incoming: return "phone.arrow.down.left"
        case .outgoing: return "phone.arrow.up.right"
        case .missed, .autoEnded: return "phone.down"
        }
    }

    private var color: Color {
        switch record.type {
        case .incoming: return .blue
        case .outgoing: return .green
        case .missed, .autoEnded: return .red
        }
    }
}

struct ChatTarget: Identifiable, Hashable { let number: String; var id: String { number } }
