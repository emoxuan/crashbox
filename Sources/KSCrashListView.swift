import SwiftUI
import UIKit

/// KSCrash 报告页
///
/// 和「自身日志」的分工：
///   自身日志 —— 崩溃前用户点了什么（面包屑）
///   这里     —— 崩在哪一行、哪个线程、什么故障地址（完整报告）
struct KSCrashListView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var reports: [CrashReporter.Summary] = []
    @State private var selected: CrashReporter.Summary?
    @State private var exportURL: URL?
    @State private var confirmingClear = false

    var body: some View {
        NavigationStack {
            Group {
                if reports.isEmpty {
                    emptyView
                } else {
                    listView
                }
            }
            .navigationTitle("KSCrash 报告")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            exportURL = makeExportFile()
                        } label: {
                            Label("导出全部", systemImage: "square.and.arrow.up")
                        }
                        .disabled(reports.isEmpty)

                        Button {
                            reload()
                        } label: {
                            Label("刷新", systemImage: "arrow.clockwise")
                        }

                        Button(role: .destructive) {
                            confirmingClear = true
                        } label: {
                            Label("清空", systemImage: "trash")
                        }
                        .disabled(reports.isEmpty)
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(item: $selected) { s in
                KSCrashDetailView(summary: s)
            }
            .sheet(isPresented: Binding(
                get: { exportURL != nil },
                set: { if !$0 { exportURL = nil } }
            )) {
                if let u = exportURL {
                    ActivityView(items: [u])
                }
            }
            .confirmationDialog("清空所有 KSCrash 报告？", isPresented: $confirmingClear,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    CrashReporter.deleteAll()
                    AppLog.w(AppLog.Cat.life, "用户清空了 KSCrash 报告")
                    reload()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后无法恢复。报告只在崩溃后产生。")
            }
            .onAppear(perform: reload)
        }
    }

    private var listView: some View {
        List(reports) { s in
            Button {
                selected = s
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(s.type)
                            .font(.subheadline.weight(.medium))
                            .lineLimit(1)
                        Text(s.signal)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("#\(s.id)")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    HStack(spacing: 6) {
                        Text(s.dateText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("线程 #\(s.faultingThread)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if s.topFrame != "-" {
                        Text(s.topFrame)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .listStyle(.plain)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "ladybug")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("还没有崩溃报告")
                .font(.headline)
            if !CrashReporter.installed {
                Text(CrashReporter.installError ?? "KSCrash 未安装成功")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            } else {
                Text("KSCrash 只捕获真实崩溃。\n下次崩溃后回到这里就能看到完整线程栈。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(30)
    }

    private func reload() {
        reports = CrashReporter.list()
    }

    private func makeExportFile() -> URL {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "CrashBox-KSCrash-\(df.string(from: Date())).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

        var header = "CrashBox KSCrash 报告导出\n"
        header += "版本 \(Updater.currentVersion) (\(Updater.currentBuild))\n"
        header += "系统 \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        header += "设备 \(DeviceInfo.summary)\n"
        header += "时间 \(Date())\n"
        header += "上次终止: \(CrashReporter.previousTermination)\n\n"

        let body = header + CrashReporter.exportText()
        try? body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

// MARK: - 报告详情

struct KSCrashDetailView: View {
    let summary: CrashReporter.Summary
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            // 单个 UITextView 承载全文，不用 List —— 报告 JSON 动辄几千行
            TextViewRepresentable(text: text)
                .navigationTitle("#\(summary.id) \(summary.type)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { dismiss() }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button {
                            exportURL = makeFile()
                        } label: {
                            Label("导出", systemImage: "square.and.arrow.up")
                        }
                    }
                }
                .sheet(isPresented: Binding(
                    get: { exportURL != nil },
                    set: { if !$0 { exportURL = nil } }
                )) {
                    if let u = exportURL {
                        ActivityView(items: [u])
                    }
                }
                .onAppear {
                    text = CrashReporter.text(for: summary.id)
                }
        }
    }

    private func makeFile() -> URL {
        let name = "CrashBox-KSCrash-\(summary.id)-\(summary.type).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? text.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}

// MARK: - 设备信息

enum DeviceInfo {
    static var summary: String {
        let d = UIDevice.current
        return "\(d.model) / \(d.systemName) \(d.systemVersion)"
    }
}
