import Foundation
import KSCrashRecording

/// KSCrash 接入层
///
/// 为什么用 KSCrash 而不是自己写信号处理器：
///
/// 自己写要凑齐这些东西才算能用 ——
///   `sigaltstack` + `SA_ONSTACK`（栈溢出时主栈已不可用）
///   `SA_SIGINFO`（拿 siginfo_t 的故障地址、ucontext_t 的寄存器）
///   保存并恢复原 handler、尊重 SIG_IGN
///   完整栈回溯（compact unwind → DWARF CFI → frame pointer）
///   信号安全的数字/字符串格式化（`snprintf` 会拿 locale 锁，不能用）
///   信号安全的锁（`os_unfair_lock` 不安全，KSCrash 自研了 KSSpinLock）
///
/// 缺任何一项，崩溃时就会二次崩溃，什么也留不下。
///
/// KSCrash 全做了，而且它会**真正生成 Apple 格式的完整报告** ——
/// 有崩溃线程栈、所有线程栈、寄存器、故障地址、内存区域。
///
/// 和 SelfCrash 的分工：
///   SelfCrash  —— 记录「崩溃前用户点了什么」（面包屑），自己写，轻量
///   KSCrash    —— 记录「崩在哪一行、哪个线程」（完整报告），第三方
///
/// 两者互补：只看栈不知道用户干了啥，只看面包屑不知道崩在哪。
enum CrashReporter {

    /// 是否成功装上
    private(set) static var installed = false

    /// 安装时遇到的错误（给诊断页显示）
    private(set) static var installError: String?

    /// 必须在 SelfCrash.install() 之后、界面出现之前调用
    ///
    /// 顺序有讲究：SelfCrash 先装好信号处理器并写入启动标记，
    /// KSCrash 再装。这样 KSCrash 覆盖掉 SelfCrash 的 handler 之前，
    /// 面包屑那套已经就绪。（KSCrash 会保存并链式调用前一个 handler，
    /// 所以两边都能收到信号 —— 但不要依赖这一点，各写各的文件最稳。）
    static func install() {
        guard !installed else { return }

        let config = KSCrashConfiguration()

        // 监控类型：只要信号 + Mach 异常 + C++/ObjC 异常 + 卡顿
        //
        // 不开 CPU / 磁盘 / 启动时间那些 —— 那些会周期采样，
        // 对「查崩溃」没帮助，反而多耗电。
        config.monitors = [
            .signal,
            .machException,
            .cppException,
            .nsException,
            .watchdog
        ]
        // 报告里带上 App 自己的版本和构建号，下载回来一眼能看出来是哪版崩的
        let v = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
        let b = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "?"
        config.userInfoJSON = [
            "crashbox_version": v,
            "crashbox_build": b,
        ]

        // 报告存哪儿：Documents/KSCrash，跟 selfcrash.log、applog.log 同目录，
        // 这样 iTunes 文件共享里能一起拿到
        if let docs = FileManager.default.urls(for: .documentDirectory,
                                               in: .userDomainMask).first {
            config.installPath = docs.appendingPathComponent("KSCrash").path
        }

        // 最多留 20 份，超了按策略清理最旧的
        config.reportStoreConfiguration.maxReportCount = 20

        // 控制台日志也塞进报告 —— 崩溃前的 NSLog / print 能帮着定位
        config.addConsoleLogToReport = true

        // Swift async 栈：能显示 async/await 的调用链（iOS 15+ 可用）
        config.enableSwiftAsyncStackTraces = true

        // 内存内省：能读出崩溃时寄存器/栈上的字符串和对象。
        // 对「野指针指向谁」这类问题很有用，但会多读内存，
        // 只在崩溃瞬间跑，代价可以接受。
        config.enableMemoryIntrospection = true

        do {
            try KSCrash.shared.install(with: config)
            installed = true
            AppLog.i(AppLog.Cat.life, "KSCrash 已安装 v\(v)(\(b))")
            AppLog.d(AppLog.Cat.life, "  报告目录: \(config.installPath ?? "(默认)")")
            AppLog.d(AppLog.Cat.life, "  监控: signal/mach/cpp/ns/watchdog")
        } catch {
            installed = false
            installError = error.localizedDescription
            AppLog.error(AppLog.Cat.life, "KSCrash 安装失败", error)
        }
    }

    // MARK: - 读报告

    /// 一条崩溃报告的摘要
    struct Summary: Identifiable {
        let id: Int64
        let at: Date
        let type: String        // EXC_BAD_ACCESS / SIGSEGV ...
        let signal: String
        let faultingThread: Int
        let topFrame: String
        let appVersion: String
        let raw: [String: Any]

        var dateText: String {
            let f = DateFormatter()
            f.dateFormat = "MM-dd HH:mm:ss"
            return f.string(from: at)
        }
    }

    /// 列出现有报告（不删除）
    static func list() -> [Summary] {
        guard installed, let store = KSCrash.shared.reportStore else { return [] }

        var out: [Summary] = []
        for n in store.reportIDs {
            let rid = n.int64Value
            guard let report = store.report(for: rid) else { continue }
            let dict = report.value
            out.append(summarize(id: rid, dict: dict))
        }
        // 新的在前
        return out.sorted { $0.id > $1.id }
    }

    /// 最近的报告数
    static var reportCount: Int {
        guard installed, let store = KSCrash.shared.reportStore else { return 0 }
        return store.reportCount
    }

