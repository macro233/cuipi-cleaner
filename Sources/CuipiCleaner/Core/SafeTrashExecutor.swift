import AppKit
import Foundation

enum CleanExecutionMode: String, Codable, CaseIterable, Identifiable {
    case trash
    case permanent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .trash: return "移入废纸篓"
        case .permanent: return "直接删除"
        }
    }

    var shortTitle: String {
        switch self {
        case .trash: return "可恢复 · 暂不释放空间"
        case .permanent: return "不可恢复 · 立即释放空间"
        }
    }

    var note: String {
        switch self {
        case .trash: return "文件会进入废纸篓，清空废纸篓后才真正释放磁盘空间。"
        case .permanent: return "文件会被永久删除，磁盘空间立即释放，无法恢复。"
        }
    }
}

struct ExecutionFailure: Identifiable, Hashable {
    let id: UUID
    let name: String
    let path: String
    let reason: String
    let needsAdmin: Bool
    let needsFullDiskAccess: Bool

    init(name: String, path: String, reason: String, needsAdmin: Bool, needsFullDiskAccess: Bool) {
        self.id = UUID()
        self.name = name
        self.path = path
        self.reason = reason
        self.needsAdmin = needsAdmin
        self.needsFullDiskAccess = needsFullDiskAccess
    }
}

struct ExecutionResult {
    let succeededCount: Int
    let skippedCount: Int
    /// 真正释放的字节数（仅永久删除计入）
    let freedBytes: Int64
    /// 已移入废纸篓的字节数（清空废纸篓后才会释放）
    let trashedBytes: Int64
    let trashedFolderPath: String?
    let skippedReasons: [String]
    let failures: [ExecutionFailure]
    let removedPaths: [String]
    let mode: CleanExecutionMode
    let requestedAdmin: Bool
    let needsFullDiskAccess: Bool

    init(
        succeededCount: Int,
        skippedCount: Int,
        freedBytes: Int64,
        trashedFolderPath: String?,
        skippedReasons: [String],
        trashedBytes: Int64 = 0,
        failures: [ExecutionFailure] = [],
        removedPaths: [String] = [],
        mode: CleanExecutionMode = .trash,
        requestedAdmin: Bool = false,
        needsFullDiskAccess: Bool = false
    ) {
        self.succeededCount = succeededCount
        self.skippedCount = skippedCount
        self.freedBytes = freedBytes
        self.trashedBytes = trashedBytes
        self.trashedFolderPath = trashedFolderPath
        self.skippedReasons = skippedReasons
        self.failures = failures
        self.removedPaths = removedPaths
        self.mode = mode
        self.requestedAdmin = requestedAdmin
        self.needsFullDiskAccess = needsFullDiskAccess
    }

    var handledBytes: Int64 {
        freedBytes > 0 ? freedBytes : trashedBytes
    }
}

