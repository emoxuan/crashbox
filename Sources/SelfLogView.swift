import SwiftUI
import UIKit

/// 自身日志页
///
/// 记录的是 **CrashBox 自己** 的运行线索，和系统崩溃日志互补：
///
/// - 系统 .ips：崩在哪一行，但不知道崩溃前在干什么
/// - 这里：崩溃前用户点了什么，但不知道崩在哪一行
struct SelfLogView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var lines: [String] = []
    @State private var showShare = false
    @State private var confirmingClear = false
    @State private var sizeText = ""

    var body: some View {
        NavigationStack {
            Group {
                if lines.isEmpty {
                    emptyView
                } else {
                    listView
                }
            }
            .navigationTitle("自身日志")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            showShare = true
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
            .sheet(isPresented: $showShare) {
                ActivityView(items: [URL(fileURLWithPath: SelfCrash.shared.logPath)])
            }
            .confirmationDialog("清空自身日志？", isPresented: $confirmingClear,
                                titleVisibility: .visible) {
                Button("清空", role: .destructive) {
                    SelfCrash.shared.clear()
                    reload()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("只清空这份运行线索，不影响系统崩溃日志。")
            }
            .onAppear(perform: reload)
        }
    }

    private var listView: some View {
        List {
            Section {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .foregroundStyle(colorFor(line))
                }
            } header: {
                Text("共 \(lines.count) 行 · \(sizeText) · 最新在上")
            } footer: {
                Text("带「进程异常终止」的行是崩溃瞬间由信号处理器写的。看到它就说明上次是被信号杀掉的。")
            }
        }
        .listStyle(.plain)
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
            Text("还没有记录")
                .font(.headline)
            Text("用一段时间后再来看，这里会列出操作轨迹。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }

    private func colorFor(_ line: String) -> Color {
        if line.contains("异常终止") { return .red }
        if line.contains("⚠️") { return .orange }
        return .primary
    }

    private func reload() {
        lines = SelfCrash.shared.readLines()
        sizeText = SelfCrash.shared.logSizeText
    }
}
