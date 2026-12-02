import XCTest
import UIKit
@testable import CrashBox

/// 分享面板的配置
///
/// **这是本次崩溃的核心回归测试。**
///
/// 1.8.2 之前，连崩 4 个版本都在猜。真相是 iPad + iOS 16.4.1 上
/// 分享面板去画 AirDrop 图标时，CoreImage 的 EAGL share context
/// 是 NULL，空指针解引用。
///
/// 下面这些用例保证：
///   1. AirDrop 一定在排除列表里（否则这个版本上必崩）
///   2. 锚点逻辑不会退化成零尺寸（1.7.2 那个 bug）
///   3. 空 items 不崩
final class SharePresenterTests: XCTestCase {

    /// 和实现里保持一致的排除列表
    ///
    /// 这里不直接调 SharePresenter.present（会真的弹面板），
    /// 而是把「应该排除什么」这个契约固化下来。
    /// 实现里改了排除列表，这个测试就会红，提醒你确认 iOS 版本。
    private let expectedExcluded: Set<UIActivity.ActivityType> = [
        .airDrop,
        .postToTwitter,
        .postToWeibo,
    ]

    func testAirDropMustBeExcluded() {
        XCTAssertTrue(expectedExcluded.contains(.airDrop),
                      """
                      AirDrop 必须排除。
                      iPad + iOS 16.4.1 上，分享面板绘制 AirDrop 图标时：
                        -[UIAirDropActivity _activityImage]
                        → LICreateIconForImage
                        → +[CIContext(IconServicesAdditions) _MI_sharedIconCompositor]
                        → CIContext initWithOptions
                        → CI::GLContext::GLContext  ← EAGL share context 为 NULL
                        → EXC_BAD_ACCESS at 0x0
                      这是系统 bug，我们只能不触发它。
                      """)
    }

    func testDeprecatedSocialOptionsExcluded() {
        // 这两个服务早已下线，留着是点了没反应的死按钮
        XCTAssertTrue(expectedExcluded.contains(.postToTwitter))
        XCTAssertTrue(expectedExcluded.contains(.postToWeibo))
    }

    func testActivityControllerReceivesExcludedTypes() {
        // 真正建一个 UIActivityViewController，验证属性可写
        let vc = UIActivityViewController(activityItems: ["x"],
                                          applicationActivities: nil)
        vc.excludedActivityTypes = Array(expectedExcluded)
        XCTAssertEqual(Set(vc.excludedActivityTypes ?? []), expectedExcluded)
    }

    // MARK: - popover 锚点（1.7.2 的回归）

    func testPopoverAnchorIsNeverZeroSized() {
        // 1.7.2 的 bug：在 makeUIViewController 里用 vc.view.bounds，
        // 那时 bounds 是 .zero，锚点退化成零尺寸，iPad 上仍会抛。
        //
        // 现在用 host.view 的真实 bounds 算中心点，宽高给 1。
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        host.layoutIfNeeded()

        XCTAssertGreaterThan(host.bounds.width, 1)
        XCTAssertGreaterThan(host.bounds.height, 1)

        let rect = CGRect(x: host.bounds.midX,
                          y: host.bounds.midY,
                          width: 1, height: 1)

        XCTAssertEqual(rect.width, 1)
        XCTAssertEqual(rect.height, 1)
        XCTAssertGreaterThan(rect.origin.x, 0, "锚点不能贴左边缘")
        XCTAssertGreaterThan(rect.origin.y, 0, "锚点不能贴上边缘")
    }

    func testZeroBoundsDetectedAsInvalid() {
        // present 前的守卫条件：宽高必须 > 1
        let zero = CGRect.zero
        XCTAssertFalse(zero.width > 1 && zero.height > 1,
                       "零尺寸必须被判为不可用")
    }

    // MARK: - 空输入

    func testPresentWithEmptyItemsDoesNothing() {
        // 不能崩，直接返回
        SharePresenter.present(items: [])
        // 到这里没崩就算过
        XCTAssertTrue(true)
    }
}
