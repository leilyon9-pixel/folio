import Foundation
import SQLite3

public enum ChineseDictionary {
    public static func definition(for word: String) -> String? {
        let key = word.lowercased().precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‐", with: "-")
            .replacingOccurrences(of: "‑", with: "-")
        return store?.lookup(key)
    }

    // The 21 MB index is opened once and reused; lookups are serialized by a lock.
    private static let store = Store()

    private final class Store: @unchecked Sendable {
        private var db: OpaquePointer?
        private var statement: OpaquePointer?
        private let lock = NSLock()
        private static let sql = """
            SELECT COALESCE(
                (SELECT meaning FROM entries WHERE word = ?1),
                (SELECT entries.meaning FROM forms JOIN entries ON entries.word = forms.lemma WHERE forms.word = ?1)
            )
            """

        init?() {
            guard let url = Bundle.module.url(forResource: "EnglishChinese", withExtension: "sqlite", subdirectory: "Dictionary"),
                  sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
                  sqlite3_prepare_v2(db, Self.sql, -1, &statement, nil) == SQLITE_OK else {
                sqlite3_finalize(statement)
                sqlite3_close(db)
                return nil
            }
        }

        func lookup(_ key: String) -> String? {
            lock.lock()
            defer {
                sqlite3_reset(statement)
                sqlite3_clear_bindings(statement)
                lock.unlock()
            }
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_bind_text(statement, 1, key, -1, transient) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW,
                  let value = sqlite3_column_text(statement, 0) else { return nil }
            return String(cString: value)
        }
    }
}
