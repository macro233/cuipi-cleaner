import Darwin
import Foundation

// MARK: - 孤立残留（Orphaned Files）

struct OrphanedFileItem: Identifiable, Hashable {
    let id: String // path
    let name: String
    let path: String
    let displayPath: String
    let categoryLabel: String
    let sizeBytes: Int64
    let lastModified: Date?
}

// MARK: - 架构瘦身（Lipo Thinning）

struct ThinnableBinaryInfo: Identifiable, Hashable {
    let id: String // path
    let path: String
    let sizeBytes: Int64
    let estimatedReclaimBytes: Int64
    let archs: [String]
}

struct ThinnableAppItem: Identifiable, Hashable {
    let id: String // app path
    let appName: String
    let appPath: String
    let version: String
    let totalSizeBytes: Int64
    let reclaimableBytes: Int64
    let keepArch: String
    let stripArch: String
    let binaries: [ThinnableBinaryInfo]
    let isRunning: Bool
}

// MARK: - 语言瘦身（Unused Localizations）

struct AppLocalizationItem: Identifiable, Hashable {
    let id: String // app path
    let appName: String
    let appPath: String
    let version: String
    let unusedPaths: [String]
    let unusedCodes: [String]
    let reclaimableBytes: Int64
}

/// 纯 Swift 原创梨清理（Pearcleaner）三大核心功能引擎：
/// 1. 孤立残留文件扫描（已卸载应用遗留）
/// 2. 通用二进制架构瘦身（Lipo Thinning）
/// 3. 多语言包瘦身（Unused .lproj）
final class PearcleanerToolsService {
    static let shared = PearcleanerToolsService()
    private init() {}

    /// 动态检测当前 Mac 原生架构：Apple Silicon 保留 arm64，Intel 保留 x86_64
    static var nativeArchInfo: (keep: String, strip: String, displayLabel: String) {
        var arm64Flag: Int32 = 0
        var size = MemoryLayout<Int32>.size
        let res = sysctlbyname("hw.optional.arm64", &arm64Flag, &size, nil, 0)
        if res == 0 && arm64Flag == 1 {
            return ("arm64", "x86_64", "Apple Silicon (保留 arm64，移除 x86_64)")
        }
        return ("x86_64", "arm64", "Intel x86_64 (保留 x86_64，移除 arm64)")
    }

    // MARK: - 1. 孤立残留文件扫描

