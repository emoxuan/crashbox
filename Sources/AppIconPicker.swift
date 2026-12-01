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
enum AppIconOption: String, CaseIterable, Identifiable {
    case ink        // 主图标（AppIcon）
    case deep
    case charcoal
    case slate

    var id: String { rawValue }

    /// setAlternateIconName 的参数：主图标必须传 nil
    var alternateName: String? {
        switch self {
        case .ink:      return nil
        case .deep:     return "AppIcon-Deep"
        case .charcoal: return "AppIcon-Charcoal"
        case .slate:    return "AppIcon-Slate"
        }
    }

    var title: String {
        switch self {
        case .ink:      return "墨黑"
        case .deep:     return "深空"
        case .charcoal: return "炭灰"
        case .slate:    return "石板"
        }
    }

    var subtitle: String {
        switch self {
        case .ink:      return "默认，左上微亮"
        case .deep:     return "最暗，对比最强"
        case .charcoal: return "中性灰，层次最全"
        case .slate:    return "偏亮，线条最柔"
        }
    }

    /// 选择器里显示的预览图（imageset 名）
    var previewAsset: String {
        switch self {
        case .ink:      return "IconPreviewDefault"
        case .deep:     return "IconPreviewDeep"
        case .charcoal: return "IconPreviewCharcoal"
        case .slate:    return "IconPreviewSlate"
        }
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
                ForEach(AppIconOption.allCases) { option in
                    Button {
                        switcher.apply(option)
                    } label: {
                        HStack(spacing: 14) {
                            Image(option.previewAsset)
                                .resizable()
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 13,
                                                            style: .continuous))

                            VStack(alignment: .leading, spacing: 3) {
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
                    .disabled(switcher.switching)
                }
            } header: {
                Text("图标样式")
            } footer: {
                Text("切换只影响主屏幕图标，不影响 App 内的数据。切换时系统会弹一次确认。")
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
}
