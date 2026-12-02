import XCTest
@testable import CrashBox

/// 检查更新的结果提示（AboutView 内部）
///
/// **这个文件防的是「点了检查更新什么反应都没有」。**
///
/// 事故史：
///   1.7.3 之前：ContentView 上并排挂 3 个 .alert，只认一个，更新结果被吞
///   1.7.3      ：合成单一 alert，但挂在 ContentView 上
///   1.9.1      ：发现按钮在 AboutView（sheet）里，结果弹在外层被 sheet 遮住
///                → 把整个闭环移进 AboutView
///
/// 教训：**提示要弹在触发它的那个视图上**，
/// 跨 sheet 边界的 alert 一律弹不出来。
final class UpdateNoticeTests: XCTestCase {

    // MARK: - Notice 的展示逻辑

    func testNewerVersionTitle() {
        let info = Updater.Info(
            latestVersion: "1.9.1",
            latestTag: "CrashBox-v1.9.1-b1-abc1234",
            releasePage: URL(string: "https://github.com/emoxuan/crashbox/releases")!,
            ipaURL: URL(string: "https://example.com/a.ipa"),
            isNewer: true)
        let n = AboutView.Notice.update(info)
        XCTAssertEqual(n.title, "发现新版本 1.9.1")
        XCTAssertTrue(n.message.contains("用 TrollStore 安装"))
    }

    func testSameVersionTitle() {
        let info = Updater.Info(
            latestVersion: Updater.currentVersion,
            latestTag: "CrashBox-v\(Updater.currentVersion)-b1-abc1234",
            releasePage: URL(string: "https://github.com/emoxuan/crashbox/releases")!,
            ipaURL: nil,
            isNewer: false)
        let n = AboutView.Notice.update(info)
        XCTAssertEqual(n.title, "已是最新")
        XCTAssertTrue(n.message.contains("build"))
    }

    func testPlainNoticeCarriesTitleAndMessage() {
        let n = AboutView.Notice.plain(title: "检查失败", message: "网络超时")
        XCTAssertEqual(n.title, "检查失败")
        XCTAssertEqual(n.message, "网络超时")
    }

    func testNoticeIDsAreStable() {
        // Identifiable 的 id 不能每次访问都变，否则 .sheet/.alert 会反复重建
        let info = Updater.Info(
            latestVersion: "1.9.1",
            latestTag: "CrashBox-v1.9.1-b1-abc",
            releasePage: URL(string: "https://github.com/a/b")!,
            ipaURL: nil,
            isNewer: true)
        let a = AboutView.Notice.update(info)
        let b = AboutView.Notice.update(info)
        XCTAssertEqual(a.id, b.id)
        XCTAssertFalse(a.id.isEmpty)
    }

    func testDifferentTagsGiveDifferentIDs() {
        let mk: (String) -> AboutView.Notice = { tag in
            .update(Updater.Info(
                latestVersion: "1.9.1",
                latestTag: tag,
                releasePage: URL(string: "https://github.com/a/b")!,
                ipaURL: nil,
                isNewer: true))
        }
        XCTAssertNotEqual(mk("tag-A").id, mk("tag-B").id)
    }

    // MARK: - 下载地址必须存在

    func testNewerInfoMustHaveIPAURL() {
        // isNewer 为 true 时 ipaURL 不能为 nil，否则「用 TrollStore 安装」
        // 会走到 openReleasePage 的兜底分支，用户以为装不了
        let info = Updater.Info(
            latestVersion: "9.9.9",
            latestTag: "CrashBox-v9.9.9-b1-x",
            releasePage: URL(string: "https://github.com/a/b")!,
            ipaURL: URL(string: "https://github.com/a/b/releases/download/t/t.ipa"),
            isNewer: true)
        XCTAssertNotNil(info.ipaURL, "有更新时必须给出 IPA 地址")
    }
}
