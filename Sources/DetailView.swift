import SwiftUI
import UIKit

/// 崩溃日志详情：上面是判读摘要，下面可以展开看原始 JSON
///
/// 接受任意路径，不只限于扫描到的条目 —— 这样导入的外部 .ips 也能看。
struct DetailView: View {
    let path: String
    let title: String

    init(entry: CrashEntry) {
        self.path = entry.path
        self.title = entry.name
    }

    init(path: String, title: String) {
        self.path = path
        self.title = title
    }

    @State private var text: String = ""
    @State private var showShare = false
    @State private var analysis: CrashAnalysis?
    @State private var showRaw = false
    @State private var loadFailed = false

    var body: some View {
        VStack(spacing: 0) {
            if let a = analysis {
                summary(a)
                Divider()
            }

            if showRaw || analysis == nil {
                // 用 UITextView 而不是 SwiftUI 的 Text + 双向 ScrollView。
                //
                // 之前那样写有个隐蔽 bug：ScrollView([.horizontal, .vertical])
                // 里的 .frame(maxWidth: .infinity) 拿不到确定宽度，文字宽度算成 0，
                // 整页看起来就是一片空白。跟当初图片预览踩的是同一个坑。
                TextViewRepresentable(text: text)
            } else {
                Spacer()
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        showShare = true
                    } label: {
                        Label("导出原始文件", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        showRaw.toggle()
                    } label: {
                        Label(showRaw ? "只看判读" : "看原始内容",
                              systemImage: showRaw ? "text.magnifyingglass" : "doc.plaintext")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showShare) {
            // 必须用 exportTarget 先拷到沙盒，不能直接分享原路径。
            // 原路径在 /var/mobile/Library/Logs/CrashReporter，
            // 只有本 App 因 nosandbox 权限能读；分享面板会把 URL 交给
            // 别的进程（预览扩展等），它们读不到 —— iPad 上 popover
            // 会先生成预览，一读就崩。
            ActivityView(items: [shareTarget()])
        }
        .onAppear {
            let p = path
            DispatchQueue.global(qos: .userInitiated).async {
                let a = CrashAnalysis.analyze(path: p)
                let t = (try? String(contentsOfFile: p, encoding: .utf8))
                    ?? (try? String(contentsOfFile: p, encoding: .isoLatin1))
                    ?? "（读取失败）"
                DispatchQueue.main.async {
                    analysis = a
                    text = t
                    loadFailed = (a == nil) && text.hasPrefix("（读取失败")
                }
            }
        }
    }

    // MARK: - 判读摘要

    /// 分享用的文件 URL（已拷到沙盒）
    private func shareTarget() -> URL {
        (try? CrashExporter.exportTarget(paths: [path]))
            ?? URL(fileURLWithPath: path)
    }

    private func summary(_ a: CrashAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // 一句话结论
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(a.headline)
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // 分条说明
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(a.details.enumerated()), id: \.offset) { _, d in
                        HStack(alignment: .top, spacing: 8) {
                            Text(d.label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(width: 62, alignment: .leading)
                            Text(d.value)
                                .font(.caption)
                                .foregroundStyle(d.important ? Color.red : Color.primary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemBackground))
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // 崩溃帧
                if !a.frames.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("崩溃栈")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ForEach(Array(a.frames.enumerated()), id: \.offset) { _, f in
                            HStack(spacing: 6) {
                                Text("\(f.index)")
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12, alignment: .trailing)

                                Text(f.image)
                                    .font(.system(size: 9, design: .monospaced))
                                    .foregroundStyle(f.isSystem ? Color.secondary : Color.red)
                                    .lineLimit(1)

                                if !f.symbol.isEmpty {
                                    Text(f.symbol)
                                        .font(.system(size: 9, design: .monospaced))
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                } else {
                                    Text("+0x" + String(f.offset, radix: 16))
                                        .font(.system(size: 9, design: .monospaced))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                Text("判读根据异常类型、进程归属、存活时长和崩溃栈自动得出。"
                     + "点右上角可看原始内容。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
        }
    }
}
