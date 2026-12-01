import SwiftUI
import UIKit

/// 可切换的 App 图标。
///
/// iOS 的机制是 `UIApplication.setAlternateIconName(_:)`：
///   - 主图标（AppIcon）用 `nil` 表示
///   - 备选图标要在 Info.plist 的 `CFBundleAlternateIcons` 里逐个声明
///   - XcodeGen 的 `ASSETCATALOG_COMPILER_APPICON_NAME` 只管主图标，
///     备选图标靠 `ASSETCATALOG_COMPILER_INCLUDE_ALL_APPICON_ASSETS: YES`
///     让它们全部编进 Assets.car，否则 setAlternateIconName 会报
///     "no such icon"。
///
/// 图标由 `Tools/make_icons.py` 生成：对设计稿套单调分段 LUT 只改背景
/// 亮度区间，线条一律不动；彩色款在 Lab 空间给 ab 通道加偏移，L 不变。
enum AppIconOption: String, CaseIterable, Identifiable {
    // 灰阶
    case ink
    case deep
    case charcoal
    case slate
    // 彩色
    case indigo
    case violet
    case teal
    case forest
    case ember
    case rose
    case steel

    var id: String { rawValue }

    /// setAlternateIconName 的参数：主图标必须传 nil
    var alternateName: String? {
        switch self {
        case .ink:      return nil
        case .deep:     return "AppIcon-Deep"
        case .charcoal: return "AppIcon-Charcoal"
        case .slate:    return "AppIcon-Slate"
        case .indigo:   return "AppIcon-Indigo"
        case .violet:   return "AppIcon-Violet"
        case .teal:     return "AppIcon-Teal"
        case .forest:   return "AppIcon-Forest"
        case .ember:    return "AppIcon-Ember"
        case .rose:     return "AppIcon-Rose"
        case .steel:    return "AppIcon-Steel"
        }
    }

    var title: String {
        switch self {
        case .ink:      return "墨黑"
        case .deep:     return "深空"
        case .charcoal: return "炭灰"
        case .slate:    return "石板"
        case .indigo:   return "靛蓝"
        case .violet:   return "暮紫"
        case .teal:     return "青岚"
        case .forest:   return "松绿"
        case .ember:    return "焰橙"
        case .rose:     return "绯红"
        case .steel:    return "钢青"
        }
    }

    var subtitle: String {
        switch self {
        case .ink:      return "默认"
        case .deep:     return "最暗，对比最强"
        case .charcoal: return "中性灰，层次最全"
        case .slate:    return "偏亮，线条最柔"
        case .indigo:   return "冷调深蓝，接近 Xcode"
        case .violet:   return "紫罗兰，沉稳不刺眼"
        case .teal:     return "青绿，长时间看不累"
        case .forest:   return "深松绿，偏自然"
        case .ember:    return "暖橙褐，提醒感强"
        case .rose:     return "绛红，最醒目"
        case .steel:    return "灰蓝，低调内敛"
        }
    }

    /// 选择器里显示的预览图（imageset 名）
    var previewAsset: String {
        switch self {
        case .ink:      return "IconPreviewDefault"
        case .deep:     return "IconPreviewDeep"
        case .charcoal: return "IconPreviewCharcoal"
        case .slate:    return "IconPreviewSlate"
        case .indigo:   return "IconPreviewIndigo"
        case .violet:   return "IconPreviewViolet"
        case .teal:     return "IconPreviewTeal"
        case .forest:   return "IconPreviewForest"
        case .ember:    return "IconPreviewEmber"
        case .rose:     return "IconPreviewRose"
        case .steel:    return "IconPreviewSteel"
        }
    }

    var isColor: Bool {
        switch self {
        case .ink, .deep, .charcoal, .slate: return false
        default: return true
        }
    }

    static var grayOptions: [AppIconOption] {
        allCases.filter { !$0.isColor }
    }

    static var colorOptions: [AppIconOption] {
        allCases.filter { $0.isColor }
    }

    /// 从系统当前状态反查是哪一个
    static func current() -> AppIconOption {
        let name = UIApplication.shared.alternateIconName
        return AppIconOption.allCases.first { $0.alternateName == name } ?? .ink
    }
}

@MainActor
final class AppIconSwitcher: ObservableObject {
    @Published private(set) var current: AppIconOption = .ink
    @Published private(set) var switching = false
    @Published var errorMessage: String?

    func refresh() {
        current = AppIconOption.current()
    }

    func apply(_ option: AppIconOption) {
        guard option != current, !switching else { return }

        // 系统不支持备选图标时（比如某些企业签），直接如实告知
        guard UIApplication.shared.supportsAlternateIcons else {
            errorMessage = "当前安装方式不支持切换图标"
            return
        }

        switching = true
        UIApplication.shared.setAlternateIconName(option.alternateName) { [weak self] error in
            Task { @MainActor in
                guard let self else { return }
                self.switching = false
                if let error {
                    // 最常见的原因：Info.plist 里没声明这个图标名，
                    // 或者资源没编进 Assets.car
                    self.errorMessage = error.localizedDescription
                } else {
                    self.current = option
                }
            }
        }
    }
}

struct AppIconPickerView: View {
    @StateObject private var switcher = AppIconSwitcher()

    var body: some View {
        List {
            Section {
                ForEach(AppIconOption.grayOptions) { row($0) }
            } header: {
                Text("灰阶")
            }

            Section {
                ForEach(AppIconOption.colorOptions) { row($0) }
            } header: {
                Text("彩色")
            } footer: {
                Text("切换只影响主屏幕图标，不影响 App 内的数据。切换时系统会弹一次确认。彩色款和灰阶款亮度一致，只是色相不同。")
            }
        }
        .navigationTitle("App 图标")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { switcher.refresh() }
        .alert("切换失败", isPresented: Binding(
            get: { switcher.errorMessage != nil },
            set: { if !$0 { switcher.errorMessage = nil } }
        )) {
            Button("好", role: .cancel) { switcher.errorMessage = nil }
        } message: {
            Text(switcher.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func row(_ option: AppIconOption) -> some View {
        Button {
            switcher.apply(option)
        } label: {
            HStack(spacing: 14) {
                Image(option.previewAsset)
                    .resizable()
                    .frame(width: 52, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.body)
                        .foregroundStyle(.primary)
                    Text(option.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                if switcher.current == option {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(Rectangle())
        }
        // List 里的 Button 会继承 accentColor，把标题也染成蓝色。
        // plain 样式让文字保持 .primary，只在右侧勾选处用 .tint。
        .buttonStyle(.plain)
        .disabled(switcher.switching)
    }
}
