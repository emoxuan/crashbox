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

    private var apps: [String] {
        Array(Set(entries.map { $0.appName }.filter { !$0.isEmpty })).sorted()
    }

    private var filtered: [CrashEntry] {
        var list = entries
        if let a = selectedApp {
            list = list.filter { $0.appName == a }
        }
        if !search.isEmpty {
            let q = search.lowercased()
            list = list.filter {
                $0.appName.lowercased().contains(q) ||
                $0.name.lowercased().contains(q) ||
                $0.exceptionType.lowercased().contains(q) ||
                $0.signal.lowercased().contains(q)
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
                    Button {
                        reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showEnv = true
                    } label: {
                        Image(systemName: "stethoscope")
                    }
                }
            }
            .sheet(item: $showShare) { p in
                ActivityView(items: [URL(fileURLWithPath: p.path)])
            }
            .sheet(isPresented: $showEnv) {
                EnvironmentView()
            }
            .onAppear(perform: reload)
        }
    }

    // MARK: - 列表

    private var listView: some View {
        List {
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
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                }
            }

            Section {
                ForEach(filtered, id: \.path) { e in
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
            } header: {
                Text("共 \(filtered.count) 个" + (selectedApp == nil ? "" : " · \(shortName(selectedApp!))"))
            } footer: {
                Text("左滑可导出或删除。点进去看完整内容。")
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

    private func reload() {
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let list = CrashScanner.shared.scan()
            DispatchQueue.main.async {
                entries = list
                loading = false
            }
        }
    }
}

// MARK: - 详情

struct DetailView: View {
    let entry: CrashEntry
    @State private var text: String = ""
    @State private var showShare = false

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            Text(text.isEmpty ? "读取中…" : text)
                .font(.system(size: 9.5, design: .monospaced))
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(entry.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showShare = true
                } label: {
                    Image(systemName: "square.and.arrow.up")
                }
            }
        }
        .sheet(isPresented: $showShare) {
            ActivityView(items: [URL(fileURLWithPath: entry.path)])
        }
        .onAppear {
            text = (try? String(contentsOfFile: entry.path, encoding: .utf8)) ?? "（读取失败）"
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

                Section("扫描路径") {
                    ForEach(CrashScanner.shared.searchDirs, id: \.self) { d in
                        let exists = FileManager.default.fileExists(atPath: d)
                        HStack(spacing: 6) {
                            Image(systemName: exists ? "checkmark.circle.fill" : "xmark.circle")
                                .font(.caption2)
                                .foregroundStyle(exists ? .green : .secondary)
                            Text(d)
                                .font(.system(size: 10, design: .monospaced))
                                .lineLimit(2)
                        }
                    }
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
        }
    }
}

// MARK: - 辅助

struct SharePayload: Identifiable {
    let id = UUID()
    let path: String
}

/// 包一层 UIActivityViewController
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
