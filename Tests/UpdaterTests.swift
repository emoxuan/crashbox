import XCTest
@testable import CrashBox

/// 版本号解析与比较
///
/// 这块以前出过事：检查更新拿到的 tag 格式不固定，
/// 我按「tag 名 == 文件名」的假设拼下载地址，逻辑自洽但实际 404。
/// 加测试后这类错误在 CI 就拦住了。
final class UpdaterTests: XCTestCase {

    // MARK: - parseVersion

    func testParseVersionFromTag() {
        XCTAssertEqual(Updater.parseVersion(from: "CrashBox-v1.8.2-b1-abc1234"), "1.8.2")
        XCTAssertEqual(Updater.parseVersion(from: "CrashBox-v1.0.0-b1-1bf80ed"), "1.0.0")
        XCTAssertEqual(Updater.parseVersion(from: "v2.10.1"), "2.10.1")
        XCTAssertEqual(Updater.parseVersion(from: "v1"), "1")
    }

    func testParseVersionWithoutV() {
        // 没有 v 前缀时原样返回，不崩
        XCTAssertEqual(Updater.parseVersion(from: "1.8.2"), "1.8.2")
        XCTAssertEqual(Updater.parseVersion(from: "no-version-here"), "no-version-here")
    }

    func testParseVersionKeepsFirstMatch() {
        // tag 里有多个 v 时只取第一个
        XCTAssertEqual(Updater.parseVersion(from: "v1.2.3-something-v9.9.9"), "1.2.3")
    }

    // MARK: - isNewer

    func testIsNewerBasic() {
        XCTAssertTrue(Updater.isNewer("1.8.2", than: "1.8.1"))
        XCTAssertFalse(Updater.isNewer("1.8.1", than: "1.8.2"))
        XCTAssertFalse(Updater.isNewer("1.8.1", than: "1.8.1"))
    }

    func testIsNewerHandlesMinorAboveNine() {
        // 关键用例：字符串比较会得出反的结论
        XCTAssertTrue(Updater.isNewer("2.10.1", than: "2.9.9"),
                      "2.10.1 应该比 2.9.9 新，字符串比较会错")
        XCTAssertTrue(Updater.isNewer("1.10.0", than: "1.9.0"))
        XCTAssertFalse(Updater.isNewer("1.9.0", than: "1.10.0"))
    }

    func testIsNewerWithDifferentSegmentCount() {
        // 缺的段按 0 处理
        XCTAssertTrue(Updater.isNewer("1.8.1", than: "1.8"))
        XCTAssertFalse(Updater.isNewer("1.8", than: "1.8.0"))
        XCTAssertTrue(Updater.isNewer("2", than: "1.9.9"))
    }

    func testIsNewerWithGarbage() {
        // 非法输入不能崩，也不能误报有新版本
        XCTAssertFalse(Updater.isNewer("abc", than: "1.0.0"))
        XCTAssertFalse(Updater.isNewer("1.0.0", than: "abc"))
        XCTAssertFalse(Updater.isNewer("", than: ""))
    }
}
