import Foundation

struct InstallerFileItem: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let displayPath: String
    let sourceLabel: String
    let sizeBytes: Int64
    let lastModified: Date?
    let fileExtension: String
    let isArchive: Bool

    var ageDays: Int {
        guard let lastModified else { return 999 }
        return max(0, Calendar.current.dateComponents([.day], from: lastModified, to: Date()).day ?? 0)
    }

    var ageText: String {
        guard lastModified != nil else { return "未知" }
        let days = ageDays
        if days == 0 { return "今天" }
        if days < 60 { return "\(days) 天前" }
        return "\(days / 30) 个月前"
    }
}

/// Mole `installer` 的原生 Swift 拆解：只扫描下载/桌面/Homebrew 缓存等安装包常见位置，
/// 不递归扫描用户的文稿目录；压缩包默认不勾选，避免误删资料。
final class InstallerCleanupService {
    static let shared = InstallerCleanupService()
    private init() {}

    func scan() async -> [InstallerFileItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = ProtectedPaths.home
            let roots: [(path: String, label: String, depth: Int)] = [
                ("\(home)/Downloads", "下载", 0),
                ("\(home)/Desktop", "桌面", 0),
                ("\(home)/Library/Caches/Homebrew/downloads", "Homebrew 缓存", 2),
                ("\(home)/Library/Containers/com.apple.mail/Data/Library/Mail Downloads", "邮件附件", 1),
                ("\(home)/Library/Application Support/Telegram Desktop", "Telegram", 2),
                ("\(home)/Library/Application Support/Telegram Desktop/Downloads", "Telegram", 1)
            ]
            let installerExtensions: Set<String> = ["dmg", "pkg", "mpkg", "iso", "xip"]
            var results: [InstallerFileItem] = []
            var seen = Set<String>()

            for root in roots where fm.fileExists(atPath: root.path) {
                Self.walk(
                    directory: root.path,
                    sourceLabel: root.label,
                    depth: 0,
                    maxDepth: root.depth,
                    extensions: installerExtensions,
                    seen: &seen,
                    results: &results
                )
            }
            return results.sorted { $0.sizeBytes > $1.sizeBytes }
        }.value
    }

    private static func walk(
        directory: String,
        sourceLabel: String,
        depth: Int,
        maxDepth: Int,
        extensions: Set<String>,
        seen: inout Set<String>,
        results: inout [InstallerFileItem]
    ) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: directory) else { return }

        for entry in entries {
            if entry.hasPrefix(".") { continue }
            let full = (directory as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: full, isDirectory: &isDir) else { continue }

            if isDir.boolValue {
                if depth < maxDepth {
                    walk(
                        directory: full,
                        sourceLabel: sourceLabel,
                        depth: depth + 1,
                        maxDepth: maxDepth,
                        extensions: extensions,
                        seen: &seen,
                        results: &results
                    )
                }
                continue
            }

            let ext = (entry as NSString).pathExtension.lowercased()
            let attrs = try? fm.attributesOfItem(atPath: full)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            let isZip = ext == "zip"
            let zipLooksLikeInstaller = isZip && size >= 50 * 1024 * 1024
                && ["install", "setup", "mac", "osx", "app"].contains { entry.lowercased().contains($0) }

            guard (extensions.contains(ext) || zipLooksLikeInstaller) && size >= 5 * 1024 * 1024 else { continue }
            let normalized = URL(fileURLWithPath: full).standardizedFileURL.path
            guard seen.insert(normalized).inserted else { continue }

            results.append(InstallerFileItem(
                id: full,
                name: entry,
                path: full,
                displayPath: ProtectedPaths.displayPath(for: full),
                sourceLabel: sourceLabel,
                sizeBytes: size,
                lastModified: attrs?[.modificationDate] as? Date,
                fileExtension: ext,
                isArchive: isZip
            ))
        }
    }

    func delete(_ items: [InstallerFileItem], mode: CleanExecutionMode) -> ExecutionResult {
        let scanItems = items.map { item in
            ScanItem(
                id: item.path,
                name: item.name,
                path: item.path,
                displayPath: item.displayPath,
                sizeBytes: item.sizeBytes,
                category: .installers,
                tier: .review,
                reason: "安装包：\(item.sourceLabel)",
                impact: "已安装的软件不受影响；重装时可重新下载",
                regrows: "不会自动再生",
                lastModified: item.lastModified,
                ownerAppName: nil,
                ownerAppInstalled: nil,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        guard !scanItems.isEmpty else {
            return ExecutionResult(succeededCount: 0, skippedCount: 0, freedBytes: 0, trashedFolderPath: nil, skippedReasons: [], mode: mode)
        }
        return SafeTrashExecutor.shared.execute(
            items: scanItems,
            source: .manual,
            mode: mode,
            allowProtectedPaths: Set(scanItems.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        )
    }
}