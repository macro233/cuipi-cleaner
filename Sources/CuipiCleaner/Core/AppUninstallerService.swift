import AppKit
import Foundation

struct InstalledAppInfo: Identifiable, Hashable {
    let id: String // app bundle path
    let name: String
    let bundleID: String
    let version: String
    let path: String
    let bundleSizeBytes: Int64
    let isRunning: Bool
    let executableName: String
    let teamID: String?
    let homebrewCask: String?
    let isAppStoreApp: Bool
}

struct AppRemnantItem: Identifiable, Hashable {
    let id: String // path
    let name: String
    let path: String
    let displayPath: String
    let categoryLabel: String
    let sizeBytes: Int64
    let isBundleSelf: Bool
    let isSystemScope: Bool
}

enum AppSortMode: String, CaseIterable, Identifiable {
    case sizeDesc = "按体积"
    case nameAsc = "按名称"
    var id: String { rawValue }
}

/// 纯 Swift 原创深度应用卸载扫描器（参考 Pearcleaner 功能思路，零第三方代码依赖）
final class AppUninstallerService {
    static let shared = AppUninstallerService()
    private init() {}

    func loadInstalledApps() async -> [InstalledAppInfo] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let running = ProtectedPaths.runningAppIdentifiers()
            let home = ProtectedPaths.home
            let rootDirs = ["/Applications", "\(home)/Applications"]
            let homebrewMap = Self.loadHomebrewCaskMap()

            var appPaths: [String] = []
            var seen = Set<String>()

            func collectApps(in dir: String, depth: Int) {
                guard depth <= 2, let entries = try? fm.contentsOfDirectory(atPath: dir) else { return }
                for entry in entries {
                    if entry.hasPrefix(".") { continue }
                    let fullPath = (dir as NSString).appendingPathComponent(entry)
                    if entry.hasSuffix(".app") {
                        let std = URL(fileURLWithPath: fullPath).standardizedFileURL.path
                        if seen.insert(std).inserted {
                            appPaths.append(std)
                        }
                    } else if depth < 2 {
                        var isDir: ObjCBool = false
                        if fm.fileExists(atPath: fullPath, isDirectory: &isDir), isDir.boolValue {
                            collectApps(in: fullPath, depth: depth + 1)
                        }
                    }
                }
            }

            for dir in rootDirs {
                collectApps(in: dir, depth: 0)
            }

