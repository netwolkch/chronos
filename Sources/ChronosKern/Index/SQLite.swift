// SQLite.swift – schlanker Wrapper um das System-libsqlite3
// Kontext: Benutzerkontext. Keine Fremdabhängigkeit (kein GRDB).
// Eine Verbindung ist nicht für gleichzeitige Transaktionen aus mehreren Threads gedacht:
// Index serialisiert alle Zugriffe über eine eigene Queue.

import Foundation
import SQLite3

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

public enum SQLiteFehler: Error, CustomStringConvertible {
    case oeffnen(String, String)
    case sql(String, String)

    public var description: String {
        switch self {
        case let .oeffnen(pfad, m): return "SQLite: \(pfad) nicht zu öffnen: \(m)"
        case let .sql(sql, m): return "SQLite: \(m) – \(sql.prefix(120))"
        }
    }
}

/// Eine Zeile als Liste von Werten: Int64, Double, String, Data oder nil.
public typealias SQLZeile = [Any?]

public final class SQLiteDB: @unchecked Sendable {
    public let handle: OpaquePointer
    public let pfad: String

    public init(pfad: String, nurLesen: Bool = false) throws {
        var h: OpaquePointer?
        let flags = (nurLesen ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)) | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(pfad, &h, flags, nil)
        guard rc == SQLITE_OK, let h else {
            let m = h.map { String(cString: sqlite3_errmsg($0)) } ?? "rc \(rc)"
            if let h { sqlite3_close_v2(h) }
            throw SQLiteFehler.oeffnen(pfad, m)
        }
        handle = h
        self.pfad = pfad
        sqlite3_busy_timeout(h, 5000)
    }

    deinit { sqlite3_close_v2(handle) }

    private var fehlertext: String { String(cString: sqlite3_errmsg(handle)) }

    /// Führt ein oder mehrere Statements ohne Parameter aus.
    public func exec(_ sql: String) throws {
        var err: UnsafeMutablePointer<CChar>?
        if sqlite3_exec(handle, sql, nil, nil, &err) != SQLITE_OK {
            let m = err.map { String(cString: $0) } ?? fehlertext
            sqlite3_free(err)
            throw SQLiteFehler.sql(sql, m)
        }
    }

    /// Führt ein Statement mit Parametern aus und liefert alle Zeilen.
    @discardableResult
    public func abfrage(_ sql: String, _ werte: [Any?] = []) throws -> [SQLZeile] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            throw SQLiteFehler.sql(sql, fehlertext)
        }
        defer { sqlite3_finalize(stmt) }
        for (i, w) in werte.enumerated() {
            let idx = Int32(i + 1)
            let rc: Int32
            switch w {
            case nil: rc = sqlite3_bind_null(stmt, idx)
            case let v as Int: rc = sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Int64: rc = sqlite3_bind_int64(stmt, idx, v)
            case let v as Int32: rc = sqlite3_bind_int64(stmt, idx, Int64(v))
            case let v as Bool: rc = sqlite3_bind_int64(stmt, idx, v ? 1 : 0)
            case let v as Double: rc = sqlite3_bind_double(stmt, idx, v)
            case let v as String: rc = sqlite3_bind_text(stmt, idx, v, -1, SQLITE_TRANSIENT)
            case let v as Data:
                rc = v.withUnsafeBytes { sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(v.count), SQLITE_TRANSIENT) }
            default:
                throw SQLiteFehler.sql(sql, "Typ \(type(of: w!)) nicht unterstützt")
            }
            guard rc == SQLITE_OK else { throw SQLiteFehler.sql(sql, fehlertext) }
        }
        var zeilen: [SQLZeile] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw SQLiteFehler.sql(sql, fehlertext) }
            let n = sqlite3_column_count(stmt)
            var z: SQLZeile = []
            z.reserveCapacity(Int(n))
            for c in 0..<n {
                switch sqlite3_column_type(stmt, c) {
                case SQLITE_INTEGER: z.append(sqlite3_column_int64(stmt, c))
                case SQLITE_FLOAT: z.append(sqlite3_column_double(stmt, c))
                case SQLITE_TEXT: z.append(String(cString: sqlite3_column_text(stmt, c)))
                case SQLITE_BLOB:
                    let len = Int(sqlite3_column_bytes(stmt, c))
                    if let p = sqlite3_column_blob(stmt, c), len > 0 { z.append(Data(bytes: p, count: len)) } else { z.append(Data()) }
                default: z.append(nil)
                }
            }
            zeilen.append(z)
        }
        return zeilen
    }

    /// Erster Wert der ersten Zeile.
    public func wert(_ sql: String, _ werte: [Any?] = []) throws -> Any? {
        try abfrage(sql, werte).first?.first ?? nil
    }

    public func zahl(_ sql: String, _ werte: [Any?] = []) throws -> Int64 {
        switch try wert(sql, werte) {
        case let v as Int64: return v
        case let v as Double: return Int64(v)
        default: return 0
        }
    }

    public var letzteID: Int64 { sqlite3_last_insert_rowid(handle) }
    public var geaendert: Int { Int(sqlite3_changes(handle)) }

    public func transaktion<T>(_ block: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let r = try block()
            try exec("COMMIT")
            return r
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}

// Kleine Lesehilfen für SQLZeile.
public extension Array where Element == Any? {
    func i(_ n: Int) -> Int64? {
        switch self[n] { case let v as Int64: return v; case let v as Double: return Int64(v); default: return nil }
    }
    func d(_ n: Int) -> Double? {
        switch self[n] { case let v as Double: return v; case let v as Int64: return Double(v); default: return nil }
    }
    func s(_ n: Int) -> String? { self[n] as? String }
    func b(_ n: Int) -> Data? { self[n] as? Data }
}
