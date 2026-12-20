import AppKit
import Combine
import Foundation
import SwiftUI

enum MainTab: String, CaseIterable, Identifiable {
    case overview = "总览"
    case systemData = "系统数据"
    case tools = "深度清理"
    case uninstaller = "应用卸载"
    case startupItems = "启动项"
    case media = "截图大图"
    case updater = "软件更新"
    case ipaPush = "IPA 推送"
    case autoGuard = "自动守护"
    case audit = "清理记录"
    case settings = "设置"

    var id: String { rawValue }
}

struct CleanReport: Identifiable {
    let id = UUID()
    let title: String
    let succeededCount: Int
    let freedBytes: Int64
    let trashedBytes: Int64
    let failures: [ExecutionFailure]
    let mode: CleanExecutionMode
    let trashedFolderPath: String?

    var needsFullDiskAccess: Bool { failures.contains { $0.needsFullDiskAccess } }
    var needsAdmin: Bool { failures.contains { $0.needsAdmin } }
}

@MainActor
final class AppState: ObservableObject {
    @Published var isDarkTheme: Bool {
        didSet {
            UserDefaults.standard.set(isDarkTheme, forKey: "cuipi.theme.isDark")
            NSApp.appearance = NSAppearance(named: isDarkTheme ? .darkAqua : .aqua)
        }
    }

    @Published var cleanExecutionMode: CleanExecutionMode {
        didSet {
            UserDefaults.standard.set(cleanExecutionMode.rawValue, forKey: "cuipi.clean.executionMode")
        }
    }

    @Published var cleanReport: CleanReport?

    @Published var launchAtLogin: Bool = LaunchAtLoginManager.shared.isEnabled
    @Published var aiConfig: AIConfig = AIAdvisorService.shared.loadConfig() {
        didSet { AIAdvisorService.shared.saveConfig(aiConfig) }
    }
    @Published var aiJudgments: [String: AIJudgment] = [:]
    @Published var isAnalyzingAI: Bool = false
    @Published var aiStatusText: String = ""
    @Published var aiCacheCount: Int = AIAdvisorService.shared.cacheCount()

    @Published var selectedTab: MainTab = .overview
    @Published var diskStatus: DiskStatus = SystemDataScanner.currentDiskStatus()
    @Published var items: [ScanItem] = []
    @Published var snapshots: [ScanSnapshot] = []
    @Published var auditRecords: [AuditRecord] = []

    @Published var isScanning: Bool = false
    @Published var scanStatusText: String = "点击「重新扫描」盘点系统数据"
    @Published var scanProgress: Double = 0.0
    @Published var lastScannedAt: Date? = nil

    // 左侧控制卡片筛选状态
    @Published var searchText: String = ""
    @Published var selectedCategory: ScanCategory? = nil
    @Published var selectedTier: SafetyTier? = nil
    @Published var selectedItemIDs: Set<String> = []

    // 快速腾空间目标（20 / 50 / 100 GB）
    @Published var quickTargetGB: Double = 50.0
    @Published var activeQuickPlan: QuickCleanPlan? = nil
    @Published var showQuickCleanSheet: Bool = false

    // 执行反馈 Toast
    @Published var toastMessage: String? = nil
    @Published var isExecutingClean: Bool = false

    var autoDaemon = AutoCleanDaemon()
    let systemMonitor = SystemMonitorService()
    private let scanner = SystemDataScanner()
    private var cancellables = Set<AnyCancellable>()
    private var lastDiskRefreshAt: Date = .distantPast

