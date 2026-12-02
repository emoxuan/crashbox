import SwiftUI
import UIKit

/// 主界面：崩溃日志列表
struct ContentView: View {
    @State private var entries: [CrashEntry] = []
    @State private var loading = true
    @State private var search = ""
    @State private var selectedApp: String? = nil
    @State private var showShare: SharePayload? = nil
    @State private var showEnv = false
    @State private var showAbout = false
    @State private var showSelfLog = false
    @State private var showCrashWarning = false

    // 多选（批量导出 / 批量删除）
    @State private var selectMode = false
    @State private var selected = Set<String>()
    @State private var exportPayload: SharePayload? = nil
    @State private var exportError: String? = nil
    @State private var confirmingBatchDelete = false

    // 时间筛选 / 统计 / 导入
    @State private var range: TimeRange = .all
    @State private var showStats = false
    @State private var showImported = false
    @State private var importedCount = 0

    // 检查更新
    @State private var checkingUpdate = false
    @State private var updateInfo: Updater.Info?
    @State private var showUpdateAlert = false
    @State private var updateTitle = ""
    @State private var updateMessage = ""

    private var apps: [String] {
        Array(Set(entries.map { $0.appName }.filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [CrashEntry] {
        var list = entries

        if let s = range.start {
            list = list.filter { $0.date >= s }
        }

        if let a = selectedApp {
            list = list.filter { $0.appName == a }
        }
        if !search.isEmpty {
            let q = search.lowercased()
            list = list.filter {
                $0.appName.lowercased().contains(q) ||
                $0.name.lowercased().contains(q) ||
                $0.exceptionType.lowercased().contains(q) ||
                $0.signal.lowercased().contains(q) ||
                $0.topFrame.lowercased().contains(q) ||
                $0.bundleID.lowercased().contains(q) ||
                $0.appVersion.lowercased().contains(q)
            }
        }
        return list
    }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView("扫描中…")
                } else if entries.isEmpty {
                    emptyView
                } else {
                    listView
                }
            }
            .navigationTitle("崩溃日志")
            .searchable(text: $search, prompt: "搜应用名 / 异常类型")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if selectMode {
                        Button("完成") {
                            selectMode = false
                            selected.removeAll()
                        }
                    } else {
                        Menu {
                            Button {
                                reload()
                            } label: {
                                Label("刷新", systemImage: "arrow.clockwise")
                            }
                            Button {
                                selectMode = true
                            } label: {
                                Label("选择多条", systemImage: "checklist")
                            }
                            .disabled(entries.isEmpty)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Button {
                            showEnv = true
                        } label: {
                            Label("环境检查", systemImage: "stethoscope")
                        }
                        Button {
                            checkUpdate()
                        } label: {
                            Label(checkingUpdate ? "检查中…" : "检查更新",
                                  systemImage: "arrow.triangle.2.circlepath")
                        }
                        .disabled(checkingUpdate)
                        Button {
                            showStats = true
                        } label: {
                            Label("统计", systemImage: "chart.bar")
                        }
                        .disabled(entries.isEmpty)
                        Button {
                            showImported = true
                        } label: {
                            Label("导入的日志" + (importedCount > 0 ? " (\(importedCount))" : ""),
                                  systemImage: "square.and.arrow.down")
                        }
                        Button {
                            showSelfLog = true
                        } label: {
                            Label("自身日志", systemImage: "clock.arrow.circlepath")
                        }
                        Button {
                            showAbout = true
                        } label: {
                            Label("关于", systemImage: "info.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $showShare) { p in
                ActivityView(items: [URL(fileURLWithPath: p.path)])
            }
            .sheet(item: $exportPayload) { p in
                ActivityView(items: [URL(fileURLWithPath: p.path)])
            }
            .alert("导出失败", isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )) {
                Button("好", role: .cancel) { exportError = nil }
            } message: {
                Text(exportError ?? "")
            }
            .confirmationDialog("删除 \(selected.count) 个崩溃日志？",
                                isPresented: $confirmingBatchDelete,
                                titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    doDelete(Array(selected))
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。系统也会自己清理旧日志，通常不必手动删。")
            }
            .sheet(isPresented: $showEnv) {
                EnvironmentView()
            }
            .sheet(isPresented: $showAbout) {
                AboutView(onCheckUpdate: checkUpdate, checking: checkingUpdate)
            }
            .sheet(isPresented: $showSelfLog) {
                SelfLogView()
            }
            .sheet(isPresented: $showStats) {
                StatsView(entries: entries)
            }
            .sheet(isPresented: $showImported, onDismiss: {
                importedCount = ImportedStore.shared.count
            }) {
                ImportedView()
            }
            .alert("上次可能是崩溃退出", isPresented: $showCrashWarning) {
                Button("查看自身日志") { showSelfLog = true }
                Button("知道了", role: .cancel) {}
            } message: {
                Text("CrashBox 上次没有正常结束。自身日志里能看到崩溃前的操作轨迹，配合系统崩溃日志一起看。")
            }
            .alert(updateTitle, isPresented: $showUpdateAlert) {
                if let info = updateInfo, info.isNewer {
                    Button("用 TrollStore 安装") {
                        installUpdate(info)
                    }
                    Button("打开 Release 页面") {
                        Updater.shared.openReleasePage(info.releasePage)
                    }
                    Button("以后再说", role: .cancel) {}
                } else {
                    Button("好", role: .cancel) {}
                }
            } message: {
                Text(updateMessage)
            }
            .onAppear(perform: onFirstAppear)
        }
    }

    // MARK: - 列表

    private var listView: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(TimeRange.allCases) { r in
                            chip(r.rawValue, active: range == r) {
                                range = r
                            }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 2, trailing: 8))
            }

            if apps.count > 1 {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("全部", active: selectedApp == nil) {
                                selectedApp = nil
                            }
                            ForEach(apps, id: \.self) { a in
                                chip(shortName(a), active: selectedApp == a) {
                                    selectedApp = (selectedApp == a) ? nil : a
                                }
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                    .listRowInsets(EdgeInsets(top: 2, leading: 8, bottom: 8, trailing: 8))
                }
            }

            Section {
                ForEach(filtered, id: \.path) { e in
                    if selectMode {
                        Button {
                            if selected.contains(e.path) {
                                selected.remove(e.path)
                            } else {
                                selected.insert(e.path)
                            }
                        } label: {
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: selected.contains(e.path)
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected.contains(e.path)
                                                     ? Color.accentColor : Color.secondary)
                                    .padding(.top, 2)
                                row(e)
                            }
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink {
                            DetailView(entry: e)
                        } label: {
                            row(e)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                try? FileManager.default.removeItem(atPath: e.path)
                                reload()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                            Button {
                                showShare = SharePayload(path: e.path)
                            } label: {
                                Label("导出", systemImage: "square.and.arrow.up")
                            }
                            .tint(.blue)
                        }
                    }
                }
            } header: {
                if selectMode {
                    HStack {
                        Text("已选 \(selected.count) / \(filtered.count)")
                        Spacer()
                        Button(selected.count == filtered.count ? "取消全选" : "全选") {
                            if selected.count == filtered.count {
                                selected.removeAll()
                            } else {
                                selected = Set(filtered.map { $0.path })
                            }
                        }
                        .font(.caption)
                        .textCase(nil)
                    }
                } else {
                    Text("共 \(filtered.count) 个" + (selectedApp == nil ? "" : " · \(shortName(selectedApp!))"))
                }
            } footer: {
                if selectMode {
                    VStack(alignment: .leading, spacing: 8) {
                        if !selected.isEmpty {
                            HStack(spacing: 10) {
                                Button {
                                    doExport(Array(selected))
                                } label: {
                                    Label("导出 \(selected.count) 个", systemImage: "square.and.arrow.up")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button(role: .destructive) {
                                    confirmingBatchDelete = true
                                } label: {
                                    Label("删除", systemImage: "trash")
                                        .font(.caption.weight(.medium))
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .tint(.red)
                            }
                        } else {
                            Text("点条目选中，可批量导出或删除。")
                        }
                    }
                } else {
                    Text("左滑可导出或删除。点进去看判读摘要。")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func row(_ e: CrashEntry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(e.appName.isEmpty ? e.name : e.appName)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                if !e.appVersion.isEmpty {
                    Text("v\(e.appVersion)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text(e.sizeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                if !e.exceptionType.isEmpty {
                    Text(e.exceptionType)
                        .font(.caption2.weight(.medium))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.red.opacity(0.14))
                        .foregroundStyle(.red)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if !e.signal.isEmpty {
                    Text(e.signal)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(e.dateText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if !e.topFrame.isEmpty {
                Text(e.topFrame)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
    }

    private func chip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(active ? .semibold : .regular))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(active ? Color.accentColor : Color(.secondarySystemFill))
                .foregroundStyle(active ? .white : .primary)
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func shortName(_ s: String) -> String {
        s.count > 18 ? String(s.prefix(18)) + "…" : s
    }

    // MARK: - 空态

    private var emptyView: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)

                Text("没有找到崩溃日志")
                    .font(.headline)

                Text("检查过这些目录：")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(CrashScanner.shared.searchDirs, id: \.self) { d in
                        let exists = FileManager.default.fileExists(atPath: d)
                        HStack(spacing: 6) {
                            Image(systemName: exists ? "checkmark.circle.fill" : "xmark.circle")
                                .font(.caption2)
                                .foregroundStyle(exists ? .green : .secondary)
                            Text(d)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text("全是「✗」说明 App 没有关闭沙盒，读不到系统目录。\n用 TrollStore 安装才会应用 entitlements。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
            .padding(20)
        }
    }

    // MARK: - 检查更新

    private func checkUpdate() {
        guard !checkingUpdate else { return }
        SelfCrash.shared.breadcrumb("检查更新")
        checkingUpdate = true

        Updater.shared.check { result in
            DispatchQueue.main.async {
                checkingUpdate = false
                switch result {
                case .success(let info):
                    updateInfo = info
                    if info.isNewer {
                        updateTitle = "发现新版本 \(info.latestVersion)"
                        updateMessage = "当前 \(Updater.currentVersion)，最新 \(info.latestVersion)。\n\n点「用 TrollStore 安装」会直接调起 TrollStore 覆盖安装，配置和数据不会丢。"
                    } else {
                        updateTitle = "已是最新"
                        updateMessage = "当前版本 \(Updater.currentVersion)（build \(Updater.currentBuild)）"
                    }
                case .failure(let e):
                    updateInfo = nil
                    updateTitle = "检查失败"
                    updateMessage = e.localizedDescription
                }
                showUpdateAlert = true
            }
        }
    }

    // MARK: - 更新安装

    /// 点「用 TrollStore 安装」
    ///
    /// 成功调起就交给 TrollStore 处理；调不起来（没装、scheme 被关、
    /// 版本太老）就退回到打开 Release 页面，不让用户卡住。
    private func installUpdate(_ info: Updater.Info) {
        guard let ipa = info.ipaURL else {
            Updater.shared.openReleasePage(info.releasePage)
            return
        }
        if !Updater.shared.installWithTrollStore(ipaURL: ipa) {
            updateTitle = "无法调起 TrollStore"
            updateMessage = "可能是 TrollStore 里 URL Scheme 没开启，或重建图标缓存没做。已为你打开 Release 页面，可手动下载安装。"
            Updater.shared.openReleasePage(info.releasePage)
        }
    }

    /// 首次出现：扫日志 + 检查上次是否崩溃
    private func onFirstAppear() {
        reload()
        importedCount = ImportedStore.shared.count

        if SelfCrash.shared.previousRunCrashed {
            SelfCrash.shared.breadcrumb("检测到上次异常结束，已提示用户")
            showCrashWarning = true
        }
    }

    // MARK: - 批量操作

    private func doExport(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        SelfCrash.shared.breadcrumb("导出 \(paths.count) 个日志")

        do {
            let url = try CrashExporter.exportTarget(paths: paths)
            exportPayload = SharePayload(path: url.path)
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func doDelete(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        SelfCrash.shared.breadcrumb("删除 \(paths.count) 个日志")
        for p in paths {
            try? FileManager.default.removeItem(atPath: p)
        }
        selected.removeAll()
        selectMode = false
        reload()
    }

    private func reload() {
        SelfCrash.shared.breadcrumb("扫描崩溃日志")
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = CrashScanner.shared.scan()
            DispatchQueue.main.async {
                entries = list
                loading = false
                SelfCrash.shared.breadcrumb("扫描完成，共 \(list.count) 条")
            }
        }
    }
}

// MARK: - 详情

/// 把 UITextView 包给 SwiftUI 用
struct TextViewRepresentable: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.alwaysBounceVertical = true
        tv.alwaysBounceHorizontal = true
        tv.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 20, right: 8)
        tv.backgroundColor = .systemBackground

        // 字号小一点，一行能放更多列；关掉自动换行，
        // 让长行横向滚动（崩溃日志缩进多，换行反而看不清层次）
        let font = UIFont(name: "Menlo", size: 9.5)
            ?? UIFont.monospacedSystemFont(ofSize: 9.5, weight: .regular)
        tv.font = font
        tv.textContainer.widthTracksTextView = false
        tv.textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.text = text
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        if tv.text != text {
            tv.text = text
            tv.setContentOffset(.zero, animated: false)
        }
    }
}

// MARK: - 环境检查

/// 用来判断 entitlements 是否真的生效
struct EnvironmentView: View {
    @Environment(\.dismiss) private var dismiss

    private var crashDirReadable: Bool {
        let d = "/var/mobile/Library/Logs/CrashReporter"
        return (try? FileManager.default.contentsOfDirectory(atPath: d)) != nil
    }

    private var rootReadable: Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: "/var/mobile")) != nil
    }

    @State private var statuses: [CrashScanner.DirStatus] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("崩溃日志目录", value: crashDirReadable ? "可读 ✅" : "不可读 ❌")
                    LabeledContent("/var/mobile", value: rootReadable ? "可读 ✅" : "不可读 ❌")
                } header: {
                    Text("权限检查")
                } footer: {
                    Text("两项都应为「可读」。若不可读，说明沙盒没关掉——确认是用 TrollStore 安装的，并且构建时 ldid 注入了 entitlements。")
                }


                Section {
                    ForEach(statuses) { st in
                        row(st)
                    }
                } header: {
                    Text("扫描路径")
                } footer: {
                    Text(footerText)
                }

                Section("说明") {
                    Text("CrashBox 需要一个 entitlement 才能读系统崩溃日志目录：\ncom.apple.private.security.no-sandbox\n\n这只能通过 TrollStore 安装生效，普通签名装不了。")
                        .font(.footnote)
                }
            }
            .navigationTitle("环境检查")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            .onAppear {
                statuses = CrashScanner.shared.dirStatuses()
            }
        }
    }

    // MARK: - 路径行

    @ViewBuilder
    private func row(_ st: CrashScanner.DirStatus) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon(st))
                    .font(.caption2)
                    .foregroundStyle(tint(st))

                Text(st.path)
                    .font(.system(size: 10, design: .monospaced))
                    .lineLimit(2)

                Spacer(minLength: 4)

                Text(label(st))
                    .font(.caption2)
                    .foregroundStyle(tint(st))
            }

            // 重复路径单独说明，避免让人以为有两份
            if st.duplicateOf != nil {
                Text("与上面同一目录（/var 是 /private/var 的符号链接）")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 18)
            } else if st.state == .missing {
                Text("这个 iOS 版本没有此目录，正常")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 18)
            }
        }
    }

    private func icon(_ st: CrashScanner.DirStatus) -> String {
        switch st.state {
        case .hasFiles: return "checkmark.circle.fill"
        case .empty:    return "circle.dashed"
        case .missing:  return "minus.circle"
        case .denied:   return "xmark.circle.fill"
        }
    }

    private func tint(_ st: CrashScanner.DirStatus) -> Color {
        switch st.state {
        case .hasFiles: return .green
        case .empty:    return .orange
        case .missing:  return .secondary
        case .denied:   return .red
        }
    }

    private func label(_ st: CrashScanner.DirStatus) -> String {
        if st.duplicateOf != nil { return "重复" }
        switch st.state {
        case .hasFiles: return "\(st.fileCount) 个"
        case .empty:    return "空"
        case .missing:  return "不存在"
        case .denied:   return "读不到"
        }
    }

    private var footerText: String {
        let total = statuses.filter { $0.duplicateOf == nil }.reduce(0) { $0 + $1.fileCount }
        let denied = statuses.filter { $0.state == .denied }.count

        if denied > 0 {
            return "有 \(denied) 个目录存在但读不到，说明权限不完整。"
        }
        if total == 0 {
            return "所有目录都读到了，但没有 .ips 文件。可能系统还没记录过崩溃，或者已经被清理。"
        }

        return [
            "「不存在」是正常的——不同 iOS 版本的日志目录不一样。",
            "「重复」表示两个路径指向同一目录（/var 是 /private/var 的符号链接），不是两份数据。",
            "共找到 \(total) 个崩溃日志文件。",
        ].joined(separator: "\n")
    }
}

// MARK: - 辅助

struct SharePayload: Identifiable {
    let id = UUID()
    let path: String
}

/// 包一层 UIActivityViewController
///
/// **iPad 上必须设置 popover 锚点**，否则一呈现就崩：
///   UIPopoverPresentationController should have a non-nil sourceView
///   or barButtonItem set before the presentation occurs.
///
/// iPhone 走 modal sheet，不需要锚点，所以以前只在 iPad 上炸。
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: items, applicationActivities: nil)

        if let pop = vc.popoverPresentationController {
            // 没有 sourceView 就会在 present 时抛异常。
            // 锚点定在自己 view 的中下，和系统分享面板的默认位置一致。
            pop.sourceView = vc.view
            pop.sourceRect = CGRect(x: vc.view.bounds.midX,
                                    y: vc.view.bounds.maxY,
                                    width: 1, height: 1)
            pop.permittedArrowDirections = []
            pop.delegate = context.coordinator
        }
        return vc
    }

    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIPopoverPresentationControllerDelegate {
        // 什么都不做，只是让 popover 有一个有效 delegate。
        // 真正的关闭由 SwiftUI 的 sheet binding 负责。
    }
}
