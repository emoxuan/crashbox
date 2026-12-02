import UIKit

/// 系统分享面板的统一入口
///
/// **为什么不用 `UIViewControllerRepresentable` + `.sheet` 包一层**
///
/// 那是 1.7.2~1.8.0 的做法，也是「导出啥都崩」的根因。问题有三个：
///
/// 1. **嵌套呈现**
///    SwiftUI 先用 `.sheet` 呈现容器 VC，容器再在 `present()` 里呈现
///    `UIActivityViewController`。这是在已经呈现的 VC 上再呈现，
///    iPad 上 popover 的转场状态机和 sheet 的转场状态机打架，
///    时序稍有偏差就抛异常。
///
/// 2. **`viewDidLayoutSubviews` 里 present**
///    布局回调可能在转场动画中途、甚至一帧内多次触发。
///    在转场未完成时 present，UIKit 会拒绝并抛出
///    "Attempt to present ... while a presentation is in progress"。
///
/// 3. **关掉分享面板后容器还在**
///    容器 VC 是 SwiftUI 的 sheet，`UIActivityViewController` 关闭后
///    容器本身还在，只剩一片白屏；而 SwiftUI 的 binding 仍认为
///    "正在显示"，用户再点导出就是第二次呈现 → 必崩。
///
/// 正确做法：**根本不要 sheet。** 直接从当前最顶层的 VC 呈现分享面板，
/// 关掉就没了，SwiftUI 不参与呈现栈，也就没有状态不同步的问题。
///
/// 锚点用顶层 VC 的 view —— 它一定有真实 bounds，不存在 `.zero` 的问题。
enum SharePresenter {

    /// 判断当前设备是否 iPad 类（popover 需要锚点）
    private static var isPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    /// 呈现分享面板
    ///
    /// - Parameter items: 交给 `UIActivityViewController` 的内容
    /// - Parameter origin: 可选，锚点来源 view（默认用顶层 VC 的 view 中心）
    static func present(items: [Any], from origin: UIView? = nil) {
        guard !items.isEmpty else {
            AppLog.w(AppLog.Cat.ui, "SharePresenter.present: items 为空，跳过")
            return
        }

        // 必须在主线程
        if !Thread.isMainThread {
            DispatchQueue.main.async { present(items: items, from: origin) }
            return
        }

        guard let host = topMostViewController() else {
            AppLog.e(AppLog.Cat.ui, "SharePresenter: 找不到可呈现的 VC")
            return
        }

        AppLog.i(AppLog.Cat.ui,
                 "SharePresenter: 由 \(type(of: host)) 呈现 \(items.count) 项")

        let vc = UIActivityViewController(activityItems: items,
                                          applicationActivities: nil)

        // 排除 AirDrop —— 这是 iOS 16.4.1 上一个**系统 bug** 的规避
        //
        // 崩溃栈（从 .ips 里读出来的，20 份里 17 份是同一个）：
        //
        //   17  -[UIAirDropActivity _activityImage]
        //   16  -[UIImage(UIApplicationIconPrivate) _applicationIcon...]
        //   13  LICreateIconForImage
        //    8  _LICGImageCreateCoreImageLanczosScaled
        //    7  +[CIContext(IconServicesAdditions) _MI_sharedIconCompositor]
        //    4  __67+[CIContext(IconServicesAdditions) _MI_sharedIco...
        //    3  -[CIContext initWithOptions:]
        //    1  CI::GLContext::GLContext(CI::GLContext::ShareContext...)
        //    0  (空指针)
        //
        // exception.codes = [0x1, 0x0] → KERN_INVALID_ADDRESS，地址 0x0
        //
        // 因果：分享面板去取 AirDrop 的设置图标 → MobileIcons 要用
        // CoreImage 做 Lanczos 缩放 → 建 CIContext 时 EAGL share context
        // 是 NULL → 空指针解引用。
        //
        // 这不是我们的代码，是 ShareSheet/MobileIcons/CoreImage 三方
        // 协作的系统缺陷。我们唯一能做的是不让它去画那个图标。
        //
        // 排除 AirDrop 后会少一个分享选项，但这个版本上它必崩，
        // 留着一个点了就崩的按钮没有意义。
        var excluded: [UIActivity.ActivityType] = [.airDrop]

        // 顺便排除几个在 TrollStore / 非 App Store 环境下会失败的
        // （它们依赖 App Store 账号或 iCloud 付费能力）
        excluded.append(.postToTwitter)      // 早已下线，留着是死按钮
        excluded.append(.postToWeibo)        // 同上

        vc.excludedActivityTypes = excluded

        AppLog.d(AppLog.Cat.ui,
                 "SharePresenter: 已排除 AirDrop（iOS 16.4.1 系统 bug 规避）")

        // iPad：必须是 popover，必须给锚点，否则一 present 就抛
        if let pop = vc.popoverPresentationController {
            let anchor: UIView = origin ?? host.view
            pop.sourceView = anchor
            // 用锚点 view 的中心，宽高给 1 避免退化成零尺寸矩形
            pop.sourceRect = CGRect(x: anchor.bounds.midX,
                                    y: anchor.bounds.midY,
                                    width: 1, height: 1)
            // 不指箭头，面板居中显示，和系统分享的默认观感一致
            pop.permittedArrowDirections = []
        }

        // iPhone 上是 modal sheet，不需要额外配置
        //
        // completion 里记一条日志，能看出用户是取消了还是真发出去了
        vc.completionWithItemsHandler = { activity, ok, _, err in
            if let e = err {
                AppLog.error(AppLog.Cat.ui, "分享面板返回错误", e)
            } else {
                AppLog.i(AppLog.Cat.ui,
                         "分享面板关闭: activity=\(activity?.rawValue ?? "nil") ok=\(ok)")
            }
        }

        host.present(vc, animated: true) {
            AppLog.d(AppLog.Cat.ui, "分享面板已呈现")
        }
    }

    /// 找到当前最顶层的可呈现 VC
    ///
    /// 从 key window 的 rootViewController 一路往下找 presentedViewController，
    /// 再检查是不是 UINavigationController / UITabBarController 并取它的当前页。
    private static func topMostViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }

        // 优先前台活跃的窗口
        let windows = scenes
            .filter { $0.activationState == .foregroundActive }
            .flatMap { $0.windows }
            .filter { !$0.isHidden && $0.alpha > 0 }

        let window = windows.first { $0.isKeyWindow }
            ?? windows.first
            ?? scenes.flatMap { $0.windows }.first { $0.isKeyWindow }
            ?? scenes.flatMap { $0.windows }.first

        guard var vc = window?.rootViewController else { return nil }

        // 一路钻到最顶
        while true {
            if let presented = vc.presentedViewController {
                vc = presented
                continue
            }
            if let nav = vc as? UINavigationController,
               let visible = nav.visibleViewController {
                vc = visible
                continue
            }
            if let tab = vc as? UITabBarController,
               let sel = tab.selectedViewController {
                vc = sel
                continue
            }
            break
        }

        // 正在被关闭的 VC 不能用来 present
        if vc.isBeingDismissed { return nil }

        return vc
    }
}
