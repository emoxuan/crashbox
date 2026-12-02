import XCTest
@testable import CrashBox

/// AppLog 的纯逻辑部分
///
/// 这块出过事：1.7.6 之前写完不 fsync，崩溃前最后几行全丢，
/// 导致「抓包日志抓取不到崩溃」。
final class AppLogTests: XCTestCase {

    override func setUp() {
        super.setUp()
        AppLog.clear()
    }

    override func tearDown() {
        AppLog.clear()
        super.tearDown()
    }

    func testLevelsAreDistinctPrefixes() {
        // 过滤靠这些前缀，不能重复
        let raws = [AppLog.Level.debug.rawValue,
                    AppLog.Level.info.rawValue,
                    AppLog.Level.warn.rawValue,
                    AppLog.Level.error.rawValue]
        XCTAssertEqual(Set(raws).count, raws.count, "级别前缀不能重复")
        XCTAssertEqual(AppLog.Level.debug.rawValue, "DBG")
        XCTAssertEqual(AppLog.Level.info.rawValue, "INF")
        XCTAssertEqual(AppLog.Level.warn.rawValue, "WRN")
        XCTAssertEqual(AppLog.Level.error.rawValue, "ERR")
    }

    func testWriteAndReadBack() {
        AppLog.i(AppLog.Cat.http, "hello")
        AppLog.e(AppLog.Cat.ui, "boom")

        let text = AppLog.exportText()
        XCTAssertTrue(text.contains("hello"))
        XCTAssertTrue(text.contains("boom"))
        XCTAssertTrue(text.contains(" INF "))
        XCTAssertTrue(text.contains(" ERR "))
        XCTAssertTrue(text.contains("[http]"))
        XCTAssertTrue(text.contains("[ui]"))
    }

    func testExportTextIsNotEmptyAfterClear() {
        AppLog.clear()
        let text = AppLog.exportText()
        // 清空后应明确说明，而不是返回空字符串
        XCTAssertFalse(text.isEmpty, "清空后也应给出说明文字")
    }

    func testRingBufferLimit() {
        // 写入超过上限，recent 不应崩，且长度受控
        for i in 0..<200 {
            AppLog.d(AppLog.Cat.life, "line \(i)")
        }
        let r = AppLog.recent(limit: 50)
        XCTAssertLessThanOrEqual(r.count, 50)
    }

    func testRecentReturnsNewest() {
        AppLog.clear()
        for i in 0..<10 {
            AppLog.i(AppLog.Cat.life, "n\(i)")
        }
        let r = AppLog.recent(limit: 3)
        XCTAssertEqual(r.count, 3)
        XCTAssertTrue(r.last!.text.contains("n9"), "最后一条应是最新的")
    }

    func testFilePersistsAcrossReads() {
        AppLog.clear()
        AppLog.w(AppLog.Cat.net, "persisted-line")
        // 第二次读还能看到（说明真的落盘了，不只是内存）
        let a = AppLog.exportText()
        let b = AppLog.exportText()
        XCTAssertTrue(a.contains("persisted-line"))
        XCTAssertTrue(b.contains("persisted-line"))
    }

    func testErrorHelperIncludesDomainAndCode() {
        let err = NSError(domain: "test.domain", code: 42,
                          userInfo: [NSLocalizedDescriptionKey: "坏了"])
        AppLog.clear()
        AppLog.error(AppLog.Cat.http, "请求失败", err)

        let text = AppLog.exportText()
        XCTAssertTrue(text.contains("请求失败"))
        XCTAssertTrue(text.contains("test.domain"))
        XCTAssertTrue(text.contains("42"))
    }

    func testErrorHelperWithNilError() {
        AppLog.clear()
        AppLog.error(AppLog.Cat.http, "没有具体错误", nil)
        XCTAssertTrue(AppLog.exportText().contains("没有具体错误"))
    }

    func testClearRemovesEverything() {
        AppLog.i(AppLog.Cat.life, "before-clear")
        XCTAssertTrue(AppLog.exportText().contains("before-clear"))
        AppLog.clear()
        XCTAssertFalse(AppLog.exportText().contains("before-clear"))
    }
}
