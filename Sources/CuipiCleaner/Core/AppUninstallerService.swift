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
}

struct AppRemnantItem: Identifiable, Hashable {
    let id: String // path
    let name: String
    let path: String
    let displayPath: String
    let categoryLabel: String
    let sizeBytes: Int64
    let isBundleSelf: Bool
}

/// 纯 Swift 原创应用卸载扫描器（不依赖任何 Pearcleaner 代码）
final class AppUninstallerService {
    static let shared = AppUninstallerService()
    private init() {}

    func loadInstalledApps() async -> [InstalledAppInfo] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let running = ProtectedPaths.runningAppIdentifiers()
            let dirs = ["/Applications", "\(ProtectedPaths.home)/Applications"]
            var apps: [InstalledAppInfo] = []

            for dir in dirs {
                guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for entry in entries where entry.hasSuffix(".app") {
                    let fullPath = (dir as NSString).appendingPathComponent(entry)
                    let plistPath = "\(fullPath)/Contents/Info.plist"
                    let dict = NSDictionary(contentsOfFile: plistPath)
                    let fileName = (entry as NSString).deletingPathExtension
                    let bundleName = (dict?["CFBundleDisplayName"] as? String)
                        ?? (dict?["CFBundleName"] as? String)
                        ?? fileName
                    // 如果 .app 文件名比内部短名更具辨识度（如 System Data Unpacked vs Unpacked），优先展示文件名
                    let name = fileName.count > bundleName.count ? fileName : bundleName
                    let bid = (dict?["CFBundleIdentifier"] as? String) ?? ""
                    let version = (dict?["CFBundleShortVersionString"] as? String)
                        ?? (dict?["CFBundleVersion"] as? String)
                        ?? "—"
                    let size = SystemDataScanner.directoryOrFileSize(atPath: fullPath)
                    let isRunning = (!bid.isEmpty && running.bundleIDs.contains(bid.lowercased()))
                        || running.names.contains(name.lowercased())
                        || running.names.contains(bundleName.lowercased())

                    apps.append(InstalledAppInfo(
                        id: fullPath,
                        name: name,
                        bundleID: bid,
                        version: version,
                        path: fullPath,
                        bundleSizeBytes: size,
                        isRunning: isRunning
                    ))
                }
            }
            return apps.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        }.value
    }

    /// 扫描指定 App 对应的所有残留路径（Application Support / Caches / Containers / Preferences / Logs / LaunchAgents 等）
    func findRemnants(for app: InstalledAppInfo) async -> [AppRemnantItem] {
        await Task.detached(priority: .userInitiated) {
            let home = ProtectedPaths.home
            let fm = FileManager.default
            var results: [AppRemnantItem] = [
                AppRemnantItem(
                    id: app.path,
                    name: "\(app.name).app（应用本体）",
                    path: app.path,
                    displayPath: ProtectedPaths.displayPath(for: app.path),
                    categoryLabel: "应用本体",
                    sizeBytes: app.bundleSizeBytes,
                    isBundleSelf: true
                )
            ]

            let searchRoots: [(String, String)] = [
                ("\(home)/Library/Application Support", "应用支持数据"),
                ("\(home)/Library/Caches", "应用缓存"),
                ("\(home)/Library/Containers", "沙盒容器"),
                ("\(home)/Library/Group Containers", "共享容器"),
                ("\(home)/Library/Preferences", "偏好设置"),
                ("\(home)/Library/Saved Application State", "窗口状态"),
                ("\(home)/Library/HTTPStorages", "网络缓存"),
                ("\(home)/Library/Logs", "运行日志"),
                ("\(home)/Library/LaunchAgents", "后台启动项")
            ]

            var keywords = Set<String>()
            let cleanName = app.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            if cleanName.count >= 3 {
                keywords.insert(cleanName)
                keywords.insert(cleanName.replacingOccurrences(of: " ", with: ""))
            }
            if !app.bundleID.isEmpty {
                let bidLower = app.bundleID.lowercased()
                keywords.insert(bidLower)
                let comps = bidLower.split(separator: ".").map(String.init)
                if let last = comps.last, last.count >= 4, last != "app", last != "mac", last != "desktop" {
                    keywords.insert(last)
                }
            }

            for (root, label) in searchRoots {
                guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for entry in entries {
                    let lower = entry.lowercased()
                    // 避免误伤 Apple 系统核心目录
                    if lower.hasPrefix("com.apple.") && !app.bundleID.lowercased().hasPrefix("com.apple.") {
                        continue
                    }
                    let matched = keywords.contains { kw in
                        lower == kw || lower.hasPrefix(kw + ".") || lower.contains(kw)
                    }
                    guard matched else { continue }

                    let full = (root as NSString).appendingPathComponent(entry)
                    let size = SystemDataScanner.directoryOrFileSize(atPath: full)
                    results.append(AppRemnantItem(
                        id: full,
                        name: entry,
                        path: full,
                        displayPath: ProtectedPaths.displayPath(for: full),
                        categoryLabel: label,
                        sizeBytes: size,
                        isBundleSelf: false
                    ))
                }
            }

            return results
        }.value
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

    func moveRemnantsToTrash(_ items: [AppRemnantItem], app: InstalledAppInfo) -> ExecutionResult {
        let home = ProtectedPaths.home
        // 卸载页签中用户已逐项确认，仅对以下精确路径放行硬保护拦截（依旧只移入废纸篓）
        var allowProtectedPaths: Set<String> = []
        let appBundlePath = URL(fileURLWithPath: app.path).standardizedFileURL.path
        if appBundlePath.hasSuffix(".app"),
           appBundlePath.hasPrefix("/Applications/") || appBundlePath.hasPrefix("\(home)/Applications/") {
            allowProtectedPaths.insert(appBundlePath)
        }
        for r in items where r.path.hasPrefix("\(home)/Library/Preferences/") {
            allowProtectedPaths.insert(URL(fileURLWithPath: r.path).standardizedFileURL.path)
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
                ownerAppName: nil, // 用户已主动卸载，不按 ownerAppName 拦截
                ownerAppInstalled: true,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        return SafeTrashExecutor.shared.execute(
            items: scanItems,
            source: .manual,
            directPurgeRebuildable: false,
            allowProtectedPaths: allowProtectedPaths
        )
    }
}
