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
                // 行数/大小放导航栏副标题位置太重，放进底部安全区
                ToolbarItem(placement: .bottomBar) {
                    Text("\(lines.count) 行 · \(sizeText) · 最新在上")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .sheet(isPresented: $showShare) {
                // 自身日志在 App 自己的 Documents 里，本来就可读，
                // 但为了统一（也避免以后换存储位置踩坑），仍然拷一份再分享
                ActivityView(items: [shareTarget()])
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
        // 为什么不用 List + 每行 Text：
        // 日志上限 256 KB，最多约 4000 行。每行都挂 .textSelection(.enabled)
        // 的 selectable Text 极重，iPad 屏幕大、一次性布局的行数是 iPhone 的
        // 好几倍，直接内存爆掉/主线程卡死在打开动作里。
        // 改成单个 UITextView 承载全文：一处 selectable，滚动惰性渲染，
        // 和「详情页看原始日志」用的是同一个实现。
        TextViewRepresentable(text: lines.joined(separator: "\n"))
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

    /// 分享用的文件 URL（拷到 tmp，交给别的进程时一定可读）
    private func shareTarget() -> URL {
        let src = URL(fileURLWithPath: SelfCrash.shared.logPath)
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("selflog-\(UUID().uuidString.prefix(8)).txt")
        try? FileManager.default.removeItem(at: dest)
        if (try? FileManager.default.copyItem(at: src, to: dest)) != nil {
            return dest
        }
        return src
    }

    private func reload() {
        lines = SelfCrash.shared.readLines()
        sizeText = SelfCrash.shared.logSizeText
    }
}
