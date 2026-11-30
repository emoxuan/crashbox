import Foundation

/// 崩溃日志判读
///
/// 直接把 `.ips` 的 JSON 摊给用户没用 —— 几万字，没人看得懂。
/// 这里把关键结论提炼成几行，放在详情页顶部。
///
/// 判读规则来自实际踩坑（详见 skill 的 crash-logs.md）：
/// - `faultingThread` 不可靠，可能指向只有调度器帧的线程
/// - `EXC_BREAKPOINT` + `rawCodes[0]==1` 是代码主动 trap，不是野指针
/// - `.appex/` 说明是扩展崩溃，不是主 App
/// - 存活时长能区分「加载期崩」和「运行时崩」
struct CrashAnalysis {

    /// 概括性结论，一句话
    let headline: String

    /// 分条说明
    let details: [Detail]

    /// 崩溃路径上的关键帧（最多 8 条）
    let frames: [Frame]

    struct Detail {
        let label: String
        let value: String
        /// 这一条是否值得注意（标红）
        let important: Bool
    }

    struct Frame {
        let index: Int
        let image: String
        let symbol: String
        let offset: UInt64
        /// 是否是系统框架
        let isSystem: Bool
    }

    // MARK: - 解析

    /// 从文件解析并判读
    static func analyze(path: String) -> CrashAnalysis? {
        guard let raw = try? Data(contentsOf: URL(fileURLWithPath: path)),
              let text = String(data: raw, encoding: .utf8) ?? String(data: raw, encoding: .isoLatin1)
        else { return nil }

        // 第一行是元数据 JSON，后面是正文 JSON
        guard let nl = text.firstIndex(of: "\n") else { return nil }
        let metaLine = String(text[text.startIndex..<nl])
        let bodyText = String(text[text.index(after: nl)...])

        let meta = (try? JSONSerialization.jsonObject(
            with: Data(metaLine.utf8))) as? [String: Any] ?? [:]
        guard let body = (try? JSONSerialization.jsonObject(
            with: Data(bodyText.utf8))) as? [String: Any] else {
            return nil
        }

        return build(meta: meta, body: body)
    }

    // MARK: - 构造判读