    /// 上一轮是不是崩了（KSCrash 自己的判断，比我们数标记更准）
    static var crashedLastLaunch: Bool {
        installed && KSCrash.shared.crashedLastLaunch
    }

    /// 上一轮被系统终止的原因
    ///
    /// KSTerminationReason 是 NS_ENUM（不是 options），Swift 里是 `TerminationReason`。
    ///
    /// **用 rawValue 判断，不用 case 名。**
    /// C 头里写的是 `KSTerminationReasonCPU`，Swift 的自动改名规则
    /// 不一定产出 `.cpu`（实测编译报 `has no member 'cpu'`）。
    /// rawValue 是 C 里显式赋的顺序值，稳定得多。
    ///
    /// 枚举定义（KSTerminationReason.h，按声明顺序）：
    ///   0 None / 1 Clean / 2 Crash / 3 Hang / 4 FirstLaunch / 5 OSUpgrade
    ///   6 AppUpgrade / 7 Reboot / 8 LowBattery / 9 MemoryLimit
    ///   10 MemoryPressure / 11 Thermal / 12 CPU / 13 Unexplained
    static var previousTermination: String {
        guard installed else { return "未知" }
        switch KSCrash.shared.previousTerminationReason.rawValue {
        case 0: return "正常退出"
        case 1: return "正常退出"
        case 2: return "崩溃"
        case 3: return "卡死（看门狗）"
        case 4: return "首次启动"
        case 5: return "系统升级后"
        case 6: return "App 升级后"
        case 7: return "设备重启"
        case 8: return "电量过低"
        case 9: return "内存超限被杀"
        case 10: return "内存压力被杀"
        case 11: return "过热被杀"
        case 12: return "CPU 超限被杀"
        case 13: return "不明原因"
        default: return "未知(rawValue=\(KSCrash.shared.previousTerminationReason.rawValue))"
        }
    }

    /// 取一条报告的可读全文（给详情页 / 导出用）
    static func text(for id: Int64) -> String {
        guard installed, let store = KSCrash.shared.reportStore,
              let report = store.report(for: id) else {
            return "(读不到这条报告)"
        }
        let dict = report.value
        return prettyJSON(dict)
    }

    /// 把多条报告打包成一份可读文本（导出时用）
    static func exportText() -> String {
        let all = list()
        if all.isEmpty {
            return "KSCrash 尚未记录到崩溃报告。\n"
                + (installed ? "" : "（KSCrash 未安装成功：\(installError ?? "原因未知")）")
        }
        var out = "KSCrash 报告 \(all.count) 份\n"
        out += String(repeating: "=", count: 60) + "\n\n"
        for s in all {
            out += "── #\(s.id)  \(s.dateText) ──\n"
            out += "\(s.type) / \(s.signal)\n"
            out += "崩溃线程: #\(s.faultingThread)\n"
            out += "首帧: \(s.topFrame)\n\n"
            out += text(for: s.id)
            out += "\n\n" + String(repeating: "-", count: 60) + "\n\n"
        }
        return out
    }

    /// 删全部报告
    static func deleteAll() {
        KSCrash.shared.reportStore?.deleteAllReports()
    }

    // MARK: - 解析

    private static func summarize(id: Int64, dict: [String: Any]) -> Summary {
        // KSCrash 报告结构：顶层有 crash / system / report
        let crash = dict["crash"] as? [String: Any] ?? [:]
        let error = crash["error"] as? [String: Any] ?? [:]
        let system = dict["system"] as? [String: Any] ?? [:]
        let report = dict["report"] as? [String: Any] ?? [:]

        let type = error["type"] as? String ?? "-"
        let signal = (error["signal"] as? [String: Any])?["name"] as? String
            ?? error["signal"] as? String ?? "-"

        // 时间
        let ts = (report["timestamp"] as? String)
            ?? (crash["timestamp"] as? String) ?? ""
        let at = parseTime(ts) ?? Date(timeIntervalSince1970: 0)

        // 崩溃线程
        let faulting = (crash["faultingThread"] as? NSNumber)?.intValue ?? -1

        // 首帧：优先从 threads 里取 faultingThread 的第 0 帧
        var top = "-"
        if let threads = crash["threads"] as? [[String: Any]] {
            let idx = faulting >= 0 && faulting < threads.count ? faulting : 0
            if idx < threads.count,
               let frames = threads[idx]["backtrace"] as? [String: Any],
               let contents = frames["contents"] as? [[String: Any]],
               let f0 = contents.first {
                top = (f0["symbol"] as? String) ?? (f0["objectName"] as? String) ?? "-"
            }
        }

        let ver = (system["CFBundleShortVersionString"] as? String)
            ?? ((dict["user"] as? [String: Any])?["crashbox_version"] as? String) ?? "-"

        return Summary(id: id, at: at, type: type, signal: signal,
                       faultingThread: faulting, topFrame: top,
                       appVersion: ver, raw: dict)
    }

    private static func parseTime(_ s: String) -> Date? {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSSZZZZZ"
        f.locale = Locale(identifier: "en_US_POSIX")
        if let d = f.date(from: s) { return d }

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f2.date(from: s) { return d }

        let f3 = ISO8601DateFormatter()
        return f3.date(from: s)
    }

    private static func prettyJSON(_ obj: [String: Any]) -> String {
        guard let d = try? JSONSerialization.data(
            withJSONObject: obj,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else {
            return String(describing: obj)
        }
        return s
    }
}
