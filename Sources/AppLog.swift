import Foundation

/// AppLog：CrashBox 自己的分级日志，逐条落盘。
///
/// 和 SelfCrash 的区别：
///   SelfCrash  只记「操作轨迹」，用 write() 直写，信号处理器安全，
///              但**只能存成一行行纯文本**，没有级别和分类。
///   AppLog     记「哪里发生了什么、失败了为什么」，有级别和分类，
///              用来事后查「检查更新为什么失败」这类问题。
///
/// 为什么不复用 SelfCrash：
///   它的写入路径要保证 async-signal-safe（信号处理器里也会写），
///   所以不能做锁、不能做字符串拼接、不能分配内存。
///   日志要分级分类就必须用普通字符串，两者约束冲突，只能分开。
enum AppLog {

    enum Level: String {
        case debug = "DBG"
        case info  = "INF"
        case warn  = "WRN"
        case error = "ERR"
    }

    enum Cat {
        static let life  = "life"
        static let net   = "net"
        static let http  = "http"
        static let file  = "file"
        static let ui    = "ui"
    }

    struct Line {
        let at: Date
        let level: Level
        let cat: String
        let text: String

        var formatted: String {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm:ss.SSS"
            return "\(f.string(from: at)) \(level.rawValue) [\(cat)] \(text)"
        }
    }

    // MARK: - 存储

    private static let lock = NSLock()
    private static var ring: [Line] = []
    private static let ringLimit = 3000

    /// 日志文件：跟 selfcrash.log 放同一个 Documents 目录，
    /// 这样「自身日志」页和抓包页都能拿到，也都在 iTunes 文件共享范围内。
    static var fileURL: URL {
        let fm = FileManager.default
        if let docs = fm.urls(for: .documentDirectory,
                              in: .userDomainMask).first {
            return docs.appendingPathComponent("applog.log")
        }
        return URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("applog.log")
    }

    // MARK: - 写

    static func d(_ cat: String, _ text: String) { write(.debug, cat, text) }
    static func i(_ cat: String, _ text: String) { write(.info, cat, text) }
    static func w(_ cat: String, _ text: String) { write(.warn, cat, text) }
    static func e(_ cat: String, _ text: String) { write(.error, cat, text) }

    private static func write(_ level: Level, _ cat: String, _ text: String) {
        let line = Line(at: Date(), level: level, cat: cat, text: text)

        // 锁要包住「进缓冲 + 落盘」两步，否则多线程写同一文件会串行
        lock.lock()
        ring.append(line)
        if ring.count > ringLimit {
            ring.removeFirst(ring.count - ringLimit)
        }
        appendToFile(line.formatted)
        lock.unlock()
    }

    /// 写一条日志到文件
    ///
    /// **必须 fsync**。`FileHandle.write` 只是写进内核页缓存，
    /// 进程被 SIGSEGV / SIGKILL 杀掉时，页缓存里还没落盘的部分直接丢 ——
    /// 恰恰是「崩溃前最后几行」这种最需要的内容。
    ///
    /// 实测：不加 fsync 时，崩溃前那条日志经常不在文件里，
    /// 抓到的是崩溃前好几次操作的内容，看不出问题出在哪一步。
    ///
    /// 代价：每条一次 fsync，比纯写慢。但日志量小（一次操作几十行），
    /// 相对崩溃时丢线索的代价，这点开销值得。
    private static func appendToFile(_ s: String) {
        guard let data = (s + "\n").data(using: .utf8) else { return }
        let url = fileURL

        if !FileManager.default.fileExists(atPath: url.path) {
            // 首次创建也要走 fsync 路径，不能直接用 Data.write
            guard let h = try? FileHandle(forWritingTo:
                { FileManager.default.createFile(atPath: url.path, contents: nil)
                  return url }()) else { return }
            defer { try? h.close() }
            try? h.write(contentsOf: data)
            try? h.synchronize()
            return
        }

        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        _ = try? h.seekToEnd()
        try? h.write(contentsOf: data)
        // 关键：强制刷盘
        try? h.synchronize()
    }

    // MARK: - 读

    static func recent(limit: Int = 400) -> [Line] {
        lock.lock()
        defer { lock.unlock() }
        if ring.count <= limit { return ring }
        return Array(ring.suffix(limit))
    }

    /// 合并「文件历史 + 内存未落盘」的完整文本
    static func exportText(header: String = "") -> String {
        var out = ""
        if !header.isEmpty {
            out += header + "\n"
            out += String(repeating: "=", count: 60) + "\n\n"
        }

        let url = fileURL
        var fileLines: [String] = []
        if let data = try? Data(contentsOf: url),
           let s = String(data: data, encoding: .utf8) {
            fileLines = s.split(separator: "\n", omittingEmptySubsequences: true)
                .map(String.init)
        }

        var merged = fileLines
        let existing = Set(merged)
        for l in recent(limit: ringLimit).map({ $0.formatted }) where !existing.contains(l) {
            merged.append(l)
        }

        if merged.isEmpty {
            out += "(没有任何日志)"
        } else {
            out += merged.joined(separator: "\n")
        }
        return out
    }

    static var fileSizeText: String {
        guard let attrs = try? FileManager.default
            .attributesOfItem(atPath: fileURL.path),
              let n = attrs[.size] as? NSNumber else {
            return "无"
        }
        return ByteCountFormatter.string(fromByteCount: n.int64Value,
                                         countStyle: .file)
    }

    static func clear() {
        lock.lock()
        ring.removeAll()
        lock.unlock()
        try? FileManager.default.removeItem(at: fileURL)
    }

    // MARK: - 便捷

    /// 记一条错误，带完整 NSError 链
    static func error(_ cat: String, _ what: String, _ err: Error?) {
        guard let e = err as NSError? else {
            write(.error, cat, what)
            return
        }
        var parts = ["\(what): \(e.localizedDescription)",
                     "domain=\(e.domain) code=\(e.code)"]
        if !e.userInfo.isEmpty {
            let kv = e.userInfo.map { "\($0.key)=\($0.value)" }
                .joined(separator: ", ")
            parts.append("userInfo={\(kv)}")
        }
        if let u = e.userInfo[NSUnderlyingErrorKey] as? NSError {
            parts.append("underlying=[\(u.domain) \(u.code)] \(u.localizedDescription)")
        }
        write(.error, cat, parts.joined(separator: " | "))
    }
}
