import Foundation
import SQLite3

public enum SQLiteError: Error, CustomStringConvertible {
    case open(String)
    case prepare(String)
    case step(String)
    case copy(String)

    public var description: String {
        switch self {
        case .open(let message), .prepare(let message), .step(let message), .copy(let message):
            return message
        }
    }
}

public final class ReadOnlySQLite: @unchecked Sendable {
    private var db: OpaquePointer?
    private let cleanup: (() -> Void)?

    public init(path: URL) throws {
        let opened = try Self.openReadOnly(path: path)
        self.db = opened.db
        self.cleanup = opened.cleanup
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
        cleanup?()
    }

    public func query(_ sql: String, bind: [String] = []) throws -> [[String: SQLiteValue]] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in bind.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        var rows: [[String: SQLiteValue]] = []
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                var row: [String: SQLiteValue] = [:]
                let count = sqlite3_column_count(statement)
                for i in 0..<count {
                    let name = String(cString: sqlite3_column_name(statement, i))
                    row[name] = SQLiteValue(statement: statement, index: i)
                }
                rows.append(row)
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.step(String(cString: sqlite3_errmsg(db)))
            }
        }
        return rows
    }

    public func forEach(_ sql: String, bind: [String] = [], body: ([String: SQLiteValue]) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw SQLiteError.prepare(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in bind.enumerated() {
            sqlite3_bind_text(statement, Int32(index + 1), value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        while true {
            let step = sqlite3_step(statement)
            if step == SQLITE_ROW {
                var row: [String: SQLiteValue] = [:]
                let count = sqlite3_column_count(statement)
                for i in 0..<count {
                    let name = String(cString: sqlite3_column_name(statement, i))
                    row[name] = SQLiteValue(statement: statement, index: i)
                }
                try body(row)
            } else if step == SQLITE_DONE {
                break
            } else {
                throw SQLiteError.step(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    private static func openReadOnly(path: URL) throws -> (db: OpaquePointer?, cleanup: (() -> Void)?) {
        let wal = URL(fileURLWithPath: path.path + "-wal")
        let walSize = (try? FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? NSNumber)?.int64Value ?? 0
        if walSize > 0 {
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("akkasu-ro-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
            let copy = tmp.appendingPathComponent(path.lastPathComponent)
            do {
                try FileManager.default.copyItem(at: path, to: copy)
                try FileManager.default.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal"))
                let shm = URL(fileURLWithPath: path.path + "-shm")
                if FileManager.default.fileExists(atPath: shm.path) {
                    try? FileManager.default.copyItem(at: shm, to: URL(fileURLWithPath: copy.path + "-shm"))
                }
            } catch {
                try? FileManager.default.removeItem(at: tmp)
                throw SQLiteError.copy("Failed to copy \(path.path) for read-only WAL access: \(error)")
            }
            let db = try openURI(copy, query: "mode=ro")
            return (db, { try? FileManager.default.removeItem(at: tmp) })
        }
        let db = try openURI(path, query: "mode=ro&immutable=1")
        return (db, nil)
    }

    private static func openURI(_ path: URL, query: String) throws -> OpaquePointer? {
        var db: OpaquePointer?
        let uri = path.absoluteString.contains("file://")
            ? "\(path.absoluteString)?\(query)"
            : "file:\(path.path)?\(query)"
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_URI
        let encoded = uri.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: ":/?#[]@!$&'()*+,;=-._~").union(.alphanumerics)) ?? uri
        if sqlite3_open_v2(encoded, &db, flags, nil) != SQLITE_OK {
            let message = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
            if let db { sqlite3_close(db) }
            throw SQLiteError.open("\(path.path): \(message)")
        }
        sqlite3_exec(db, "PRAGMA query_only=ON", nil, nil, nil)
        return db
    }
}

public enum SQLiteValue: Sendable {
    case null
    case integer(Int64)
    case float(Double)
    case text(String)
    case blob(Data)

    init(statement: OpaquePointer, index: Int32) {
        switch sqlite3_column_type(statement, index) {
        case SQLITE_INTEGER:
            self = .integer(sqlite3_column_int64(statement, index))
        case SQLITE_FLOAT:
            self = .float(sqlite3_column_double(statement, index))
        case SQLITE_TEXT:
            if let cString = sqlite3_column_text(statement, index) {
                self = .text(String(cString: cString))
            } else {
                self = .null
            }
        case SQLITE_BLOB:
            let length = Int(sqlite3_column_bytes(statement, index))
            if let bytes = sqlite3_column_blob(statement, index), length > 0 {
                self = .blob(Data(bytes: bytes, count: length))
            } else {
                self = .blob(Data())
            }
        default:
            self = .null
        }
    }

    public var string: String? {
        switch self {
        case .text(let value): return value
        case .integer(let value): return String(value)
        case .blob(let data): return String(data: data, encoding: .utf8)
        default: return nil
        }
    }

    public var int64: Int64? {
        switch self {
        case .integer(let value): return value
        case .float(let value): return Int64(value)
        case .text(let value): return Int64(value)
        default: return nil
        }
    }

    public var data: Data? {
        switch self {
        case .blob(let data): return data
        case .text(let value): return value.data(using: .utf8)
        default: return nil
        }
    }
}
