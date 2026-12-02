import XCTest
@testable import CrashBox

/// atom feed 解析
///
/// 为什么加这条路径：GitHub REST API 匿名限流 **60 次/小时/IP**，
/// 且按 IP 共享（同一个出口下所有设备共用配额）。
/// 实测本机 `remaining: 0` 时检查更新直接失败。
///
/// `releases.atom` 不受这个限制，返回最新 release 的 tag 名。
/// 缺点是不含 assets，但我们的 tag 名和文件名一致，可以推导。
final class AtomFeedTests: XCTestCase {

    /// 真实 atom 的片段（从 emoxuan/crashbox 抓的）
    private let realFragment = """
    <?xml version="1.0" encoding="UTF-8"?>
    <feed xmlns="http://www.w3.org/2005/Atom">
      <title>Release notes from crashbox</title>
      <entry>
        <id>tag:github.com,2008:Repository/1478121607/CrashBox-v1.8.4-b1-ba9c403</id>
        <updated>2026-12-02T17:05:19Z</updated>
        <title>CrashBox-v1.8.4-b1-ba9c403</title>
        <content type="html">&lt;h2&gt;CrashBox&lt;/h2&gt;</content>
      </entry>
      <entry>
        <title>CrashBox-v1.8.2-b1-fc4eb0f</title>
      </entry>
    </feed>
    """

    // MARK: - firstEntryTitle

    func testExtractsFirstEntryTitle() {
        let t = Updater.firstEntryTitle(in: realFragment)
        XCTAssertEqual(t, "CrashBox-v1.8.4-b1-ba9c403",
                       "应该取第一条 entry，不是 feed 的 title")
    }

    func testDoesNotPickFeedTitle() {
        // feed 自己也有 <title>Release notes from crashbox</title>，
        // 必须在 <entry> 之后再找 title，否则会拿到它
        let t = Updater.firstEntryTitle(in: realFragment)
        XCTAssertNotEqual(t, "Release notes from crashbox")
    }

    func testTrimsWhitespace() {
        let xml = "<entry>\n  <title>\n   v1.0.0\n  </title>\n</entry>"
        XCTAssertEqual(Updater.firstEntryTitle(in: xml), "v1.0.0")
    }

    func testReturnsNilOnEmptyFeed() {
        XCTAssertNil(Updater.firstEntryTitle(in: "<feed></feed>"))
        XCTAssertNil(Updater.firstEntryTitle(in: ""))
    }

    func testReturnsNilOnMalformedTitle() {
        XCTAssertNil(Updater.firstEntryTitle(in: "<entry><title>no close</entry>"))
        XCTAssertNil(Updater.firstEntryTitle(in: "<entry></entry>"))
    }

    // MARK: - 从 tag 推导下载地址

    func testTagToDownloadURL() {
        // 约定的命名：tag == 文件名（去掉 .ipa）
        let tag = "CrashBox-v1.8.4-b1-ba9c403"
        let url = "https://github.com/\(Updater.repo)/releases/download/\(tag)/\(tag).ipa"
        XCTAssertEqual(
            url,
            "https://github.com/emoxuan/crashbox/releases/download/CrashBox-v1.8.4-b1-ba9c403/CrashBox-v1.8.4-b1-ba9c403.ipa")
    }

    func testAtomPathProducesSameVersionAsAPI() {
        // atom 拿到的 tag 经 parseVersion 要得到正确版本
        let tag = Updater.firstEntryTitle(in: realFragment)!
        XCTAssertEqual(Updater.parseVersion(from: tag), "1.8.4")
    }

    // MARK: - 语义化比较仍然正确

    func testAtomVersionComparison() {
        let tag = Updater.firstEntryTitle(in: realFragment)!
        let latest = Updater.parseVersion(from: tag)

        // 1.8.4 比 1.8.3 新
        XCTAssertTrue(Updater.isNewer(latest, than: "1.8.3"))
        // 1.8.4 不比 1.8.4 新
        XCTAssertFalse(Updater.isNewer(latest, than: "1.8.4"))
        // 1.8.4 不比 1.9.0 新
        XCTAssertFalse(Updater.isNewer(latest, than: "1.9.0"))
    }
}
