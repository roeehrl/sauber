import Foundation
import SQLite3

/// Reads a browser's history database without changing it or waiting for the browser: the
/// file is opened read-only and as immutable, so SQLite takes no lock and writes no journal.
enum SQLiteReader {
    /// The distinct web sites (hosts) among the URLs a query returns in its first column.
    /// Nil if the database cannot be opened or the query fails.
    static func hosts(in file: URL, query: String) -> Set<String>? {
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        guard sqlite3_open_v2("file:\(path)?mode=ro&immutable=1", &handle, flags, nil) == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(db) }

        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, query, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
        defer { sqlite3_finalize(statement) }

        var hosts = Set<String>()
        var rows = 0
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_DONE { break }
            guard step == SQLITE_ROW else { return nil }
            rows += 1
            if rows % 4096 == 0, Task.isCancelled { break }
            if let text = sqlite3_column_text(statement, 0), let host = host(of: String(cString: text)) {
                hosts.insert(host)
            }
        }
        return hosts
    }

    /// "https://user@www.example.com:8080/path" → "www.example.com". Nil for anything that is
    /// not a web site: "file:///…", "about:blank", "chrome://settings".
    static func host(of url: String) -> String? {
        guard let scheme = url.range(of: "://"),
              ["http", "https"].contains(url[..<scheme.lowerBound].lowercased())
        else { return nil }
        var rest = url[scheme.upperBound...]
        if let end = rest.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) { rest = rest[..<end] }
        if let at = rest.lastIndex(of: "@") { rest = rest[rest.index(after: at)...] }
        if let colon = rest.lastIndex(of: ":"), !rest.hasPrefix("[") { rest = rest[..<colon] }
        return rest.isEmpty ? nil : rest.lowercased()
    }
}
