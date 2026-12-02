import Darwin
import Foundation
import UIKit

// MARK: - 全局状态
//
// 信号处理器里**只能**碰这些已经预先分配好的东西。
// 不能建 String、不能 NSLog、不能 malloc —— 崩溃时内存堆可能已经坏了。

/// 预打开的日志文件描述符（O_APPEND），全程不 close
private var gFD: Int32 = -1

/// 预编码的固定字节串，安装时分配，崩溃时只读
private var gCrashTag: [UInt8] = []
private var gNewline: [UInt8] = [0x0A]

/// 预分配的数字缓冲
private var gNumBuf = [UInt8](repeating: 0, count: 16)

// MARK: - async-signal-safe 写
//
// 只用 POSIX write()，它是 POSIX 明确列为 async-signal-safe 的函数。

private func asSafeWrite(_ buf: [UInt8]) {
    guard gFD >= 0, !buf.isEmpty else { return }
    buf.withUnsafeBytes { raw in
        guard let p = raw.baseAddress else { return }
        _ = write(gFD, p, raw.count)
    }
}

/// 手写十进制输出。不能用 snprintf —— 它不是 async-signal-safe。
private func asSafeWriteInt(_ value: Int32) {
    guard gFD >= 0 else { return }

    var n = value
    var negative = false
    if n < 0 { negative = true; n = -n }

    var i = gNumBuf.count
    if n == 0 {
        i -= 1
        gNumBuf[i] = 0x30
    }
    while n > 0 && i > 0 {
        i -= 1
        gNumBuf[i] = UInt8(0x30 + Int(n % 10))
        n /= 10
    }
    if negative && i > 0 {
        i -= 1
        gNumBuf[i] = 0x2D
    }

    let len = gNumBuf.count - i
    gNumBuf.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return }
        _ = write(gFD, base.advanced(by: i), len)
    }
}

// MARK: - 信号处理器
//
// 只做两件事：
//   1. 往日志写一行「进程异常终止 signal=N」
//   2. 恢复默认处理并重新抛出，让 iOS 照常生成 .ips
//
// **不做栈回溯。** backtrace() 在信号上下文里不安全（可能 malloc、可能死锁）。
// 系统生成的 .ips 里已有完整栈，读那个就行。
// 这里提供的是 .ips 没有的东西：崩溃前发生了什么。

private func selfCrashSignalHandler(_ sig: Int32) {
    asSafeWrite(gCrashTag)
    asSafeWriteInt(sig)
    asSafeWrite(gNewline)

    signal(sig, SIG_DFL)
    raise(sig)
}

// MARK: - SelfCrash

/// 记录本 App 自己的运行线索
///
/// 解决两个 iOS 不提供的问题：
///
/// 1. **崩溃前在干什么** —— 系统的 .ips 只说崩在哪，不说用户点了什么
/// 2. **自己崩了怎么看日志** —— 下次启动主动提示，并给一键查看入口
///
/// 落盘：`Documents/selfcrash.log`
final class SelfCrash {

    static let shared = SelfCrash()

    /// 上一次运行是否被信号终止
    private(set) var previousRunCrashed = false

    /// 上一次运行崩在哪个信号（如果有）
    private(set) var previousSignal: Int32?

    private var logURL = URL(fileURLWithPath: "/dev/null")
    private let maxBytes = 256 * 1024

    /// 崩溃标记的原文，写入和检测共用
    private static let crashMarker = "=== 进程异常终止 signal="
    private static let launchMarker = "—— App 启动"

    private init() {}

    // MARK: 安装

