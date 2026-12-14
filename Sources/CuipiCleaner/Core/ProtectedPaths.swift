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
}
