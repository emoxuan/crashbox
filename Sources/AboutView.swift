import SwiftUI

/// 关于页：版本号、检查更新、GitHub 入口
struct AboutView: View {
    @Environment(\.dismiss) private var dismiss
    let onCheckUpdate: () -> Void
    let checking: Bool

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
                        onCheckUpdate()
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
