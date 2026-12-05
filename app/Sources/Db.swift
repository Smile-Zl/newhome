import Foundation
import SQLite3

/// 存进库里、从库里取出来的一个值
nonisolated enum Val: Sendable, Equatable {
    case null, int(Int64), real(Double), text(String)

    var s: String? { if case .text(let v) = self { v } else { nil } }
    var i: Int? { if case .int(let v) = self { Int(v) } else { nil } }
    var d: Double? { switch self { case .real(let v): v; case .int(let v): Double(v); default: nil } }
    var on: Bool { i.map { $0 != 0 } ?? false }

    init(_ s: String?) { self = s.map { .text($0) } ?? .null }
    init(_ i: Int?) { self = i.map { .int(Int64($0)) } ?? .null }
    init(_ d: Double) { self = .real(d) }
    init(_ b: Bool) { self = .int(b ? 1 : 0) }
}

nonisolated struct DbError: Error, Sendable, CustomStringConvertible {
    let code: Int32
    let message: String
    var description: String { "sqlite \(code)：\(message)" }
}

/// 一行，按列名取
nonisolated struct DbRow: Sendable {
    let values: [String: Val]
    subscript(_ name: String) -> Val { values[name] ?? .null }
}

/// 一个 SQLite 连接。只在 Vault 的队列上用，自己不管线程。
nonisolated final class Db {
    private var handle: OpaquePointer?
    private var kept: [String: OpaquePointer] = [:]
    private static let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)      // 让 SQLite 自己拷一份

    /// protect：数据库、WAL、临时文件都只在手机解锁时能读
    init(path: String, protect: Bool) throws {
        var flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        if protect { flags |= SQLITE_OPEN_FILEPROTECTION_COMPLETE }
        var h: OpaquePointer?
        let rc = sqlite3_open_v2(path, &h, flags, nil)
        guard rc == SQLITE_OK, let h else {
            let m = h.map { String(cString: sqlite3_errmsg($0)) } ?? "打不开"
            sqlite3_close_v2(h)
            throw DbError(code: rc, message: m)
        }
        handle = h
        sqlite3_busy_timeout(h, 3000)
        sqlite3_extended_result_codes(h, 1)
    }

    deinit { close() }

    func close() {
        for s in kept.values { sqlite3_finalize(s) }
        kept = [:]
        if let h = handle { sqlite3_close_v2(h) }
        handle = nil
    }

    private func fail(_ rc: Int32) -> DbError { DbError(code: rc, message: handle.map { String(cString: sqlite3_errmsg($0)) } ?? "已关") }

    /// 一次跑几句，不带参数
    func exec(_ sql: String) throws {
        let rc = sqlite3_exec(handle, sql, nil, nil, nil)
        guard rc == SQLITE_OK else { throw fail(rc) }
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        if let s = kept[sql] {
            sqlite3_reset(s)
            sqlite3_clear_bindings(s)
            return s
        }
        var s: OpaquePointer?
        let rc = sqlite3_prepare_v3(handle, sql, -1, UInt32(SQLITE_PREPARE_PERSISTENT), &s, nil)
        guard rc == SQLITE_OK, let s else { throw fail(rc) }
        kept[sql] = s
        return s
    }

    private func bind(_ s: OpaquePointer, _ args: [Val]) throws {
        for (i, v) in args.enumerated() {
            let at = Int32(i + 1)
            let rc: Int32 = switch v {
            case .null: sqlite3_bind_null(s, at)
            case .int(let n): sqlite3_bind_int64(s, at, n)
            case .real(let d): sqlite3_bind_double(s, at, d)
            case .text(let t): sqlite3_bind_text(s, at, t, -1, Db.copy)
            }
            guard rc == SQLITE_OK else { throw fail(rc) }
        }
    }

    /// 跑一句，有结果就一行行拿回来
    @discardableResult func rows(_ sql: String, _ args: [Val] = []) throws -> [DbRow] {
        let s = try statement(sql)
        defer { sqlite3_reset(s) }
        try bind(s, args)
        var out: [DbRow] = []
        let n = sqlite3_column_count(s)
        let names = (0..<n).map { String(cString: sqlite3_column_name(s, $0)) }
        while true {
            let rc = sqlite3_step(s)
            if rc == SQLITE_DONE { break }
            guard rc == SQLITE_ROW else { throw fail(rc) }
            var row: [String: Val] = [:]
            for c in 0..<n {
                row[names[Int(c)]] = switch sqlite3_column_type(s, c) {
                case SQLITE_INTEGER: .int(sqlite3_column_int64(s, c))
                case SQLITE_FLOAT: .real(sqlite3_column_double(s, c))
                case SQLITE_NULL: .null
                default: .text(String(cString: sqlite3_column_text(s, c)))
                }
            }
            out.append(DbRow(values: row))
        }
        return out
    }

    func run(_ sql: String, _ args: Val...) throws { try rows(sql, args) }
    func one(_ sql: String, _ args: Val...) throws -> DbRow? { try rows(sql, args).first }

    var changes: Int { Int(sqlite3_changes(handle)) }
    var lastRow: Int64 { sqlite3_last_insert_rowid(handle) }

    /// 一整件事，要么都成，要么都不算。里面不能 await。
    func tx<T>(_ body: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let out = try body()
            try exec("COMMIT")
            return out
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }
}
