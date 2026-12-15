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

    private func matches(_ c: Contact) -> Bool {
        search.isEmpty || c.displayName.localizedCaseInsensitiveContains(search)
            || c.number.filter(\.isNumber).contains(search.filter(\.isNumber).isEmpty ? "\u{0}" : search.filter(\.isNumber))
            || c.number.localizedCaseInsensitiveContains(search)
    }
    private var own: [Contact] { phone.contacts.filter(matches) }
    private var device: [Contact] { phone.systemContacts.filter(matches) }

    var body: some View {
        NavigationStack {
            List {
                if !own.isEmpty {
                    Section(phone.systemContacts.isEmpty ? "" : "SIP-phone") {
                        ForEach(own) { c in row(c) }
                    }
                }
                ForEach(phone.accounts.filter { !(phone.pbxContacts[$0.id] ?? []).isEmpty }) { acc in
                    let list = (phone.pbxContacts[acc.id] ?? []).filter(matches)
                    if !list.isEmpty {
                        Section("PBX · \(acc.title)") {
                            ForEach(list) { c in row(c) }
                        }
                    }
                }
                if phone.settings.showPhoneContacts {
                    if !phone.systemContactsAuthorized {
                        Section {
                            Button { phone.requestSystemContacts() } label: {
                                Label("Telefon kontaktlarini ko'rsatish", systemImage: "person.2.badge.gearshape")
                            }
                        } footer: {
                            Text("Ruxsat bermagan bo'lsangiz: telefon Sozlamalari → SIP-phone → Kontaktlar.")
                        }
                    } else if !device.isEmpty {
                        Section("Telefon kontaktlari") {
                            ForEach(device) { c in row(c) }
                        }
                    }
                }
            }
            .overlay {
                if own.isEmpty && device.isEmpty && phone.pbxContacts.values.allSatisfy({ $0.isEmpty }) && (phone.systemContactsAuthorized || !phone.settings.showPhoneContacts) {
                    VStack(spacing: 8) {
                        Image(systemName: "person.crop.circle.badge.plus").font(.largeTitle).foregroundStyle(.secondary)
                        Text("Kontaktlar yo'q").foregroundStyle(.secondary)
                    }
                }
            }
            .searchable(text: $search, prompt: "Qidirish")
            .refreshable { phone.refreshPbxDirectory(force: true); phone.loadSystemContacts() }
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

    private func call(_ c: Contact, video: Bool = false) {
        if !c.pbxAccountId.isEmpty { phone.dialPbx(c, video: video) } else { phone.dial(c.number, name: c.displayName, video: video) }
    }

    @ViewBuilder private func row(_ c: Contact) -> some View {
        HStack(spacing: 12) {
            Avatar(text: c.initials, size: 38, online: !c.pbxAccountId.isEmpty ? (c.comment.isEmpty ? nil : !["Unavailable", "Removed", "Unknown"].contains(c.comment))
                                                      : (c.presence ? (phone.presence[PhoneManager.normalize(c.number)] ?? false) : nil))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(c.displayName).font(.body.weight(.medium))
                    if c.starred { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                }
                Text(c.isSystem && !c.comment.isEmpty ? "\(c.comment) · \(c.number)" : (!c.pbxAccountId.isEmpty && !c.comment.isEmpty ? "\(c.number) · \(c.comment)" : c.number))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !phone.settings.disableMessaging {
                Button { chat = ChatTarget(number: phone.transformNumber(c.number)) } label: { Image(systemName: "message.fill") }
                    .buttonStyle(.borderless)
            }
            Button { call(c) } label: { Image(systemName: "phone.fill").foregroundStyle(Theme.call) }
                .buttonStyle(.borderless)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if c.isSystem || !c.pbxAccountId.isEmpty { call(c) } else { isNew = false; editing = c }
        }
        .contextMenu {
            Button { phone.dial(c.number, name: c.displayName) } label: { Label("Qo'ng'iroq", systemImage: "phone") }
            if phone.settings.videoEnabled { Button { phone.dial(c.number, name: c.displayName, video: true) } label: { Label("Video qo'ng'iroq", systemImage: "video") } }
            if c.isSystem || !c.pbxAccountId.isEmpty {
                Button {
                    var x = Contact(); x.name = c.displayName; x.number = c.number.filter { !" ()-".contains($0) }
                    isNew = true; editing = x
                } label: { Label("SIP-phone kontaktlariga qo'shish", systemImage: "person.badge.plus") }
            } else {
                Button { var x = c; x.starred.toggle(); phone.saveContact(x) } label: {
                    Label(c.starred ? "Sevimlilardan olish" : "Sevimlilarga", systemImage: "star")
                }
                Button { isNew = false; editing = c } label: { Label("Tahrirlash", systemImage: "pencil") }
                Divider()
                Button(role: .destructive) { phone.deleteContact(c) } label: { Label("O'chirish", systemImage: "trash") }
            }
        }
        .swipeActions {
            if !c.isSystem && c.pbxAccountId.isEmpty {
                Button(role: .destructive) { phone.deleteContact(c) } label: { Label("O'chirish", systemImage: "trash") }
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
