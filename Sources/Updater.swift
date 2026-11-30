import Foundation
import UIKit

/// 检查更新：读 GitHub Releases 的最新版本，并能直接交给 TrollStore 安装
///
/// 不用 GitHub API —— 匿名调用有速率限制，随时会 403。
/// 改走 `releases/latest` 的 302 跳转，从 Location 里取 tag，
/// 稳定且无限制。
final class Updater {

    static let shared = Updater()

    /// 仓库地址，换仓库时只改这一处
    static let repo = "emoxuan/crashbox"

    /// 从 tag 里解析版本号
    /// CrashBox-v1.0.1-b1-1bf80ed → 1.0.1
    static func parseVersion(from tag: String) -> String {
        guard let r = tag.range(of: #"v(\d+(?:\.\d+){0,2})"#, options: .regularExpression) else {
            return tag
        }
        return String(tag[r].dropFirst())   // 去掉开头的 v
    }

    /// 语义化比较，a > b 返回 true
    ///
    /// 不能直接比字符串：2.10.1 > 2.9.9，但字符串比较会得出反的结论。
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").compactMap { Int($0) }
        let y = b.split(separator: ".").compactMap { Int($0) }
        guard !x.isEmpty, !y.isEmpty else { return false }
        for i in 0..<max(x.count, y.count) {
            let p = i < x.count ? x[i] : 0
            let q = i < y.count ? y[i] : 0
            if p != q { return p > q }
        }
        return false
    }

    // MARK: - 当前版本

    static var currentVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "?"
    }

    static var currentBuild: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "?"
    }

    // MARK: - 检查

    struct Info {
        let latestVersion: String
        let latestTag: String
        let releasePage: URL
        let ipaURL: URL?
        let isNewer: Bool
    }

    enum CheckError: LocalizedError {
        case network(String)
        case noRelease
        case parseFailed

        var errorDescription: String? {
            switch self {
            case .network(let m): return m
            case .noRelease: return "还没有发布过版本"
            case .parseFailed: return "无法解析版本信息"
            }
        }
    }

    func check(completion: @escaping (Result<Info, Error>) -> Void) {
        guard let url = URL(string: "https://github.com/\(Self.repo)/releases/latest") else {
            completion(.failure(CheckError.parseFailed))
            return
        }

        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 20
        // 不跟随跳转，只读 302 的 Location
        let session = URLSession(configuration: cfg,
                                 delegate: NoRedirect(),
                                 delegateQueue: nil)

        session.dataTask(with: url) { _, resp, err in
            if let e = err as NSError? {
                completion(.failure(CheckError.network(Self.describe(e))))
                return
            }
            guard let http = resp as? HTTPURLResponse else {
                completion(.failure(CheckError.parseFailed))
                return
            }

            guard let loc = http.value(forHTTPHeaderField: "Location"),
                  let tag = loc.components(separatedBy: "/releases/tag/").last,
                  !tag.isEmpty else {
                completion(.failure(CheckError.noRelease))
                return
            }

            let tagStr = tag.removingPercentEncoding ?? tag
            let latest = Self.parseVersion(from: tagStr)
            let newer = Self.isNewer(latest, than: Self.currentVersion)

            let pageURL = URL(string: "https://github.com/\(Self.repo)/releases/tag/\(tagStr)")
                ?? URL(string: "https://github.com/\(Self.repo)/releases")!

            // 下载地址可以按固定规则拼出来：
            //   .../releases/download/<tag>/<tag>.ipa
            //
            // 这要求构建时把 tag 名和 IPA 文件名写成同一个字符串，
            // workflow 里已经对齐（BASE_NAME 同时用作 tag_name 和文件名）。
            let ipa = URL(string:
                "https://github.com/\(Self.repo)/releases/download/\(tagStr)/\(tagStr).ipa")

            completion(.success(Info(
                latestVersion: latest,
                latestTag: tagStr,
                releasePage: pageURL,
                ipaURL: ipa,
                isNewer: newer
            )))
        }.resume()
    }

    static func describe(_ e: NSError) -> String {
        switch e.code {
        case NSURLErrorNotConnectedToInternet: return "无网络"
        case NSURLErrorTimedOut: return "连接超时"
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost: return "连不上 GitHub"
        default: return e.localizedDescription
        }
    }

    // MARK: - 安装

    /// 调 TrollStore 的 URL Scheme 直接安装
    ///
    /// apple-magnifier://install?url=<IPA 直链>
    ///
    /// TrollStore 1.3+ 支持，会走它自己的安装流程，可覆盖安装。
    /// 前提是 TrollStore 设置里 URL Scheme Enabled 打开，
    /// 且改完开关后做过一次 Rebuild Now（重建图标缓存），
    /// 否则这个 scheme 还指向系统的「放大器」。
    @discardableResult
    func installWithTrollStore(ipaURL: URL) -> Bool {
        var comps = URLComponents()
        comps.scheme = "apple-magnifier"
        comps.host = "install"
        comps.queryItems = [URLQueryItem(name: "url", value: ipaURL.absoluteString)]
        guard let u = comps.url else { return false }

        guard UIApplication.shared.canOpenURL(u) else { return false }
        UIApplication.shared.open(u)
        return true
    }

    // MARK: - 打开

    /// 打开项目的 Releases 列表
    func openReleases() {
        guard let u = URL(string: "https://github.com/\(Self.repo)/releases") else { return }
        UIApplication.shared.open(u)
    }

    /// 打开某次构建的详情页
    func openReleasePage(_ url: URL) {
        UIApplication.shared.open(url)
    }
}

/// 阻止 URLSession 自动跟随跳转，以便读 Location
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession,
                    task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