    private static func build(meta: [String: Any], body: [String: Any]) -> CrashAnalysis {
        let exc = body["exception"] as? [String: Any] ?? [:]
        let etype = exc["type"] as? String ?? ""
        let signal = exc["signal"] as? String ?? ""
        let subtype = exc["subtype"] as? String ?? ""
        let rawCodes = exc["rawCodes"] as? [Int] ?? []

        let images = body["usedImages"] as? [[String: Any]] ?? []
        let threads = body["threads"] as? [[String: Any]] ?? []
        let procName = body["procName"] as? String ?? (meta["app_name"] as? String ?? "?")
        let procPath = body["procPath"] as? String ?? ""

        var details: [Detail] = []

        // ---- 1. 崩溃类型（最重要的一条）----
        var headline = "无法判断"

        if etype == "EXC_BREAKPOINT" && rawCodes.first == 1 {
            let hasSwift = images.contains {
                ($0["name"] as? String)?.lowercased().contains("swift") == true
            }
            headline = "代码主动 trap（不是内存问题）"
            details.append(Detail(
                label: "异常",
                value: "EXC_BREAKPOINT / SIGTRAP（BRK 指令）",
                important: false))
            if hasSwift {
                details.append(Detail(
                    label: "可能原因",
                    value: "强制解包 nil / fatalError / 数组越界（有 Swift 运行时）",
                    important: true))
            } else {
                details.append(Detail(
                    label: "可能原因",
                    value: "NSAssert 失败 / __builtin_trap（无 Swift 运行时）",
                    important: true))
            }
        } else if etype == "EXC_BAD_ACCESS" && signal == "SIGSEGV" {
            headline = "访问了无效内存"
            details.append(Detail(
                label: "异常",
                value: "EXC_BAD_ACCESS / SIGSEGV",
                important: false))
            if !subtype.isEmpty {
                details.append(Detail(label: "地址", value: subtype, important: false))
            }
            details.append(Detail(
                label: "可能原因",
                value: "野指针 / 访问已释放对象 / 数组越界",
                important: true))
        } else if etype == "EXC_CRASH" && signal == "SIGABRT" {
            headline = "未捕获的异常导致 abort"
            details.append(Detail(
                label: "异常", value: "EXC_CRASH / SIGABRT", important: false))

            // SIGABRT 的真实原因通常在 asi 里
            if let asi = body["asi"] as? [String: [String]],
               let first = asi.values.first?.first {
                details.append(Detail(label: "真实原因", value: first, important: true))
            }
        } else if etype == "EXC_RESOURCE" {
            headline = "资源超限被系统终止"
            details.append(Detail(
                label: "异常", value: "EXC_RESOURCE / \(signal)", important: false))
            details.append(Detail(
                label: "说明", value: "内存或 CPU 超出限制，系统强制结束",
                important: true))
        } else if !etype.isEmpty {
            headline = "\(etype) / \(signal)"
            details.append(Detail(
                label: "异常", value: "\(etype) / \(signal)", important: false))
        }

        // ---- 2. 进程归属 ----
        if procPath.contains(".appex/") {
            details.append(Detail(
                label: "崩溃进程",
                value: "\(procName)（扩展，非主 App）",
                important: true))
            details.append(Detail(
                label: "影响",
                value: "主 App 能启动，只是扩展功能失效",
                important: false))
        } else {
            details.append(Detail(
                label: "崩溃进程", value: procName, important: false))
        }

        // ---- 3. 存活时长 ----
        if let launch = body["procLaunch"] as? String,
           let capture = body["captureTime"] as? String,
           let ms = deltaMs(from: launch, to: capture) {
            let msText = String(format: "%.0f 毫秒", ms)
            if ms < 300 {
                details.append(Detail(
                    label: "存活",
                    value: "\(msText)（加载阶段就崩了）",
                    important: true))
            } else if ms < 2000 {
                details.append(Detail(
                    label: "存活",
                    value: "\(msText)（初始化阶段）",
                    important: true))
            } else {
                details.append(Detail(
                    label: "存活", value: msText, important: false))
            }
        }

        // ---- 4. 挑崩溃线程（faultingThread 不可靠）----
        let (threadIdx, threadNote) = pickThread(body, images: images, threads: threads)
        if let note = threadNote {
            details.append(Detail(label: "线程", value: note, important: true))
        }

        // ---- 5. 提取崩溃帧 ----
        var frames: [Frame] = []
        if let ti = threadIdx, ti < threads.count {
            let list = threads[ti]["frames"] as? [[String: Any]] ?? []
            for (n, fr) in list.prefix(8).enumerated() {
                let ii = fr["imageIndex"] as? Int ?? 0
                let img = ii < images.count
                    ? (images[ii]["name"] as? String ?? "?") : "?"
                frames.append(Frame(
                    index: n,
                    image: img,
                    symbol: fr["symbol"] as? String ?? "",
                    offset: UInt64(fr["imageOffset"] as? Int ?? 0),
                    isSystem: isSystemImage(img)))
            }
        }

        // ---- 6. 非系统镜像 ----
        let custom = Set(frames.filter { !$0.isSystem }.map { $0.image })
        if !custom.isEmpty {
            details.append(Detail(
                label: "问题所在",
                value: custom.sorted().joined(separator: ", "),
                important: true))
        }

        // ---- 7. 注入框架 ----
        let names = images.compactMap { $0["name"] as? String }
        let injects = ["CydiaSubstrate", "Substitute", "ElleKit",
                       "libhooker", "TweakInject"]
            .filter { s in names.contains { $0.contains(s) } }
        if !injects.isEmpty {
            details.append(Detail(
                label: "注入框架",
                value: injects.joined(separator: ", "),
                important: true))
        }

        return CrashAnalysis(headline: headline, details: details, frames: frames)
    }

