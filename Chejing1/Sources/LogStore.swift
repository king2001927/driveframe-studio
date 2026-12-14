import Foundation
import SQLite3

final class LogStore: @unchecked Sendable {
    enum Category: String, CaseIterable {
        case login = "登录", vehicle = "车况", control = "车控"
        case api = "接口", bluetooth = "蓝牙", app = "应用"
    }
    enum Level: String, CaseIterable {
        case error = "错误", normal = "常规", detail = "详细"
    }
    enum Mode: Int, CaseIterable {
        case error, standard, detail
        var title: String { ["仅错误", "标准", "详细"][rawValue] }
        func accepts(_ level: Level) -> Bool {
            level == .error || self == .detail || (self == .standard && level == .normal)
        }
    }
    struct Entry: Identifiable {
        let id: Int64
        let date: Date
        let category: Category
        let level: Level
        let message: String
    }
    struct Filter {
        var keyword = ""
        var since: Date? = nil
        var category: Category? = nil
        var level: Level? = nil

        func apply(to entries: [Entry]) -> [Entry] {
            let word = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            return entries.filter { row in
                (category == nil || category == row.category) &&
                (level == nil || level == row.level) &&
                (since == nil || row.date >= (since ?? .distantPast)) &&
                (word.isEmpty || "\(row.category.rawValue) \(row.level.rawValue) \(row.message)"
                    .localizedCaseInsensitiveContains(word))
            }
        }
    }

    static func exportText(_ rows: [Entry]) -> String {
        let utc = ISO8601DateFormatter()
        utc.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["# 车镜 · 本机日志 · \(rows.count) 条 · UTC"]
        for row in rows {
            lines.append("\(utc.string(from: row.date)) \(row.category.rawValue) \(row.level.rawValue) \(row.message)")
        }
        return lines.joined(separator: "\n")
    }

    static let capacity = 2000
    static let changed = Notification.Name("chejing.logs.changed")
    static let shared: LogStore = {
        let fm = FileManager.default
        do {
            var folder = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true).appendingPathComponent("ChejingLogs", isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            return LogStore(path: folder.appendingPathComponent("events.sqlite").path)
        } catch { return LogStore(path: nil) }
    }()

    private let queue = DispatchQueue(label: "chejing.logs.sqlite")
    private var db: OpaquePointer?
    private var current = Mode.standard
    private var failed = false
    var mode: Mode { queue.sync { current } }
    var storageOK: Bool { queue.sync { db != nil && !failed } }

    init(path: String?) {
        var handle: OpaquePointer?
        guard let path = path, sqlite3_open(path, &handle) == SQLITE_OK, let connection = handle else {
            sqlite3_close(handle)
            return
        }
        sqlite3_busy_timeout(connection, 500)
        let schema = """
        PRAGMA secure_delete=ON;
        CREATE TABLE IF NOT EXISTS logs(id INTEGER PRIMARY KEY AUTOINCREMENT,
            stamp REAL NOT NULL, category TEXT NOT NULL, level TEXT NOT NULL, message TEXT NOT NULL);
        CREATE TRIGGER IF NOT EXISTS trim_logs AFTER INSERT ON logs BEGIN
            DELETE FROM logs WHERE id <= (SELECT id FROM logs ORDER BY id DESC LIMIT 1 OFFSET \(Self.capacity));
        END;
        CREATE TABLE IF NOT EXISTS preference(id INTEGER PRIMARY KEY, mode INTEGER NOT NULL);
        INSERT OR IGNORE INTO preference VALUES(1, \(Mode.standard.rawValue));
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_exec(connection, schema, nil, nil, nil) == SQLITE_OK,
              sqlite3_prepare_v2(connection, "SELECT mode FROM preference WHERE id=1", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW,
              let saved = Mode(rawValue: Int(sqlite3_column_int(stmt, 0))) else {
            sqlite3_close_v2(connection)
            return
        }
        current = saved
        db = connection
    }
    deinit { sqlite3_close(db) }

    private func notify() {
        DispatchQueue.main.async { [weak self] in
            guard let store = self else { return }
            NotificationCenter.default.post(name: Self.changed, object: store)
        }
    }

    @discardableResult func setMode(_ value: Mode) -> Bool {
        queue.sync {
            guard let db = db, sqlite3_exec(db, "UPDATE preference SET mode=\(value.rawValue) WHERE id=1", nil, nil, nil) == SQLITE_OK else { return false }
            current = value
            notify()
            return true
        }
    }

    @discardableResult func clear() -> Bool {
        queue.sync {
            guard let db = db, sqlite3_exec(db, "DELETE FROM logs", nil, nil, nil) == SQLITE_OK else { return false }
            failed = false
            notify()
            return true
        }
    }

    // Only audited literal phrases, never request data, identifiers or error descriptions.
    // Queue writes off the caller's thread. Every synchronous read is also a barrier.
    func record(_ category: Category, _ level: Level, _ event: StaticString) {
        let message = event.description
        guard !message.isEmpty, message.utf8.count <= 384,
              message.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return }
        let stamp = Date().timeIntervalSince1970
        queue.async { [self] in
            guard let db = db, current.accepts(level) else { return }
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt); notify() }
            let sql = "INSERT INTO logs(stamp, category, level, message) VALUES(?, ?, ?, ?)"
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_bind_double(stmt, 1, stamp) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 2, category.rawValue, -1, copy) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 3, level.rawValue, -1, copy) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 4, message, -1, copy) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else { failed = true; return }
        }
    }

    func entries() -> [Entry] {
        queue.sync {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT id, stamp, category, level, message FROM logs ORDER BY id DESC"
            guard let db = db, sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                failed = true
                return []
            }
            var result: [Entry] = []
            var status = sqlite3_step(stmt)
            while status == SQLITE_ROW {
                guard let c = sqlite3_column_text(stmt, 2), let l = sqlite3_column_text(stmt, 3),
                      let m = sqlite3_column_text(stmt, 4),
                      let category = Category(rawValue: String(cString: c)),
                      let level = Level(rawValue: String(cString: l)) else { failed = true; return [] }
                result.append(Entry(id: sqlite3_column_int64(stmt, 0),
                                    date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                                    category: category, level: level, message: String(cString: m)))
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { failed = true; return [] }
            return result
        }
    }
}
