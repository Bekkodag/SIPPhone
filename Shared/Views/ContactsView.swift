// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// MicroSIP: Contacts.cpp + AddDlg.cpp — local address book with favourites (starred)
// and presence (BLF) subscription per contact.

import SwiftUI

struct ContactsView: View {
    @EnvironmentObject var phone: PhoneManager
    @State private var search = ""
    @State private var editing: Contact?
    @State private var isNew = false
    @State private var chat: ChatTarget?

    private var filtered: [Contact] {
        guard !search.isEmpty else { return phone.contacts }
        return phone.contacts.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) || $0.number.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(filtered) { c in
                    HStack(spacing: 12) {
                        Avatar(text: c.initials, size: 38, online: c.presence ? (phone.presence[PhoneManager.normalize(c.number)] ?? false) : nil)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(c.displayName).font(.body.weight(.medium))
                                if c.starred { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                            }
                            Text(c.number).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !phone.settings.disableMessaging {
                            Button { chat = ChatTarget(number: c.number) } label: { Image(systemName: "message.fill") }
                                .buttonStyle(.borderless)
                        }
                        Button { phone.dial(c.number, name: c.displayName) } label: { Image(systemName: "phone.fill").foregroundStyle(Theme.call) }
                            .buttonStyle(.borderless)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { isNew = false; editing = c }
                    .contextMenu {
                        Button { phone.dial(c.number, name: c.displayName) } label: { Label("Qo'ng'iroq", systemImage: "phone") }
                            if phone.settings.videoEnabled { Button { phone.dial(c.number, name: c.displayName, video: true) } label: { Label("Video qo'ng'iroq", systemImage: "video") } }
                        Button { var x = c; x.starred.toggle(); phone.saveContact(x) } label: {
                            Label(c.starred ? "Sevimlilardan olish" : "Sevimlilarga", systemImage: "star")
                        }
                        Button { isNew = false; editing = c } label: { Label("Tahrirlash", systemImage: "pencil") }
                        Divider()
                        Button(role: .destructive) { phone.deleteContact(c) } label: { Label("O'chirish", systemImage: "trash") }
                    }
                    .swipeActions {
                        Button(role: .destructive) { phone.deleteContact(c) } label: { Label("O'chirish", systemImage: "trash") }
                    }
                }
            }
            .overlay {
                if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Kontaktlar yo'q").foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "Qidirish")
            .navigationTitle("Kontaktlar")
            .toolbar {
                ToolbarItem {
                    Button { isNew = true; editing = Contact() } label: { Image(systemName: "plus") }
                }
            }
            .sheet(item: $editing) { c in
                ContactEditView(contact: c, isNew: isNew)
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 460)
                    #endif
            }
            .sheet(item: $chat) { t in
                NavigationStack { ChatView(number: t.number) }
                    #if os(macOS)
                    .frame(minWidth: 380, minHeight: 480)
                    #endif
            }
        }
    }
}

struct ContactEditView: View {
    @EnvironmentObject var phone: PhoneManager
    @Environment(\.dismiss) private var dismiss
    @State var contact: Contact
    let isNew: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ism", text: $contact.name)
                    TextField("Raqam / SIP manzil", text: $contact.number).phoneKeyboard()
                }
                Section("Qo'shimcha") {
                    TextField("Ism (first name)", text: $contact.firstname)
                    TextField("Familiya", text: $contact.lastname)
                    TextField("Telefon", text: $contact.phone).phoneKeyboard()
                    TextField("Mobil", text: $contact.mobile).phoneKeyboard()
                    TextField("Email", text: $contact.email).plainTextInput()
                    TextField("Manzil", text: $contact.address)
                    TextField("Shahar", text: $contact.city)
                    TextField("Izoh", text: $contact.comment)
                }
                Section {
                    Toggle("Sevimli", isOn: $contact.starred)
                    Toggle("Holatni kuzatish (presence / BLF)", isOn: $contact.presence)
                }
                if !isNew {
                    Section {
                        Button("Kontaktni o'chirish", role: .destructive) { phone.deleteContact(contact); dismiss() }
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? LocalizedStringKey("Yangi kontakt") : LocalizedStringKey("Kontakt"))
            .inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Bekor") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Saqlash") { phone.saveContact(contact); dismiss() }
                        .disabled(contact.number.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
