import AppKit
import SwiftUI

/// 软件更新中心：自动检测最新版本、软件内直接下载安装包并一键打开安装
struct GitHubUpdaterTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    struct DownloadProgress: Hashable {
        var fraction: Double
        var writtenBytes: Int64
        var totalBytes: Int64
    }

    @State private var apps: [InstalledAppInfo] = []
    @State private var bindings: [String: String] = GitHubUpdaterService.shared.loadBindings()
    @State private var releaseMap: [String: GitHubReleaseInfo] = [:]
    @State private var errorMap: [String: String] = [:]
    @State private var checkingIDs: Set<String> = []
    @State private var downloadingMap: [String: DownloadProgress] = [:]
    @State private var downloadedFiles: [String: URL] = [:]
    @State private var isBatchChecking: Bool = false
    @State private var batchDoneCount: Int = 0
    @State private var batchTotalCount: Int = 0
    @State private var isLoadingApps: Bool = false
    @State private var hasAutoChecked: Bool = false

    // 关联更新源弹窗状态
    @State private var searchingApp: InstalledAppInfo? = nil
    @State private var repoSearchQuery: String = ""
    @State private var manualRepoInput: String = ""
    @State private var searchResults: [GitHubRepoMatch] = []
    @State private var isSearchingSource: Bool = false
    @State private var searchError: String? = nil

    private var searchFilteredApps: [InstalledAppInfo] {
        let q = appState.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return apps }
        return apps.filter {
            $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
        }
    }

    private var boundApps: [InstalledAppInfo] {
        let list = searchFilteredApps.filter {
            GitHubUpdaterService.shared.resolveRepo(for: $0, customBindings: bindings) != nil
        }
        // 有新版本、正在下载或已下载的软件优先置顶
        return list.sorted { a, b in
            let aScore = priorityScore(for: a)
            let bScore = priorityScore(for: b)
            if aScore != bScore { return aScore > bScore }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    private func priorityScore(for app: InstalledAppInfo) -> Int {
        if downloadedFiles[app.id] != nil { return 3 }
        if downloadingMap[app.id] != nil { return 3 }
        if releaseMap[app.id]?.hasUpdate == true { return 2 }
        if releaseMap[app.id]?.noGitHubReleases == true { return 0 }
        return 1
    }

    private var updatableCount: Int {
        boundApps.filter { releaseMap[$0.id]?.hasUpdate == true }.count
    }

    private var unboundApps: [InstalledAppInfo] {
        searchFilteredApps.filter {
            GitHubUpdaterService.shared.resolveRepo(for: $0, customBindings: bindings) == nil
        }
    }

    private var headerTrailingText: String {
        if updatableCount > 0 {
            return "发现 \(updatableCount) 个可更新"
        }
        return "已识别 \(boundApps.count) 款软件"
    }

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "软件更新中心",
                        icon: "arrow.down.circle",
                        trailingText: headerTrailingText
                    )
                    CuipiPillButton(
                        title: isBatchChecking ? "检查中 (\(batchDoneCount)/\(batchTotalCount))..." : "检查全部更新",
                        icon: "arrow.clockwise",
                        kind: .cta,
                        height: 34,
                        isDisabled: isBatchChecking || boundApps.isEmpty
                    ) {
                        checkAllBoundApps()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

                if isLoadingApps {
                    ProgressView("正在读取本机应用版本...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("可更新软件")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.ink)

                            CuipiGroup {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(boundApps.enumerated()), id: \.element.id) { idx, app in
                                        let repo = GitHubUpdaterService.shared.resolveRepo(for: app, customBindings: bindings) ?? ""
                                        appUpdateRow(app: app, repo: repo)
                                        if idx < boundApps.count - 1 {
                                            CuipiDashedDivider().padding(.horizontal, 14)
                                        }
                                    }
                                }
                            }

                            if !unboundApps.isEmpty {
                                Text("其他已安装软件")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(p.ink)

                                CuipiGroup {
                                    LazyVStack(spacing: 0) {
                                        ForEach(Array(unboundApps.prefix(40).enumerated()), id: \.element.id) { idx, app in
                                            HStack(spacing: 12) {
                                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                                    .resizable()
                                                    .frame(width: 26, height: 26)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(app.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(p.ink)
                                                    Text("当前版本 v\(GitHubUpdaterService.normalizeVersion(app.version))")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.mute)
                                                }
                                                Spacer()
                                                CuipiPillButton(title: "关联更新源", icon: "magnifyingglass", kind: .neutral, height: 32) {
                                                    openSearchSheet(for: app)
                                                }
                                            }
                                            .padding(.horizontal, 14)
                                            .frame(height: 50)

                                            if idx < min(40, unboundApps.count) - 1 {
                                                CuipiDashedDivider().padding(.horizontal, 14)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 18)
                    }
                }
            }
        }
        .sheet(item: $searchingApp) { app in
            sourceSearchSheet(for: app)
        }
        .task {
            if apps.isEmpty {
                isLoadingApps = true
                apps = await AppUninstallerService.shared.loadInstalledApps()
                isLoadingApps = false
            }
            if !hasAutoChecked && !boundApps.isEmpty {
                hasAutoChecked = true
                checkAllBoundApps()
            }
        }
    }

    private func appUpdateRow(app: InstalledAppInfo, repo: String) -> some View {
        let rel = releaseMap[app.id]
        let err = errorMap[app.id]
        let isChecking = checkingIDs.contains(app.id)
        let dlProgress = downloadingMap[app.id]
        let downloadedURL = downloadedFiles[app.id]
        let localVer = GitHubUpdaterService.normalizeVersion(app.version)

        return HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(app.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.ink)

                    if let rel, rel.hasUpdate {
                        Text("v\(rel.latestVersion)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.success)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(Capsule().fill(p.success.opacity(0.14)))
                    }
                }

                if let dlProgress {
                    let pct = Int((dlProgress.fraction * 100).rounded())
                    let sizeText: String = {
                        if dlProgress.totalBytes > 0 {
                            return "\(formatMB(dlProgress.writtenBytes)) / \(formatMB(dlProgress.totalBytes))"
                        }
                        return formatMB(dlProgress.writtenBytes)
                    }()
                    VStack(alignment: .leading, spacing: 4) {
                        Text("正在下载安装包... \(dlProgress.totalBytes > 0 ? "\(pct)% · " : "")\(sizeText)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(p.primary)
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(p.chip).frame(height: 4)
                                Capsule()
                                    .fill(p.primary)
                                    .frame(width: max(6, geo.size.width * dlProgress.fraction), height: 4)
                            }
                        }
                        .frame(height: 4)
                        .frame(maxWidth: 260)
                    }
                } else if downloadedURL != nil {
                    Text("已下载到「下载」文件夹，点击右侧打开安装")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(p.success)
                } else if isChecking {
                    Text("当前版本 v\(localVer) · 正在检查更新...")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                } else if let rel {
                    if rel.noGitHubReleases {
                        Text("当前版本 v\(localVer) · 暂不支持自动检测，可前往发布页下载")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                    } else if rel.hasUpdate {
                        Text("当前版本 v\(localVer) → 最新版本 v\(rel.latestVersion)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.success)
                    } else {
                        Text("已是最新版本（v\(localVer)）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                    }
                } else if let err {
                    Text("检查失败：\(err)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.danger)
                        .lineLimit(1)
                } else {
                    Text("当前版本 v\(localVer)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                }
            }

            Spacer()

            if let downloadedURL {
                CuipiPillButton(title: "打开安装", icon: "shippingbox", kind: .primary, height: 32) {
                    NSWorkspace.shared.open(downloadedURL)
                }
                Button {
                    appState.revealInFinder(path: downloadedURL.path)
                } label: {
                    Image(systemName: "folder")
                        .font(.system(size: 13))
                        .foregroundStyle(p.mute)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .help("在访达中显示安装包")
            } else if let dlProgress {
                let pct = Int((dlProgress.fraction * 100).rounded())
                CuipiPillButton(
                    title: dlProgress.totalBytes > 0 ? "下载中 \(pct)%" : "下载中...",
                    kind: .primary,
                    height: 32,
                    isDisabled: true
                ) {}
            } else if let rel, rel.hasUpdate {
                if let dlURL = rel.downloadAssetURL {
                    CuipiPillButton(title: "下载更新", icon: "arrow.down.circle", kind: .primary, height: 32) {
                        startInAppDownload(app: app, release: rel, urlString: dlURL)
                    }
                } else if let pageURL = URL(string: rel.releasePageURL) {
                    CuipiPillButton(title: "前往下载", icon: "safari", kind: .primary, height: 32) {
                        NSWorkspace.shared.open(pageURL)
                    }
                }
            } else if let rel, rel.noGitHubReleases, let pageURL = URL(string: rel.releasePageURL) {
                CuipiPillButton(title: "前往下载", icon: "safari", kind: .neutral, height: 32) {
                    NSWorkspace.shared.open(pageURL)
                }
            } else {
                CuipiPillButton(
                    title: isChecking ? "检查中..." : "检查更新",
                    kind: .neutral,
                    height: 32,
                    isDisabled: isChecking
                ) {
                    checkSingleApp(app: app, repo: repo)
                }
            }

            Button {
                openSearchSheet(for: app)
            } label: {
                Image(systemName: "pencil")
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("更改更新源")
        }
        .padding(.horizontal, 14)
        .frame(height: 64)
    }

    private func sourceSearchSheet(for app: InstalledAppInfo) -> some View {
        ZStack {
            p.canvas.ignoresSafeArea()
            CuipiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        CuipiSectionHeader(title: "为「\(app.name)」关联更新源", icon: "magnifyingglass")
                        Button { searchingApp = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(p.mute)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(p.chip))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 8) {
                        TextField("直接输入更新源（如 owner/repo）", text: $manualRepoInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(p.group))
                        CuipiPillButton(title: "直接关联", kind: .cta, height: 36, isDisabled: !manualRepoInput.contains("/")) {
                            bindAndCheck(app: app, repo: manualRepoInput)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField("输入软件名称搜索...", text: $repoSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(p.group))
                        CuipiPillButton(title: isSearchingSource ? "搜索中..." : "搜索", kind: .selected, height: 36, isDisabled: isSearchingSource) {
                            runSourceSearch()
                        }
                    }

                    if let err = searchError {
                        Text(err).font(.system(size: 12)).foregroundStyle(p.danger)
                    }

                    ScrollView {
                        CuipiGroup {
                            VStack(spacing: 0) {
                                ForEach(Array(searchResults.enumerated()), id: \.element.id) { idx, repo in
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(repo.full_name)
                                                .font(.system(size: 13, weight: .bold))
                                                .foregroundStyle(p.ink)
                                            Text(repo.description ?? "无简介")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(p.mute)
                                                .lineLimit(2)
                                        }
                                        Spacer()
                                        Text("★ \(repo.stargazers_count)")
                                            .font(.system(size: 11.5))
                                            .monospacedDigit()
                                            .foregroundStyle(p.mute)
                                        CuipiPillButton(title: "选择", kind: .primary, height: 32) {
                                            bindAndCheck(app: app, repo: repo.full_name)
                                        }
                                    }
                                    .padding(12)
                                    if idx < searchResults.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 580, height: 480)
    }

    private func formatMB(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_048_576.0
        return String(format: "%.1f MB", mb)
    }

    private func startInAppDownload(app: InstalledAppInfo, release: GitHubReleaseInfo, urlString: String) {
        guard downloadingMap[app.id] == nil else { return }
        let fileName = release.downloadAssetName ?? "\(app.name)-v\(release.latestVersion).dmg"
        downloadingMap[app.id] = DownloadProgress(fraction: 0, writtenBytes: 0, totalBytes: 0)
        errorMap.removeValue(forKey: app.id)

        Task {
            do {
                let savedURL = try await GitHubUpdaterService.shared.downloadReleaseAsset(
                    from: urlString,
                    suggestedFileName: fileName
                ) { fraction, written, total in
                    Task { @MainActor in
                        downloadingMap[app.id] = DownloadProgress(
                            fraction: fraction,
                            writtenBytes: written,
                            totalBytes: total
                        )
                    }
                }
                downloadingMap.removeValue(forKey: app.id)
                downloadedFiles[app.id] = savedURL
                appState.showToast("\(app.name) 下载完成，点击「打开安装」即可更新")
            } catch {
                downloadingMap.removeValue(forKey: app.id)
                errorMap[app.id] = "下载失败：\(error.localizedDescription)"
                appState.showToast("\(app.name) 下载失败：\(error.localizedDescription)")
            }
        }
    }

    private func openSearchSheet(for app: InstalledAppInfo) {
        searchingApp = app
        repoSearchQuery = app.name
        manualRepoInput = GitHubUpdaterService.shared.resolveRepo(for: app, customBindings: bindings) ?? ""
        searchResults = []
        searchError = nil
        runSourceSearch()
    }

    private func runSourceSearch() {
        let q = repoSearchQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        isSearchingSource = true
        searchError = nil
        Task {
            do {
                searchResults = try await GitHubUpdaterService.shared.searchRepositories(query: q)
            } catch {
                searchError = error.localizedDescription
            }
            isSearchingSource = false
        }
    }

    private func bindAndCheck(app: InstalledAppInfo, repo: String) {
        GitHubUpdaterService.shared.saveBinding(appPath: app.path, repoFullName: repo)
        bindings = GitHubUpdaterService.shared.loadBindings()
        searchingApp = nil
        appState.showToast("已为 \(app.name) 关联更新源")
        checkSingleApp(app: app, repo: repo)
    }

    private func checkSingleApp(app: InstalledAppInfo, repo: String) {
        checkingIDs.insert(app.id)
        errorMap.removeValue(forKey: app.id)
        Task {
            do {
                let info = try await GitHubUpdaterService.shared.checkLatestRelease(repoFullName: repo, currentVersion: app.version)
                releaseMap[app.id] = info
                if info.hasUpdate {
                    appState.showToast("\(app.name) 发现新版本 v\(info.latestVersion)")
                } else if info.noGitHubReleases {
                    appState.showToast("\(app.name) 暂不支持自动检测")
                } else {
                    appState.showToast("\(app.name) 已是最新版本")
                }
            } catch {
                errorMap[app.id] = error.localizedDescription
                appState.showToast("\(app.name) 检查失败：\(error.localizedDescription)")
            }
            checkingIDs.remove(app.id)
        }
    }

    private func checkAllBoundApps() {
        guard !isBatchChecking else { return }
        let targets: [(InstalledAppInfo, String)] = boundApps.compactMap { app in
            guard let repo = GitHubUpdaterService.shared.resolveRepo(for: app, customBindings: bindings) else { return nil }
            return (app, repo)
        }
        guard !targets.isEmpty else { return }

        isBatchChecking = true
        batchDoneCount = 0
        batchTotalCount = targets.count

        Task {
            var updatable = 0
            var upToDate = 0
            var failed = 0
            let maxConcurrency = 4

            var index = 0
            await withTaskGroup(of: (InstalledAppInfo, Result<GitHubReleaseInfo, Error>).self) { group in
                while index < min(maxConcurrency, targets.count) {
                    let (app, repo) = targets[index]
                    checkingIDs.insert(app.id)
                    errorMap.removeValue(forKey: app.id)
                    group.addTask {
                        do {
                            let info = try await GitHubUpdaterService.shared.checkLatestRelease(repoFullName: repo, currentVersion: app.version)
                            return (app, .success(info))
                        } catch {
                            return (app, .failure(error))
                        }
                    }
                    index += 1
                }

                for await (app, result) in group {
                    checkingIDs.remove(app.id)
                    batchDoneCount += 1
                    switch result {
                    case .success(let info):
                        releaseMap[app.id] = info
                        if info.hasUpdate {
                            updatable += 1
                        } else {
                            upToDate += 1
                        }
                    case .failure(let error):
                        errorMap[app.id] = error.localizedDescription
                        failed += 1
                    }

                    if index < targets.count {
                        let (nextApp, nextRepo) = targets[index]
                        checkingIDs.insert(nextApp.id)
                        errorMap.removeValue(forKey: nextApp.id)
                        group.addTask {
                            do {
                                let info = try await GitHubUpdaterService.shared.checkLatestRelease(repoFullName: nextRepo, currentVersion: nextApp.version)
                                return (nextApp, .success(info))
                            } catch {
                                return (nextApp, .failure(error))
                            }
                        }
                        index += 1
                    }
                }
            }

            isBatchChecking = false
            let failSuffix = failed > 0 ? "，\(failed) 款检查失败" : ""
            appState.showToast("检查完成：发现 \(updatable) 款可更新，\(upToDate) 款无需更新\(failSuffix)")
        }
    }
}
