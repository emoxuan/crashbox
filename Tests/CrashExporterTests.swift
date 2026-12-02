import XCTest
@testable import CrashBox

/// 导出文件的准备逻辑
///
/// 这块连出两次事：
///   1.7.5 之前单文件直接返回系统目录路径，别的进程读不了 → iPad 崩
///   1.8.2 之前先拷到 tmp 了，但没测过「文件确实拷过去了」这件事
///
/// 这些用例保证：**交给分享面板的 URL 一定在沙盒里，且内容一致。**
final class CrashExporterTests: XCTestCase {

    private var tmpDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("cb-export-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmpDir,
                                                withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let d = tmpDir { try? FileManager.default.removeItem(at: d) }
        try super.tearDownWithError()
    }

    private func makeFile(_ name: String, _ content: String) throws -> URL {
        let u = tmpDir.appendingPathComponent(name)
        try content.write(to: u, atomically: true, encoding: .utf8)
        return u
    }

    // MARK: - 单选

    func testSingleFileIsCopiedNotReturnedInPlace() throws {
        let src = try makeFile("a.ips", "hello")
        let out = try CrashExporter.exportTarget(paths: [src.path])

        // 关键断言：不是原路径
        XCTAssertNotEqual(out.path, src.path,
                          "单选也必须拷一份，不能直接分享原路径")

        // 但内容要一致
        XCTAssertEqual(try String(contentsOf: out, encoding: .utf8), "hello")

        // 原名要保留（用户能认出来）
        XCTAssertTrue(out.lastPathComponent.hasSuffix("a.ips"),
                      "文件名应保留原扩展名，实际：\(out.lastPathComponent)")
    }

    func testSingleFileCopyIsReadable() throws {
        let src = try makeFile("b.ips", "content")
        let out = try CrashExporter.exportTarget(paths: [src.path])
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: out.path))
        XCTAssertGreaterThan((try? FileManager.default
            .attributesOfItem(atPath: out.path)[.size] as? Int64) ?? 0, 0)
    }

    func testSingleFileProducesUniquePaths() throws {
        // 连续导出两次不能互相覆盖（UUID 前缀保证）
        let src = try makeFile("c.ips", "x")
        let a = try CrashExporter.exportTarget(paths: [src.path])
        let b = try CrashExporter.exportTarget(paths: [src.path])
        XCTAssertNotEqual(a.path, b.path, "两次导出应得到不同的临时文件")
    }

    // MARK: - 多选（zip）

    func testMultipleFilesProduceZip() throws {
        let a = try makeFile("a.ips", "aaa")
        let b = try makeFile("b.ips", "bbb")
        let out = try CrashExporter.exportTarget(paths: [a.path, b.path])

        XCTAssertEqual(out.pathExtension.lowercased(), "zip",
                       "多选应打包成 zip，实际：\(out.pathExtension)")
        XCTAssertTrue(FileManager.default.fileExists(atPath: out.path))

        // zip 至少要有几百字节
        let size = (try? FileManager.default
            .attributesOfItem(atPath: out.path)[.size] as? Int64) ?? 0
        XCTAssertGreaterThan(size, 100, "zip 太小，可能是空包")
    }

    func testEmptyPathsThrows() {
        XCTAssertThrowsError(try CrashExporter.exportTarget(paths: [])) { err in
            XCTAssertTrue(err is CrashExporter.ExportError)
        }
    }

    func testMissingFileThrows() {
        let ghost = tmpDir.appendingPathComponent("does-not-exist.ips").path
        XCTAssertThrowsError(try CrashExporter.exportTarget(paths: [ghost]))
    }

    // MARK: - 时间戳

    func testTimestampFormat() {
        let s = CrashExporter.timestamp()
        // yyyyMMdd-HHmmss → 15 字符
        XCTAssertEqual(s.count, 15, "时间戳格式变了：\(s)")
        XCTAssertNotNil(s.range(of: #"^\d{8}-\d{6}$"#, options: .regularExpression),
                        "时间戳不符合 yyyyMMdd-HHmmss：\(s)")
    }
}
