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

    // 多选（批量导出 / 批量删除）
    @State private var selectMode = false
    @State private var selected = Set<String>()
    @State private var exportPayload: SharePayload? = nil
    @State private var confirmingBatchDelete = false

    // 时间筛选 / 统计 / 导入
    @State private var range: TimeRange = .all
    @State private var showStats = false
    @State private var showImported = false
    @State private var importedCount = 0

    // 检查更新
    @State private var checkingUpdate = false
    @State private var updateInfo: Updater.Info?

    /// 统一提示通道
    ///
    /// 之前并排挂了 3 个 .alert，SwiftUI 只认一个，更新结果一直被吞。
    /// 现在全部走这一个。
    @State private var notice: Notice?

    enum Notice: Equatable {
        // Equatable 需要 Info 也能比较；这里只比较 tag 就够
        case crashWarning
        case update(title: String, message: String, info: Updater.Info?)
        case plain(title: String, message: String)

        static func == (a: Notice, b: Notice) -> Bool {
            switch (a, b) {
            case (.crashWarning, .crashWarning): return true
            case let (.update(t1, m1, i1), .update(t2, m2, i2)):
                return t1 == t2 && m1 == m2 && i1?.latestTag == i2?.latestTag
            case let (.plain(t1, m1), .plain(t2, m2)):
                return t1 == t2 && m1 == m2
            default: return false
            }
        }

        var title: String {
            switch self {
            case .crashWarning: return "上次可能是崩溃退出"
            case .update(let t, _, _): return t
            case .plain(let t, _): return t
            }
        }

        var message: String {
            switch self {
            case .crashWarning:
                return "CrashBox 上次没有正常结束。自身日志里能看到崩溃前的操作轨迹，配合系统崩溃日志一起看。"
            case .update(_, let m, _): return m
            case .plain(_, let m): return m
            }
        }
    }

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
            // 统一成一个 alert
            //
            // 之前这里并排挂了 3 个 .alert（导出失败 / 崩溃提醒 / 更新结果）。
            // SwiftUI 在同一个视图上只保证**一个** alert 生效，
            // 后挂的会顶掉先挂的 —— 所以「检查更新」的结果一直不弹，
            // 用户只看到按钮变回原样，没有任何提示。
            //
            // 改成单一 alert + Notice 枚举驱动，三种情况共用一个通道。
            .alert(notice?.title ?? "", isPresented: Binding(
                get: { notice != nil },
                set: { if !$0 { notice = nil } }
            )) {
                if let n = notice {
                    switch n {
                    case .crashWarning:
                        Button("查看自身日志") { showSelfLog = true }
                        Button("知道了", role: .cancel) {}
                    case .update(_, _, let info):
                        if let info, info.isNewer {
                            Button("用 TrollStore 安装") { installUpdate(info) }
                            Button("打开 Release 页面") {
                                Updater.shared.openReleasePage(info.releasePage)
                            }
                            Button("以后再说", role: .cancel) {}
                        } else {
                            Button("好", role: .cancel) {}
                        }
                    case .plain:
                        Button("好", role: .cancel) {}
                    }
                }
            } message: {
                Text(notice?.message ?? "")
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
                .foregroundStyle(active ? Color.white : Color.primary)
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
                                .foregroundStyle(exists ? Color.green : Color.secondary)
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

        // 打一条抓包日志，检查更新的请求和结果也能事后查
        AppLog.i(AppLog.Cat.http, "checkUpdate: GET https://api.github.com/repos/\(Updater.repo)/releases")

        Updater.shared.check { result in
            DispatchQueue.main.async {
                checkingUpdate = false
                switch result {
                case .success(let info):
                    AppLog.i(AppLog.Cat.http, "checkUpdate 成功: latest=\(info.latestVersion) tag=\(info.latestTag) newer=\(info.isNewer)")
                    updateInfo = info
                    if info.isNewer {
                        notice = .update(
                            title: "发现新版本 \(info.latestVersion)",
                            message: "当前 \(Updater.currentVersion)，最新 \(info.latestVersion)。\n\n点「用 TrollStore 安装」会直接调起 TrollStore 覆盖安装，配置和数据不会丢。",
                            info: info)
                    } else {
                        notice = .update(
                            title: "已是最新",
                            message: "当前版本 \(Updater.currentVersion)（build \(Updater.currentBuild)）",
                            info: info)
                    }
                case .failure(let e):
                    AppLog.e(AppLog.Cat.http, "checkUpdate 失败: \(e.localizedDescription)")
                    updateInfo = nil
                    notice = .plain(title: "检查失败",
                                    message: e.localizedDescription + "\n\n可以打开「关于 › 抓包日志」看这次请求的详情。")
                }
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
            notice = .plain(
                title: "无法调起 TrollStore",
                message: "可能是 TrollStore 里 URL Scheme 没开启，或重建图标缓存没做。已为你打开 Release 页面，可手动下载安装。")
            Updater.shared.openReleasePage(info.releasePage)
        }
    }

    /// 首次出现：扫日志 + 检查上次是否崩溃
    private func onFirstAppear() {
        reload()
        importedCount = ImportedStore.shared.count

        if SelfCrash.shared.previousRunCrashed {
            SelfCrash.shared.breadcrumb("检测到上次异常结束，已提示用户")
            notice = .crashWarning
        }
    }

    // MARK: - 批量操作

    private func doExport(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        SelfCrash.shared.breadcrumb("导出 \(paths.count) 个日志")
        AppLog.i(AppLog.Cat.ui, "doExport: \(paths.count) 个")

        do {
            let url = try CrashExporter.exportTarget(paths: paths)
            AppLog.i(AppLog.Cat.ui, "doExport 打包完成: \(url.path)")
            exportPayload = SharePayload(path: url.path)
        } catch {
            AppLog.error(AppLog.Cat.ui, "doExport 失败", error)
            showNotice(title: "导出失败", message: error.localizedDescription)
        }
    }

    /// 统一发提示
    private func showNotice(title: String, message: String) {
        notice = .plain(title: title, message: message)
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
///
/// 这里踩过一个**致命**的坑：
///
///     tv.textContainer.size = CGSize(width: CGFloat.greatestFiniteMagnitude,
///                                    height: CGFloat.greatestFiniteMagnitude)
///
/// 看起来「给无限大就不换行」，实际会让 TextKit 拿着 Double.greatestFiniteMagnitude
/// 去做布局计算，中间几处乘法/加法直接溢出成 inf 或 NaN。
/// 一旦内容是长日志（几千行），布局就崩在系统内部 ——
/// 栈顶显示 _os_log_current_test_callback 这类系统符号，
/// 完全看不出是自己设错了尺寸。
///
/// iPad 上更容易触发：屏幕宽、一次要布局的字符更多，溢出来得更快。
///
/// 正确做法：宽度给一个**够大但有限**的值（长行横向滚动够用），
/// 高度交给 TextKit 自己算 —— 不设 size 就是自动高度。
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

        // 宽度取一个足够宽的有限值。
        // 20 万点足够容纳任何日志行，又远不及溢出的量级。
        // **不要**设 height —— 让 TextKit 按内容算，否则也会参与溢出。
        tv.textContainer.size = CGSize(width: 200_000, height: 0)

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
/// 呈现系统分享面板
///
/// **iPad 上必须给 popover 一个有效锚点**，否则一呈现就抛：
///   UIPopoverPresentationController should have a non-nil sourceView
///   or barButtonItem set before the presentation occurs.
///
/// 关键：不能在 makeUIViewController 里就设 sourceView = vc.view。
/// 那一刻 view 还没参与布局，bounds 是 .zero，
/// 零尺寸锚点在某些 iOS 版本上仍会抛同样的异常。
///
/// 正确做法：容器控制器在 viewDidAppear（此时已有真实 bounds）
/// 自己 present 分享面板，锚点用容器 view 的实际矩形。
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> Container {
        let c = Container()
        c.items = items
        return c
    }

    func updateUIViewController(_ c: Container, context: Context) {
        // items 变了（比如连续导出不同的文件）要重新弹
        if c.items.count != items.count {
            c.items = items
            c.hasPresented = false
            c.tryPresent()
        }
    }

    final class Container: UIViewController {
        var items: [Any] = []
        var hasPresented = false

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            tryPresent()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            // 首帧布局完成后也可能还没到 viewDidAppear，
            // 这里补一次，但只在有真实尺寸时才做
            if view.bounds.width > 1, view.bounds.height > 1 {
                tryPresent()
            }
        }

        func tryPresent() {
            guard !hasPresented, !items.isEmpty else { return }
            // 没有真实尺寸就再等等，别用 .zero 去当锚点
            guard view.bounds.width > 1, view.bounds.height > 1 else { return }
            guard presentedViewController == nil else { return }

            hasPresented = true

            let vc = UIActivityViewController(activityItems: items,
                                              applicationActivities: nil)

            if let pop = vc.popoverPresentationController {
                pop.sourceView = view
                // 屏幕中心偏下，比贴边自然；宽高给 1 避免退化成零尺寸
                pop.sourceRect = CGRect(x: view.bounds.midX,
                                        y: view.bounds.midY,
                                        width: 1, height: 1)
                pop.permittedArrowDirections = []
                pop.delegate = self
            }

            present(vc, animated: true)
        }
    }
}

extension ActivityView.Container: UIPopoverPresentationControllerDelegate {
    // 点空白处关闭 popover 时，把容器也清掉，
    // 否则 SwiftUI 的 sheet binding 还以为是显示状态
    func popoverPresentationControllerDidDismissPopover(
        _ popoverPresentationController: UIPopoverPresentationController) {
        hasPresented = false
        dismiss(animated: false)
    }
}
