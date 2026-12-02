import XCTest
@testable import CrashBox

/// .ips 解析
///
/// 这是整个 App 的核心 —— 解析错了列表就是错的。
/// 以前没有任何测试，全靠「装上去看看」。
final class CrashScannerTests: XCTestCase {

    // MARK: - appNameFromFileName

    func testAppNameFromStandardFileName() {
        // CrashBox-2026-12-02-220439.ips → CrashBox
        XCTAssertEqual(
            CrashScanner.appNameFromFileName("CrashBox-2026-12-02-220439.ips"),
            "CrashBox")
    }

    func testAppNameWithDots() {
        // 名字里带点也不能截错
        XCTAssertEqual(
            CrashScanner.appNameFromFileName("alist.wakeups_resource-2025-05-18-214503.ips"),
            "alist.wakeups_resource")
    }

    func testAppNameNoTimestamp() {
        // 没有时间戳后缀时，整个 basename（去掉扩展名）就是名字
        XCTAssertEqual(CrashScanner.appNameFromFileName("Something.ips"), "Something")
    }

    func testAppNameEmptyInput() {
        // 不能崩
        XCTAssertEqual(CrashScanner.appNameFromFileName(""), "")
        XCTAssertEqual(CrashScanner.appNameFromFileName(".ips"), "")
    }

    // MARK: - parseHeader

    /// 造一个最小可用的 .ips（两个 JSON：元数据行 + 正文）
    private func writeIPS(_ name: String,
                          exception: String = "EXC_BAD_ACCESS",
                          signal: String = "SIGSEGV",
                          symbol: String = "main") throws -> String {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("ips-\(UUID().uuidString)-\(name)")

        let head: [String: Any] = [
            "bug_type": "309",
            "app_name": "CrashBox",
            "app_version": "1.8.2",
            "timestamp": "2026-12-02 22:04:39.00 +0800",
        ]
        let body: [String: Any] = [
            "exception": ["type": exception, "signal": signal,
                          "codes": "0x1, 0x0"],
            "faultingThread": 0,
            "threads": [
                ["triggered": true,
                 "frames": [["symbol": symbol,
                             "imageOffset": 0x1234,
                             "imageIndex": 0]]],
            ],
            "usedImages": [["name": "CrashBox", "base": 0, "size": 100]],
        ]

        let hd = try JSONSerialization.data(withJSONObject: head, options: [])
        let bd = try JSONSerialization.data(withJSONObject: body, options: [])
        var data = hd
        data.append(0x0A)
        data.append(bd)
        try data.write(to: url)
        return url.path
    }

    func testParseHeaderExtractsExceptionAndSignal() throws {
        let path = try writeIPS("CrashBox-2026-12-02-220439.ips")
        let meta = CrashScanner.parseHeader(path: path)

        XCTAssertEqual(meta.exceptionType, "EXC_BAD_ACCESS")
        XCTAssertEqual(meta.signal, "SIGSEGV")
        XCTAssertEqual(meta.appName, "CrashBox")
        XCTAssertEqual(meta.appVersion, "1.8.2")
        XCTAssertNotNil(meta.timestamp)
    }

    func testParseHeaderExtractsTopFrame() throws {
        let path = try writeIPS("x-2026-12-02-000000.ips", symbol: "CI::GLContext::GLContext")
        let meta = CrashScanner.parseHeader(path: path)
        XCTAssertEqual(meta.topFrame, "CI::GLContext::GLContext")
    }

    func testParseHeaderOnGarbageDoesNotCrash() throws {
        // 坏文件不能崩，要返回空元数据
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("bad-\(UUID().uuidString).ips")
        try "this is not json at all\n{broken".write(to: url, atomically: true,
                                                     encoding: .utf8)
        let meta = CrashScanner.parseHeader(path: url.path)
        XCTAssertTrue(meta.exceptionType.isEmpty)
        XCTAssertTrue(meta.signal.isEmpty)
    }

    func testParseHeaderOnMissingFileDoesNotCrash() {
        let meta = CrashScanner.parseHeader(path: "/nonexistent/x.ips")
        XCTAssertTrue(meta.exceptionType.isEmpty)
    }

    func testParseHeaderOnEmptyFileDoesNotCrash() throws {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("empty-\(UUID().uuidString).ips")
        try Data().write(to: url)
        let meta = CrashScanner.parseHeader(path: url.path)
        XCTAssertTrue(meta.exceptionType.isEmpty)
    }
}
