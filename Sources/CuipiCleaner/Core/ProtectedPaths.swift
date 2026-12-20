import AppKit
import Foundation

/// 硬保护名单：代码层绝对拦截，任何规则、快速清理、自动清除或未来 AI 均无权推翻
enum ProtectedPaths {
    static let home = FileManager.default.homeDirectoryForCurrentUser.path

    /// 绝对不可删除的前缀路径
    static let hardProtectedPrefixes: [String] = [
        "/System",
        "/usr",
        "/bin",
        "/sbin",
        "/etc",
        "/private/var/db",
        "/Applications",
        "\(home)/Library/Keychains",
        "\(home)/.ssh",
        "\(home)/.gnupg",
        "\(home)/.aws",
        "\(home)/.kube",
        "\(home)/Pictures/Photos Library.photoslibrary",
        "\(home)/Library/Mobile Documents",
        "\(home)/Library/Mail",
        "\(home)/Library/Messages",
        "\(home)/Library/Preferences",
        "\(home)/Library/Accounts",
        "\(home)/Library/Cookies",
        "\(home)/Library/Safari",
        "\(home)/Desktop",
        "\(home)/Documents",
        "\(home)/Pictures",
        "\(home)/Movies",
        "\(home)/Music"
    ]

    /// 关键容器/系统标识前缀（Apple 系统自带或云盘/密码管理器）
    static let protectedBundleKeywords: [String] = [
        "com.apple.",
        "group.com.apple.",
        "1password",
        "agilebits",
        "bitwarden",
        "keepass",
        "onedrive",
        "dropbox",
        "icloud",
        "wechat",
        "tencent.xinwechat"
    ]

    static func isHardProtected(path: String) -> Bool {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        if normalized == "/" || normalized == home || normalized == "\(home)/Library" {
            return true
        }
        // 允许 Downloads 下的旧安装包被展示为「需确认」，但禁止直接删除 Downloads 目录本身
        if normalized == "\(home)/Downloads" {
            return true
        }
        for prefix in hardProtectedPrefixes {
            if normalized == prefix || normalized.hasPrefix(prefix + "/") {
                return true
            }
        }
        return false
    }

    static func isProtectedContainerOrApp(name: String) -> Bool {
        let lower = name.lowercased()
        return protectedBundleKeywords.contains { lower.contains($0) }
    }

    /// 获取当前正在运行的应用名和 Bundle ID 集合（小写）
    static func runningAppIdentifiers() -> (names: Set<String>, bundleIDs: Set<String>) {
        var names = Set<String>()
        var bundleIDs = Set<String>()
        for app in NSWorkspace.shared.runningApplications {
            if let name = app.localizedName, !name.isEmpty {
                names.insert(name.lowercased())
            }
            if let bid = app.bundleIdentifier, !bid.isEmpty {
                bundleIDs.insert(bid.lowercased())
            }
        }
        return (names, bundleIDs)
    }

    static func isOwnerRunning(entryName: String, running: (names: Set<String>, bundleIDs: Set<String>)) -> Bool {
        let lower = entryName.lowercased()
        if running.bundleIDs.contains(lower) || running.names.contains(lower) {
            return true
        }
        for bid in running.bundleIDs where lower == bid || lower.hasPrefix(bid + ".") {
            return true
        }
        return false
    }

    static func displayPath(for path: String) -> String {
        if path.hasPrefix(home) {
            return "~" + path.dropFirst(home.count)
        }
        return path
    }

    /// macOS 14+ 的 App 本体修改（卸载、覆盖安装）需要「App 管理」授权
    static func openAppManagementSettings() {
        openPrivacyPane("x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")
    }

    /// 清理其他应用缓存、容器、浏览器数据需要「完全磁盘访问权限」
    static func openFullDiskAccessSettings() {
        openPrivacyPane("x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
    }

    private static func openPrivacyPane(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }

    /// 通过真实打开 TCC 数据库判断是否已获得完全磁盘访问权限（不弹窗、不改动文件）
    static var hasFullDiskAccess: Bool {
        let path = "\(home)/Library/Application Support/com.apple.TCC/TCC.db"
        guard let handle = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? handle.close() }
        return (try? handle.read(upToCount: 1)) != nil
    }

    static func parentDirectoryWritable(for path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        return FileManager.default.isWritableFile(atPath: parent)
    }

    private static let exactProtected: Set<String> = [
        "/", "/Applications", "/Library", "/System", "/Users", "/Volumes",
        "/private", "/private/var", "/usr", "/bin", "/sbin", "/etc",
        "\(home)", "\(home)/Library", "\(home)/Library/Caches",
        "\(home)/Library/Application Support", "\(home)/Library/Containers",
        "\(home)/Library/Group Containers", "\(home)/Library/Logs",
        "\(home)/Library/Preferences", "\(home)/Downloads", "\(home)/Desktop",
        "\(home)/Documents", "\(home)/Pictures", "\(home)/Movies", "\(home)/Music",
        "\(home)/.Trash"
    ]

    /// 关键目录本身（如家目录、~/Library、~/Downloads），只禁止删除目录本身，不禁止其子项
    static func isCriticalDirectory(_ path: String) -> Bool {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return exactProtected.contains(normalized)
    }

    /// 允许删除的精确路径校验：拒绝根目录、家目录以及受保护目录本身
    static func isUnsafeDeletionTarget(_ path: String) -> Bool {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return exactProtected.contains(normalized) || isHardProtected(path: normalized)
    }

    static func isFDASensitive(path: String) -> Bool {
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return normalized.hasPrefix("\(home)/Library/")
            || normalized.hasPrefix("/Library/")
    }
}
