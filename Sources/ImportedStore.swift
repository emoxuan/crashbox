import SwiftUI
import UniformTypeIdentifiers

/// 导入外部 .ips / .crash 文件
///
/// 为什么需要：现在只能看**本机**的崩溃日志。
/// 别人发你一份 .ips，或者你从电脑上拷出来的，都没法分析。
///
/// 导入的文件复制到 Documents/Imported/，和系统日志分开放，
/// 这样：
///   - 系统日志目录被清理不影响导入的
///   - 导出时不会混淆来源
struct ImportedStore {

    static let shared = ImportedStore()

    private var dir: URL {
        let docs = NSSearchPathForDirectoriesInDomains(
            .documentDirectory, .userDomainMask, true).first
            ?? NSTemporaryDirectory()
        return URL(fileURLWithPath: docs).appendingPathComponent("Imported",
                                                                 isDirectory: true)
    }

    private init() {
        try? FileManager.default.createDirectory(at: dir,
                                                 withIntermediateDirectories: true)
    }

    /// 把一个外部文件复制进来，返回落盘路径。
    ///
    /// 会自动加序号避免重名，扩展名统一成 .ips（`.crash` 也接受）。
    func importFile(from src: URL) throws -> URL {
        let fm = FileManager.default

        // 文件可能在 iCloud 里，需要先拿到本地副本
        var srcURL = src
        if srcURL.absoluteString.hasPrefix("file://") {
            let scoped = srcURL.startAccessingSecurityScopedResource()
            defer { if scoped { srcURL.stopAccessingSecurityScopedResource() } }
        }

        let original = src.lastPathComponent
        let ext = (original as NSString).pathExtension.lowercased()
        guard ext == "ips" || ext == "crash" else {
            throw NSError(domain: "CrashBox", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "只支持 .ips 和 .crash 文件"
            ])
        }

        // 校验是不是真的崩溃日志：第一行应是 JSON，且含 app_name 或 bundleID
        let data = try Data(contentsOf: srcURL, options: .mappedIfSafe)
        let head = data.prefix(4096)
        let headText = String(data: head, encoding: .utf8)
            ?? String(data: head, encoding: .isoLatin1) ?? ""

        let looksValid = headText.contains("\"app_name\"")
            || headText.contains("\"bundleID\"")
            || headText.contains("\"bug_type\"")

        if !looksValid {
            // 只警告不拒绝：有些日志的头部字段跟预期不同，
            // 但正文仍是可解析的 JSON，硬拒会误伤。
            //
            // 注意：这里不能用 `guard ... else { #if DEBUG print(...) #endif }`，
            // Release 构建时 #if DEBUG 被剔除，guard 体变成空块，
            // 编译器会报 'guard' body must not fall through。
            #if DEBUG
            print("[Import] 文件头不匹配，仍继续: \(headText.prefix(200))")
            #endif
        }

        // 重名就加 -2 -3
        var name = original
        var dest = dir.appendingPathComponent(name)
        if fm.fileExists(atPath: dest.path) {
            let stem = (original as NSString).deletingPathExtension
            var i = 2
            while true {
                name = "\(stem)-\(i).\(ext)"
                dest = dir.appendingPathComponent(name)
                if !fm.fileExists(atPath: dest.path) { break }
                i += 1
            }
        }

        try fm.copyItem(at: srcURL, to: dest)
        return dest
    }

    /// 列出已导入的文件
    func list() -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]) else { return [] }

        return items.filter {
            let e = $0.pathExtension.lowercased()
            return e == "ips" || e == "crash"
        }.sorted { a, b in
            let da = (try? a.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? Date.distantPast
            let db = (try? b.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? Date.distantPast
            return da > db
        }
    }

    func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    func deleteAll() {
        for u in list() { delete(u) }
    }

    var count: Int { list().count }
    var dirPath: String { dir.path }
}

/// 导入页：列出已导入的日志，可再导入更多
struct ImportedView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var files: [URL] = []
    @State private var showPicker = false
    @State private var importing = false
    @State private var message: String?
    @State private var confirmingClear = false

    var body: some View {
        NavigationStack {
            Group {
                if files.isEmpty {
                    emptyView
                } else {
                    list
                }
            }
            .navigationTitle("导入的日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showPicker = true
                        } label: {
                            Label("导入文件", systemImage: "square.and.arrow.down")
                        }
                        Button(role: .destructive) {
                            confirmingClear = true
                        } label: {
                            Label("清空全部", systemImage: "trash")
                        }
                        .disabled(files.isEmpty)
                    } label: {
                        if importing {
                            ProgressView()
                        } else {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
            .fileImporter(isPresented: $showPicker,
                          allowedContentTypes: allowedTypes,
                          allowsMultipleSelection: true) { result in
                handleImport(result)
            }
            .alert("提示", isPresented: Binding(
                get: { message != nil },
                set: { if !$0 { message = nil } }
            )) {
                Button("好", role: .cancel) { message = nil }
            } message: {
                Text(message ?? "")
            }
            .confirmationDialog("清空所有导入的日志？", isPresented: $confirmingClear,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    ImportedStore.shared.deleteAll()
                    reload()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只删除导入的文件，不影响系统崩溃日志。")
            }
            .onAppear(perform: reload)
        }
    }

    /// `.ips` 没有标准 UTType，用 `.data` 兜底 + 扩展名二次过滤
    private var allowedTypes: [UTType] {
        [.data, .json, .text]
    }

    private var list: some View {
        List {
            Section {
                ForEach(files, id: \.path) { f in
                    NavigationLink {
                        DetailView(path: f.path, title: f.lastPathComponent)
                    } label: {
                        row(f)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            ImportedStore.shared.delete(f)
                            reload()
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("共 \(files.count) 个")
            } footer: {
                Text("存在 Documents/Imported/，不受系统清理影响。点进去看判读。")
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ f: URL) -> some View {
        let size = (try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? Date()

        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"

        return VStack(alignment: .leading, spacing: 3) {
            Text(f.lastPathComponent)
                .font(.subheadline)
                .lineLimit(2)
            Text("\(fmt.string(from: date)) · "
                 + ByteCountFormatter.string(fromByteCount: Int64(size),
                                             countStyle: .file))
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("还没有导入")
                    .font(.headline)
                Text("别人发你的 .ips，或者从电脑拷出来的崩溃日志，都可以在这里导入分析。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button {
                    showPicker = true
                } label: {
                    Label("选择文件", systemImage: "folder")
                }
                .buttonStyle(.borderedProminent)
                .padding(.top, 6)
            }
            .padding(30)
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let e):
            message = "选择文件失败：\(e.localizedDescription)"

        case .success(let urls):
            guard !urls.isEmpty else { return }
            importing = true

            DispatchQueue.global(qos: .userInitiated).async {
                var ok = 0
                var failed: [String] = []

                for u in urls {
                    do {
                        _ = try ImportedStore.shared.importFile(from: u)
                        ok += 1
                    } catch {
                        failed.append("\(u.lastPathComponent)：\(error.localizedDescription)")
                    }
                }

                DispatchQueue.main.async {
                    importing = false
                    reload()

                    if failed.isEmpty {
                        message = "已导入 \(ok) 个文件"
                    } else if ok == 0 {
                        message = "导入失败\n\n" + failed.joined(separator: "\n")
                    } else {
                        message = "成功 \(ok) 个，失败 \(failed.count) 个\n\n"
                            + failed.joined(separator: "\n")
                    }
                }
            }
        }
    }

    private func reload() {
        files = ImportedStore.shared.list()
    }
}
