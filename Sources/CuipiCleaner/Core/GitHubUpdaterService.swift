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
        "maczip": "aonez/Keka",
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
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "GitHub", code: -1, userInfo: [NSLocalizedDescriptionKey: "GitHub API 请求受限或失败，请稍后重试"])
        }

        struct Wrapper: Decodable { let items: [GitHubRepoMatch] }
        let decoded = try JSONDecoder().decode(Wrapper.self, from: data)
        return decoded.items
    }

    /// 查询 GitHub 最新 Release 并与本地版本号做语义化比对
    func checkLatestRelease(repoFullName: String, currentVersion: String) async throws -> GitHubReleaseInfo {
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

        // 按本机架构（Intel x86_64 优先 x64/x86_64/intel/universal）挑最合适的 macOS 安装包
        let picked = Self.pickBestMacAsset(from: rel.assets)

        return GitHubReleaseInfo(
            repoFullName: repoFullName,
            latestVersion: latestClean,
            releasePageURL: rel.html_url,
            downloadAssetName: picked?.name,
            downloadAssetURL: picked?.browser_download_url,
            releaseNotes: String((rel.body ?? "暂无更新日志").prefix(260)),
            hasUpdate: hasUpdate
        )
    }

    private static func pickBestMacAsset(from assets: [(name: String, browser_download_url: String)]) -> (name: String, browser_download_url: String)? {
        nil
    }

    private static func pickBestMacAsset<T>(from assets: [T]) -> (name: String, browser_download_url: String)? {
        let mirrorList: [(name: String, url: String)] = assets.compactMap { item in
            let m = Mirror(reflecting: item)
            guard let n = m.children.first(where: { $0.label == "name" })?.value as? String,
                  let u = m.children.first(where: { $0.label == "browser_download_url" })?.value as? String else {
                return nil
            }
            return (n, u)
        }
        let macAssets = mirrorList.filter { a in
            let l = a.name.lowercased()
            return l.hasSuffix(".dmg") || l.hasSuffix(".pkg") || (l.hasSuffix(".zip") && (l.contains("mac") || l.contains("darwin") || l.contains("osx") || !l.contains("win")))
        }
        #if arch(x86_64)
        let preferred = macAssets.first { l in
            let s = l.name.lowercased()
            return s.contains("x86_64") || s.contains("x64") || s.contains("intel") || s.contains("universal")
        }
        #else
        let preferred = macAssets.first { l in
            let s = l.name.lowercased()
            return s.contains("arm64") || s.contains("aarch64") || s.contains("apple") || s.contains("universal")
        }
        #endif
        if let p = preferred ?? macAssets.first {
            return (p.name, p.url)
        }
        return nil
    }

    static func normalizeVersion(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.lowercased().hasPrefix("v") { s.removeFirst() }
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
}
