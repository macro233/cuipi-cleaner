import Foundation

struct MaintenanceTask: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let userScript: String?
    let adminScript: String?
    let timeout: TimeInterval
    let isRecommended: Bool
    let sideEffect: String?

    var requiresAdmin: Bool { adminScript != nil }
}

struct MaintenanceRun: Identifiable {
    let id = UUID()
    let taskID: String
    let title: String
    let success: Bool
    let message: String
    let elapsed: TimeInterval
}

/// Mole `optimize` 的原生 Swift 拆解：系统维护任务均为 macOS 自带命令，
/// Intel 与 Apple Silicon 通用；需要管理员权限的任务统一走系统授权弹窗。
final class SystemMaintenanceService {
    static let shared = SystemMaintenanceService()
    private init() {}

    private static let qlmanage = ShellRunner.findExecutable("qlmanage") ?? "/usr/bin/qlmanage"
    private static let dscacheutil = ShellRunner.findExecutable("dscacheutil") ?? "/usr/bin/dscacheutil"
    private static let atsutil = ShellRunner.findExecutable("atsutil") ?? "/usr/bin/atsutil"
    private static let diskutil = ShellRunner.findExecutable("diskutil") ?? "/usr/sbin/diskutil"
    private static let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

    var catalog: [MaintenanceTask] {
        var tasks: [MaintenanceTask] = [
            MaintenanceTask(
                id: "dns",
                title: "刷新 DNS 缓存",
                detail: "清空系统 DNS 解析缓存并重启 mDNSResponder，解决域名解析异常。",
                icon: "network",
                userScript: nil,
                adminScript: "\(Self.dscacheutil) -flushcache; /usr/bin/killall -HUP mDNSResponder",
                timeout: 30,
                isRecommended: true,
                sideEffect: nil
            ),
            MaintenanceTask(
                id: "quicklook",
                title: "刷新 QuickLook 缩略图",
                detail: "重建快速预览缩略图缓存，修复文件图标/预览不更新。",
                icon: "eye",
                userScript: "\(Self.qlmanage) -r cache; \(Self.qlmanage) -r",
                adminScript: nil,
                timeout: 60,
                isRecommended: true,
                sideEffect: nil
            ),
            MaintenanceTask(
                id: "icons",
                title: "重建图标缓存",
                detail: "清理系统图标缓存并重启 Dock，修复应用图标显示错乱。",
                icon: "app.dashed",
                userScript: nil,
                adminScript: "/bin/rm -rf /Library/Caches/com.apple.iconservices.store; /usr/bin/killall Dock",
                timeout: 60,
                isRecommended: false,
                sideEffect: "Dock 会短暂消失并自动重启"
            ),
            MaintenanceTask(
                id: "launchservices",
                title: "重建 LaunchServices 数据库",
                detail: "重新登记应用与文件类型关联，修复「打开方式」重复或失效。",
                icon: "square.grid.2x2",
                userScript: "\(Self.lsregister) -kill -r -domain local -domain system -domain user",
                adminScript: nil,
                timeout: 180,
                isRecommended: false,
                sideEffect: "重建期间可能短暂无响应"
            )
        ]

        if FileManager.default.isExecutableFile(atPath: Self.atsutil) {
            tasks.append(MaintenanceTask(
                id: "fonts",
                title: "重建字体缓存",
                detail: "清理用户与系统字体缓存，修复字体缺失或渲染异常。",
                icon: "textformat",
                userScript: "\(Self.atsutil) databases -removeUser; \(Self.atsutil) server -shutdown",
                adminScript: "\(Self.atsutil) databases -remove; \(Self.atsutil) server -shutdown",
                timeout: 90,
                isRecommended: false,
                sideEffect: nil
            ))
        }

        if let brew = ShellRunner.findExecutable("brew") {
            tasks.append(MaintenanceTask(
                id: "brew",
                title: "Homebrew 清理旧版本与缓存",
                detail: "执行 brew cleanup -s，移除旧版本软件包与下载缓存。",
                icon: "shippingbox",
                userScript: "\(ShellRunner.shellQuote(brew)) cleanup -s",
                adminScript: nil,
                timeout: 180,
                isRecommended: true,
                sideEffect: nil
            ))
        }

        if FileManager.default.isExecutableFile(atPath: Self.diskutil) {
            tasks.append(MaintenanceTask(
                id: "diskverify",
                title: "验证启动磁盘",
                detail: "只读检查 APFS 卷结构，不会修改任何数据，耗时约 1–3 分钟。",
                icon: "externaldrive.badge.checkmark",
                userScript: "\(Self.diskutil) verifyVolume /",
                adminScript: nil,
                timeout: 300,
                isRecommended: false,
                sideEffect: nil
            ))
        }

        return tasks
    }

    func run(_ task: MaintenanceTask) async -> MaintenanceRun {
        await Task.detached(priority: .userInitiated) {
            let started = Date()
            var messages: [String] = []
            var success = true

            if let script = task.userScript {
                let result = ShellRunner.run("/bin/sh", ["-c", script], timeout: task.timeout)
                let ok = Self.isBenignSuccess(result) || result.succeeded
                success = success && ok
                messages.append("\(ok ? "✓" : "✗") \(result.summary)")
            }

            if let script = task.adminScript {
                let before = ProtectedPaths.hasFullDiskAccess
                let result = ShellRunner.runAdminShell(script, timeout: task.timeout)
                let ok = Self.isBenignSuccess(result) || result.succeeded
                success = success && ok
                messages.append("\(ok ? "✓" : "✗") \(result.summary)")
                if !ok && !before {
                    messages.append("提示：可开启完全磁盘访问权限后重试")
                }
            }

            return MaintenanceRun(
                taskID: task.id,
                title: task.title,
                success: success,
                message: messages.joined(separator: "\n"),
                elapsed: Date().timeIntervalSince(started)
            )
        }.value
    }

    private static func isBenignSuccess(_ result: ShellResult) -> Bool {
        let lower = result.output.lowercased()
        return lower.contains("no matching processes")
            || lower.contains("no such process")
            || lower.contains("not running")
            || lower.contains("could not find specified service")
    }
}