    /// 必须在界面出现之前调用
    func install() {
        guard gFD < 0 else { return }

        let docs = NSSearchPathForDirectoriesInDomains(
            .documentDirectory, .userDomainMask, true).first
            ?? NSTemporaryDirectory()

        logURL = URL(fileURLWithPath: docs).appendingPathComponent("selfcrash.log")

        rotateIfNeeded()

        // 关键顺序：先检测上次，再写本次的启动标记，
        // 否则本次的标记会把上次的崩溃记录「挡」在后面。
        detectPreviousRun()

        gFD = open(logURL.path, O_WRONLY | O_CREAT | O_APPEND, 0o644)
        gCrashTag = Array("\n\(Self.crashMarker)".utf8)

        for sig in [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGTRAP] {
            signal(sig, selfCrashSignalHandler)
        }

        breadcrumb("\(Self.launchMarker) v\(Self.appVersion)(\(Self.appBuild)) ——")
        breadcrumb(Self.deviceSummary)

        // 把「上次崩溃」也写进 AppLog，这样抓包日志页里能看到崩溃这件事
        //
        // 两套日志分工：
        //   SelfCrash  崩溃现场（信号处理器写，async-signal-safe）
        //   AppLog     操作和网络事件（普通代码写，有级别分类）
        // 但用户打开「抓包日志」时，最想先看到的是「上次崩了没、什么信号」。
        // 不转写过去，抓包页里就只有一堆正常操作，看起来像「什么都没抓到」。
        AppLog.i(AppLog.Cat.life,
                 "启动 v\(Self.appVersion)(\(Self.appBuild))  \(Self.deviceSummary)")

        if let s = previousSignal {
            breadcrumb("⚠️ 上次被 signal=\(s) 终止")
            AppLog.e(AppLog.Cat.life,
                     "⚠️ 上次进程被 signal=\(s) 终止（selfcrash.log 有崩溃前的操作轨迹）")
        } else {
            AppLog.i(AppLog.Cat.life, "上次正常结束")
        }
    }

    // MARK: 崩溃检测
    //
    // 不用「正常退出标记」那种方案 —— iOS 上 App 被系统在后台杀掉太常见，
    // 那样会把强杀误报成崩溃。
    //
    // 改成只看日志本身：上次启动标记之后，有没有出现过崩溃标记。
    // 只有信号处理器会写那个标记，所以这个判断是精确的。

    private func detectPreviousRun() {
        guard let text = try? String(contentsOf: logURL, encoding: .utf8),
              let lastLaunch = text.range(of: Self.launchMarker,
                                          options: .backwards) else {
            return      // 没有日志，或从没启动过
        }

        let tail = String(text[lastLaunch.lowerBound...])

        guard let crashRange = tail.range(of: Self.crashMarker, options: .backwards)
        else {
            return      // 上次正常
        }

        previousRunCrashed = true

        // 从标记后面解析信号数字
        let after = tail[crashRange.upperBound...]
        let digits = after.prefix { $0.isNumber }
        if let n = Int32(digits) {
            previousSignal = n
        }
    }

    // MARK: 面包屑

    /// 记录一步操作。内部有大小限制，可放心调用。
    func breadcrumb(_ message: String) {
        guard gFD >= 0 else { return }

        let line = "[\(Self.nowString())] \(message)\n"
        guard let data = line.data(using: .utf8) else { return }

        data.withUnsafeBytes { raw in
            guard let p = raw.baseAddress else { return }
            _ = write(gFD, p, raw.count)
        }
    }

    // MARK: 读取

    func readLog() -> String {
        (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
    }

    /// 最新在最前面
    func readLines() -> [String] {
        readLog()
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .reversed()
    }

    func clear() {
        if gFD >= 0 {
            ftruncate(gFD, 0)
        }
        previousRunCrashed = false
        previousSignal = nil
        breadcrumb("—— 日志已清空 ——")
    }

    var logPath: String { logURL.path }

    var logSizeText: String {
        let n = (try? FileManager.default
            .attributesOfItem(atPath: logURL.path))?[.size] as? Int64 ?? 0
        return ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
    }

    // MARK: 私有

    private func rotateIfNeeded() {
        let fm = FileManager.default
        guard let size = (try? fm.attributesOfItem(atPath: logURL.path))?[.size] as? Int,
              size > maxBytes else { return }

        guard let text = try? String(contentsOf: logURL, encoding: .utf8) else {
            try? fm.removeItem(at: logURL)
            return
        }
        try? ("（前面的日志已滚动清理）\n" + String(text.suffix(maxBytes / 2)))
            .write(to: logURL, atomically: true, encoding: .utf8)
    }

    // MARK: 元信息

    static var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            as? String) ?? "?"
    }

    static var appBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
            as? String) ?? "?"
    }

    static var deviceSummary: String {
        let d = UIDevice.current
        return "\(d.model) / iOS \(d.systemVersion)"
    }

    private static func nowString() -> String {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f.string(from: Date())
    }
}
