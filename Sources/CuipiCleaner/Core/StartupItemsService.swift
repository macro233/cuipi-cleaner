import AppKit
import CoreServices
import Darwin
import Foundation

enum StartupSource: String, CaseIterable, Identifiable, Hashable {
    case userAgent = "用户启动代理"
    case systemAgent = "系统启动代理"
    case systemDaemon = "系统守护进程"
    case loginItem = "登录项"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .userAgent: return "person.crop.circle"
        case .systemAgent: return "gearshape.2"
        case .systemDaemon: return "server.rack"
        case .loginItem: return "arrow.right.to.line.compact"
        }
    }

    var launchctlDomain: String? {
        switch self {
        case .userAgent, .systemAgent: return "gui/\(getuid())"
        case .systemDaemon: return "system"
        case .loginItem: return nil
        }
    }
}

enum StartupLoadState: Hashable {
    case loaded
    case unloaded
    case disabled
    case orphaned
    case registered
    case unknown

    var label: String {
        switch self {
        case .loaded: return "已加载"
        case .unloaded: return "未加载"
        case .disabled: return "已停用"
        case .orphaned: return "失效·可清理"
        case .registered: return "已登记"
        case .unknown: return "状态未知"
        }
    }
}

struct StartupItemInfo: Identifiable, Hashable {
    let id: String
    let label: String
    let name: String
    let plistPath: String?
    let executablePath: String?
    let appBundlePath: String?
    let source: StartupSource
    let isApple: Bool
    let runAtLoad: Bool
    let keepAlive: Bool
    let state: StartupLoadState

    var isManageable: Bool {
        source != .loginItem && !isApple
    }

    var displayPath: String {
        ProtectedPaths.displayPath(for: plistPath ?? executablePath ?? "")
    }

    func with(state newState: StartupLoadState) -> StartupItemInfo {
        StartupItemInfo(
            id: id,
            label: label,
            name: name,
            plistPath: plistPath,
            executablePath: executablePath,
            appBundlePath: appBundlePath,
            source: source,
            isApple: isApple,
            runAtLoad: runAtLoad,
            keepAlive: keepAlive,
            state: newState
        )
    }
}

private struct LaunchctlResult {
    let code: Int32
    let output: String

    var succeeded: Bool { code == 0 }
}

/// 启动项扫描与管理：
/// 参考 MacAutorunsLite (MIT) 的 launchctl 状态判定思路，自行实现。
/// 1. 扫描 ~/Library/LaunchAgents、/Library/LaunchAgents、/Library/LaunchDaemons 与登录项；
/// 2. 用 `launchctl print` / `print-disabled` 判定加载与停用状态，可执行文件缺失则标记失效；
/// 3. 用户启动项直接开关；系统项按需通过系统授权弹窗执行 launchctl。
final class StartupItemsService {
    static let shared = StartupItemsService()
    private init() {}

    // MARK: - 扫描

