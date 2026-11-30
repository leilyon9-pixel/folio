import Foundation
import SQLite3

public enum ChineseDictionary {
    public static func definition(for word: String) -> String? {
        guard let url = Bundle.module.url(forResource: "EnglishChinese", withExtension: "sqlite", subdirectory: "Dictionary") else { return nil }
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard sqlite3_open_v2(url.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return nil }
        let sql = """
            SELECT COALESCE(
                (SELECT meaning FROM entries WHERE word = ?1),
                (SELECT entries.meaning FROM forms JOIN entries ON entries.word = forms.lemma WHERE forms.word = ?1)
            )
            """
        let key = word.lowercased().precomposedStringWithCanonicalMapping
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "‐", with: "-")
            .replacingOccurrences(of: "‑", with: "-")
        return key.withCString { bytes in
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK,
                  sqlite3_bind_text(statement, 1, bytes, -1, nil) == SQLITE_OK,
                  sqlite3_step(statement) == SQLITE_ROW,
                  let value = sqlite3_column_text(statement, 0) else { return nil }
            return String(cString: value)
        }
    }
}
