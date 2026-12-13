import Foundation
import GRDB

/// Only RAM holds the plaintext index. Synchronize with the reader's own
/// snapshot, including when two live searches finish out of order.
final class SearchIndex {
    private let lock = NSLock()
    private var queue: DatabaseQueue?
    private var versions: [Int64: Int64] = [:]
    private var usesFTS = false

    func matches(_ source: Database, tokens: [String], vault: Vault?) throws -> Set<Int64> {
        lock.lock()
        defer { lock.unlock() }
        if queue == nil {
            let memory = try DatabaseQueue()
            try memory.write { db in
                try db.execute(sql: "PRAGMA temp_store=MEMORY")
                do {
                    try db.execute(sql: "CREATE VIRTUAL TABLE docs USING fts5(body, tokenize='trigram')")
                    usesFTS = true
                } catch {
                    try db.execute(sql: "CREATE TABLE docs(body TEXT)")
                }
            }
            queue = memory
        }
        guard let queue else { throw CocoaError(.fileReadUnknown) }
        var current: [Int64: Int64] = [:]
        var changes: [(Int64, String)] = []
        let rows = try Row.fetchCursor(source, sql: """
            SELECT id, revision, searchText, sourceAppFolded, snippet, collection, ocr
            FROM item LEFT JOIN annotation ON item.id=annotation.itemId
            """)
        while let row = try rows.next() {
            let id: Int64 = row[0], revision: Int64 = row[1]
            current[id] = revision
            guard versions[id] != revision else { continue }
            var parts: [String] = [row[3]]
            for index in [2, 4, 5, 6] {
                guard let value: String = row[index] else { continue }
                let plain = try vault?.decode(value) ?? value
                parts.append(index == 2 ? plain : TextFolding.fold(plain, full: true))
            }
            changes.append((id, parts.joined(separator: "\n")))
        }
        let result = try queue.write { db -> Set<Int64> in
            for id in versions.keys where current[id] == nil {
                try db.execute(sql: "DELETE FROM docs WHERE rowid=?", arguments: [id])
            }
            for (id, body) in changes {
                try db.execute(sql: "INSERT OR REPLACE INTO docs(rowid,body) VALUES (?,?)", arguments: [id, body])
            }
            let long = tokens.filter { $0.unicodeScalars.count >= 3 && !$0.contains("\0") }
            var sql = "SELECT rowid FROM docs WHERE 1"
            var args = StatementArguments()
            if usesFTS && !long.isEmpty {
                sql += " AND docs MATCH ?"
                args += [long.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }.joined(separator: " AND ")]
            }
            for token in tokens {
                sql += " AND instr(body, ?) > 0"
                args += [token]
            }
            return try Set(Int64.fetchAll(db, sql: sql, arguments: args))
        }
        versions = current
        return result
    }
}
