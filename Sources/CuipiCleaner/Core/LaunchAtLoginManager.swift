import Foundation
import ServiceManagement

/// 开机自启管理器：
/// 优先使用 LaunchAgent plist（对任意路径的 .app 均 100% 生效，不强制要求先拖进 /Applications），
/// 并在需要时同步清理旧状态。
final class LaunchAtLoginManager {
    static let shared = LaunchAtLoginManager()
    private let label = "com.cuipi.cleaner.autostart"

    private var plistURL: URL {
        let agentsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
        return agentsDir.appendingPathComponent("\(label).plist")
    }

    var isEnabled: Bool {
        FileManager.default.fileExists(atPath: plistURL.path)
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        if !enabled {
            try? fm.removeItem(at: plistURL)
            if #available(macOS 13.0, *) {
                try? SMAppService.mainApp.unregister()
            }
            return (true, "已关闭开机自启")
        }

        let execPath = Bundle.main.executablePath ?? ProcessInfo.processInfo.arguments.first ?? ""
        guard !execPath.isEmpty else {
            return (false, "无法获取当前程序路径")
        }

        let agentsDir = plistURL.deletingLastPathComponent()
        try? fm.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [execPath],
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]

        do {
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: plistURL, options: .atomic)
            return (true, "已开启开机自启")
        } catch {
            return (false, "写入开机自启配置失败：\(error.localizedDescription)")
        }
    }
}
