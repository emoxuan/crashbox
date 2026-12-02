import Foundation

/// 批量导出：把选中的崩溃日志打包成一个 zip
///
/// 不用第三方库。用 `NSFileCoordinator` 的 `.forUploading` 选项，
/// 这是系统提供的「把目录打成 zip」能力 —— 平时用于 iCloud 上传，
/// 正好可以拿来生成压缩包。
///
/// 注意：coordinator 给的临时 zip 在 block 返回后就被删了，
/// 必须在 block **内** 复制走。
enum CrashExporter {

    enum ExportError: LocalizedError {
        case empty
        case zipFailed(String)
        case copyFailed

        var errorDescription: String? {
            switch self {
            case .empty: return "没有选中任何日志"
            case .zipFailed(let m): return "打包失败：\(m)"
            case .copyFailed: return "无法保存压缩包"
            }
        }
    }

    /// 把若干文件打成 zip，返回压缩包路径
    static func zip(paths: [String], named name: String? = nil) throws -> URL {
        guard !paths.isEmpty else { throw ExportError.empty }

        let fm = FileManager.default
        let stamp = Self.timestamp()
        let baseName = name ?? "崩溃日志-\(stamp)"

        // 准备临时目录，文件名重复的加序号
        let stage = fm.temporaryDirectory
            .appendingPathComponent("crashbox-zip-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: true)

        var used = Set<String>()
        for p in paths {
            var name = (p as NSString).lastPathComponent
            if used.contains(name) {
                let ext = (name as NSString).pathExtension
                let stem = (name as NSString).deletingPathExtension
                var i = 2
                while used.contains("\(stem)-\(i).\(ext)") { i += 1 }
                name = "\(stem)-\(i).\(ext)"
            }
            used.insert(name)
            try? fm.copyItem(atPath: p, toPath: stage.appendingPathComponent(name).path)
        }

        // 用 NSFileCoordinator 生成 zip
        var zipSrc: URL?
        var coordErr: NSError?
        NSFileCoordinator().coordinate(readingItemAt: stage,
                                       options: [.forUploading],
                                       error: &coordErr) { tmpZip in
            // 必须在 block 内复制，出来就没了
            let dest = fm.temporaryDirectory
                .appendingPathComponent("\(baseName).zip")
            try? fm.removeItem(at: dest)
            if (try? fm.copyItem(at: tmpZip, to: dest)) != nil {
                zipSrc = dest
            }
        }

        try? fm.removeItem(at: stage)

        if let e = coordErr {
            throw ExportError.zipFailed(e.localizedDescription)
        }
        guard let out = zipSrc else {
            throw ExportError.copyFailed
        }
        return out
    }

    /// 准备分享用的文件
    ///
    /// **单个文件也必须先拷到沙盒**，不能直接把系统目录里的原路径丢给
    /// UIActivityViewController。
    ///
    /// 原因：原路径在
    ///     /var/mobile/Library/Logs/CrashReporter/xxx.ips
    /// 这是系统目录，只有 CrashBox 自己因为 nosandbox 权限能读。
    /// 分享面板会把这个 URL 交给**别的进程**（预览扩展、文件 App、
    /// 第三方接收方），它们没有这个权限 ——
    /// iPad 上分享面板是 popover，会先尝试生成预览，一读就失败。
    ///
    /// 拷到自己的 tmp 目录后，URL 属于本 App 容器，谁都能读。
    static func exportTarget(paths: [String]) throws -> URL {
        guard !paths.isEmpty else { throw ExportError.empty }

        // 多选：打包成 zip（zip 本身就是拷出来重新生成的，安全）
        if paths.count > 1 {
            return try zip(paths: paths)
        }

        // 单选：拷一份到临时目录再分享
        let src = URL(fileURLWithPath: paths[0])
        let name = src.lastPathComponent
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("share-\(UUID().uuidString.prefix(8))-\(name)")

        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: src, to: dest)
            return dest
        } catch {
            throw ExportError.copyFailed
        }
    }

    static func timestamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }
}
