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
    struct Trace: Sendable {
        init() {}
        let id = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12))
        private let start = ProcessInfo.processInfo.systemUptime
        var elapsed: Int { max(0, Int((ProcessInfo.processInfo.systemUptime - start) * 1000)) }
    }
    struct Info: Codable, Sendable {
        let code: String
        let source: String
        let function: String
        let line: UInt
        let trace: String?
        let elapsedMs: Int?
        let httpStatus: Int?
        var label: String {
            var parts = [code]
            if let id = trace { parts.append("#" + id) }
            if let n = elapsedMs { parts.append("+\(n) ms") }
            if let n = httpStatus { parts.append("HTTP \(n)") }
            parts.append("\(source):\(line) · \(function)")
            return parts.joined(separator: " · ")
        }
    }
    struct Entry: Identifiable {
        let id: Int64
        let date: Date
        let category: Category
        let level: Level
        let message: String
        let info: Info?
        var detail: String { info?.label ?? "旧版记录，无诊断字段" }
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
                (word.isEmpty || "\(row.category.rawValue) \(row.level.rawValue) \(row.message) \(row.detail)"
                    .localizedCaseInsensitiveContains(word))
            }
        }
    }

    static func exportText(_ rows: [Entry]) -> String {
        let utc = ISO8601DateFormatter()
        utc.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["# 车镜 · 本机日志 · \(rows.count) 条 · UTC"]
        for row in rows {
            lines.append("\(utc.string(from: row.date)) \(row.category.rawValue) \(row.level.rawValue) \(row.message)  [\(row.detail)]")
        }
        return lines.joined(separator: "\n")
    }

    static func exportArchive(_ rows: [Entry]) throws -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let events = rows.map { row -> [String: Any] in
            var item: [String: Any] = ["timestamp": iso.string(from: row.date), "category": row.category.rawValue,
                                      "level": row.level.rawValue, "message": row.message]
            if let info = row.info {
                item["diagnostic"] = ["code":info.code,"source":info.source,"function":info.function,
                                      "line":info.line,"trace":info.trace as Any? ?? NSNull(),
                                      "elapsed_ms":info.elapsedMs as Any? ?? NSNull(),
                                      "http_status":info.httpStatus as Any? ?? NSNull()]
            } else { item["diagnostic"] = NSNull() }
            return item
        }
        let jsonLines = try events.map { value -> String in
            let data = try JSONSerialization.data(withJSONObject:value, options:[.sortedKeys, .fragmentsAllowed])
            return String(decoding:data, as:UTF8.self)
        }.joined(separator:"\n")
        let errors = rows.filter { $0.level == .error }
        let counts = Dictionary(grouping: rows, by: { $0.category.rawValue }).mapValues(\.count)
        let summary: [String: Any] = ["version": Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "test", "format":"chejing-log-1","count":rows.count,"timezone":"UTC",
          "created_at":iso.string(from:Date()),"range_start":rows.last.map { iso.string(from:$0.date) } as Any? ?? NSNull(),
          "range_end":rows.first.map { iso.string(from:$0.date) } as Any? ?? NSNull(),"errors":errors.count,
          "categories":counts,"privacy":"Local diagnostic export. Phone numbers, SMS codes, tokens and request bodies are not recorded."]
        let summaryData = try JSONSerialization.data(withJSONObject:summary, options:[.sortedKeys,.prettyPrinted])
        let files: [(String,Data)] = [("logs.txt",Data(exportText(rows).utf8)),("events.jsonl",Data((jsonLines + (jsonLines.isEmpty ? "" : "\n")).utf8)),
          ("errors.txt",Data(exportText(errors).utf8)),("summary.json",summaryData)]
        func u16(_ x: UInt16) -> Data { Data([UInt8(x & 255),UInt8(x >> 8)]) }
        func u32(_ x: UInt32) -> Data { Data([UInt8(x & 255),UInt8((x >> 8) & 255),UInt8((x >> 16) & 255),UInt8(x >> 24)]) }
        func crc(_ data: Data) -> UInt32 {
            var c: UInt32 = 0xffffffff
            for byte in data { c ^= UInt32(byte); for _ in 0..<8 { c = (c & 1) == 1 ? (c >> 1) ^ 0xedb88320 : c >> 1 } }
            return c ^ 0xffffffff
        }
        var archive = Data(), central = Data()
        for (name,payload) in files {
            let filename = Data(name.utf8), checksum = crc(payload), size = UInt32(payload.count), offset = UInt32(archive.count)
            archive.append(u32(0x04034b50)); archive.append(u16(20)); archive.append(u16(0x0800)); archive.append(u16(0))
            archive.append(u16(0)); archive.append(u16(33)); archive.append(u32(checksum)); archive.append(u32(size)); archive.append(u32(size))
            archive.append(u16(UInt16(filename.count))); archive.append(u16(0)); archive.append(filename); archive.append(payload)
            central.append(u32(0x02014b50)); central.append(u16(20)); central.append(u16(20)); central.append(u16(0x0800)); central.append(u16(0))
            central.append(u16(0)); central.append(u16(33)); central.append(u32(checksum)); central.append(u32(size)); central.append(u32(size))
            central.append(u16(UInt16(filename.count))); central.append(u16(0)); central.append(u16(0)); central.append(u16(0)); central.append(u16(0))
            central.append(u32(0)); central.append(u32(offset)); central.append(filename)
        }
        let start = UInt32(archive.count); archive.append(central)
        archive.append(u32(0x06054b50)); archive.append(u16(0)); archive.append(u16(0)); archive.append(u16(UInt16(files.count)))
        archive.append(u16(UInt16(files.count))); archive.append(u32(UInt32(central.count))); archive.append(u32(start)); archive.append(u16(0))
        return archive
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
        CREATE TABLE IF NOT EXISTS log_info(log_id INTEGER PRIMARY KEY, metadata TEXT NOT NULL);
        CREATE TRIGGER IF NOT EXISTS trim_info AFTER DELETE ON logs BEGIN
            DELETE FROM log_info WHERE log_id = OLD.id;
        END;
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
    func record(_ category: Category, _ level: Level, _ event: StaticString,
                code: StaticString = "EVENT", trace: Trace? = nil, http: Int? = nil,
                file: StaticString = #fileID, function: StaticString = #function, line: UInt = #line) {
        let message = event.description
        guard !message.isEmpty, message.utf8.count <= 384,
              message.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else { return }
        let stamp = Date().timeIntervalSince1970
        let source = String(file.description.split(separator: "/").last ?? "unknown")
        let info = Info(code: code.description, source: source, function: function.description,
                        line: line, trace: trace?.id, elapsedMs: trace?.elapsed,
                        httpStatus: http.flatMap { (100...599).contains($0) ? $0 : nil })
        queue.async { [self] in
            guard let db = db, current.accepts(level) else { return }
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt); notify() }
            guard let data = try? JSONEncoder().encode(info),
                  sqlite3_exec(db, "BEGIN IMMEDIATE", nil, nil, nil) == SQLITE_OK else { failed = true; return }
            var committed = false
            defer { if !committed { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) } }
            let sql = "INSERT INTO logs(stamp, category, level, message) VALUES(?, ?, ?, ?)"
            let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_bind_double(stmt, 1, stamp) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 2, category.rawValue, -1, copy) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 3, level.rawValue, -1, copy) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 4, message, -1, copy) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE else { failed = true; return }
            sqlite3_finalize(stmt); stmt = nil
            let metaSQL = "INSERT INTO log_info(log_id, metadata) VALUES(last_insert_rowid(), ?)"
            guard sqlite3_prepare_v2(db, metaSQL, -1, &stmt, nil) == SQLITE_OK,
                  sqlite3_bind_text(stmt, 1, String(decoding: data, as: UTF8.self), -1, copy) == SQLITE_OK,
                  sqlite3_step(stmt) == SQLITE_DONE,
                  sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { failed = true; return }
            committed = true
        }
    }

    func entries() -> [Entry] {
        queue.sync {
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            let sql = "SELECT id, stamp, category, level, message, metadata FROM logs LEFT JOIN log_info ON logs.id=log_info.log_id ORDER BY id DESC"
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
                let metadata = sqlite3_column_text(stmt, 5).flatMap { raw in
                    try? JSONDecoder().decode(Info.self, from: Data(String(cString: raw).utf8))
                }
                result.append(Entry(id: sqlite3_column_int64(stmt, 0),
                                    date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                                    category: category, level: level, message: String(cString: m), info: metadata))
                status = sqlite3_step(stmt)
            }
            guard status == SQLITE_DONE else { failed = true; return [] }
            return result
        }
    }
}
