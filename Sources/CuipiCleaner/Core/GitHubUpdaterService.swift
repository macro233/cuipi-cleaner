import AppKit
import Foundation

struct GitHubRepoMatch: Identifiable, Codable, Hashable {
    let id: Int
    let full_name: String
    let description: String?
    let stargazers_count: Int
    let html_url: String
}

struct GitHubReleaseInfo: Hashable {
    let repoFullName: String
    let latestVersion: String
    let releasePageURL: String
    let downloadAssetName: String?
    let downloadAssetURL: String?
    let releaseNotes: String
    let hasUpdate: Bool
    let noGitHubReleases: Bool
}

/// 开源软件 GitHub Releases 自动检测、搜索绑定与一键下载更新服务
final class GitHubUpdaterService {
    static let shared = GitHubUpdaterService()
    private let bindingsURL: URL

    /// 常见开源 macOS 软件内置仓库映射（小写名称或 Bundle ID -> owner/repo）
    static let builtInRepoMap: [String: String] = [
        "pearcleaner": "alienator88/Pearcleaner",
        "iina": "iina/iina",
        "clash verge": "clash-verge-rev/clash-verge-rev",
        "localsend": "localsend/localsend",
        "syncthing": "syncthing/syncthing-macos",
        "hiddify": "hiddify/hiddify-app",
        "rustdesk": "rustdesk/rustdesk",
        "qtscrcpy": "barry-ran/QtScrcpy",
        "system data unpacked": "Jarvis322/macos-sysdata",
        "applite": "milanvarady/Applite",
        "latest": "mangerlahn/Latest",
        "vlc": "videolan/vlc",
        "karabiner-elements": "pqrs-org/Karabiner-Elements",
        "betterdisplay": "waydabber/BetterDisplay",
        "switchhosts": "oldj/SwitchHosts",
        "bob": "ripperhe/Bob",
        "keka": "aonez/Keka",
        "moonlight": "moonlight-stream/moonlight-qt",
        "warp": "warpdotdev/Warp"
    ]

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        bindingsURL = dir.appendingPathComponent("github_repo_bindings.json")
    }

    func loadBindings() -> [String: String] {
        guard let data = try? Data(contentsOf: bindingsURL),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    func saveBinding(appPath: String, repoFullName: String) {
        var map = loadBindings()
        map[appPath] = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: bindingsURL, options: .atomic)
        }
    }

    func resolveRepo(for app: InstalledAppInfo, customBindings: [String: String]) -> String? {
        if let custom = customBindings[app.path], !custom.isEmpty {
            return custom
        }
        let lower = app.name.lowercased()
        if let builtIn = Self.builtInRepoMap[lower] {
            return builtIn
        }
        for (k, v) in Self.builtInRepoMap where lower.contains(k) {
            return v
        }
        return nil
    }

    /// 在 GitHub 搜索匹配该软件的开源仓库
    func searchRepositories(query: String) async throws -> [GitHubRepoMatch] {
        let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
        guard let url = URL(string: "https://api.github.com/search/repositories?q=\(encoded)+macos&sort=stars&per_page=6") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CuipiCleaner/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "GitHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "网络连接异常，请稍后重试"])
        }
        if http.statusCode == 403 || http.statusCode == 429 {
            throw NSError(domain: "Updater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "当前网络搜索配额已用尽，可直接在上方手动填写更新源地址"])
        }
        guard (200...299).contains(http.statusCode) else {
            throw NSError(domain: "Updater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "搜索失败（HTTP \(http.statusCode)），请稍后重试"])
        }

        struct Wrapper: Decodable { let items: [GitHubRepoMatch] }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        return decoded.items
    }

    /// 查询 GitHub 最新 Release 并与本地版本号做语义化比对
    /// 优先通过 github.com Web 重定向 + expanded_assets 获取（零 API 频率限制，代理/共享 IP 下同样稳定），失败再降级到 api.github.com
    func checkLatestRelease(repoFullName: String, currentVersion: String) async throws -> GitHubReleaseInfo {
        let cleanedRepo = repoFullName.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            return try await checkLatestReleaseViaWeb(repoFullName: cleanedRepo, currentVersion: currentVersion)
        } catch let webError as NSError where webError.domain == "GitHubRepoMissing" {
            throw webError
        } catch {
            // 降级尝试官方 API
            if let apiResult = try? await checkLatestReleaseViaAPI(repoFullName: cleanedRepo, currentVersion: currentVersion) {
                return apiResult
            }
            throw error
        }
    }

    /// 零限额方案：通过 github.com/{repo}/releases/latest 的 302 重定向拿最新 tag，再拉取 expanded_assets 匹配本机架构安装包
    private func checkLatestReleaseViaWeb(repoFullName: String, currentVersion: String) async throws -> GitHubReleaseInfo {
        guard let latestURL = URL(string: "https://github.com/\(repoFullName)/releases/latest") else {
            throw URLError(.badURL)
        }
        var headReq = URLRequest(url: latestURL, timeoutInterval: 15)
        headReq.httpMethod = "HEAD"
        headReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        let (_, response) = try await URLSession.shared.data(for: headReq)
        guard let http = response as? HTTPURLResponse else {
            throw NSError(domain: "Updater", code: -1, userInfo: [NSLocalizedDescriptionKey: "网络连接失败，请检查网络或代理"])
        }
        if http.statusCode == 404 {
            throw NSError(domain: "GitHubRepoMissing", code: 404, userInfo: [NSLocalizedDescriptionKey: "未找到对应的更新源"])
        }
        guard (200...399).contains(http.statusCode), let finalURL = response.url else {
            throw NSError(domain: "Updater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "服务器返回异常状态（HTTP \(http.statusCode)）"])
        }

        let finalPath = finalURL.path
        // 若重定向到了 /{owner}/{repo}/releases（无 /tag/），说明该软件未提供直链版本发布（例如 VLC）
        guard let tagRange = finalPath.range(of: "/releases/tag/") else {
            return GitHubReleaseInfo(
                repoFullName: repoFullName,
                latestVersion: "",
                releasePageURL: "https://github.com/\(repoFullName)/releases",
                downloadAssetName: nil,
                downloadAssetURL: nil,
                releaseNotes: "暂不支持直接检测该软件版本",
                hasUpdate: false,
                noGitHubReleases: true
            )
        }

        let rawTag = String(finalPath[tagRange.upperBound...])
        let decodedTag = rawTag.removingPercentEncoding ?? rawTag
        let latestClean = Self.normalizeVersion(decodedTag)
        let currentClean = Self.normalizeVersion(currentVersion)
        let hasUpdate = Self.isVersionNewer(latestClean, than: currentClean)

        // 仅在发现新版本时拉取 expanded_assets 提取直链，减少一次请求、加快批量检查速度
        var picked: (name: String, url: String)? = nil
        if hasUpdate {
            let assets = (try? await fetchExpandedAssets(repoFullName: repoFullName, rawTag: rawTag)) ?? []
            picked = Self.pickBestMacAsset(from: assets)
        }

        return GitHubReleaseInfo(
            repoFullName: repoFullName,
            latestVersion: latestClean,
            releasePageURL: finalURL.absoluteString,
            downloadAssetName: picked?.name,
            downloadAssetURL: picked?.url,
            releaseNotes: "",
            hasUpdate: hasUpdate,
            noGitHubReleases: false
        )
    }

    private func fetchExpandedAssets(repoFullName: String, rawTag: String) async throws -> [(name: String, url: String)] {
        guard let url = URL(string: "https://github.com/\(repoFullName)/releases/expanded_assets/\(rawTag)") else {
            return []
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
              let html = String(data: data, encoding: .utf8) else {
            return []
        }

        let pattern = #"href="(/[^"]+/releases/download/[^"]+)""#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let nsRange = NSRange(html.startIndex..<html.endIndex, in: html)
        let matches = regex.matches(in: html, range: nsRange)

        var seen = Set<String>()
        var results: [(name: String, url: String)] = []
        for m in matches {
            guard m.numberOfRanges >= 2, let range = Range(m.range(at: 1), in: html) else { continue }
            let relPath = String(html[range]).replacingOccurrences(of: "&amp;", with: "&")
            let fullURL = "https://github.com\(relPath)"
            guard !seen.contains(fullURL) else { continue }
            seen.insert(fullURL)
            let rawName = relPath.split(separator: "/").last.map(String.init) ?? relPath
            let name = rawName.removingPercentEncoding ?? rawName
            results.append((name: name, url: fullURL))
        }
        return results
    }

    private func checkLatestReleaseViaAPI(repoFullName: String, currentVersion: String) async throws -> GitHubReleaseInfo {
        guard let url = URL(string: "https://api.github.com/repos/\(repoFullName)/releases/latest") else {
            throw URLError(.badURL)
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CuipiCleaner/1.0", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "GitHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "未找到 Release 或 API 频率受限"])
        }

        struct Asset: Decodable {
            let name: String
            let browser_download_url: String
        }
        struct Release: Decodable {
            let tag_name: String
            let html_url: String
            let body: String?
            let assets: [Asset]
        }

        let rel = try JSONDecoder().decode(Release.self, from: data)
        let latestClean = Self.normalizeVersion(rel.tag_name)
        let currentClean = Self.normalizeVersion(currentVersion)
        let hasUpdate = Self.isVersionNewer(latestClean, than: currentClean)

        let picked = Self.pickBestMacAsset(from: rel.assets.map { (name: $0.name, url: $0.browser_download_url) })

        return GitHubReleaseInfo(
            repoFullName: repoFullName,
            latestVersion: latestClean,
            releasePageURL: rel.html_url,
            downloadAssetName: picked?.name,
            downloadAssetURL: picked?.url,
            releaseNotes: String((rel.body ?? "暂无更新日志").prefix(260)),
            hasUpdate: hasUpdate,
            noGitHubReleases: false
        )
    }

    private static func pickBestMacAsset(from assets: [(name: String, url: String)]) -> (name: String, url: String)? {
        let excludedExtensions = [".sig", ".asc", ".sha256", ".sha512", ".blockmap", ".yml", ".yaml", ".json", ".txt", ".exe", ".msi", ".deb", ".rpm", ".appimage", ".apk", ".zst"]
        let excludedKeywords = ["windows", "win32", "win64", "linux", "android", "freebsd", "nsis", "steamlink", "source", "src"]

        let macAssets = assets.filter { a in
            let l = a.name.lowercased()
            if excludedExtensions.contains(where: { l.hasSuffix($0) }) { return false }
            let isExplicitMac = l.contains("mac") || l.contains("darwin") || l.contains("osx")
            if !isExplicitMac && excludedKeywords.contains(where: { l.contains($0) }) { return false }
            if !isExplicitMac && (l.contains("win-") || l.contains("-win") || l.contains("_win") || l.contains("portable") || l.contains("setup")) {
                return false
            }
            if l.hasSuffix(".dmg") || l.hasSuffix(".pkg") {
                return true
            }
            if l.hasSuffix(".zip") && isExplicitMac {
                return true
            }
            return false
        }

        guard !macAssets.isEmpty else { return nil }

        func score(_ name: String) -> Int {
            let l = name.lowercased()
            var s = 0
            // 优先安装包格式：.dmg > .pkg > .zip
            if l.hasSuffix(".dmg") { s += 30 }
            else if l.hasSuffix(".pkg") { s += 20 }
            else if l.hasSuffix(".zip") { s += 10 }

            let isArm = l.contains("arm64") || l.contains("aarch64") || l.contains("apple") || l.contains("m1")
            let isX64 = l.contains("x86_64") || l.contains("x64") || l.contains("intel") || l.contains("amd64")
            let isUniversal = l.contains("universal") || (!isArm && !isX64)

            #if arch(x86_64)
            if isX64 { s += 100 }
            else if isUniversal { s += 80 }
            else if isArm { s -= 200 } // Intel Mac 不可安装纯 arm64 包
            #else
            if isArm { s += 100 }
            else if isUniversal { s += 80 }
            else if isX64 { s += 20 } // Apple Silicon 可通过 Rosetta 运行
            #endif

            return s
        }

        let sorted = macAssets.sorted { score($0.name) > score($1.name) }
        guard let best = sorted.first, score(best.name) > 0 else { return nil }
        return best
    }

    static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
        // 若类似 release-1.2.3 或 mac-1.2.3，截取首个数字起始处
        if let firstDigit = s.firstIndex(where: { $0.isNumber }), firstDigit != s.startIndex {
            s = String(s[firstDigit...])
        }
        if let dash = s.firstIndex(of: "-") { s = String(s[..<dash]) }
        return s
    }

    static func isVersionNewer(_ remote: String, than local: String) -> Bool {
        let rParts = remote.split(separator: ".").compactMap { Int($0) }
        let lParts = local.split(separator: ".").compactMap { Int($0) }
        guard !rParts.isEmpty && !lParts.isEmpty else { return remote != local }
        let count = max(rParts.count, lParts.count)
        for i in 0..<count {
            let rv = i < rParts.count ? rParts[i] : 0
            let lv = i < lParts.count ? lParts[i] : 0
            if rv != lv { return rv > lv }
        }
        return false
    }

    /// 在应用内直接下载安装包到 ~/Downloads，实时回调进度
    func downloadReleaseAsset(
        from urlString: String,
        suggestedFileName: String,
        onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void
    ) async throws -> URL {
        guard let url = URL(string: urlString) else {
            throw URLError(.badURL)
        }

        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: downloadsDir, withIntermediateDirectories: true)
        let safeFileName = suggestedFileName.replacingOccurrences(of: "/", with: "_")
        let destURL = downloadsDir.appendingPathComponent(safeFileName)

        return try await withCheckedThrowingContinuation { continuation in
            let delegate = InAppDownloadDelegate(
                destinationURL: destURL,
                onProgress: onProgress,
                onCompletion: { result in
                    continuation.resume(with: result)
                }
            )
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 1800
            let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
            delegate.session = session

            var req = URLRequest(url: url)
            req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
            let task = session.downloadTask(with: req)
            task.resume()
        }
    }
}

