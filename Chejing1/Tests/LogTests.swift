import Foundation

@main
struct LogTests {
    static func main() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let path = dir.appendingPathComponent("test.sqlite").path
        do {
            let log = LogStore(path: path)
            precondition(log.storageOK && log.mode == .standard)
            log.record(.login, .normal, "登录成功")
            log.record(.api, .detail, "收到响应")
            log.record(.vehicle, .error, "车况读取失败")
            precondition(log.entries().map { $0.message } == ["车况读取失败", "登录成功"])
            precondition(log.setMode(.error))
            log.record(.login, .normal, "退出登录")
            log.record(.control, .detail, "提交车控请求")
            log.record(.bluetooth, .error, "蓝牙连接失败")
            precondition(log.entries().count == 3)
            precondition(log.setMode(.detail))
            log.record(.control, .normal, "车控已提交")
            log.record(.api, .detail, "API 请求已返回")
            log.record(.app, .error, "应用启动失败")
            log.record(.app, .normal, "")
            log.record(.app, .normal, "多行\n事件")
            let all = log.entries()
            precondition(all.count == 6 && all.first?.category == .app)
            let errors = LogStore.Filter(keyword: " 失败 ", level: .error).apply(to: all)
            precondition(errors.count == 3)
            let query = LogStore.Filter(keyword: "api", since: all[1].date, category: .api, level: .detail)
            let matches = query.apply(to: all)
            precondition(matches.map { $0.id } == [all[1].id])
            precondition(LogStore.Filter(since: .distantFuture).apply(to: all).isEmpty)
            precondition(LogStore.Filter(category: .vehicle, level: .detail).apply(to: all).isEmpty)
            let text = LogStore.exportText(matches)
            precondition(text.contains("1 条 · UTC") && text.contains("Z 接口 详细 API 请求已返回"))
            precondition(!text.contains("登录成功") && text.split(separator: "\n").count == 2)
        }
        let reopened = LogStore(path: path)
        precondition(reopened.mode == .detail && reopened.entries().count == 6)
        precondition(reopened.clear() && reopened.entries().isEmpty)
        precondition(reopened.mode == .detail)
        let memory = LogStore(path: ":memory:")
        memory.record(.app, .normal, "最早事件")
        DispatchQueue.concurrentPerform(iterations: 2000) { _ in
            memory.record(.vehicle, .normal, "开始读取车况")
        }
        let rows = memory.entries()
        precondition(memory.storageOK && rows.count == 2000)
        precondition(rows.first?.id == 2001 && rows.last?.id == 2)
        precondition(Set(rows.map { $0.id }).count == 2000)
        precondition(!LogStore.exportText(rows).contains("最早事件"))
        let bad = LogStore(path: dir.path)
        precondition(!bad.storageOK && !bad.clear() && !bad.setMode(.detail))
        print("LogTests passed")
    }
}
