import AppKit
import Foundation

struct ExecutionResult {
    let succeededCount: Int
    let skippedCount: Int
    let freedBytes: Int64
    let trashedFolderPath: String?
    let skippedReasons: [String]
}

/// 安全执行引擎：
/// 1. 默认 100% 移入 `~/.Trash/脆皮清理_<时间戳>/`，可完整恢复；
/// 2. 执行前逐项 TOCTOU 二次复检（硬保护名单、所属应用是否刚被启动、文件是否仍存在）；
/// 3. 仅当用户在「自动清除」中二次授权「全自动释放模式」且条目命中 `isAutoCleanWhitelist` 时，才直接释放纯可重建缓存。
final class SafeTrashExecutor {
    static let shared = SafeTrashExecutor()
    private let auditURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        auditURL = dir.appendingPathComponent("audit_log.json")
    }

    func loadAuditRecords() -> [AuditRecord] {
        guard let data = try? Data(contentsOf: auditURL),
              let records = try? JSONDecoder().decode([AuditRecord].self, from: data) else {
            return []
        }
        return records.sorted { $0.timestamp > $1.timestamp }
    }

    private func saveAuditRecord(_ record: AuditRecord) {
        var records = loadAuditRecords()
        records.insert(record, at: 0)
        if records.count > 100 {
            records = Array(records.prefix(100))
        }
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: auditURL, options: .atomic)
        }
    }

    /// 执行清理（默认 moveToTrash = true；仅自动守护模式 B 可传 directPurgeRebuildable = true）
    /// allowProtectedPaths：用户主动卸载时，由「应用卸载」页签逐项确认过的精确路径（如 .app 本体、 Preferences 下该应用的偏好文件），仍只能移入废纸篓
    func execute(
        items: [ScanItem],
        source: CleanTriggerSource,
        directPurgeRebuildable: Bool = false,
        allowProtectedPaths: Set<String> = []
    ) -> ExecutionResult {
        let fm = FileManager.default
        let running = ProtectedPaths.runningAppIdentifiers()

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let batchName = "脆皮清理_\(formatter.string(from: Date()))"
        let trashRoot = (ProtectedPaths.home as NSString).appendingPathComponent(".Trash")
        let batchTrashFolder = (trashRoot as NSString).appendingPathComponent(batchName)

        var createdTrashFolder = false
        var succeededCount = 0
        var skippedCount = 0
        var freedBytes: Int64 = 0
        var skippedReasons: [String] = []
        var cleanedPaths: [String] = []

        for item in items {
            // 二次复检 1：硬保护名单绝对拦截（卸载页签逐项确认过的精确路径除外）
            let normalized = URL(fileURLWithPath: item.path).standardizedFileURL.path
            if ProtectedPaths.isHardProtected(path: item.path) && !allowProtectedPaths.contains(normalized) {
                skippedCount += 1
                skippedReasons.append("已拦截保护路径：\(item.name)")
                continue
            }
            // 二次复检 2：文件是否仍存在
            guard fm.fileExists(atPath: item.path) else {
                skippedCount += 1
                skippedReasons.append("文件已不存在：\(item.name)")
                continue
            }
            // 二次复检 3：所属 App 是否在扫描后又被启动
            if let owner = item.ownerAppName,
               ProtectedPaths.isOwnerRunning(entryName: owner, running: running) {
                skippedCount += 1
                skippedReasons.append("应用正在运行，已跳过：\(item.name)")
                continue
            }

            let srcURL = URL(fileURLWithPath: item.path)

            // 仅白名单可重建缓存且显式请求直接释放时，走直接释放（用于自动守护模式 B）
            if directPurgeRebuildable && item.isAutoCleanWhitelist {
                do {
                    try fm.removeItem(at: srcURL)
                    succeededCount += 1
                    freedBytes += item.sizeBytes
                    cleanedPaths.append(item.displayPath)
                } catch {
                    skippedCount += 1
                    skippedReasons.append("无权限或占用中：\(item.name)")
                }
                continue
            }

            // 默认路径：100% 移入废纸篓（按批次建子文件夹便于一键还原）
            if !createdTrashFolder {
                try? fm.createDirectory(atPath: batchTrashFolder, withIntermediateDirectories: true)
                createdTrashFolder = true
            }

            var destPath = (batchTrashFolder as NSString).appendingPathComponent(srcURL.lastPathComponent)
            var suffix = 1
            while fm.fileExists(atPath: destPath) {
                destPath = (batchTrashFolder as NSString).appendingPathComponent("\(srcURL.lastPathComponent)-\(suffix)")
                suffix += 1
            }

            do {
                try fm.moveItem(at: srcURL, to: URL(fileURLWithPath: destPath))
                succeededCount += 1
                freedBytes += item.sizeBytes
                cleanedPaths.append(item.displayPath)
            } catch {
                // 若跨卷或权限差异，回退使用系统标准 trashItem API
                do {
                    try fm.trashItem(at: srcURL, resultingItemURL: nil)
                    succeededCount += 1
                    freedBytes += item.sizeBytes
                    cleanedPaths.append(item.displayPath)
                } catch {
                    skippedCount += 1
                    skippedReasons.append("移入废纸篓失败（可能需权限）：\(item.name)")
                }
            }
        }

        if succeededCount > 0 {
            let record = AuditRecord(
                id: UUID(),
                timestamp: Date(),
                source: source,
                itemCount: succeededCount,
                freedBytes: freedBytes,
                trashedFolderPath: createdTrashFolder ? batchTrashFolder : nil,
                modeNote: directPurgeRebuildable ? "自动释放纯可重建缓存" : "已安全移入废纸篓（可恢复）",
                samplePaths: Array(cleanedPaths.prefix(8))
            )
            saveAuditRecord(record)
        }

        return ExecutionResult(
            succeededCount: succeededCount,
            skippedCount: skippedCount,
            freedBytes: freedBytes,
            trashedFolderPath: createdTrashFolder ? batchTrashFolder : nil,
            skippedReasons: skippedReasons
        )
    }
}
