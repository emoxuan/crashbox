import UIKit

/// 一条崩溃记录
struct CrashEntry {
    let path: String
    let name: String
    let appName: String
    let date: Date
    let size: UInt64
    /// 从 .ips 第一行 JSON 里解出来的元数据（可能为空）
    let bundleID: String
    let appVersion: String
    /// 崩溃类型，如 EXC_BAD_ACCESS / SIGSEGV
    let exceptionType: String
    let signal: String
    /// 崩溃线程的第一帧（最有用的一行）
    let topFrame: String

    /// 格式化结果**在扫描时就算好存起来**
    ///
    /// 原来是 computed property，每次访问都新建一个 ByteCountFormatter /
    /// DateFormatter。列表每渲染一行要访问两次，606 行就是一千多个对象；
    /// 而 SwiftUI 的 body 会反复求值，实际数字还要翻几倍。
    ///
    /// DateFormatter 创建开销极大，iPad 屏幕大、一次布局的行数是 iPhone 的
    /// 好几倍，内存和 CPU 同时被打满 —— 实测 iPad + iOS 16.4.1 上
    /// 扫描完成、列表一出来就 EXC_BAD_ACCESS。
    ///
    /// 改成 stored property：扫描时算一次，渲染时零成本。
    let sizeText: String
    let dateText: String
}

/// 扫描崩溃日志目录
///
/// 关沙盒后可以读系统目录。这里列多个候选路径，
/// 因为不同 iOS 版本位置略有差异。
final class CrashScanner {

    static let shared = CrashScanner()

    /// 共享 formatter
    ///
    /// 扫描在后台线程串行跑，这两个只在 scan() 里用，没有并发问题。
    /// 关键是**不要每行新建** —— 见 CrashEntry 里 sizeText/dateText 的注释。
    private static let sharedSizeFormatter: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    private static let sharedDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()

    /// 常见崩溃日志目录
    var searchDirs: [String] {
        [
            "/var/mobile/Library/Logs/CrashReporter",
            "/private/var/mobile/Library/Logs/CrashReporter",
            "/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs",
            "/private/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs",
            "/var/mobile/Library/Logs/CrashReporter/DiagnosticLogs/symptoms",
            "/var/mobile/Library/Logs/CrashReporter/Retired",
        ]
    }

    /// 目录状态，给环境检查页用
    ///
    /// 为什么要区分「不存在」和「读不到」：
    /// 不同 iOS 版本的日志目录不一样，symptoms 这种在某些版本上本来就没有。
    /// 用 ❌ 显示会让人以为权限坏了，其实是正常的。
    struct DirStatus: Identifiable {
        let path: String
        /// 路径存在（能 stat 到）
        let exists: Bool
        /// 能列出内容（权限够）
        let readable: Bool
        /// 该目录下的 .ips / .crash 文件数
        let fileCount: Int
        /// 是否与前面某个路径指向同一个真实目录
        /// （/var 是 /private/var 的符号链接，两串写法会指向同一处）
        let duplicateOf: String?

        var id: String { path }

        /// 三态：有文件 / 空 / 不存在
        var state: State {
            if !exists { return .missing }
            if !readable { return .denied }
            return fileCount > 0 ? .hasFiles : .empty
        }

        enum State {
            case hasFiles       // 有日志，正常
            case empty          // 目录在但是空的
            case missing        // 目录不存在（某些 iOS 版本正常）
            case denied         // 存在但读不了（权限问题）
        }
    }

    /// 逐个检查扫描路径的实际状态
    func dirStatuses() -> [DirStatus] {
        let fm = FileManager.default
        var out: [DirStatus] = []
        var seenReal: [String: String] = [:]     // 真实路径 -> 首次出现的原始写法

        for path in searchDirs {
            let exists = fm.fileExists(atPath: path)
            var readable = false
            var count = 0

            if exists {
                if let items = try? fm.contentsOfDirectory(atPath: path) {
                    readable = true
                    count = items.filter {
                        let l = $0.lowercased()
                        return l.hasSuffix(".ips") || l.hasSuffix(".crash")
                    }.count
                }
            }

            // 解析符号链接，识别重复
            let real = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
            var dup: String?
            if let first = seenReal[real] {
                dup = first
            } else {
                seenReal[real] = path
            }

            out.append(DirStatus(path: path, exists: exists, readable: readable,
                                 fileCount: count, duplicateOf: dup))
        }
        return out
    }

