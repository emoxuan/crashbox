import SwiftUI
import UIKit

/// 抓包日志页
///
/// 用单个 UITextView 承载全文，不用 List + 每行 Text。
/// iPad 上 List 会一次性布局更多行，配合 textSelection 很容易内存爆掉 ——
/// 这正是「自身日志」之前崩溃的原因，这里不再犯。
struct AppLogView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var filter = 0
    @State private var snapshot = ""
    @State private var timer: Timer?
    @State private var exportURL: URL?
    @State private var confirmingClear = false

    private let filters = ["全部", "警告+错误", "只看错误", "网络"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $filter) {
                    ForEach(0..<filters.count, id: \.self) { i in
                        Text(filters[i]).tag(i)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                TextViewRepresentable(text: snapshot)

                HStack {
                    Text("\(AppLog.fileSizeText) · \(AppLog.fileURL.lastPathComponent)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 6)
            }
            .navigationTitle("抓包日志")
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
                            Label("导出文件", systemImage: "square.and.arrow.up")
                        }
                        Button(role: .destructive) {
                            confirmingClear = true
                        } label: {
                            Label("清空", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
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
            .confirmationDialog("清空抓包日志？", isPresented: $confirmingClear,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    AppLog.clear()
                    lastSnapshot = ""
                    rebuild()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清空抓包日志，不影响自身日志和系统崩溃日志。")
            }
            .onAppear {
                rebuild()
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
                    rebuild()
                }
            }
            .onDisappear {
                timer?.invalidate()
                timer = nil
            }
            .onChange(of: filter) { _ in
                lastSnapshot = ""
                rebuild()
            }
        }
    }

    @State private var lastSnapshot = ""

    private func rebuild() {
        // exportText 不带表头时就是纯日志行；这里传空 header 避免混入重复标题
        let lines = AppLog.exportText()
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map(String.init)

        let keep: [String]
        switch filter {
        case 1: keep = lines.filter { $0.contains(" WRN ") || $0.contains(" ERR ") }
        case 2: keep = lines.filter { $0.contains(" ERR ") }
        case 3: keep = lines.filter { $0.contains("[http]") || $0.contains("[net]") }
        default: keep = lines
        }

        var out = "CrashBox \(Updater.currentVersion) (\(Updater.currentBuild))\n"
        out += "\(ProcessInfo.processInfo.operatingSystemVersionString)\n"
        out += String(repeating: "─", count: 40) + "\n"

        if keep.isEmpty {
            out += "(当前过滤条件下没有日志)\n\n"
            out += "提示：\n"
            out += "· 检查更新、导出、扫描都会记录\n"
            out += "· 切到「全部」看所有内容\n"
        } else {
            out += keep.joined(separator: "\n")
        }

        if out != lastSnapshot {
            lastSnapshot = out
            snapshot = out
        }
    }

    private func makeExportFile() -> URL {
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmmss"
        let name = "CrashBox抓包-v\(Updater.currentVersion)-\(df.string(from: Date())).txt"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)

        let header = "CrashBox 抓包日志\n"
            + "版本 \(Updater.currentVersion) (\(Updater.currentBuild))\n"
            + "系统 \(ProcessInfo.processInfo.operatingSystemVersionString)\n"
            + "设备 \(UIDevice.current.model) / \(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n"
            + "时间 \(Date())\n"

        try? AppLog.exportText(header: header)
            .write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
