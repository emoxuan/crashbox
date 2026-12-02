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
        // 优先用 GitHub API 的 /releases 列表
        //
        // 为什么不用网页的 /releases/latest：
        // 它依赖「latest release」的内部判断，实测在 tag 名不规范、
        // 或者 release 曾被标成 prerelease 之后，会 302 到 /releases
        // 而不是具体的 tag 页，取不到版本号。
        //
        // API 直接返回列表，自己挑第一个非 prerelease、非 draft 的，行为确定。
        // 匿名限流 60 次/小时，检查更新是低频操作，够用。
        checkViaAPI(completion: completion)
    }

    private func checkViaAPI(completion: @escaping (Result<Info, Error>) -> Void) {
        guard let url = URL(string:
            "https://api.github.com/repos/\(Self.repo)/releases?per_page=10") else {
            AppLog.e(AppLog.Cat.http, "checkViaAPI: URL 构造失败")
            completion(.failure(CheckError.parseFailed))
            return
        }

        var req = URLRequest(url: url)
        req.timeoutInterval = 20
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CrashBox", forHTTPHeaderField: "User-Agent")

        AppLog.i(AppLog.Cat.http, "检查更新 → GET \(url.absoluteString)")
        AppLog.d(AppLog.Cat.http, "   Accept=application/vnd.github+json UA=CrashBox")
        AppLog.d(AppLog.Cat.http, "   当前版本 \(Self.currentVersion) build \(Self.currentBuild)")

        URLSession.shared.dataTask(with: req) { data, resp, err in
            if let e = err as NSError? {
                AppLog.error(AppLog.Cat.http, "检查更新网络错误", e)
                if let u = e.userInfo[NSURLErrorFailingURLErrorKey] {
                    AppLog.e(AppLog.Cat.http, "   failingURL=\(u)")
                }
                completion(.failure(CheckError.network(Self.describe(e))))
                return
            }

            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            AppLog.i(AppLog.Cat.http, "检查更新 ← 状态码 \(code)")

            if let h = resp as? HTTPURLResponse {
                for (k, v) in h.allHeaderFields {
                    AppLog.d(AppLog.Cat.http, "   resp header \(k): \(v)")
                }
                // HTTPURLResponse.value(forHTTPHeaderField:) 在旧 SDK 上不一定有，
                // 直接从 allHeaderFields 里捞，兼容性最稳
                func header(_ name: String) -> String? {
                    for (k, v) in h.allHeaderFields {
                        if let key = k as? String,
                           key.lowercased() == name.lowercased() {
                            return "\(v)"
                        }
                    }
                    return nil
                }

                if code == 403 || code == 429 {
                    if let remaining = header("X-RateLimit-Remaining") {
                        AppLog.w(AppLog.Cat.http, "   限流剩余额度: \(remaining)")
                    }
                    if let reset = header("X-RateLimit-Reset") {
                        AppLog.w(AppLog.Cat.http, "   额度重置时间(epoch): \(reset)")
                    }
                }
            }

            if let d = data, !d.isEmpty {
                let s = String(data: d, encoding: .utf8) ?? "(非 UTF-8)"
                AppLog.i(AppLog.Cat.http, "   响应体 \(d.count) B: \(s.prefix(500))")
            } else {
                AppLog.w(AppLog.Cat.http, "   响应体为空")
            }

            // 限流时给个明确说法，别让用户以为是网络坏了
            if code == 403 || code == 429 {
                AppLog.e(AppLog.Cat.http, "GitHub 接口限流")
                completion(.failure(CheckError.network(
                    "GitHub 接口限流了，请过一会儿再试")))
                return
            }

            guard code == 200, let d = data,
                  let list = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else {
                AppLog.e(AppLog.Cat.http, "GitHub 返回异常 code=\(code)，解析失败")
                completion(.failure(CheckError.network("GitHub 返回异常（HTTP \(code)）")))
                return
            }

            AppLog.i(AppLog.Cat.http, "   解析到 \(list.count) 个 release")

            // API 返回的顺序不保证按时间，自己按 created_at 倒序排
            let sorted = list.sorted { a, b in
                let da = a["created_at"] as? String ?? ""
                let db = b["created_at"] as? String ?? ""
                return da > db      // ISO8601 字符串可直接字典序比较
            }

            // 挑第一个可用的 release，并从中找 .ipa 附件
            //
            // 不按固定规则拼下载地址 —— 那要求 tag 名和文件名完全一致，
            // 历史版本没遵守（老的叫 build-xxxx，附件叫 CrashBox-vX.Y.Z-...ipa）。
            // 直接用 API 返回的 browser_download_url，任何命名都能用。
            for rel in sorted {
                let draft = rel["draft"] as? Bool ?? false
                let pre = rel["prerelease"] as? Bool ?? false
                let tag = rel["tag_name"] as? String ?? "(无 tag)"
                AppLog.d(AppLog.Cat.http,
                         "   候选 release: \(tag) draft=\(draft) prerelease=\(pre)")

                if draft || pre {
                    AppLog.d(AppLog.Cat.http, "     跳过（draft 或 prerelease）")
                    continue
                }

                guard let tag2 = rel["tag_name"] as? String, !tag2.isEmpty else {
                    AppLog.w(AppLog.Cat.http, "     跳过（tag 为空）")
                    continue
                }
                guard let assets = rel["assets"] as? [[String: Any]] else {
                    AppLog.w(AppLog.Cat.http, "     跳过（无 assets）")
                    continue
                }

                AppLog.d(AppLog.Cat.http, "     assets \(assets.count) 个")

                // 找 .ipa 附件
                var ipaURL: URL?
                for a in assets {
                    let name = a["name"] as? String ?? "(无名)"
                    guard name.lowercased().hasSuffix(".ipa"),
                          let urlStr = a["browser_download_url"] as? String,
                          let u = URL(string: urlStr) else {
                        AppLog.d(AppLog.Cat.http, "       资产 \(name) 不是 ipa，跳过")
                        continue
                    }
                    ipaURL = u
                    AppLog.i(AppLog.Cat.http, "       命中 ipa: \(name)")
                    break
                }

                // 没有 IPA 附件的 release 跳过（可能是纯说明版本）
                guard let ipa = ipaURL else {
                    AppLog.w(AppLog.Cat.http, "     跳过（没有 .ipa 附件）")
                    continue
                }

                let latest = Self.parseVersion(from: tag2)
                let newer = Self.isNewer(latest, than: Self.currentVersion)
                let pageURL = URL(string: "https://github.com/\(Self.repo)/releases/tag/\(tag2)")
                    ?? URL(string: "https://github.com/\(Self.repo)/releases")!

                AppLog.i(AppLog.Cat.http,
                         "   选定 \(tag2) → \(latest)，比当前 \(Self.currentVersion) 新? \(newer)")

                completion(.success(Info(
                    latestVersion: latest,
                    latestTag: tag2,
                    releasePage: pageURL,
                    ipaURL: ipa,
                    isNewer: newer
                )))
                return
            }

            AppLog.e(AppLog.Cat.http, "   所有 release 都不合格（没有带 ipa 的非预发布版本）")
            completion(.failure(CheckError.noRelease))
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
