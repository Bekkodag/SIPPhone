// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// Read-only access to the device address book (iPhone Contacts / macOS Contacts).
// Every phone number of every person becomes one `Contact` row with `isSystem = true`;
// they are never written to the app's own database.

import Foundation
import Contacts

enum SystemContacts {
    static var authorized: Bool {
        let s = CNContactStore.authorizationStatus(for: .contacts)
        if s == .authorized { return true }
        #if os(iOS)
        if #available(iOS 18.0, *), s == .limited { return true }
        #endif
        return false
    }

    static var notDetermined: Bool { CNContactStore.authorizationStatus(for: .contacts) == .notDetermined }

    static func requestAccess(_ done: @escaping (Bool) -> Void) {
        CNContactStore().requestAccess(for: .contacts) { ok, _ in
            DispatchQueue.main.async { done(ok) }
        }
    }

    /// Loads all people with at least one phone number (off the main thread).
    static func load(_ done: @escaping ([Contact]) -> Void) {
        guard authorized else { done([]); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactEmailAddressesKey as CNKeyDescriptor,
            ]
            let req = CNContactFetchRequest(keysToFetch: keys)
            req.sortOrder = .userDefault
            var out: [Contact] = []
            do {
                try store.enumerateContacts(with: req) { c, _ in
                    let full = [c.givenName, c.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                    let name = full.isEmpty ? c.organizationName : full
                    for (i, p) in c.phoneNumbers.enumerated() {
                        if let l = p.label, [CNLabelPhoneNumberHomeFax, CNLabelPhoneNumberWorkFax, CNLabelPhoneNumberOtherFax, CNLabelPhoneNumberPager].contains(l) { continue }
                        var k = Contact()
                        k.id = "sys:\(c.identifier):\(i)"
                        k.name = name
                        k.firstname = c.givenName
                        k.lastname = c.familyName
                        k.number = p.value.stringValue
                        k.comment = p.label.map { CNLabeledValue<CNPhoneNumber>.localizedString(forLabel: $0) } ?? ""
                        k.email = (c.emailAddresses.first?.value as String?) ?? ""
                        k.isSystem = true
                        out.append(k)
                    }
                }
            } catch {
                DiagLog.log("contacts", "system contacts failed: \(error.localizedDescription)")
            }
            DispatchQueue.main.async { done(out) }
        }
    }

    /// Last 9 digits: matches "+998 90 123-45-67", "8 90 1234567", "901234567" alike.
    static func matchKey(_ number: String) -> String {
        let digits = number.filter(\.isNumber)
        return digits.count > 9 ? String(digits.suffix(9)) : digits
    }
}