    /// 扫描全部崩溃日志，按时间倒序
    func scan() -> [CrashEntry] {
        var out: [CrashEntry] = []
        let fm = FileManager.default

        for dir in searchDirs {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }

            for name in items {
                let lower = name.lowercased()
                guard lower.hasSuffix(".ips") || lower.hasSuffix(".crash") else { continue }

                let full = (dir as NSString).appendingPathComponent(name)
                guard let attr = try? fm.attributesOfItem(atPath: full) else { continue }

                let size = (attr[.size] as? NSNumber)?.uint64Value ?? 0
                let date = (attr[.modificationDate] as? Date) ?? Date()

                let meta = Self.parseHeader(path: full)
                out.append(CrashEntry(
                    path: full,
                    name: name,
                    appName: meta.appName.isEmpty ? Self.appNameFromFileName(name) : meta.appName,
                    date: meta.timestamp ?? date,
                    size: size,
                    bundleID: meta.bundleID,
                    appVersion: meta.appVersion,
                    exceptionType: meta.exceptionType,
                    signal: meta.signal,
                    topFrame: meta.topFrame,
                    sizeText: Self.sharedSizeFormatter
                        .string(fromByteCount: Int64(size)),
                    dateText: Self.sharedDateFormatter
                        .string(from: meta.timestamp ?? date)
                ))
            }
        }

        // 同一文件可能在多个候选目录里出现，按 path 去重
        var seen = Set<String>()
        out = out.filter { seen.insert($0.path).inserted }

        out.sort { $0.date > $1.date }
        return out
    }

    static func appNameFromFileName(_ name: String) -> String {
        // LocationSimulation-2026-11-30-230433.ips → LocationSimulation
        var base = name
        for ext in [".ips", ".crash"] where base.lowercased().hasSuffix(ext) {
            base = String(base.dropLast(ext.count))
        }
        // 去掉末尾的日期段：-YYYY-MM-DD-HHMMSS
        let parts = base.components(separatedBy: "-")
        if parts.count >= 4 {
            return parts.dropLast(4).joined(separator: "-")
        }
        return base
    }

    /// 解析 .ips 头部
    ///
    /// 格式：第一行是一个 JSON（元数据），后面是正文 JSON。
    /// 老版本 .crash 是纯文本，这里做兼容。
    static func parseHeader(path: String) -> (
        appName: String, bundleID: String, appVersion: String,
        timestamp: Date?, exceptionType: String, signal: String, topFrame: String
    ) {
        var result: (String, String, String, Date?, String, String, String) = ("", "", "", nil, "", "", "")

        guard let handle = FileHandle(forReadingAtPath: path) else { return result }
        defer { try? handle.close() }

        // 只读前 64KB，头部信息足够了
        let data = handle.readData(ofLength: 64 * 1024)
        guard !data.isEmpty else { return result }

        // 不是所有 .ips 都是纯 UTF-8，逐个兜底
        let text: String
        if let s = String(data: data, encoding: .utf8) {
            text = s
        } else if let s = String(data: data, encoding: .isoLatin1) {
            text = s
        } else {
            text = String(decoding: data, as: UTF8.self)
        }

        let lines = text.components(separatedBy: "\n")
        guard let first = lines.first else { return result }

        // 第一行 JSON
        if let d = first.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            result.0 = obj["app_name"] as? String ?? ""
            result.1 = obj["bundleID"] as? String ?? obj["app_name"] as? String ?? ""
            result.2 = obj["app_version"] as? String ?? ""

            if let ts = obj["timestamp"] as? String {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
                f.locale = Locale(identifier: "en_US_POSIX")
                if let d = f.date(from: ts) {
                    result.3 = d
                } else {
                    // 退回宽松解析
                    let f2 = DateFormatter()
                    f2.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
                    result.3 = f2.date(from: ts)
                }
            }
        }

        // 正文里找 exception 和第一帧
        //
        // 用正则**捕获组**精确取引号内的内容。
        //
        // 这里以前是：
        //     String(text[m]).replacingOccurrences(of: ":", with: "")
        // 意图是去掉 `"symbol": "` 中间那个冒号，
        // 但它把符号名里的冒号也一起删了 ——
        //     CI::GLContext::GLContext  →  CIGLContextGLContext
        // C++ / Swift 的符号大量含 `::`，这个 bug 一直没被发现，
        // 因为界面上只是少了几帧的文字差别。
        //
        // 是单元测试抓到的（testParseHeaderExtractsTopFrame）。
        if let range = text.range(of: "\"exception\"") {
            let tail = String(text[range.lowerBound...].prefix(600))
            result.4 = Self.captureResult("\"type\"\\s*:\\s*\"([^\"]+)\"", in: tail) ?? ""
            result.5 = Self.captureResult("\"signal\"\\s*:\\s*\"([^\"]+)\"", in: tail) ?? ""
        }

        // 找第一个带 symbol 的帧（通常是崩溃点附近）
        result.6 = Self.captureResult("\"symbol\"\\s*:\\s*\"([^\"]{4,80})\"", in: text) ?? ""

        return result
    }

    /// 用正则的捕获组取内容
    ///
    /// 不能用「整段匹配再 replace 掉键名和冒号」那种写法 ——
    /// 值本身可能含冒号（C++ 的 `::`、URL 的 `http://`、时间 `12:34`）。
    private static func captureResult(_ pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              m.numberOfRanges > 1,
              m.range(at: 1).location != NSNotFound else { return nil }
        return ns.substring(with: m.range(at: 1))
    }
}
