import SwiftUI

/// 关于页：版本号、检查更新、GitHub 入口
///
/// **检查更新的结果必须在这个 View 里弹。**
///
/// 之前是：按钮在这里，`checkUpdate()` 在外层 ContentView，
/// 结果弹在外层挂的 `.alert` 上。
/// 但 AboutView 是 ContentView 的 sheet —— sheet 盖着的时候
/// 外层的 alert 弹不出来，用户点了按钮什么也看不到。
///
/// 所以整个「检查 → 弹结果」闭环都放在本 View 内。
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    /// 检查中（本地状态，不再由外部传）
    @State private var checking = false

    /// 结果提示（本地状态，弹在本 View 的 alert 上）
    @State private var notice: Notice?

    enum Notice: Identifiable {
        case update(Updater.Info)
        case plain(title: String, message: String)

        var id: String {
            switch self {
            case .update(let i): return "u-\(i.latestTag)"
            case .plain(let t, _): return "p-\(t)"
            }
        }

        var title: String {
            switch self {
            case .update(let i):
                return i.isNewer ? "发现新版本 \(i.latestVersion)" : "已是最新"
            case .plain(let t, _): return t
            }
        }

        var message: String {
            switch self {
            case .update(let i):
                if i.isNewer {
                    return "当前 \(Updater.currentVersion)，最新 \(i.latestVersion)。\n\n点「用 TrollStore 安装」会直接调起 TrollStore 覆盖安装，配置和数据不会丢。"
                }
                return "当前版本 \(Updater.currentVersion)（build \(Updater.currentBuild)）"
            case .plain(_, let m): return m
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(uiImage: appIcon())
                            .resizable()
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            Text("CrashBox")
                                .font(.headline)
                            Text("崩溃日志查看与导出")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    LabeledContent("版本", value: Updater.currentVersion)
                    LabeledContent("构建", value: Updater.currentBuild)

                    Button {
                        checkUpdate()
                    } label: {
                        HStack {
                            Image(systemName: checking
                                  ? "hourglass" : "arrow.triangle.2.circlepath")
                            Text(checking ? "检查中…" : "检查更新")
                        }
                    }
                    .disabled(checking)
                } header: {
                    Text("版本")
                }

                Section {
                    NavigationLink {
                        AppLogView()
                    } label: {
                        HStack {
                            Image(systemName: "waveform.path.ecg")
                            Text("抓包日志")
                            Spacer()
                            Text(AppLog.fileSizeText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    NavigationLink {
                        KSCrashListView()
                    } label: {
                        HStack {
                            Image(systemName: "ladybug")
                            Text("KSCrash 报告")
                            Spacer()
                            Text(CrashReporter.installed
                                 ? "\(CrashReporter.reportCount) 份"
                                 : "未启用")
                                .font(.footnote)
                                // 三元里 .secondary 是 HierarchicalShapeStyle，
                                // .red 是 Color，类型不一致推不出来 —— 两个都写全
                                .foregroundStyle(CrashReporter.installed
                                                 ? Color.secondary : Color.red)
                        }
                    }
                    NavigationLink {
                        SelfLogView()
                    } label: {
                        HStack {
                            Image(systemName: "clock.arrow.circlepath")
                            Text("自身日志")
                            Spacer()
                            Text(SelfCrash.shared.logSizeText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("诊断")
                } footer: {
                    Text("抓包日志：每个网络请求和失败原因。\nKSCrash 报告：崩溃在哪一行、哪个线程（完整栈）。\n自身日志：崩溃前你点了什么（面包屑）。")
                }

                Section {
                    NavigationLink {
                        AppIconPickerView()
                    } label: {
                        HStack {
                            Image(systemName: "app.dashed")
                            Text("App 图标")
                            Spacer()
                            Text("4 种")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("外观")
                }

                Section {
                    Button {
                        Updater.shared.openReleases()
                    } label: {
                        HStack {
                            Image(systemName: "shippingbox")
                            Text("所有版本（Releases）")
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        if let u = URL(string: "https://github.com/\(Updater.repo)") {
                            UIApplication.shared.open(u)
                        }
                    } label: {
                        HStack {
                            Image(systemName: "chevron.left.forwardslash.chevron.right")
                                .font(.footnote)
                            Text("源代码仓库")
                            Spacer()
                            Image(systemName: "arrow.up.right.square")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("GitHub")
                } footer: {
                    Text("新版本用 TrollStore 覆盖安装，配置和数据不会丢。")
                }

                Section {
                    Text("扫描 iOS 系统崩溃日志目录，列出自装 App 的崩溃记录。需要 TrollStore 提供 no-sandbox 权限才能读取。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("关于")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
            // 检查结果弹在**本 View** 上，不是外层 ContentView ——
            // AboutView 是 sheet，外层的 alert 弹不出来
            .alert(notice?.title ?? "", isPresented: Binding(
                get: { notice != nil },
                set: { if !$0 { notice = nil } }
            )) {
                if let n = notice {
                    switch n {
                    case .update(let info):
                        if info.isNewer {
                            Button("用 TrollStore 安装") { install(info) }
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
        }
    }

    // MARK: - 检查更新

    private func checkUpdate() {
        guard !checking else { return }
        checking = true
        AppLog.i(AppLog.Cat.http, "AboutView: 开始检查更新")

        Updater.shared.check { result in
            DispatchQueue.main.async {
                checking = false
                switch result {
                case .success(let info):
                    AppLog.i(AppLog.Cat.http,
                             "AboutView: 成功 latest=\(info.latestVersion) newer=\(info.isNewer)")
                    notice = .update(info)
                case .failure(let e):
                    AppLog.e(AppLog.Cat.http,
                             "AboutView: 失败 \(e.localizedDescription)")
                    notice = .plain(
                        title: "检查失败",
                        message: e.localizedDescription
                            + "\n\n可以打开「诊断 › 抓包日志」看这次请求的详情。")
                }
            }
        }
    }

    /// 点「用 TrollStore 安装」
    private func install(_ info: Updater.Info) {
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

    private func appIcon() -> UIImage {
        if let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any],
           let primary = icons["CFBundlePrimaryIcon"] as? [String: Any],
           let files = primary["CFBundleIconFiles"] as? [String],
           let name = files.last,
           let img = UIImage(named: name) {
            return img
        }
        return UIImage(systemName: "doc.text.magnifyingglass") ?? UIImage()
    }
}