    func scan() async -> [StartupItemInfo] {
        await Task.detached(priority: .userInitiated) {
            let home = ProtectedPaths.home
            let directories: [(String, StartupSource)] = [
                ("\(home)/Library/LaunchAgents", .userAgent),
                ("/Library/LaunchAgents", .systemAgent),
                ("/Library/LaunchDaemons", .systemDaemon)
            ]

            let disabledGUI = Self.disabledLabels(domain: "gui/\(getuid())")
            let disabledSystem = Self.disabledLabels(domain: "system")

            var items: [StartupItemInfo] = []
            for (dir, source) in directories {
                let entries = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
                for entry in entries where entry.hasSuffix(".plist") {
                    let path = (dir as NSString).appendingPathComponent(entry)
                    if let item = Self.makeLaunchdItem(
                        plistPath: path,
                        source: source,
                        disabledLabels: source == .systemDaemon ? disabledSystem : disabledGUI
                    ) {
                        items.append(item)
                    }
                }
            }
            items.append(contentsOf: Self.scanLoginItems())

            return items.sorted { lhs, rhs in
                if lhs.state != rhs.state {
                    return Self.stateOrder(lhs.state) < Self.stateOrder(rhs.state)
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        }.value
    }

    private static func stateOrder(_ state: StartupLoadState) -> Int {
        switch state {
        case .orphaned: return 0
        case .disabled: return 1
        case .loaded: return 2
        case .unloaded: return 3
        case .registered: return 4
        case .unknown: return 5
        }
    }

    private static func makeLaunchdItem(
        plistPath: String,
        source: StartupSource,
        disabledLabels: Set<String>
    ) -> StartupItemInfo? {
        guard let data = FileManager.default.contents(atPath: plistPath),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }

        let label = (dict["Label"] as? String)
            ?? ((plistPath as NSString).lastPathComponent as NSString).deletingPathExtension
        let arguments = dict["ProgramArguments"] as? [String] ?? []
        let executable = Self.normalizedExecutable(
            (dict["Program"] as? String) ?? arguments.first
        )
        let runAtLoad = (dict["RunAtLoad"] as? NSNumber)?.boolValue ?? false
        let keepAlive = dict["KeepAlive"] != nil
        let plistDisabled = (dict["Disabled"] as? NSNumber)?.boolValue ?? false
        let isDisabled = plistDisabled || disabledLabels.contains(label)
        let isInvalidPlist = dict["Label"] == nil && dict["Program"] == nil && arguments.isEmpty

        let execExists = executable.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let bundlePath = Self.containingAppBundle(of: executable)
        let isApple = label.lowercased().hasPrefix("com.apple.") || plistPath.hasPrefix("/System/")

        let state: StartupLoadState
        if isInvalidPlist || (executable != nil && !execExists) {
            state = .orphaned
        } else if isDisabled {
            state = .disabled
        } else if isApple {
            state = .unknown
        } else if let domain = source.launchctlDomain {
            state = Self.printState(domain: domain, label: label) == 0 ? .loaded : .unloaded
        } else {
            state = .unknown
        }

        let bundleName = bundlePath.flatMap { Bundle(url: URL(fileURLWithPath: $0)) }
        let name = (bundleName?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundleName?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? Self.friendlyName(fromLabel: label)

        return StartupItemInfo(
            id: plistPath,
            label: label,
            name: name,
            plistPath: plistPath,
            executablePath: executable,
            appBundlePath: bundlePath,
            source: source,
            isApple: isApple,
            runAtLoad: runAtLoad,
            keepAlive: keepAlive,
            state: state
        )
    }

    private static func scanLoginItems() -> [StartupItemInfo] {
        let listName = kLSSharedFileListSessionLoginItems.takeUnretainedValue()
        guard let list = LSSharedFileListCreate(nil, listName, nil)?.takeRetainedValue() else { return [] }
        var seed: UInt32 = 0
        guard let snapshot = LSSharedFileListCopySnapshot(list, &seed)?.takeRetainedValue() as? [LSSharedFileListItem] else {
            return []
        }

        var items: [StartupItemInfo] = []
        for entry in snapshot {
            var error: Unmanaged<CFError>?
            guard let cfURL = LSSharedFileListItemCopyResolvedURL(entry, 0, &error)?.takeRetainedValue() else { continue }
            let url = cfURL as URL
            guard !url.path.hasPrefix("/System/") else { continue }
            let path = url.path
            let bundle = Bundle(url: url)
            let name = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
                ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
                ?? url.deletingPathExtension().lastPathComponent
            let exists = FileManager.default.fileExists(atPath: path)
            let label = bundle?.bundleIdentifier ?? url.lastPathComponent
            items.append(StartupItemInfo(
                id: "login:\(path)",
                label: label,
                name: name,
                plistPath: nil,
                executablePath: path,
                appBundlePath: path.hasSuffix(".app") ? path : nil,
                source: .loginItem,
                isApple: label.lowercased().hasPrefix("com.apple."),
                runAtLoad: true,
                keepAlive: false,
                state: exists ? .registered : .orphaned
            ))
        }
        return items
    }

    private static func containingAppBundle(of executable: String?) -> String? {
        guard let executable else { return nil }
        var url = URL(fileURLWithPath: executable)
        while url.path != "/" && !url.path.isEmpty {
            if url.pathExtension.lowercased() == "app" { return url.path }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        return nil
    }

    private static func normalizedExecutable(_ raw: String?) -> String? {
        guard var value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }
        if value.count >= 2,
           (value.hasPrefix("'") && value.hasSuffix("'")) || (value.hasPrefix("\"") && value.hasSuffix("\"")) {
            value = String(value.dropFirst().dropLast())
        }
        return value
    }

    private static func friendlyName(fromLabel label: String) -> String {
        label.split(separator: ".").last.map(String.init) ?? label
    }

    // MARK: - 开关

    func setEnabled(_ item: StartupItemInfo, enabled: Bool) async -> (ok: Bool, message: String) {
        guard item.isManageable, let plistPath = item.plistPath,
              let domain = item.source.launchctlDomain else {
            return (false, "该启动项不支持开关")
        }

        let needsAdmin = item.source == .systemDaemon
        let target = "\(domain)/\(item.label)"

        func run(_ args: [String]) async -> LaunchctlResult {
            let result = await runLaunchctl(args, asAdmin: needsAdmin)
            if !result.succeeded && !needsAdmin && item.source == .systemAgent {
                return Self.runLaunchctlAsAdmin(args)
            }
            return result
        }

        if enabled {
            _ = await run(["enable", target])
            let bootstrap = await run(["bootstrap", domain, plistPath])
            if !bootstrap.succeeded && !Self.isBenignToggleFailure(bootstrap.output, enabling: true) {
                return (false, "启用失败：\(bootstrap.output)")
            }
        } else {
            let bootout = await run(["bootout", domain, plistPath])
            if !bootout.succeeded && !Self.isBenignToggleFailure(bootout.output, enabling: false) {
                // 个别 launchd 任务按路径 bootout 会报 I/O 错误，回退按服务名停用
                let retry = await run(["bootout", target])
                if !retry.succeeded && !Self.isBenignToggleFailure(retry.output, enabling: false) {
                    return (false, "停用失败：\(retry.output)")
                }
            }
            let disable = await run(["disable", target])
            if !disable.succeeded && !Self.isBenignToggleFailure(disable.output, enabling: false) {
                return (false, "停用失败：\(disable.output)")
            }
        }

        try? await Task.sleep(nanoseconds: 400_000_000)
        let confirmed = await refreshState(for: item)
        let desiredOK = enabled ? (confirmed != .disabled && confirmed != .orphaned) : confirmed == .disabled
        if desiredOK {
            return (true, enabled ? "已启用「\(item.name)」" : "已停用「\(item.name)」")
        }
        return (false, "已执行命令，但状态未确认，请刷新后查看")
    }

    func refreshState(for item: StartupItemInfo) async -> StartupLoadState {
        await Task.detached(priority: .userInitiated) {
            guard let domain = item.source.launchctlDomain else {
                return item.state
            }
            if let executable = item.executablePath, !FileManager.default.fileExists(atPath: executable) {
                return .orphaned
            }
            let disabled = Self.disabledLabels(domain: domain)
            if disabled.contains(item.label) { return .disabled }
            return Self.printState(domain: domain, label: item.label) == 0 ? .loaded : .unloaded
        }.value
    }

    // MARK: - 失效项清理

    /// 仅清理「可执行文件已不存在」的第三方用户启动代理，移入废纸篓可还原
    func trashOrphanUserAgents(_ items: [StartupItemInfo]) -> ExecutionResult {
        let targets = items.filter { $0.source == .userAgent && $0.state == .orphaned && !$0.isApple }
        guard !targets.isEmpty else {
            return ExecutionResult(succeededCount: 0, skippedCount: 0, freedBytes: 0, trashedFolderPath: nil, skippedReasons: [])
        }
        let scanItems = targets.compactMap { item -> ScanItem? in
            guard let plistPath = item.plistPath else { return nil }
            let size = SystemDataScanner.directoryOrFileSize(atPath: plistPath)
            return ScanItem(
                id: plistPath,
                name: "\(item.name)（失效启动项）",
                path: plistPath,
                displayPath: ProtectedPaths.displayPath(for: plistPath),
                sizeBytes: size,
                category: .appData,
                tier: .review,
                reason: "可执行文件已不存在，启动项残留",
                impact: "移入废纸篓，可随时还原",
                regrows: "不会再生",
                lastModified: nil,
                ownerAppName: nil,
                ownerAppInstalled: true,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        return SafeTrashExecutor.shared.execute(items: scanItems, source: .manual)
    }

    // MARK: - launchctl 执行

    private func runLaunchctl(_ args: [String], asAdmin: Bool) async -> LaunchctlResult {
        if asAdmin {
            return await Task.detached(priority: .userInitiated) { Self.runLaunchctlAsAdmin(args) }.value
        }
        return await Task.detached(priority: .userInitiated) { Self.runProcess("/bin/launchctl", args) }.value
    }

    private static func runLaunchctlAsAdmin(_ args: [String]) -> LaunchctlResult {
        let shellCommand = (["/bin/launchctl"] + args)
            .map { "'\($0.replacingOccurrences(of: "'", with: "'\\''"))'" }
            .joined(separator: " ")
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else {
            return LaunchctlResult(code: -1, output: "无法创建授权脚本")
        }
        let output = script.executeAndReturnError(&error)
        if let error {
            let message = (error[NSAppleScript.errorMessage] as? String) ?? "管理员授权被取消或失败"
            return LaunchctlResult(code: -1, output: message)
        }
        return LaunchctlResult(code: 0, output: output.stringValue ?? "")
    }

    private static func runProcess(_ executable: String, _ args: [String]) -> LaunchctlResult {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe

        do {
            try process.run()
        } catch {
            return LaunchctlResult(code: -1, output: error.localizedDescription)
        }

        let semaphore = DispatchSemaphore(value: 0)
        var data = Data()
        Thread.detachNewThread {
            data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
            semaphore.signal()
        }
        if semaphore.wait(timeout: .now() + 8) == .timedOut {
            process.terminate()
        }
        process.waitUntilExit()
        return LaunchctlResult(
            code: process.terminationStatus,
            output: String(data: data, encoding: .utf8) ?? ""
        )
    }

    private static func printState(domain: String, label: String) -> Int32 {
        runProcess("/bin/launchctl", ["print", "\(domain)/\(label)"]).code
    }

    private static func disabledLabels(domain: String) -> Set<String> {
        let result = runProcess("/bin/launchctl", ["print-disabled", domain])
        guard result.succeeded else { return [] }
        var labels = Set<String>()
        let pattern = #""([^"]+)"\s*=>\s*([^\s}]+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let text = result.output
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        regex.enumerateMatches(in: text, range: range) { match, _, _ in
            guard let match,
                  let labelRange = Range(match.range(at: 1), in: text),
                  let valueRange = Range(match.range(at: 2), in: text) else { return }
            let value = text[valueRange].lowercased()
            if value.hasPrefix("disabled") || value == "true" || value == "1" {
                labels.insert(String(text[labelRange]))
            }
        }
        return labels
    }

    private static func isBenignToggleFailure(_ output: String, enabling: Bool) -> Bool {
        let lower = output.lowercased()
        if enabling {
            return lower.contains("already loaded")
                || lower.contains("service is already")
                || lower.contains("already exists")
        }
        return lower.contains("could not find service")
            || lower.contains("no such process")
            || lower.contains("not currently loaded")
            || lower.contains("could not find specified service")
            || lower.contains("could not find domain")
    }
}