    func scanOrphanedFiles(installedApps: [InstalledAppInfo]) async -> [OrphanedFileItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let home = ProtectedPaths.home
            let running = ProtectedPaths.runningAppIdentifiers()

            // 收集所有已安装（含系统应用）的识别关键词
            var knownBundleIDs = Set<String>()
            var knownNames = Set<String>()

            func register(appPath: String) {
                let entry = (appPath as NSString).lastPathComponent
                let fileName = (entry as NSString).deletingPathExtension.lowercased()
                if fileName.count >= 2 {
                    knownNames.insert(fileName)
                    knownNames.insert(fileName.replacingOccurrences(of: " ", with: ""))
                }
                let plistPath = "\(appPath)/Contents/Info.plist"
                if let dict = NSDictionary(contentsOfFile: plistPath) {
                    if let bid = dict["CFBundleIdentifier"] as? String, !bid.isEmpty {
                        let lower = bid.lowercased()
                        knownBundleIDs.insert(lower)
                        let parts = lower.split(separator: ".").map(String.init)
                        if let last = parts.last, last.count >= 4 {
                            knownNames.insert(last)
                        }
                        if parts.count >= 2 {
                            knownBundleIDs.insert("\(parts[0]).\(parts[1])")
                        }
                    }
                    if let bname = dict["CFBundleName"] as? String, bname.count >= 2 {
                        let lower = bname.lowercased()
                        knownNames.insert(lower)
                        knownNames.insert(lower.replacingOccurrences(of: " ", with: ""))
                    }
                    if let dname = dict["CFBundleDisplayName"] as? String, dname.count >= 2 {
                        let lower = dname.lowercased()
                        knownNames.insert(lower)
                        knownNames.insert(lower.replacingOccurrences(of: " ", with: ""))
                    }
                    if let exec = dict["CFBundleExecutable"] as? String, exec.count >= 3 {
                        knownNames.insert(exec.lowercased())
                    }
                }
            }

            for app in installedApps {
                register(appPath: app.path)
            }
            for sysDir in ["/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices"] {
                guard let entries = try? fm.contentsOfDirectory(atPath: sysDir) else { continue }
                for e in entries where e.hasSuffix(".app") {
                    register(appPath: "\(sysDir)/\(e)")
                }
            }
            for rn in running.names { knownNames.insert(rn) }
            for rb in running.bundleIDs { knownBundleIDs.insert(rb) }

            // 常见系统/非独立应用数据目录白名单，避免误报
            let safeGenericFolders: Set<String> = [
                "apple", "com.apple", "google", "mozilla", "adobe", "microsoft",
                "crashreporter", "cloudkit", "knowledge", "addressbook", "syncservices",
                "mobile sync", "mobilesync", "callhistorydb", "dock", "spotlight",
                "homeenergyd", "icdd", "familycircle", "diagnosticreports",
                "coredata", "cef", "audio", "fonts", "quick look", "cuipicleaner",
                "com.cuipi.cleaner", "homebrew", "pip", "npm", "cargo", "go-build",
                "org.sparkle-project", "node-gyp", "typescript", "cocoapods", "swiftpm",
                "jetbra", "jetbrains", "python", "ruby", "git", "ssh", "gnupg",
                "diskimages", "locationaccessstored", "transparencyd", "bird",
                "sharedfilelist", "assistant", "accounts", "identityservices"
            ]

            let scanRoots: [(String, String)] = [
                ("\(home)/Library/Application Support", "应用支持数据"),
                ("\(home)/Library/Caches", "应用缓存"),
                ("\(home)/Library/Containers", "沙盒容器"),
                ("\(home)/Library/Saved Application State", "窗口状态"),
                ("\(home)/Library/HTTPStorages", "网络缓存"),
                ("\(home)/Library/WebKit", "WebKit 缓存"),
                ("\(home)/Library/Logs", "运行日志"),
                ("\(home)/Library/LaunchAgents", "用户启动项"),
                ("\(home)/Library/Preferences", "偏好设置")
            ]

            var orphans: [OrphanedFileItem] = []

            for (root, label) in scanRoots {
                guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
                for entry in entries {
                    if entry.hasPrefix(".") { continue }
                    let lower = entry.lowercased()

                    // 跳过系统核心、云盘、密码管理器与安全目录
                    if lower.hasPrefix("com.apple.")
                        || lower.hasPrefix("group.com.apple.")
                        || lower.hasPrefix("apple")
                        || lower.hasPrefix("systemgroup.")
                        || lower.hasPrefix("mobile")
                        || ProtectedPaths.isProtectedContainerOrApp(name: lower) {
                        continue
                    }

                    // 去掉常见后缀用于比对
                    var stem = lower
                    for suffix in [".plist", ".savedstate", ".binarycookies", ".sfl2", ".sfl3", ".helper", ".agent"] {
                        if stem.hasSuffix(suffix) {
                            stem = String(stem.dropLast(suffix.count))
                        }
                    }

                    if safeGenericFolders.contains(stem) || safeGenericFolders.contains(where: { stem.hasPrefix($0 + ".") || stem == $0 }) {
                        continue
                    }

                    // 检查是否属于任一已安装应用
                    let belongsToInstalled = Self.belongsToAnyInstalled(
                        entryLower: stem,
                        knownBundleIDs: knownBundleIDs,
                        knownNames: knownNames
                    )
                    if belongsToInstalled { continue }

                    let full = (root as NSString).appendingPathComponent(entry)
                    let size = SystemDataScanner.directoryOrFileSize(atPath: full)
                    // 跳过极小的空 plist/空目录，减少噪音（>= 100 KB 或 LaunchAgent 始终展示）
                    if size < 100 * 1024 && !root.hasSuffix("/LaunchAgents") {
                        continue
                    }

                    let attrs = try? fm.attributesOfItem(atPath: full)
                    let modified = attrs?[.modificationDate] as? Date

                    orphans.append(OrphanedFileItem(
                        id: full,
                        name: entry,
                        path: full,
                        displayPath: ProtectedPaths.displayPath(for: full),
                        categoryLabel: label,
                        sizeBytes: size,
                        lastModified: modified
                    ))
                }
            }

            return orphans.sorted { $0.sizeBytes > $1.sizeBytes }
        }.value
    }

    private static func belongsToAnyInstalled(
        entryLower: String,
        knownBundleIDs: Set<String>,
        knownNames: Set<String>
    ) -> Bool {
        if knownBundleIDs.contains(entryLower) || knownNames.contains(entryLower) {
            return true
        }
        // 反向检查前缀/包含
        for bid in knownBundleIDs where bid.count >= 6 {
            if entryLower.hasPrefix(bid + ".") || entryLower.hasPrefix(bid + "-") || entryLower.contains(bid) {
                return true
            }
        }
        for name in knownNames where name.count >= 4 {
            if entryLower == name
                || entryLower.hasPrefix(name + ".")
                || entryLower.hasPrefix(name + "-")
                || entryLower.hasPrefix(name + " ")
                || entryLower.hasSuffix("." + name)
                || (name.count >= 5 && entryLower.contains(name)) {
                return true
            }
        }
        return false
    }

    func moveOrphansToTrash(_ items: [OrphanedFileItem]) -> ExecutionResult {
        let home = ProtectedPaths.home
        var allowProtectedPaths = Set<String>()
        for item in items {
            let norm = URL(fileURLWithPath: item.path).standardizedFileURL.path
            if norm.hasPrefix("\(home)/Library/Preferences/") {
                allowProtectedPaths.insert(norm)
            }
        }

        let scanItems = items.map { o in
            ScanItem(
                id: o.path,
                name: o.name,
                path: o.path,
                displayPath: o.displayPath,
                sizeBytes: o.sizeBytes,
                category: .appData,
                tier: .review,
                reason: "孤立残留（对应应用已卸载）",
                impact: "移入废纸篓，可随时还原",
                regrows: "不会再生",
                lastModified: o.lastModified,
                ownerAppName: nil,
                ownerAppInstalled: false,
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

    // MARK: - 2. 通用二进制架构瘦身（Lipo Thinning）

    func scanThinnableApps(installedApps: [InstalledAppInfo]) async -> [ThinnableAppItem] {
        await Task.detached(priority: .userInitiated) {
            let arch = Self.nativeArchInfo
            let fm = FileManager.default
            var results: [ThinnableAppItem] = []

            for app in installedApps {
                // 跳过系统应用与 Mac App Store 应用（避免破坏沙盒签名与自动更新）
                if app.isAppStoreApp || app.path.hasPrefix("/System") { continue }
                let macOSDir = "\(app.path)/Contents/MacOS"
                guard fm.fileExists(atPath: macOSDir) else { continue }

                var candidatePaths: [String] = []
                if let macEntries = try? fm.contentsOfDirectory(atPath: macOSDir) {
                    for e in macEntries {
                        candidatePaths.append("\(macOSDir)/\(e)")
                    }
                }

                // 扫描 Frameworks 中较大的通用动态库/主二进制（限定深度，避免过慢）
                let frameworksDir = "\(app.path)/Contents/Frameworks"
                if let fwEntries = try? fm.contentsOfDirectory(atPath: frameworksDir) {
                    for fw in fwEntries {
                        let fwPath = "\(frameworksDir)/\(fw)"
                        if fw.hasSuffix(".framework") {
                            let fwName = (fw as NSString).deletingPathExtension
                            let bin = "\(fwPath)/Versions/Current/\(fwName)"
                            if fm.fileExists(atPath: bin) {
                                candidatePaths.append(bin)
                            } else {
                                let alt = "\(fwPath)/\(fwName)"
                                if fm.fileExists(atPath: alt) {
                                    candidatePaths.append(alt)
                                }
                            }
                        } else if fw.hasSuffix(".dylib") {
                            candidatePaths.append(fwPath)
                        }
                    }
                }

                var thinnableBinaries: [ThinnableBinaryInfo] = []
                var seenReal = Set<String>()

                for path in candidatePaths {
                    let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
                    guard seenReal.insert(resolved).inserted else { continue }
                    guard let attrs = try? fm.attributesOfItem(atPath: resolved),
                          (attrs[.type] as? FileAttributeType) == .typeRegular,
                          let fSize = (attrs[.size] as? NSNumber)?.int64Value,
                          fSize >= 512 * 1024 else {
                        continue
                    }

                    guard let archs = Self.readArchs(at: resolved),
                          archs.contains(arch.keep),
                          archs.contains(arch.strip) else {
                        continue
                    }

                    let reclaim = Self.estimateStripBytes(at: resolved, stripArch: arch.strip, fallbackTotal: fSize, archCount: archs.count)
                    thinnableBinaries.append(ThinnableBinaryInfo(
                        id: resolved,
                        path: resolved,
                        sizeBytes: fSize,
                        estimatedReclaimBytes: reclaim,
                        archs: archs
                    ))
                }

                guard !thinnableBinaries.isEmpty else { continue }
                let totalReclaim = thinnableBinaries.reduce(0) { $0 + $1.estimatedReclaimBytes }
                results.append(ThinnableAppItem(
                    id: app.path,
                    appName: app.name,
                    appPath: app.path,
                    version: app.version,
                    totalSizeBytes: app.bundleSizeBytes,
                    reclaimableBytes: totalReclaim,
                    keepArch: arch.keep,
                    stripArch: arch.strip,
                    binaries: thinnableBinaries,
                    isRunning: app.isRunning
                ))
            }

            return results.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        }.value
    }

    private static func readArchs(at path: String) -> [String]? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        task.arguments = ["-archs", path]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return nil
        }
        guard task.terminationStatus == 0 else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        guard let out = String(data: data, encoding: .utf8) else { return nil }
        let archs = out.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ")
            .map(String.init)
        return archs.count >= 2 ? archs : nil
    }

    private static func estimateStripBytes(at path: String, stripArch: String, fallbackTotal: Int64, archCount: Int) -> Int64 {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
        task.arguments = ["-detailed_info", path]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return fallbackTotal / Int64(max(2, archCount))
        }
        if task.terminationStatus == 0,
           let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) {
            var inTarget = false
            for raw in out.split(separator: "\n") {
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("architecture ") {
                    inTarget = line.contains(stripArch)
                } else if inTarget && line.hasPrefix("size ") {
                    let numStr = line.dropFirst("size ".count).trimmingCharacters(in: .whitespaces)
                    if let sz = Int64(numStr), sz > 0 {
                        return sz
                    }
                }
            }
        }
        return fallbackTotal / Int64(max(2, archCount))
    }

    /// 执行真实 Lipo 瘦身 + Ad-hoc 重签，返回实际释放字节数与失败说明
    func thinApp(_ item: ThinnableAppItem) async -> (freedBytes: Int64, succeededCount: Int, errorMessage: String?) {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var freed: Int64 = 0
            var succeeded = 0
            var lastError: String? = nil

            for bin in item.binaries {
                let tmpPath = bin.path + ".cuipi_thin_tmp"
                try? fm.removeItem(atPath: tmpPath)

                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/lipo")
                task.arguments = ["-thin", item.keepArch, bin.path, "-output", tmpPath]
                let errPipe = Pipe()
                task.standardError = errPipe
                task.standardOutput = Pipe()
                do {
                    try task.run()
                    task.waitUntilExit()
                } catch {
                    lastError = error.localizedDescription
                    continue
                }

                guard task.terminationStatus == 0, fm.fileExists(atPath: tmpPath) else {
                    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
                    lastError = (errStr?.isEmpty == false) ? errStr : "lipo 执行失败（可能需要管理员权限）"
                    try? fm.removeItem(atPath: tmpPath)
                    continue
                }

                let origAttrs = try? fm.attributesOfItem(atPath: bin.path)
                let perms = origAttrs?[.posixPermissions]
                let newSize = (try? fm.attributesOfItem(atPath: tmpPath)[.size] as? NSNumber)?.int64Value ?? 0

                do {
                    let origURL = URL(fileURLWithPath: bin.path)
                    let tmpURL = URL(fileURLWithPath: tmpPath)
                    _ = try fm.replaceItemAt(origURL, withItemAt: tmpURL)
                    if let perms {
                        try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: bin.path)
                    }
                    freed += max(0, bin.sizeBytes - newSize)
                    succeeded += 1
                } catch {
                    try? fm.removeItem(atPath: tmpPath)
                    lastError = "替换二进制失败：\(error.localizedDescription)"
                }
            }

            if succeeded > 0 {
                // 对瘦身后的 .app 重新进行本地签名，防止 macOS Gatekeeper 报错无法打开
                let sign = Process()
                sign.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
                sign.arguments = ["--force", "--deep", "--sign", "-", item.appPath]
                sign.standardOutput = Pipe()
                sign.standardError = Pipe()
                try? sign.run()
                sign.waitUntilExit()
            }

            return (freed, succeeded, succeeded == 0 ? lastError : nil)
        }.value
    }

    // MARK: - 3. 多语言包瘦身（Unused Localizations）

    func scanUnusedLocalizations(installedApps: [InstalledAppInfo]) async -> [AppLocalizationItem] {
        await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            var keepCodes: Set<String> = [
                "base", "en", "en_us", "en-us", "en_gb", "en-gb",
                "zh-hans", "zh_cn", "zh-cn", "zh-hant", "zh_tw", "zh-tw", "zh-hk", "zh_hk"
            ]
            if let preferred = Locale.preferredLanguages.first?.lowercased() {
                keepCodes.insert(preferred)
                if let prefix = preferred.split(separator: "-").first {
                    keepCodes.insert(String(prefix))
                }
            }

            var results: [AppLocalizationItem] = []

            for app in installedApps {
                if app.isAppStoreApp || app.path.hasPrefix("/System") { continue }
                let resDir = "\(app.path)/Contents/Resources"
                guard let entries = try? fm.contentsOfDirectory(atPath: resDir) else { continue }

                var unusedPaths: [String] = []
                var unusedCodes: [String] = []
                var reclaim: Int64 = 0

                for entry in entries where entry.hasSuffix(".lproj") {
                    let code = (entry as NSString).deletingPathExtension
                    let lower = code.lowercased()
                    if keepCodes.contains(lower) { continue }
                    if lower.hasPrefix("zh") || lower.hasPrefix("en") { continue }

                    let full = "\(resDir)/\(entry)"
                    let sz = SystemDataScanner.directoryOrFileSize(atPath: full)
                    if sz > 0 {
                        unusedPaths.append(full)
                        unusedCodes.append(code)
                        reclaim += sz
                    }
                }

                if !unusedPaths.isEmpty && reclaim >= 256 * 1024 {
                    results.append(AppLocalizationItem(
                        id: app.path,
                        appName: app.name,
                        appPath: app.path,
                        version: app.version,
                        unusedPaths: unusedPaths,
                        unusedCodes: unusedCodes.sorted(),
                        reclaimableBytes: reclaim
                    ))
                }
            }

            return results.sorted { $0.reclaimableBytes > $1.reclaimableBytes }
        }.value
    }

    func removeUnusedLocalizations(for items: [AppLocalizationItem]) -> ExecutionResult {
        var allowProtected = Set<String>()
        var scanItems: [ScanItem] = []

        for item in items {
            let perSize = item.unusedPaths.isEmpty ? 0 : (item.reclaimableBytes / Int64(item.unusedPaths.count))
            for path in item.unusedPaths {
                let norm = URL(fileURLWithPath: path).standardizedFileURL.path
                allowProtected.insert(norm)
                scanItems.append(ScanItem(
                    id: path,
                    name: "\((path as NSString).lastPathComponent)（\(item.appName)）",
                    path: path,
                    displayPath: ProtectedPaths.displayPath(for: path),
                    sizeBytes: perSize,
                    category: .appData,
                    tier: .review,
                    reason: "移除 \(item.appName) 的冗余多语言包",
                    impact: "移入废纸篓可还原，保留简体中文/繁体中文/英文",
                    regrows: "应用更新后可能恢复",
                    lastModified: nil,
                    ownerAppName: nil,
                    ownerAppInstalled: true,
                    ownerAppRunning: false,
                    isAutoCleanWhitelist: false,
                    manualCommand: nil
                ))
            }
        }

        return SafeTrashExecutor.shared.execute(
            items: scanItems,
            source: .manual,
            mode: .trash,
            allowProtectedPaths: allowProtected
        )
    }
}