            var apps: [InstalledAppInfo] = []
            for fullPath in appPaths {
                guard let info = Self.inspectAppBundle(at: fullPath, running: running, homebrewMap: homebrewMap) else {
                    continue
                }
                apps.append(info)
            }
            return apps.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        }.value
    }

    /// 检查单个 .app（支持拖放外部任意路径的 .app）
    func inspectApp(at path: String) async -> InstalledAppInfo? {
        await Task.detached(priority: .userInitiated) {
            let running = ProtectedPaths.runningAppIdentifiers()
            let homebrewMap = Self.loadHomebrewCaskMap()
            return Self.inspectAppBundle(at: path, running: running, homebrewMap: homebrewMap)
        }.value
    }

    private static func inspectAppBundle(
        at fullPath: String,
        running: (names: Set<String>, bundleIDs: Set<String>),
        homebrewMap: [String: String]
    ) -> InstalledAppInfo? {
        let fm = FileManager.default
        let stdPath = URL(fileURLWithPath: fullPath).standardizedFileURL.path
        guard stdPath.hasSuffix(".app"), fm.fileExists(atPath: stdPath) else { return nil }

        let entry = (stdPath as NSString).lastPathComponent
        let plistPath = "\(stdPath)/Contents/Info.plist"
        let dict = NSDictionary(contentsOfFile: plistPath)
        let fileName = (entry as NSString).deletingPathExtension
        let bundleName = (dict?["CFBundleDisplayName"] as? String)
            ?? (dict?["CFBundleName"] as? String)
            ?? fileName
        let name = fileName.count > bundleName.count ? fileName : bundleName
        let bid = (dict?["CFBundleIdentifier"] as? String) ?? ""
        let executableName = (dict?["CFBundleExecutable"] as? String) ?? fileName
        let version = (dict?["CFBundleShortVersionString"] as? String)
            ?? (dict?["CFBundleVersion"] as? String)
            ?? "—"
        let size = SystemDataScanner.directoryOrFileSize(atPath: stdPath)
        let isRunning = (!bid.isEmpty && running.bundleIDs.contains(bid.lowercased()))
            || running.names.contains(name.lowercased())
            || running.names.contains(bundleName.lowercased())
        let isAppStore = fm.fileExists(atPath: "\(stdPath)/Contents/_MASReceipt/receipt")
        let cask = homebrewMap[entry.lowercased()] ?? homebrewMap[fileName.lowercased()]

        return InstalledAppInfo(
            id: stdPath,
            name: name,
            bundleID: bid,
            version: version,
            path: stdPath,
            bundleSizeBytes: size,
            isRunning: isRunning,
            executableName: executableName,
            teamID: nil, // 延迟到选中该应用时读取 codesign，保持列表秒开
            homebrewCask: cask,
            isAppStoreApp: isAppStore
        )
    }

    /// 读取 Homebrew Cask 安装映射（不依赖慢速 brew 命令，直接扫描 Caskroom 目录）
    private static func loadHomebrewCaskMap() -> [String: String] {
        let fm = FileManager.default
        let roots = ["/opt/homebrew/Caskroom", "/usr/local/Caskroom"]
        var map: [String: String] = [:]
        for root in roots {
            guard let casks = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for cask in casks where !cask.hasPrefix(".") {
                map[cask.lowercased()] = cask
                map[cask.replacingOccurrences(of: "-", with: " ").lowercased()] = cask
            }
        }
        return map
    }

    /// 从 codesign 提取开发者 TeamIdentifier（用于精准匹配 Group Containers）
    static func fetchTeamID(forAppPath path: String) -> String? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
        task.arguments = ["-dv", "--verbose=2", path]
        let pipe = Pipe()
        task.standardError = pipe
        task.standardOutput = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let output = String(data: data, encoding: .utf8) else { return nil }
        for line in output.split(separator: "\n") {
            if line.hasPrefix("TeamIdentifier=") {
                let value = String(line.dropFirst("TeamIdentifier=".count)).trimmingCharacters(in: .whitespaces)
                if !value.isEmpty && value.lowercased() != "not set" {
                    return value
                }
            }
        }
        return nil
    }

    /// 扫描指定 App 对应的 22+ 处残留路径（用户级 + 系统级 + Group Containers + WebKit + LaunchAgents/Daemons + 点目录等）
    func findRemnants(for app: InstalledAppInfo) async -> [AppRemnantItem] {
        await Task.detached(priority: .userInitiated) {
            let home = ProtectedPaths.home
            let fm = FileManager.default
            let teamID = app.teamID ?? Self.fetchTeamID(forAppPath: app.path)

            var results: [AppRemnantItem] = [
                AppRemnantItem(
                    id: app.path,
                    name: "\(app.name).app（应用本体）",
                    path: app.path,
                    displayPath: ProtectedPaths.displayPath(for: app.path),
                    categoryLabel: "应用本体",
                    sizeBytes: app.bundleSizeBytes,
                    isBundleSelf: true,
                    isSystemScope: app.path.hasPrefix("/Applications/")
                )
            ]

            let searchRoots: [(String, String, Bool)] = [
                // 用户级 Library（14 处）
                ("\(home)/Library/Application Support", "应用支持数据", false),
                ("\(home)/Library/Caches", "应用缓存", false),
                ("\(home)/Library/Containers", "沙盒容器", false),
                ("\(home)/Library/Group Containers", "共享容器", false),
                ("\(home)/Library/Application Scripts", "应用脚本", false),
                ("\(home)/Library/Preferences", "偏好设置", false),
                ("\(home)/Library/Preferences/ByHost", "本机偏好设置", false),
                ("\(home)/Library/Saved Application State", "窗口状态", false),
                ("\(home)/Library/HTTPStorages", "网络缓存", false),
                ("\(home)/Library/WebKit", "WebKit 缓存", false),
                ("\(home)/Library/Cookies", "Cookies", false),
                ("\(home)/Library/Logs", "运行日志", false),
                ("\(home)/Library/Logs/DiagnosticReports", "崩溃报告", false),
                ("\(home)/Library/LaunchAgents", "用户启动项", false),
                ("\(home)/Library/PreferencePanes", "偏好面板", false),
                // 用户家目录 dotfiles / XDG（3 处）
                ("\(home)/.config", "用户配置", false),
                ("\(home)/.cache", "用户缓存", false),
                ("\(home)/.local/share", "本地数据", false),
                // 系统级 Library（6 处）
                ("/Library/Application Support", "系统支持数据", true),
                ("/Library/Caches", "系统缓存", true),
                ("/Library/Preferences", "系统偏好设置", true),
                ("/Library/Logs", "系统日志", true),
                ("/Library/LaunchAgents", "系统启动代理", true),
                ("/Library/LaunchDaemons", "系统守护进程", true),
                ("/Library/PrivilegedHelperTools", "特权辅助工具", true)
            ]

            // 构造精确关键词集合，区分强匹配（bundleID / 全名）与弱匹配
            var exactBundleIDs = Set<String>()
            var strongNames = Set<String>()
            let appBidLower = app.bundleID.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if !appBidLower.isEmpty {
                exactBundleIDs.insert(appBidLower)
            }

            let rawCandidates = [
                app.name,
                (app.path as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: ""),
                app.executableName
            ]
            for raw in rawCandidates {
                let cleaned = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                if cleaned.count >= 3 {
                    strongNames.insert(cleaned)
                    let noSpace = cleaned.replacingOccurrences(of: " ", with: "")
                    if noSpace.count >= 3 {
                        strongNames.insert(noSpace)
                    }
                }
            }

            // 提取 BundleID 末段（长度 >= 5 才纳入，防止 "app" / "mac" / "arc" 误伤）
            let ignoredTokens: Set<String> = [
                "app", "mac", "macos", "desktop", "client", "helper", "launcher",
                "lite", "pro", "beta", "free", "mini", "main", "core", "util", "utils"
            ]
            var tailToken: String? = nil
            if !appBidLower.isEmpty {
                let comps = appBidLower.split(separator: ".").map(String.init)
                if let last = comps.last, last.count >= 5, !ignoredTokens.contains(last) {
                    tailToken = last
                }
            }

            let isAppleApp = appBidLower.hasPrefix("com.apple.")
            var seenPaths = Set<String>([app.path])

            for (root, label, isSystem) in searchRoots {
                guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for entry in entries {
                    if entry.hasPrefix(".") && entry.count <= 2 { continue }
                    let lower = entry.lowercased()

                    // 避免误伤 Apple 系统核心目录
                    if lower.hasPrefix("com.apple.") && !isAppleApp {
                        continue
                    }
                    // 避免误伤通用工具自身
                    if lower.contains("cuipicleaner") || lower.contains("com.cuipi.cleaner") {
                        continue
                    }

                    let matched = Self.matchesRemnant(
                        entryLower: lower,
                        exactBundleIDs: exactBundleIDs,
                        strongNames: strongNames,
                        tailToken: tailToken,
                        teamIDLower: teamID?.lowercased(),
                        isGroupContainer: root.hasSuffix("/Group Containers")
                    )
                    guard matched else { continue }

                    let full = (root as NSString).appendingPathComponent(entry)
                    guard seenPaths.insert(full).inserted else { continue }
                    let size = SystemDataScanner.directoryOrFileSize(atPath: full)
                    results.append(AppRemnantItem(
                        id: full,
                        name: entry,
                        path: full,
                        displayPath: ProtectedPaths.displayPath(for: full),
                        categoryLabel: label,
                        sizeBytes: size,
                        isBundleSelf: false,
                        isSystemScope: isSystem
                    ))
                }
            }

            return results.sorted { a, b in
                if a.isBundleSelf != b.isBundleSelf { return a.isBundleSelf }
                return a.sizeBytes > b.sizeBytes
            }
        }.value
    }

    private static func matchesRemnant(
        entryLower: String,
        exactBundleIDs: Set<String>,
        strongNames: Set<String>,
        tailToken: String?,
        teamIDLower: String?,
        isGroupContainer: Bool
    ) -> Bool {
        // 1. BundleID 精确 / 前缀匹配
        for bid in exactBundleIDs {
            if entryLower == bid
                || entryLower.hasPrefix(bid + ".")
                || entryLower.hasPrefix(bid + "-")
                || entryLower.hasPrefix(bid + "_")
                || entryLower.hasPrefix(bid + " ")
                || entryLower == bid + ".plist"
                || entryLower == bid + ".savedstate"
                || entryLower == bid + ".binarycookies" {
                return true
            }
            if isGroupContainer, entryLower.contains(bid) {
                return true
            }
        }

        // 2. Group Containers 通过 TeamID 前缀匹配（如 UBF8T346G9.Office）
        if isGroupContainer, let tid = teamIDLower, tid.count >= 8 {
            if entryLower.hasPrefix(tid + ".") {
                return true
            }
        }

        // 3. 应用名匹配：短名（< 5 字符）必须严格边界匹配，长名允许前缀/后缀边界匹配
        for name in strongNames {
            if entryLower == name { return true }
            if entryLower.hasPrefix(name + ".")
                || entryLower.hasPrefix(name + "-")
                || entryLower.hasPrefix(name + "_")
                || entryLower.hasPrefix(name + " ") {
                return true
            }
            if entryLower.hasSuffix("." + name)
                || entryLower.hasSuffix("." + name + ".plist")
                || entryLower.hasSuffix("." + name + ".savedstate")
                || entryLower.hasSuffix("-" + name) {
                return true
            }
            if name.count >= 6, entryLower.contains(name) {
                return true
            }
        }

        // 4. BundleID 末段 token（长度 >= 5）边界匹配
        if let tail = tailToken {
            if entryLower == tail
                || entryLower.hasPrefix(tail + ".")
                || entryLower.hasPrefix(tail + "-")
                || entryLower.hasSuffix("." + tail)
                || entryLower.hasSuffix("." + tail + ".plist") {
                return true
            }
        }

        return false
    }

    /// 安全退出正在运行的目标应用（支持菜单栏常驻软件），便于随后完整卸载
    @MainActor
    func quitRunningApp(_ app: InstalledAppInfo) async {
        let targets = NSWorkspace.shared.runningApplications.filter { running in
            if !app.bundleID.isEmpty, running.bundleIdentifier?.lowercased() == app.bundleID.lowercased() {
                return true
            }
            if let url = running.bundleURL, url.path == app.path {
                return true
            }
            return running.localizedName?.lowercased() == app.name.lowercased()
        }
        for proc in targets {
            proc.terminate()
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        for proc in targets where !proc.isTerminated {
            proc.forceTerminate()
        }
        try? await Task.sleep(nanoseconds: 300_000_000)
    }

    /// 卸载前尝试 bootout 用户级 LaunchAgent，避免后台进程残留复活
    private func bootoutLaunchAgents(for items: [AppRemnantItem]) {
        let uid = getuid()
        for item in items where item.path.contains("/LaunchAgents/") && item.path.hasSuffix(".plist") && !item.isSystemScope {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            task.arguments = ["bootout", "gui/\(uid)", item.path]
            task.standardOutput = Pipe()
            task.standardError = Pipe()
            try? task.run()
            task.waitUntilExit()
        }
    }

    func moveRemnantsToTrash(_ items: [AppRemnantItem], app: InstalledAppInfo) -> ExecutionResult {
        bootoutLaunchAgents(for: items)

        let home = ProtectedPaths.home
        var allowProtectedPaths: Set<String> = []
        let appBundlePath = URL(fileURLWithPath: app.path).standardizedFileURL.path
        if appBundlePath.hasSuffix(".app"),
           appBundlePath.hasPrefix("/Applications/") || appBundlePath.hasPrefix("\(home)/Applications/") {
            allowProtectedPaths.insert(appBundlePath)
        }
        for r in items {
            let norm = URL(fileURLWithPath: r.path).standardizedFileURL.path
            if norm.hasPrefix("\(home)/Library/Preferences/")
                || norm.hasPrefix("\(home)/Library/Cookies/") {
                allowProtectedPaths.insert(norm)
            }
        }

        let scanItems = items.map { r in
            ScanItem(
                id: r.path,
                name: r.name,
                path: r.path,
                displayPath: r.displayPath,
                sizeBytes: r.sizeBytes,
                category: .appData,
                tier: .review,
                reason: "卸载 \(app.name) 关联文件",
                impact: "卸载应用并移入废纸篓",
                regrows: "不会再生",
                lastModified: nil,
                ownerAppName: nil,
                ownerAppInstalled: true,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        return SafeTrashExecutor.shared.execute(
            items: scanItems,
            source: .manual,
            mode: .trash,
            allowProtectedPaths: allowProtectedPaths
        )
    }
}
