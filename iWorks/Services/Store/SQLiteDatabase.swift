import Foundation
import SQLite3

/// 极简 SQLite 封装：递归锁 + 预编译语句。
///
/// 不引入 FMDB / GRDB —— 索引层要的东西很少（建表、批量 upsert、单表查询），
/// 自己包一层比多一个依赖更好审计。
///
/// 用 `NSRecursiveLock` 而不是串行队列：事务体里会继续调用 `run` / `query`，
/// 串行队列的 `sync` 嵌套会直接死锁；递归锁没有这个问题。
final class SQLiteDatabase {

    enum Value {
        case text(String)
        case int(Int64)
        case null
    }

    struct Failure: LocalizedError {
        let code: Int32
        let message: String
        var errorDescription: String? { "SQLite 错误 (\(code))：\(message)" }
    }

    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()

    init(path: String) throws {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK, let db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "无法打开数据库"
            if let db { sqlite3_close(db) }
            throw Failure(code: -1, message: message)
        }
        handle = db
        try exec("PRAGMA journal_mode=WAL;")
        try exec("PRAGMA synchronous=NORMAL;")
        try exec("PRAGMA foreign_keys=ON;")
    }

    deinit {
        lock.lock()
        if let handle { sqlite3_close(handle) }
        handle = nil
        lock.unlock()
    }

    // MARK: - 执行

    func exec(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw Failure(code: sqlite3_errcode(handle), message: message)
        }
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        lock.lock()
        defer { lock.unlock() }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement, values)
        let code = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else {
            throw Failure(code: code, message: String(cString: sqlite3_errmsg(handle)))
        }
    }

    /// 查询并把每行映射成值。映射闭包不要在里面再调本类方法（虽然锁可重入，但会打乱语句生命周期）。
    func query<T>(_ sql: String, _ values: [Value] = [], map: (Row) -> T) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        bind(statement, values)

        var rows: [T] = []
        while true {
            let code = sqlite3_step(statement)
            if code == SQLITE_ROW {
                rows.append(map(Row(statement: statement)))
            } else if code == SQLITE_DONE {
                break
            } else {
                throw Failure(code: code, message: String(cString: sqlite3_errmsg(handle)))
            }
        }
        return rows
    }

    func transaction(_ body: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try exec("BEGIN IMMEDIATE;")
        do {
            try body()
            try exec("COMMIT;")
        } catch {
            try? exec("ROLLBACK;")
            throw error
        }
    }

    // MARK: - 内部

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw Failure(code: sqlite3_errcode(handle), message: String(cString: sqlite3_errmsg(handle)))
        }
        return statement
    }

    private func bind(_ statement: OpaquePointer?, _ values: [Value]) {
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            switch value {
            case .text(let string):
                sqlite3_bind_text(statement, index, string, -1, SQLITE_TRANSIENT)
            case .int(let number):
                sqlite3_bind_int64(statement, index, number)
            case .null:
                sqlite3_bind_null(statement, index)
            }
        }
    }

    struct Row {
        let statement: OpaquePointer?

        func text(_ index: Int32) -> String {
            guard let cString = sqlite3_column_text(statement, index) else { return "" }
            return String(cString: cString)
        }

        func optionalText(_ index: Int32) -> String? {
            sqlite3_column_type(statement, index) == SQLITE_NULL ? nil : text(index)
        }

        func int(_ index: Int32) -> Int64 {
            sqlite3_column_int64(statement, index)
        }
    }
}

/// sqlite3_bind_text 要求「由 SQLite 拷贝一份」；Swift 里没有这个宏，手动构造。
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
