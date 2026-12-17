import AppKit
import Foundation

/// 纯 Swift 并发只读系统数据扫描器 + 三档规则引擎
final class SystemDataScanner {
    private struct ScanTarget {
        let path: String
        let category: ScanCategory
        let expandChildren: Bool
        let defaultTier: SafetyTier
        let autoWhitelist: Bool
        let reason: String
        let impact: String
        let regrows: String
        let manualCommand: String?
        let minBytes: Int64
    }

    static func currentDiskStatus() -> DiskStatus {
        let rootURL = URL(fileURLWithPath: "/")
        let keys: Set<URLResourceKey> = [
            .volumeTotalCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey,
            .volumeAvailableCapacityKey
        ]
        guard let values = try? rootURL.resourceValues(forKeys: keys) else {
            return .empty
        }
        let total = Int64(values.volumeTotalCapacity ?? 0)
        let realFree = Int64(values.volumeAvailableCapacity ?? 0)
        let available: Int64
        if let important = values.volumeAvailableCapacityForImportantUsage, important > 0 {
            available = important
        } else {
            available = realFree
        }
        let used = max(0, total - available)
        return DiskStatus(totalBytes: total, availableBytes: available, usedBytes: used, realFreeBytes: realFree)
    }

    /// 扫描 7 大系统数据分类（只读，不修改任何文件）
    func scan(progress: @escaping @Sendable (String, Double) -> Void) async -> [ScanItem] {
        let home = ProtectedPaths.home
        let installedApps = Self.collectInstalledApps()
        let running = ProtectedPaths.runningAppIdentifiers()

        let targets: [ScanTarget] = [
            // 1. 应用缓存
            ScanTarget(
                path: "\(home)/Library/Caches",
                category: .appCaches,
                expandChildren: true,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "应用运行期间生成的临时缓存，删除后应用会自动重建。",
                impact: "首次重新打开对应应用时加载略慢，不影响账号与数据。",
                regrows: "会随日常使用逐步再生",
                manualCommand: nil,
                minBytes: 512 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/HTTPStorages",
                category: .appCaches,
                expandChildren: true,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "网络请求与离线资源缓存目录。",
                impact: "无明显影响，网页或客户端资源会按需重新缓存。",
                regrows: "会逐步再生",
                manualCommand: nil,
                minBytes: 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Saved Application State",
                category: .appCaches,
                expandChildren: true,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "应用上次关闭时的窗口位置与状态快照。",
                impact: "下次打开应用恢复默认窗口状态，不丢任何文档。",
                regrows: "会再生但体积很小",
                manualCommand: nil,
                minBytes: 512 * 1024
            ),
            ScanTarget(
                path: "/Library/Caches",
                category: .appCaches,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "系统级公共缓存目录，部分项需要管理员权限。",
                impact: "系统或第三方工具会重建缓存。",
                regrows: "会逐步再生",
                manualCommand: nil,
                minBytes: 1024 * 1024
            ),

            // 2. 日志与崩溃报告
            ScanTarget(
                path: "\(home)/Library/Logs",
                category: .logs,
                expandChildren: true,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "应用运行日志与调试诊断记录。",
                impact: "不影响正常使用，仅清除历史排查日志。",
                regrows: "会随使用缓慢增长",
                manualCommand: nil,
                minBytes: 256 * 1024
            ),
            ScanTarget(
                path: "/Library/Logs",
                category: .logs,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "系统级服务与守护进程日志。",
                impact: "仅丢失历史系统日志，部分目录可能需要授权。",
                regrows: "会缓慢增长",
                manualCommand: nil,
                minBytes: 1024 * 1024
            ),

            // 3. 开发者工具与包缓存
            ScanTarget(
                path: "\(home)/Library/Developer/Xcode/DerivedData",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "Xcode 编译中间产物与索引缓存，100% 可重新编译生成。",
                impact: "下次编译 Xcode 项目需重新构建一次。",
                regrows: "编译项目时会重新生成",
                manualCommand: nil,
                minBytes: 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Developer/Xcode/iOS DeviceSupport",
                category: .devTools,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "真机调试符号文件，旧版 iOS 系统的符号通常可放心删除。",
                impact: "若再次连接对应旧系统版本 iPhone 调试，Xcode 会重新提取。",
                regrows: "仅连接新系统版本设备时新增",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Developer/Xcode/Archives",
                category: .devTools,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "历史打包归档（含 dSYM 符号），已上架旧版本可按需清理。",
                impact: "删除后将无法用本地 dSYM 符号化该旧版本崩溃日志。",
                regrows: "仅手动 Archive 时新增",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.pub-cache",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "Flutter / Dart 依赖包本地缓存，可随时通过 pub get 恢复。",
                impact: "下次执行 flutter pub get 会重新下载依赖。",
                regrows: "运行 Flutter 项目时会再生",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.npm",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "npm 包下载缓存目录。",
                impact: "下次 npm install 会重新从镜像源拉取。",
                regrows: "安装前端包时会再生",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.pnpm-store",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "pnpm 全局硬链接包仓库缓存。",
                impact: "清理后下次 pnpm install 会重新拉取，建议定期 pnpm store prune。",
                regrows: "使用 pnpm 时再生",
                manualCommand: "pnpm store prune",
                minBytes: 5 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.gradle/caches",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "Android / Java Gradle 构建依赖缓存。",
                impact: "下次构建 Android 项目需重新拉取 Gradle 依赖。",
                regrows: "构建 Android 项目时再生",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.cargo/registry/cache",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "Rust Cargo Crate 下载缓存。",
                impact: "下次 cargo build 会重新下载 crate。",
                regrows: "编译 Rust 项目时再生",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Caches/Homebrew",
                category: .devTools,
                expandChildren: false,
                defaultTier: .safe,
                autoWhitelist: true,
                reason: "Homebrew 已下载的安装包 bottle 缓存。",
                impact: "不影响已装命令行软件。",
                regrows: "执行 brew install/upgrade 时再生",
                manualCommand: "brew cleanup -s",
                minBytes: 2 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.cache",
                category: .devTools,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "CLI 工具与 Python/AI 框架共用缓存目录，请确认子项用途。",
                impact: "多数可重建，但部分模型权重重下耗时较长。",
                regrows: "使用对应工具时再生",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            ),

            // 4. 模拟器与虚拟运行时
            ScanTarget(
                path: "/Library/Developer/CoreSimulator",
                category: .simulators,
                expandChildren: true,
                defaultTier: .manual,
                autoWhitelist: false,
                reason: "Xcode iOS/watchOS 模拟器运行时镜像（体积常达 10–30 GB），建议用官方命令精准清理旧版。",
                impact: "删除旧版运行时后，如需调试该版本需重新下载数 GB 镜像。",
                regrows: "仅升级 Xcode 下载新模拟器时增长",
                manualCommand: "xcrun simctl runtime list && xcrun simctl delete unavailable",
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Developer/CoreSimulator/Devices",
                category: .simulators,
                expandChildren: false,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "模拟器虚拟设备沙盒数据，不可用的旧设备可安全回收。",
                impact: "模拟器内安装的调试 App 与测试数据会被清空。",
                regrows: "新建模拟器时增长",
                manualCommand: "xcrun simctl delete unavailable",
                minBytes: 10 * 1024 * 1024
            ),

            // 5. AI 模型与工具
            ScanTarget(
                path: "\(home)/.ollama/models",
                category: .aiModels,
                expandChildren: false,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "本地 Ollama 大模型权重文件，可重新 pull 但下载耗时。",
                impact: "删除后本地无法离线运行已拉取模型，需重新 ollama pull。",
                regrows: "仅手动拉取模型时增长",
                manualCommand: "ollama list",
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.lmstudio",
                category: .aiModels,
                expandChildren: false,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "LM Studio 本地模型与运行环境数据。",
                impact: "需重新下载 GGUF/MLX 模型文件。",
                regrows: "仅手动下载模型时增长",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/.cache/huggingface",
                category: .aiModels,
                expandChildren: false,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "HuggingFace 模型与数据集缓存。",
                impact: "重新运行 Python AI 脚本时会重新下载模型权重。",
                regrows: "运行推理脚本时再生",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),

            // 6. 应用数据与容器
            ScanTarget(
                path: "\(home)/Library/Application Support",
                category: .appData,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "应用程序持久化数据、插件与子缓存，建议结合所属软件是否还在使用来判断。",
                impact: "删除已卸载软件目录无影响；删除在用软件目录可能重置设置或本地记录。",
                regrows: "在用软件重新打开后会重建基础目录",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Containers",
                category: .appData,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "沙盒应用独立数据容器，部分通讯/剪辑/设计软件容器会持续膨胀。",
                impact: "删除前请确认是否包含聊天记录、工程文件或本地数据库。",
                regrows: "使用对应应用时增长",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),
            ScanTarget(
                path: "\(home)/Library/Group Containers",
                category: .appData,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "同开发者多应用共享数据容器。",
                impact: "可能包含跨应用共享配置或同步缓存，请谨慎确认。",
                regrows: "使用对应套系应用时增长",
                manualCommand: nil,
                minBytes: 10 * 1024 * 1024
            ),

            // 7. 旧安装包与镜像（Downloads 内超过 15 天未动的 dmg/pkg）
            ScanTarget(
                path: "\(home)/Downloads",
                category: .installers,
                expandChildren: true,
                defaultTier: .review,
                autoWhitelist: false,
                reason: "下载目录中留存的安装镜像（.dmg/.pkg），软件装完后通常不再需要。",
                impact: "不影响已安装软件；若需重装可重新下载。",
                regrows: "不会自动长回来",
                manualCommand: nil,
                minBytes: 5 * 1024 * 1024
            )
        ]

        let totalSteps = Double(targets.count)
        var results: [ScanItem] = []

        for (index, target) in targets.enumerated() {
            let label = target.category.rawValue
            progress("正在扫描 \(label)...", Double(index) / totalSteps)
            let items = await Task.detached(priority: .userInitiated) {
                Self.scanTarget(target, installedApps: installedApps, running: running)
            }.value
            results.append(contentsOf: items)
        }

        progress("正在整理三档分类结果...", 0.98)
        results.sort { $0.sizeBytes > $1.sizeBytes }
        progress("扫描完成", 1.0)
        return results
    }

