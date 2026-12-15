// SIP-phone — © 2026 Bek (github.com/Bekkodag). Based on MicroSIP 3.23.5 (© MicroSIP). GPL-2.0-or-later, see COPYING.
//
// SQLite storage. The call_log table is identical to MicroSIP's (Data/Database.cpp),
// including the 1000-row cap, so history exported from MicroSIP can be imported as is.

import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class Database {
    static let shared = Database()

    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "sipphone.db")

    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("SIPPhone", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private init() { open() }

    /// True when the database could be read (it cannot before the first unlock after a
    /// reboot, when iOS keeps app files encrypted).
    var isReadable: Bool {
        var ok = false
        _ = run("SELECT count(*) FROM sqlite_master") { _ in ok = true }
        return ok
    }

    /// Re-opens the database if it could not be read at launch.
    func reopenIfNeeded() {
        guard !isReadable else { return }
        queue.sync { if let db { sqlite3_close(db) }; db = nil }
        open()
        DiagLog.log("db", "reopened, readable=\(isReadable)")
    }

    private func open() {
        let path = Database.directory.appendingPathComponent("SIPPhone.sqlite").path
        var handle: OpaquePointer?
        if sqlite3_open(path, &handle) != SQLITE_OK {
            DiagLog.log("db", "open failed: \(String(cString: sqlite3_errmsg(handle)))")
            return
        }
        queue.sync { db = handle }
        exec("PRAGMA busy_timeout=5000;")
        exec("PRAGMA journal_mode=WAL;")
        exec("""
            CREATE TABLE IF NOT EXISTS call_log (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              callId TEXT NOT NULL, number TEXT NOT NULL, name TEXT NOT NULL,
              type INTEGER, time INTEGER, duration INTEGER, info TEXT NOT NULL);
            """)
        exec("CREATE UNIQUE INDEX IF NOT EXISTS idx_call_log_callId_unique ON call_log(callId);")
        exec("""
            DELETE FROM call_log WHERE (SELECT COUNT(*) FROM call_log) > 1000
              AND id <= (SELECT id FROM call_log ORDER BY id DESC LIMIT 1 OFFSET 1000);
            """)
        exec("""
            CREATE TABLE IF NOT EXISTS contacts (
              id TEXT PRIMARY KEY, name TEXT, number TEXT, firstname TEXT, lastname TEXT,
              phone TEXT, mobile TEXT, email TEXT, address TEXT, city TEXT, state TEXT, zip TEXT,
              comment TEXT, starred INTEGER, presence INTEGER);
            """)
        exec("""
            CREATE TABLE IF NOT EXISTS messages (
              id INTEGER PRIMARY KEY AUTOINCREMENT, number TEXT NOT NULL, incoming INTEGER,
              body TEXT, time INTEGER, status INTEGER, token TEXT);
            """)
        exec("CREATE INDEX IF NOT EXISTS idx_messages_number ON messages(number);")
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        var err: UnsafeMutablePointer<CChar>?
        let ok = sqlite3_exec(db, sql, nil, nil, &err) == SQLITE_OK
        if let err { NSLog("SQLite: %s", err); sqlite3_free(err) }
        return ok
    }

    private func run(_ sql: String, _ binds: [Any?] = [], row: ((OpaquePointer) -> Void)? = nil) -> Int64 {
        queue.sync {
            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                DiagLog.log("db", "prepare failed: \(db.map { String(cString: sqlite3_errmsg($0)) } ?? "no db") — \(sql.prefix(40))")
                return -1
            }
            defer { sqlite3_finalize(stmt) }
            for (i, v) in binds.enumerated() {
                let idx = Int32(i + 1)
                switch v {
                case let s as String: sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
                case let n as Int: sqlite3_bind_int64(stmt, idx, Int64(n))
                case let n as Int64: sqlite3_bind_int64(stmt, idx, n)
                case let b as Bool: sqlite3_bind_int(stmt, idx, b ? 1 : 0)
                default: sqlite3_bind_null(stmt, idx)
                }
            }
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW { row?(stmt); continue }
                if rc != SQLITE_DONE {
                    DiagLog.log("db", "step failed rc=\(rc): \(String(cString: sqlite3_errmsg(db))) — \(sql.prefix(40))")
                }
                break
            }
            return sqlite3_last_insert_rowid(db)
        }
    }

    private static func text(_ s: OpaquePointer, _ i: Int32) -> String {
        guard let c = sqlite3_column_text(s, i) else { return "" }
        return String(cString: c)
    }

    // MARK: Calls (MicroSIP: CallsRepository)

    func loadCalls() -> [CallRecord] {
        var r: [CallRecord] = []
        _ = run("SELECT id, callId, number, name, type, time, duration, info FROM call_log ORDER BY time DESC, id DESC LIMIT 1000") { s in
            r.append(CallRecord(id: sqlite3_column_int64(s, 0), callId: Self.text(s, 1), number: Self.text(s, 2),
                                name: Self.text(s, 3), type: CallType(rawValue: Int(sqlite3_column_int(s, 4))) ?? .outgoing,
                                time: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(s, 5))),
                                duration: Int(sqlite3_column_int(s, 6)), info: Self.text(s, 7)))
        }
        return r
    }

    @discardableResult
    func upsertCall(_ c: CallRecord) -> Int64 {
        run("""
            INSERT INTO call_log (callId, number, name, type, time, duration, info) VALUES (?,?,?,?,?,?,?)
            ON CONFLICT(callId) DO UPDATE SET number=excluded.number, name=excluded.name, type=excluded.type,
              duration=excluded.duration, info=excluded.info
            """, [c.callId, c.number, c.name, c.type.rawValue, Int64(c.time.timeIntervalSince1970), c.duration, c.info])
    }

    func deleteCall(_ id: Int64) { _ = run("DELETE FROM call_log WHERE id=?", [id]) }
    func deleteAllCalls() { _ = run("DELETE FROM call_log") }

    // MARK: Contacts (MicroSIP: ContactsRepository)

    func loadContacts() -> [Contact] {
        var r: [Contact] = []
        _ = run("SELECT id,name,number,firstname,lastname,phone,mobile,email,address,city,state,zip,comment,starred,presence FROM contacts ORDER BY starred DESC, name COLLATE NOCASE") { s in
            r.append(Contact(id: Self.text(s, 0), name: Self.text(s, 1), number: Self.text(s, 2), firstname: Self.text(s, 3),
                             lastname: Self.text(s, 4), phone: Self.text(s, 5), mobile: Self.text(s, 6), email: Self.text(s, 7),
                             address: Self.text(s, 8), city: Self.text(s, 9), state: Self.text(s, 10), zip: Self.text(s, 11),
                             comment: Self.text(s, 12), starred: sqlite3_column_int(s, 13) != 0, presence: sqlite3_column_int(s, 14) != 0))
        }
        return r
    }

    func saveContact(_ c: Contact) {
        _ = run("""
            INSERT OR REPLACE INTO contacts (id,name,number,firstname,lastname,phone,mobile,email,address,city,state,zip,comment,starred,presence)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [c.id, c.name, c.number, c.firstname, c.lastname, c.phone, c.mobile, c.email, c.address, c.city, c.state, c.zip, c.comment, c.starred, c.presence])
    }

    func deleteContact(_ id: String) { _ = run("DELETE FROM contacts WHERE id=?", [id]) }

    // MARK: Messages

    func loadMessages() -> [ChatMessage] {
        var r: [ChatMessage] = []
        _ = run("SELECT id, number, incoming, body, time, status, token FROM messages ORDER BY time, id") { s in
            r.append(ChatMessage(id: sqlite3_column_int64(s, 0), number: Self.text(s, 1), incoming: sqlite3_column_int(s, 2) != 0,
                                 body: Self.text(s, 3), time: Date(timeIntervalSince1970: TimeInterval(sqlite3_column_int64(s, 4))),
                                 status: ChatMessage.Status(rawValue: Int(sqlite3_column_int(s, 5))) ?? .sent, token: Self.text(s, 6)))
        }
        return r
    }

    @discardableResult
    func insertMessage(_ m: ChatMessage) -> Int64 {
        run("INSERT INTO messages (number, incoming, body, time, status, token) VALUES (?,?,?,?,?,?)",
            [m.number, m.incoming, m.body, Int64(m.time.timeIntervalSince1970), m.status.rawValue, m.token])
    }

    func updateMessageStatus(token: String, status: ChatMessage.Status) {
        _ = run("UPDATE messages SET status=? WHERE token=?", [status.rawValue, token])
    }

    func deleteConversation(_ number: String) { _ = run("DELETE FROM messages WHERE number=?", [number]) }
}