/// 安全执行引擎：
/// 1. 默认 100% 移入 `~/.Trash/脆皮清理_<时间戳>/`，可完整恢复；
/// 2. 可选「直接删除」永久释放空间，系统级路径自动走一次管理员授权；
/// 3. 执行前逐项 TOCTOU 二次复检（硬保护名单、所属应用是否刚被启动、文件是否仍存在）；
/// 4. 失败原因完整回传（权限、占用、被隐私保护拦截），不再静默吞掉。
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

    /// allowProtectedPaths：用户主动卸载或深度清理时，由界面逐项确认过的精确路径
    func execute(
        items: [ScanItem],
        source: CleanTriggerSource,
        mode: CleanExecutionMode = .trash,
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
        var freedBytes: Int64 = 0
        var trashedBytes: Int64 = 0
        var failures: [ExecutionFailure] = []
        var removedPaths: [String] = []
        var cleanedPaths: [String] = []
        var adminTargets: [ScanItem] = []

        for item in items {
            let normalized = URL(fileURLWithPath: item.path).standardizedFileURL.path

            if (ProtectedPaths.isUnsafeDeletionTarget(normalized) || ProtectedPaths.isHardProtected(path: normalized))
                && !allowProtectedPaths.contains(normalized) {
                failures.append(ExecutionFailure(
                    name: item.name,
                    path: item.path,
                    reason: "受保护路径，已拦截",
                    needsAdmin: false,
                    needsFullDiskAccess: false
                ))
                continue
            }

            guard fm.fileExists(atPath: item.path) else {
                failures.append(ExecutionFailure(
                    name: item.name,
                    path: item.path,
                    reason: "文件已不存在",
                    needsAdmin: false,
                    needsFullDiskAccess: false
                ))
                continue
            }

            if let owner = item.ownerAppName,
               ProtectedPaths.isOwnerRunning(entryName: owner, running: running) {
                failures.append(ExecutionFailure(
                    name: item.name,
                    path: item.path,
                    reason: "应用正在运行，已跳过",
                    needsAdmin: false,
                    needsFullDiskAccess: false
                ))
                continue
            }

            if normalized.contains("\n") || normalized.contains("\r") {
                failures.append(ExecutionFailure(
                    name: item.name,
                    path: item.path,
                    reason: "路径包含换行符，出于安全考虑已跳过",
                    needsAdmin: false,
                    needsFullDiskAccess: false
                ))
                continue
            }

            let srcURL = URL(fileURLWithPath: item.path)

            switch mode {
            case .permanent:
                if !ProtectedPaths.parentDirectoryWritable(for: item.path) || !fm.isDeletableFile(atPath: item.path) {
                    adminTargets.append(item)
                    continue
                }
                do {
                    try fm.removeItem(at: srcURL)
                    succeededCount += 1
                    freedBytes += item.sizeBytes
                    removedPaths.append(normalized)
                    cleanedPaths.append(item.displayPath)
                } catch {
                    let failure = Self.classify(error, item: item, mode: mode)
                    if failure.needsAdmin {
                        adminTargets.append(item)
                    } else {
                        failures.append(failure)
                    }
                }

            case .trash:
                if !createdTrashFolder {
                    do {
                        try fm.createDirectory(atPath: batchTrashFolder, withIntermediateDirectories: true)
                        createdTrashFolder = true
                    } catch {
                        failures.append(Self.classify(error, item: item, mode: mode))
                        continue
                    }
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
                    trashedBytes += item.sizeBytes
                    removedPaths.append(normalized)
                    cleanedPaths.append(item.displayPath)
                } catch {
                    do {
                        try fm.trashItem(at: srcURL, resultingItemURL: nil)
                        succeededCount += 1
                        trashedBytes += item.sizeBytes
                        removedPaths.append(normalized)
                        cleanedPaths.append(item.displayPath)
                    } catch {
                        failures.append(Self.classify(error, item: item, mode: mode))
                    }
                }
            }
        }

        var requestedAdmin = false
        if mode == .permanent, !adminTargets.isEmpty {
            requestedAdmin = true
            let chunks = stride(from: 0, to: adminTargets.count, by: 40).map {
                Array(adminTargets[$0..<min($0 + 40, adminTargets.count)])
            }
            for chunk in chunks {
                let paths = chunk.map { ShellRunner.shellQuote($0.path) }.joined(separator: " ")
                let res = ShellRunner.runAdmin("/bin/sh", ["-c", "/bin/rm -rf -- \(paths)"])
                for item in chunk {
                    if !fm.fileExists(atPath: item.path) {
                        succeededCount += 1
                        freedBytes += item.sizeBytes
                        removedPaths.append(URL(fileURLWithPath: item.path).standardizedFileURL.path)
                        cleanedPaths.append(item.displayPath)
                    } else {
                        let message = res.output.trimmingCharacters(in: .whitespacesAndNewlines)
                        failures.append(ExecutionFailure(
                            name: item.name,
                            path: item.path,
                            reason: message.isEmpty ? "管理员删除失败（可尝试在系统设置中授予完全磁盘访问权限）" : String(message.suffix(200)),
                            needsAdmin: true,
                            needsFullDiskAccess: !ProtectedPaths.hasFullDiskAccess && ProtectedPaths.isFDASensitive(path: item.path)
                        ))
                    }
                }
            }
        }

        if !createdTrashFolder {
            try? fm.removeItem(atPath: batchTrashFolder)
        }

        let needsFDA = failures.contains { $0.needsFullDiskAccess }
        let skippedReasons = failures.map { "\($0.name)：\($0.reason)" }

        if succeededCount > 0 {
            let record = AuditRecord(
                id: UUID(),
                timestamp: Date(),
                source: source,
                itemCount: succeededCount,
                freedBytes: mode == .permanent ? freedBytes : 0,
                trashedFolderPath: (mode == .trash && createdTrashFolder) ? batchTrashFolder : nil,
                modeNote: mode == .permanent ? "已永久删除（立即释放空间）" : "已安全移入废纸篓（清空废纸篓后释放空间）",
                samplePaths: Array(cleanedPaths.prefix(8))
            )
            saveAuditRecord(record)
        }

        return ExecutionResult(
            succeededCount: succeededCount,
            skippedCount: failures.count,
            freedBytes: freedBytes,
            trashedFolderPath: (mode == .trash && createdTrashFolder) ? batchTrashFolder : nil,
            skippedReasons: skippedReasons,
            trashedBytes: trashedBytes,
            failures: failures,
            removedPaths: removedPaths,
            mode: mode,
            requestedAdmin: requestedAdmin,
            needsFullDiskAccess: needsFDA
        )
    }

    private static func classify(_ error: Error, item: ScanItem, mode: CleanExecutionMode) -> ExecutionFailure {
        let ns = error as NSError
        let denied = (ns.domain == NSPOSIXErrorDomain && (ns.code == Int(EPERM) || ns.code == Int(EACCES)))
            || (ns.domain == NSCocoaErrorDomain && (ns.code == 257 || ns.code == 513))
        let needsAdmin = !ProtectedPaths.parentDirectoryWritable(for: item.path)
            || !FileManager.default.isDeletableFile(atPath: item.path)
        let needsFDA = denied && !ProtectedPaths.hasFullDiskAccess && ProtectedPaths.isFDASensitive(path: item.path)

        let reason: String
        if needsFDA {
            reason = "被 macOS 隐私保护拦截，请到「系统设置 → 隐私与安全性 → 完全磁盘访问权限」勾选脆皮清理"
        } else if needsAdmin && mode == .trash {
            reason = "需要管理员权限：请改用「直接删除」并在系统弹窗中授权"
        } else if needsAdmin {
            reason = "需要管理员权限，授权未完成或被取消"
        } else if denied {
            reason = "无权限访问（可能被其他进程占用）"
        } else {
            reason = ns.localizedDescription
        }

        return ExecutionFailure(
            name: item.name,
            path: item.path,
            reason: reason,
            needsAdmin: needsAdmin,
            needsFullDiskAccess: needsFDA
        )
    }
}