    // MARK: - 线程选择
    //
    // 实测踩过：faultingThread 指向的线程全是 libdispatch 内部帧，
    // 真正崩的帧在主线程。只看 faultingThread 会得出错误结论。

    private static func pickThread(_ body: [String: Any],
                                   images: [[String: Any]],
                                   threads: [[String: Any]]) -> (Int?, String?) {
        guard !threads.isEmpty else { return (nil, nil) }

        let ft = body["faultingThread"] as? Int

        func names(_ i: Int) -> [String] {
            let frames = threads[i]["frames"] as? [[String: Any]] ?? []
            return frames.compactMap { fr -> String? in
                let ii = fr["imageIndex"] as? Int ?? 0
                return ii < images.count ? images[ii]["name"] as? String : nil
            }
        }

        func hasCustom(_ i: Int) -> Bool {
            names(i).contains { !isSystemImage($0) }
        }

        func isNoise(_ i: Int) -> Bool {
            let frames = threads[i]["frames"] as? [[String: Any]] ?? []
            let head = frames.prefix(2).compactMap { $0["symbol"] as? String }
            let noiseKeys = ["_dispatch_kevent_merge",
                             "_dispatch_event_loop_merge",
                             "_dispatch_workloop_worker_thread",
                             "_pthread_wqthread",
                             "start_wqthread"]
            return !head.isEmpty && head.allSatisfy { s in
                noiseKeys.contains { s.contains($0) }
            }
        }

        if let ft = ft, ft < threads.count {
            if hasCustom(ft) { return (ft, nil) }
            if !isNoise(ft) { return (ft, nil) }
        }

        for i in threads.indices where hasCustom(i) {
            return (i, "faultingThread=\(ft.map(String.init) ?? "?") 不可靠，"
                + "已改用线程 \(i)（栈里有非系统镜像）")
        }

        for (i, th) in threads.enumerated()
        where (th["queue"] as? String) == "com.apple.main-thread" {
            return (i, nil)
        }

        return (0, nil)
    }

    // MARK: - 工具

    private static let systemPrefixes = [
        "lib", "UIKit", "Foundation", "CoreFoundation", "CoreGraphics",
        "QuartzCore", "GraphicsServices", "dyld", "WidgetKit",
        "ExtensionFoundation", "SwiftUI", "Swift", "MapKit", "CoreLocation",
        "CFNetwork", "Security", "CoreData", "AVFoundation", "Metal",
        "CoreAnimation", "CoreImage", "Photos", "WebKit", "JavaScriptCore",
    ]

    static func isSystemImage(_ name: String) -> Bool {
        systemPrefixes.contains { name.hasPrefix($0) }
    }

    /// 解析 "2026-11-29 22:41:46.6861 +0800" 这种格式的差值
    private static func deltaMs(from a: String, to b: String) -> Double? {
        func comps(_ s: String) -> (Int, Double)? {
            let parts = s.split(separator: " ")
            guard parts.count >= 2 else { return nil }
            let time = parts[1].split(separator: ":")
            guard time.count == 3,
                  let h = Int(time[0]), let m = Int(time[1]) else { return nil }
            let sec = String(time[2])
            let secParts = sec.split(separator: ".")
            guard let s0 = Int(secParts[0]) else { return nil }
            let frac = secParts.count > 1
                ? (Double("0." + secParts[1]) ?? 0) : 0
            return (h * 3600 + m * 60 + s0, frac)
        }

        guard let (sa, fa) = comps(a), let (sb, fb) = comps(b) else { return nil }
        var diff = Double(sb - sa) + (fb - fa)
        if diff < 0 { diff += 86400 }      // 跨天
        return diff * 1000
    }
}