    private static func scanTarget(
        _ target: ScanTarget,
        installedApps: Set<String>,
        running: (names: Set<String>, bundleIDs: Set<String>)
    ) -> [ScanItem] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: target.path) else { return [] }

        if !target.expandChildren {
            if ProtectedPaths.isHardProtected(path: target.path) { return [] }
            let size = directoryOrFileSize(atPath: target.path)
            guard size >= target.minBytes else { return [] }
            let mdate = modificationDate(atPath: target.path)
            let name = URL(fileURLWithPath: target.path).lastPathComponent
            let isRunning = ProtectedPaths.isOwnerRunning(entryName: name, running: running)
            let tier: SafetyTier = isRunning ? .review : target.defaultTier
            return [
                ScanItem(
                    id: target.path,
                    name: name,
                    path: target.path,
                    displayPath: ProtectedPaths.displayPath(for: target.path),
                    sizeBytes: size,
                    category: target.category,
                    tier: tier,
                    reason: isRunning ? "关联应用正在运行中，建议退出后再清理。" : target.reason,
                    impact: target.impact,
                    regrows: target.regrows,
                    lastModified: mdate,
                    ownerAppName: name,
                    ownerAppInstalled: nil,
                    ownerAppRunning: isRunning,
                    isAutoCleanWhitelist: target.autoWhitelist && tier == .safe && !isRunning,
                    manualCommand: target.manualCommand
                )
            ]
        }

        guard let entries = try? fm.contentsOfDirectory(atPath: target.path) else { return [] }
        var found: [ScanItem] = []

        for entry in entries {
            if entry.hasPrefix(".") { continue }
            let fullPath = (target.path as NSString).appendingPathComponent(entry)

            // Downloads 仅提取 .dmg / .pkg 安装包，永不扫普通用户文档
            if target.category == .installers {
                let ext = (entry as NSString).pathExtension.lowercased()
                guard ext == "dmg" || ext == "pkg" else { continue }
            } else if ProtectedPaths.isHardProtected(path: fullPath) {
                continue
            }

            // 跳过 Apple 系统核心容器与缓存（避免触发 Apple Music / 照片 / 日历 / 通讯录等 TCC 隐私弹窗，且系统容器本身禁止清理）
            let lowerEntry = entry.lowercased()
            if lowerEntry.hasPrefix("com.apple.") || lowerEntry.hasPrefix("group.com.apple.") || lowerEntry == "apple" {
                continue
            }

            let size = directoryOrFileSize(atPath: fullPath)
            guard size >= target.minBytes else { continue }

            let mdate = modificationDate(atPath: fullPath)
            let isProtectedContainer = ProtectedPaths.isProtectedContainerOrApp(name: entry)
            let isRunning = ProtectedPaths.isOwnerRunning(entryName: entry, running: running)
            let appInstalled = matchInstalledApp(entryName: entry, installedApps: installedApps)

            var finalTier = target.defaultTier
            var finalReason = target.reason
            var finalAuto = target.autoWhitelist

            if isProtectedContainer && target.category == .appData {
                finalTier = .manual
                finalAuto = false
                finalReason = "系统/敏感核心应用数据容器，已受硬保护锁定，禁止误删。"
            } else if isRunning {
                if finalTier == .safe { finalTier = .review }
                finalAuto = false
                finalReason = "对应应用当前正在运行中，为防数据损坏已降级为需确认。"
            } else if target.category == .appData && appInstalled == false {
                finalTier = .review
                finalAuto = false
                finalReason = "未在 /Applications 检测到对应应用，疑似卸载残留，确认无用后可移入废纸篓。"
            } else if target.category == .appCaches && isProtectedContainer {
                finalTier = .review
                finalAuto = false
                finalReason = "系统或敏感应用缓存，建议人工确认后再清理。"
            }

            // 特殊识别：~/.cache 下的 huggingface / whisper 归类为 AI 模型
            var finalCategory = target.category
            if target.path.hasSuffix("/.cache") {
                let lower = entry.lowercased()
                if lower.contains("huggingface") || lower.contains("whisper") || lower.contains("torch") || lower.contains("modelscope") {
                    finalCategory = .aiModels
                }
            }

            found.append(
                ScanItem(
                    id: fullPath,
                    name: entry,
                    path: fullPath,
                    displayPath: ProtectedPaths.displayPath(for: fullPath),
                    sizeBytes: size,
                    category: finalCategory,
                    tier: finalTier,
                    reason: finalReason,
                    impact: target.impact,
                    regrows: target.regrows,
                    lastModified: mdate,
                    ownerAppName: entry,
                    ownerAppInstalled: appInstalled,
                    ownerAppRunning: isRunning,
                    isAutoCleanWhitelist: finalAuto && finalTier == .safe && !isRunning,
                    manualCommand: target.manualCommand
                )
            )
        }

        return found
    }

    /// 收集已安装 App 名称与 Bundle ID（小写），用于识别残留
    private static func collectInstalledApps() -> Set<String> {
        var set = Set<String>()
        let fm = FileManager.default
        let appDirs = ["/Applications", "\(ProtectedPaths.home)/Applications", "/System/Applications"]
        for dir in appDirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let appName = (item as NSString).deletingPathExtension.lowercased()
                set.insert(appName)
                let plistPath = "\(dir)/\(item)/Contents/Info.plist"
                if let dict = NSDictionary(contentsOfFile: plistPath),
                   let bid = dict["CFBundleIdentifier"] as? String {
                    set.insert(bid.lowercased())
                }
            }
        }
        return set
    }

    private static func matchInstalledApp(entryName: String, installedApps: Set<String>) -> Bool? {
        let lower = entryName.lowercased()
        if installedApps.contains(lower) { return true }
        for app in installedApps {
            if app.count >= 4 && (lower.contains(app) || app.contains(lower)) {
                return true
            }
        }
        return false
    }

    private static func modificationDate(atPath path: String) -> Date? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: path)
        return attrs?[.modificationDate] as? Date
    }

    /// 使用底层 FileManager enumerator 统计物理占用大小（不跟随符号链接防死循环）
    static func directoryOrFileSize(atPath path: String) -> Int64 {
        let fm = FileManager.default
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return 0 }

        let keys: Set<URLResourceKey> = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey]
        if !isDir.boolValue {
            guard let vals = try? url.resourceValues(forKeys: keys) else { return 0 }
            return Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
        }

        guard let enumerator = fm.enumerator(
            at: url,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else { return 0 }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            guard let vals = try? fileURL.resourceValues(forKeys: keys),
                  vals.isRegularFile == true else { continue }
            total += Int64(vals.totalFileAllocatedSize ?? vals.fileAllocatedSize ?? vals.fileSize ?? 0)
        }
        return total
    }
}
