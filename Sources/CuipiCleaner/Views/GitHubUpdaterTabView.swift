import AppKit
import SwiftUI

/// GitHub 开源软件自动检测、搜索仓库绑定与一键下载更新页
struct GitHubUpdaterTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var apps: [InstalledAppInfo] = []
    @State private var bindings: [String: String] = GitHubUpdaterService.shared.loadBindings()
    @State private var releaseMap: [String: GitHubReleaseInfo] = [:]
    @State private var checkingIDs: Set<String> = []
    @State private var isLoadingApps: Bool = false

    // GitHub 搜索绑定弹窗状态
    @State private var searchingApp: InstalledAppInfo? = nil
    @State private var repoSearchQuery: String = ""
    @State private var manualRepoInput: String = ""
    @State private var searchResults: [GitHubRepoMatch] = []
    @State private var isSearchingGitHub: Bool = false
    @State private var searchError: String? = nil

    private var searchFilteredApps: [InstalledAppInfo] {
        let q = appState.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return apps }
        return apps.filter {
            $0.name.lowercased().contains(q) || $0.bundleID.lowercased().contains(q)
        }
    }

    private var boundApps: [InstalledAppInfo] {
        searchFilteredApps.filter { GitHubUpdaterService.shared.resolveRepo(for: $0, customBindings: bindings) != nil }
    }

    private var unboundApps: [InstalledAppInfo] {
        searchFilteredApps.filter { GitHubUpdaterService.shared.resolveRepo(for: $0, customBindings: bindings) == nil }
    }

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "GitHub 开源软件更新中心",
                        icon: "arrow.down.circle",
                        trailingText: "已识别 \(boundApps.count) 个开源仓库"
                    )
                    CuipiPillButton(title: "批量检查已绑定更新", icon: "arrow.clockwise", kind: .cta, height: 34) {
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
                            // 已匹配/已绑定 GitHub 仓库的软件
                            Text("已关联 GitHub 仓库（可直接检测最新 Release 并下载更新）")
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

                            // 其他本机应用：支持一键去 GitHub 搜索仓库绑定
                            Text("其他本机软件（点「GitHub 搜索绑定」即可关联任意开源项目或你自己的仓库）")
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
                                                Text("当前版本 v\(app.version)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(p.mute)
                                            }
                                            Spacer()
                                            CuipiPillButton(title: "GitHub 搜索绑定", icon: "magnifyingglass", kind: .neutral, height: 32) {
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
                        .padding(.horizontal, 18)
                        .padding(.bottom, 18)
                    }
                }
            }
        }
        .sheet(item: $searchingApp) { app in
            repoSearchSheet(for: app)
        }
        .task {
            if apps.isEmpty {
                isLoadingApps = true
                apps = await AppUninstallerService.shared.loadInstalledApps()
                isLoadingApps = false
            }
        }
    }

    private func appUpdateRow(app: InstalledAppInfo, repo: String) -> some View {
        let rel = releaseMap[app.id]
        let isChecking = checkingIDs.contains(app.id)

        return HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                .resizable()
                .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(app.name)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.ink)
                    Text(repo)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(p.primary)
                        .padding(.horizontal, 7)
                        .frame(height: 19)
                        .background(Capsule().fill(p.primarySoft))
                }
                if let rel {
                    Text(rel.hasUpdate
                         ? "发现新版本：v\(app.version) → v\(rel.latestVersion)"
                         : "已是最新（当前 v\(app.version) / GitHub v\(rel.latestVersion)）")
                        .font(.system(size: 11.5, weight: rel.hasUpdate ? .semibold : .regular))
                        .foregroundStyle(rel.hasUpdate ? p.success : p.mute)
                } else {
                    Text("本地版本 v\(app.version) · 点击右侧检查 GitHub 最新 Release")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                }
            }

            Spacer()

            if let rel, rel.hasUpdate {
                if let dlURL = rel.downloadAssetURL, let url = URL(string: dlURL) {
                    CuipiPillButton(title: "下载新版", icon: "arrow.down.circle", kind: .primary, height: 32) {
                        NSWorkspace.shared.open(url)
                        appState.showToast("已开始下载 \(rel.downloadAssetName ?? app.name)")
                    }
                } else if let pageURL = URL(string: rel.releasePageURL) {
                    CuipiPillButton(title: "打开发布页", icon: "safari", kind: .primary, height: 32) {
                        NSWorkspace.shared.open(pageURL)
                    }
                }
            }

            CuipiPillButton(
                title: isChecking ? "检查中..." : "检查更新",
                kind: .neutral,
                height: 32,
                isDisabled: isChecking
            ) {
                checkSingleApp(app: app, repo: repo)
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
            .help("更改绑定的 GitHub 仓库")
        }
        .padding(.horizontal, 14)
        .frame(height: 60)
    }

    private func repoSearchSheet(for app: InstalledAppInfo) -> some View {
        ZStack {
            p.canvas.ignoresSafeArea()
            CuipiCard(padding: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        CuipiSectionHeader(title: "为「\(app.name)」绑定 GitHub 仓库", icon: "magnifyingglass")
                        Button { searchingApp = nil } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(p.mute)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(p.chip))
                        }
                        .buttonStyle(.plain)
                    }

                    // 方式 1：直接填 owner/repo（适合你自己的开源项目）
                    HStack(spacing: 8) {
                        TextField("直接输入仓库（如 owner/repo）", text: $manualRepoInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(p.group))
                        CuipiPillButton(title: "直接绑定", kind: .cta, height: 36, isDisabled: !manualRepoInput.contains("/")) {
                            bindAndCheck(app: app, repo: manualRepoInput)
                        }
                    }

                    // 方式 2：在 GitHub 搜索
                    HStack(spacing: 8) {
                        TextField("GitHub 关键词搜索...", text: $repoSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 10).fill(p.group))
                        CuipiPillButton(title: isSearchingGitHub ? "搜索中..." : "搜索 GitHub", kind: .selected, height: 36, isDisabled: isSearchingGitHub) {
                            runGitHubSearch()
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
                                        CuipiPillButton(title: "绑定此仓库", kind: .primary, height: 32) {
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

    private func openSearchSheet(for app: InstalledAppInfo) {
        searchingApp = app
        repoSearchQuery = app.name
        manualRepoInput = GitHubUpdaterService.shared.resolveRepo(for: app, customBindings: bindings) ?? ""
        searchResults = []
        searchError = nil
        runGitHubSearch()
    }

    private func runGitHubSearch() {
        let q = repoSearchQuery.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        isSearchingGitHub = true
        searchError = nil
        Task {
            do {
                searchResults = try await GitHubUpdaterService.shared.searchRepositories(query: q)
            } catch {
                searchError = error.localizedDescription
            }
            isSearchingGitHub = false
        }
    }

    private func bindAndCheck(app: InstalledAppInfo, repo: String) {
        GitHubUpdaterService.shared.saveBinding(appPath: app.path, repoFullName: repo)
        bindings = GitHubUpdaterService.shared.loadBindings()
        searchingApp = nil
        appState.showToast("已绑定 \(app.name) → \(repo)")
        checkSingleApp(app: app, repo: repo)
    }

    private func checkSingleApp(app: InstalledAppInfo, repo: String) {
        checkingIDs.insert(app.id)
        Task {
            do {
                let info = try await GitHubUpdaterService.shared.checkLatestRelease(repoFullName: repo, currentVersion: app.version)
                releaseMap[app.id] = info
            } catch {
                appState.showToast("\(app.name) 检查失败：\(error.localizedDescription)")
            }
            checkingIDs.remove(app.id)
        }
    }

    private func checkAllBoundApps() {
        for app in boundApps {
            if let repo = GitHubUpdaterService.shared.resolveRepo(for: app, customBindings: bindings) {
                checkSingleApp(app: app, repo: repo)
            }
        }
    }
}