private final class InAppDownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let destinationURL: URL
    let onProgress: @Sendable (Double, Int64, Int64) -> Void
    var onCompletion: ((Result<URL, Error>) -> Void)?
    var session: URLSession?
    private var finished = false
    private let lock = NSLock()

    init(
        destinationURL: URL,
        onProgress: @escaping @Sendable (Double, Int64, Int64) -> Void,
        onCompletion: @escaping (Result<URL, Error>) -> Void
    ) {
        self.destinationURL = destinationURL
        self.onProgress = onProgress
        self.onCompletion = onCompletion
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        let completion = onCompletion
        onCompletion = nil
        let activeSession = session
        session = nil
        lock.unlock()

        activeSession?.finishTasksAndInvalidate()
        completion?(result)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let fraction: Double
        if totalBytesExpectedToWrite > 0 {
            fraction = min(1.0, max(0.0, Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)))
        } else {
            fraction = 0.0
        }
        onProgress(fraction, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            finish(with: .failure(NSError(domain: "Updater", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "下载失败（HTTP \(http.statusCode)）"])))
            return
        }
        do {
            let fm = FileManager.default
            if fm.fileExists(atPath: destinationURL.path) {
                try fm.removeItem(at: destinationURL)
            }
            try fm.moveItem(at: location, to: destinationURL)
            finish(with: .success(destinationURL))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error))
        }
    }
}
