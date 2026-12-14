import Foundation
@preconcurrency import UserNotifications

/// 低磁盘空间自动清除守护（默认 < 50 GB 触发，+10 GB 恢复缓冲，6 小时冷却）
/// 硬安全边界：后台仅允许碰 `isAutoCleanWhitelist == true`（100% 可重建缓存白名单）
@MainActor
final class AutoCleanDaemon: ObservableObject {
    @Published var config: AutoCleanConfig {
        didSet { saveConfig() }
    }

    private var timer: Timer?
    private let configURL: URL
    var onAutoCleanCompleted: ((ExecutionResult, DiskStatus) -> Void)?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("autoclean_config.json")

        if let data = try? Data(contentsOf: configURL),
           let decoded = try? JSONDecoder().decode(AutoCleanConfig.self, from: data) {
            config = decoded
        } else {
            config = AutoCleanConfig()
        }
    }

    func startMonitoringIfEnabled() {
        stopMonitoring()
        guard config.enabled else { return }
        let interval = max(5.0, config.checkIntervalMinutes) * 60.0
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.evaluateAndRun(manualForce: false)
            }
        }
    }

    func stopMonitoring() {
        timer?.invalidate()
        timer = nil
    }

    /// 评估当前可用空间并在满足条件时执行自动清除（manualForce = true 用于用户点击「立即试检」）
    func evaluateAndRun(manualForce: Bool, cachedItems: [ScanItem]? = nil) async -> String {
        let disk = SystemDataScanner.currentDiskStatus()
        let availGB = disk.availableGB

        if availGB >= config.thresholdGB {
            let msg = String(format: "当前可用 %.1f GB ≥ 阈值 %.0f GB，无需触发", availGB, config.thresholdGB)
            if manualForce {
                config.lastActionSummary = msg
            }
            return msg
        }

        if !manualForce, let last = config.lastTriggeredAt {
            let elapsedHours = Date().timeIntervalSince(last) / 3600.0
            if elapsedHours < config.cooldownHours {
                let remain = config.cooldownHours - elapsedHours
                return String(format: "处于冷却期（剩余 %.1f 小时），跳过自动清理", remain)
            }
        }

        // 获取最新白名单可重建缓存
        let items: [ScanItem]
        if let cachedItems, !cachedItems.isEmpty {
            items = cachedItems
        } else {
            let scanner = SystemDataScanner()
            items = await scanner.scan { _, _ in }
        }

        // 只允许碰 100% 可重建缓存白名单
        let whitelist = items
            .filter { $0.isAutoCleanWhitelist && $0.isSelectable }
            .sorted { $0.sizeBytes > $1.sizeBytes }

        guard !whitelist.isEmpty else {
            let msg = String(format: "可用仅 %.1f GB，但已无可自动清理的纯安全缓存，请使用「快速腾空间」手动筛查大项", availGB)
            config.lastTriggeredAt = Date()
            config.lastActionSummary = msg
            sendNotification(title: "脆皮清理：磁盘空间不足", body: msg)
            return msg
        }

        // 计算需要释放的目标量：恢复到 threshold + buffer（如 50 + 10 = 60 GB）
        let targetRecoveryGB = max(1.0, (config.thresholdGB + config.bufferGB) - availGB)
        let targetBytes = Int64(targetRecoveryGB * 1_073_741_824.0)

        var chosen: [ScanItem] = []
        var acc: Int64 = 0
        for item in whitelist {
            chosen.append(item)
            acc += item.sizeBytes
            if acc >= targetBytes { break }
        }

        let directPurge = (config.mode == .autoPurgeRebuildable)
        let result = await Task.detached(priority: .utility) {
            SafeTrashExecutor.shared.execute(
                items: chosen,
                source: .autoGuard,
                directPurgeRebuildable: directPurge
            )
        }.value

        let newDisk = SystemDataScanner.currentDiskStatus()
        let freedStr = ByteFormat.gbString(result.freedBytes)
        let summary: String
        if directPurge {
            summary = String(format: "已自动释放 %@ 可重建缓存（%d 项），当前可用 %.1f GB", freedStr, result.succeededCount, newDisk.availableGB)
        } else {
            summary = String(format: "已将 %@ 安全缓存移入废纸篓（%d 项），清空废纸篓即可释放空间", freedStr, result.succeededCount)
        }

        config.lastTriggeredAt = Date()
        config.lastActionSummary = summary
        sendNotification(title: "脆皮清理自动守护已执行", body: summary)
        onAutoCleanCompleted?(result, newDisk)
        return summary
    }

    private func saveConfig() {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    private func sendNotification(title: String, body: String) {
        // 仅在作为 .app Bundle 运行时发送系统通知，避免命令行直接运行时异常
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
            center.add(request)
        }
    }
}