    init() {
        self.isDarkTheme = UserDefaults.standard.bool(forKey: "cuipi.theme.isDark")
        if let raw = UserDefaults.standard.string(forKey: "cuipi.clean.executionMode"),
           let saved = CleanExecutionMode(rawValue: raw) {
            self.cleanExecutionMode = saved
        } else {
            self.cleanExecutionMode = .permanent
        }
        snapshots = ScanSnapshotStore.shared.load()
        auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
        loadCachedScan()
        autoDaemon.objectWillChange
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)
        autoDaemon.onDiskStatusRefreshed = { [weak self] disk in
            self?.diskStatus = disk
        }
        autoDaemon.onAutoCleanCompleted = { [weak self] _, newDisk in
            guard let self else { return }
            self.diskStatus = newDisk
            self.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
            self.showToast("自动守护已执行：\(self.autoDaemon.config.lastActionSummary)")
        }
        systemMonitor.$metrics
            .sink { [weak self] _ in
                self?.refreshDiskStatus(force: false)
            }
            .store(in: &cancellables)
        autoDaemon.startMonitoringIfEnabled(triggerSoon: true)
    }

    func refreshDiskStatus(force: Bool = false) {
        let now = Date()
        if !force && now.timeIntervalSince(lastDiskRefreshAt) < 15.0 {
            return
        }
        lastDiskRefreshAt = now
        let latest = SystemDataScanner.currentDiskStatus()
        if abs(latest.availableGB - diskStatus.availableGB) >= 0.05
            || abs(latest.realFreeGB - diskStatus.realFreeGB) >= 0.05
            || diskStatus.totalBytes != latest.totalBytes {
            diskStatus = latest
        }
    }

    // MARK: - 统计聚合

    var totalScannedBytes: Int64 {
        items.reduce(0) { $0 + $1.sizeBytes }
    }

    var safeBytes: Int64 {
        items.filter { $0.tier == .safe }.reduce(0) { $0 + $1.sizeBytes }
    }

    var reviewBytes: Int64 {
        items.filter { $0.tier == .review }.reduce(0) { $0 + $1.sizeBytes }
    }

    var manualBytes: Int64 {
        items.filter { $0.tier == .manual }.reduce(0) { $0 + $1.sizeBytes }
    }

    var autoWhitelistBytes: Int64 {
        items.filter { $0.isAutoCleanWhitelist && $0.isSelectable }.reduce(0) { $0 + $1.sizeBytes }
    }

    var selectedTotalBytes: Int64 {
        items.filter { selectedItemIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    var aiRecommendedItems: [ScanItem] {
        items.filter { item in
            guard item.isSelectable, let j = aiJudgments[item.id] else { return false }
            return j.tier == .safe
        }
    }

    var aiRecommendedBytes: Int64 {
        aiRecommendedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    func selectAllAIRecommended() {
        for item in aiRecommendedItems {
            selectedItemIDs.insert(item.id)
        }
        selectedTab = .systemData
        showToast("已为你打勾 \(aiRecommendedItems.count) 项 AI 推荐可删文件（共 \(ByteFormat.gbString(aiRecommendedBytes))），确认后点移入废纸篓")
    }

    var filteredItems: [ScanItem] {
        items.filter { item in
            if let cat = selectedCategory, item.category != cat { return false }
            if let tier = selectedTier, item.tier != tier { return false }
            if !searchText.trimmingCharacters(in: .whitespaces).isEmpty {
                let q = searchText.lowercased()
                return item.name.lowercased().contains(q)
                    || item.displayPath.lowercased().contains(q)
                    || item.category.rawValue.lowercased().contains(q)
            }
            return true
        }
    }

    func categoryTotals() -> [(category: ScanCategory, bytes: Int64, count: Int)] {
        ScanCategory.allCases.compactMap { cat in
            let group = items.filter { $0.category == cat }
            let total = group.reduce(0) { $0 + $1.sizeBytes }
            return total > 0 ? (cat, total, group.count) : nil
        }
        .sorted { $0.bytes > $1.bytes }
    }

    // MARK: - 扫描与执行动作

    func startScan() {
        guard !isScanning else { return }
        isScanning = true
        scanProgress = 0.02
        scanStatusText = "正在初始化扫描引擎..."
        selectedItemIDs.removeAll()

        Task {
            let scanned = await scanner.scan { [weak self] text, progress in
                Task { @MainActor in
                    self?.scanStatusText = text
                    self?.scanProgress = progress
                }
            }
            let disk = SystemDataScanner.currentDiskStatus()
            let updatedSnapshots = ScanSnapshotStore.shared.append(items: scanned, disk: disk)

            self.items = scanned
            self.diskStatus = disk
            self.snapshots = updatedSnapshots
            self.lastScannedAt = Date()
            self.saveCachedScan(items: scanned, date: self.lastScannedAt!)
            self.isScanning = false
            self.scanProgress = 1.0
            self.scanStatusText = "共发现 \(scanned.count) 项，合计 \(ByteFormat.gbString(self.totalScannedBytes))"
        }
    }

    private struct CachedScanPayload: Codable {
        let scannedAt: Date
        let items: [ScanItem]
    }

    private var scanCacheURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("last_scan_cache.json")
    }

    private func loadCachedScan() {
        guard let data = try? Data(contentsOf: scanCacheURL),
              let payload = try? JSONDecoder().decode(CachedScanPayload.self, from: data) else {
            return
        }
        self.items = payload.items
        self.lastScannedAt = payload.scannedAt
        let rel = RelativeDateTimeFormatter()
        rel.locale = Locale(identifier: "zh_CN")
        let timeStr = rel.localizedString(for: payload.scannedAt, relativeTo: Date())
        self.scanStatusText = "已载入缓存（\(timeStr) · \(payload.items.count) 项）"
    }

    private func saveCachedScan(items: [ScanItem], date: Date) {
        let payload = CachedScanPayload(scannedAt: date, items: items)
        if let data = try? JSONEncoder().encode(payload) {
            try? data.write(to: scanCacheURL, options: .atomic)
        }
    }

    func selectAllSafe() {
        for item in filteredItems where item.tier == .safe && item.isSelectable {
            selectedItemIDs.insert(item.id)
        }
    }

    func clearSelection() {
        selectedItemIDs.removeAll()
    }

    func toggleSelection(for item: ScanItem) {
        guard item.isSelectable else { return }
        if selectedItemIDs.contains(item.id) {
            selectedItemIDs.remove(item.id)
        } else {
            selectedItemIDs.insert(item.id)
        }
    }

    func openQuickClean(targetGB: Double) {
        quickTargetGB = targetGB
        if items.isEmpty && !isScanning {
            Task {
                startScanAndOpenQuickClean(targetGB: targetGB)
            }
            return
        }
        activeQuickPlan = QuickCleanPlanner.buildPlan(targetGB: targetGB, from: items)
        showQuickCleanSheet = true
    }

    /// 直接针对当前全部「可安全清理」项弹出预览并一键移入废纸篓
    func openQuickCleanSafeOnly() {
        let safeGB = max(0.1, Double(safeBytes) / 1_073_741_824.0)
        let safeItems = items.filter { $0.tier == .safe && $0.isSelectable }
            .sorted { $0.sizeBytes > $1.sizeBytes }
        activeQuickPlan = QuickCleanPlan(
            targetGB: safeGB,
            targetBytes: safeBytes,
            autoSelectedItems: safeItems,
            suggestedReviewItems: []
        )
        showQuickCleanSheet = true
    }

    private func startScanAndOpenQuickClean(targetGB: Double) {
        isScanning = true
        scanProgress = 0.02
        scanStatusText = "正在为「快速腾出 \(Int(targetGB)) GB」扫描数据..."
        Task {
            let scanned = await scanner.scan { [weak self] text, progress in
                Task { @MainActor in
                    self?.scanStatusText = text
                    self?.scanProgress = progress
                }
            }
            let disk = SystemDataScanner.currentDiskStatus()
            self.items = scanned
            self.diskStatus = disk
            self.snapshots = ScanSnapshotStore.shared.append(items: scanned, disk: disk)
            self.isScanning = false
            self.activeQuickPlan = QuickCleanPlanner.buildPlan(targetGB: targetGB, from: scanned)
            self.showQuickCleanSheet = true
        }
    }

    func executeManualSelection() {
        let targets = items.filter { selectedItemIDs.contains($0.id) && $0.isSelectable }
        guard !targets.isEmpty else { return }
        executeClean(targets: targets, source: .manual, mode: cleanExecutionMode)
    }

    func executeClean(targets: [ScanItem], source: CleanTriggerSource, mode: CleanExecutionMode? = nil) {
        guard !targets.isEmpty, !isExecutingClean else { return }
        let executionMode = mode ?? cleanExecutionMode
        isExecutingClean = true
        let targetIDs = Set(targets.map(\.id))

        Task {
            let result = await Task.detached(priority: .userInitiated) {
                SafeTrashExecutor.shared.execute(items: targets, source: source, mode: executionMode)
            }.value

            let removed = Set(result.removedPaths)
            let removedItemIDs = Set(self.items
                .filter { removed.contains(URL(fileURLWithPath: $0.id).standardizedFileURL.path) }
                .map(\.id))
            if removedItemIDs.isEmpty {
                self.items.removeAll { targetIDs.contains($0.id) && result.succeededCount == targets.count }
            } else {
                self.items.removeAll { removedItemIDs.contains($0.id) }
            }
            self.selectedItemIDs.subtract(removedItemIDs)
            if let lastDate = self.lastScannedAt {
                self.saveCachedScan(items: self.items, date: lastDate)
            }
            self.diskStatus = SystemDataScanner.currentDiskStatus()
            self.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
            self.isExecutingClean = false

            if result.failures.isEmpty {
                if executionMode == .permanent {
                    self.showToast("已永久删除 \(result.succeededCount) 项，立即释放 \(ByteFormat.gbString(result.freedBytes))")
                } else {
                    self.showToast("已移入废纸篓 \(result.succeededCount) 项（\(ByteFormat.gbString(result.trashedBytes))），清空废纸篓后释放空间")
                }
            } else {
                let failNote = result.succeededCount > 0 ? "成功 \(result.succeededCount) 项，" : ""
                self.showToast("\(failNote)\(result.skippedCount) 项未完成，正在显示原因")
                self.cleanReport = CleanReport(
                    title: executionMode == .permanent ? "删除结果" : "移入废纸篓结果",
                    succeededCount: result.succeededCount,
                    freedBytes: result.freedBytes,
                    trashedBytes: result.trashedBytes,
                    failures: result.failures,
                    mode: executionMode,
                    trashedFolderPath: result.trashedFolderPath
                )
            }
        }
    }

    func reportToolResult(_ result: ExecutionResult, title: String) {
        auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
        refreshDiskStatus(force: true)
        if result.failures.isEmpty {
            if result.mode == .permanent {
                showToast("\(title)：已永久删除 \(result.succeededCount) 项，释放 \(ByteFormat.gbString(result.freedBytes))")
            } else {
                showToast("\(title)：已移入废纸篓 \(result.succeededCount) 项（\(ByteFormat.gbString(result.trashedBytes))），清空废纸篓后释放空间")
            }
        } else {
            let done = result.succeededCount > 0 ? "成功 \(result.succeededCount) 项，" : ""
            showToast("\(title)：\(done)\(result.skippedCount) 项未完成，正在显示原因")
            cleanReport = CleanReport(
                title: "\(title)结果",
                succeededCount: result.succeededCount,
                freedBytes: result.freedBytes,
                trashedBytes: result.trashedBytes,
                failures: result.failures,
                mode: result.mode,
                trashedFolderPath: result.trashedFolderPath
            )
        }
    }

    func setAutoCleanEnabled(_ enabled: Bool) {
        autoDaemon.config.enabled = enabled
        if enabled {
            refreshDiskStatus(force: true)
            autoDaemon.startMonitoringIfEnabled(triggerSoon: false)
            if diskStatus.availableGB < autoDaemon.config.thresholdGB {
                Task {
                    let msg = await autoDaemon.evaluateAndRun(manualForce: false, cachedItems: items.isEmpty ? nil : items)
                    self.diskStatus = SystemDataScanner.currentDiskStatus()
                    self.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
                    self.showToast(msg)
                }
            } else {
                showToast("已开启自动守护（低于 \(Int(autoDaemon.config.thresholdGB)) GB 自动触发）")
            }
        } else {
            autoDaemon.stopMonitoring()
            showToast("已暂停低空间自动守护")
        }
    }

    func triggerAutoCheckNow() {
        refreshDiskStatus(force: true)
        Task {
            let msg = await autoDaemon.evaluateAndRun(manualForce: true, cachedItems: items.isEmpty ? nil : items)
            self.diskStatus = SystemDataScanner.currentDiskStatus()
            self.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
            self.showToast(msg)
        }
    }

    func showToast(_ msg: String) {
        toastMessage = msg
        Task {
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            if self.toastMessage == msg {
                self.toastMessage = nil
            }
        }
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("已复制命令到剪贴板")
    }

    // MARK: - 设置与 AI 操作

    func setLaunchAtLogin(_ enabled: Bool) {
        let res = LaunchAtLoginManager.shared.setEnabled(enabled)
        launchAtLogin = LaunchAtLoginManager.shared.isEnabled
        showToast(res.message)
    }

    func addCustomModel(name: String, protocolType: AIProviderProtocol, baseURL: String, modelName: String, apiKey: String) {
        let id = "custom-\(UUID().uuidString.prefix(8))"
        let profile = AIModelProfile(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            protocolType: protocolType,
            baseURL: baseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            modelName: modelName.trimmingCharacters(in: .whitespacesAndNewlines),
            isBuiltIn: false
        )
        aiConfig.models.append(profile)
        aiConfig.activeModelID = id
        if !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            AIKeychainManager.shared.saveKey(apiKey, forModelID: id)
        }
        showToast("已添加模型「\(profile.name)」并设为当前模型")
    }

    func deleteCustomModel(id: String) {
        guard let target = aiConfig.models.first(where: { $0.id == id }), !target.isBuiltIn else { return }
        aiConfig.models.removeAll { $0.id == id }
        AIKeychainManager.shared.deleteKey(forModelID: id)
        if aiConfig.activeModelID == id {
            aiConfig.activeModelID = aiConfig.models.first?.id ?? "preset-deepseek-flash"
        }
        showToast("已删除自定义模型「\(target.name)」")
    }

    func clearAICache() {
        AIAdvisorService.shared.clearCache()
        aiJudgments.removeAll()
        aiCacheCount = 0
        showToast("已清空本地 AI 判断缓存")
    }

    func runAIAnalysis() {
        guard !isAnalyzingAI else { return }
        let model = aiConfig.activeModel
        if model.protocolType != .ollama && !AIKeychainManager.shared.hasKey(forModelID: model.id) {
            selectedTab = .settings
            showToast("请先在「设置 → AI 配置」中填写 \(model.name) 的 API Key")
            return
        }
        if items.isEmpty {
            showToast("请先完成一次系统数据扫描")
            return
        }

        isAnalyzingAI = true
        searchText = ""
        selectedCategory = nil
        selectedTier = .review
        selectedTab = .systemData
        aiStatusText = "正在准备脱敏元数据..."
        let snapshotItems = items
        let currentConfig = aiConfig

        Task {
            let outcome = await AIAdvisorService.shared.analyzeReviewItems(snapshotItems, config: currentConfig) { [weak self] text in
                Task { @MainActor in
                    self?.aiStatusText = text
                }
            }
            for (k, v) in outcome.judgments {
                self.aiJudgments[k] = v
            }
            self.aiCacheCount = AIAdvisorService.shared.cacheCount()
            self.isAnalyzingAI = false
            self.aiStatusText = ""

            let failNote = outcome.failedBatches > 0 ? "（\(outcome.failedBatches) 批超时已降级为规则显示）" : ""
            self.showToast("AI 已完成 \(outcome.judgments.count) 项分析（缓存命中 \(outcome.cachedHits)，接口调用 \(outcome.apiCalls) 次）\(failNote)")
        }
    }
}
