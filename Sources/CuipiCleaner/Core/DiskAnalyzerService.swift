import Foundation

struct DiskEntry: Identifiable, Hashable {
    let id: String
    let name: String
    let path: String
    let sizeBytes: Int64
    let isDirectory: Bool
    let isSymbolicLink: Bool
}

/// Mole `analyze` 的原生 Swift 拆解：按目录钻取占用，显示每个子项的真实体积，
/// 支持逐级进入、返回上级与按确认删除（默认走已有的安全执行引擎）。
final class DiskAnalyzerService {
    static let shared = DiskAnalyzerService()
    private init() {}

    private let lock = NSLock()
    private var cache: [String: [DiskEntry]] = [:]

    func clearCache() {
        lock.withLock {
            cache.removeAll()
        }
    }

    func listDirectory(_ path: String) async -> [DiskEntry] {
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        if let cached = lock.withLock({ cache[standardized] }) {
            return cached
        }

        let entries = await Task.detached(priority: .userInitiated) {
            await Self.computeEntries(at: standardized)
        }.value

        lock.withLock {
            cache[standardized] = entries
        }
        return entries
    }

    private static func computeEntries(at path: String) async -> [DiskEntry] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: path) else { return [] }

        var all: [DiskEntry] = []
        for chunkStart in stride(from: 0, to: names.count, by: 8) {
            let chunk = Array(names[chunkStart..<min(chunkStart + 8, names.count)])
            let partial = await withTaskGroup(of: DiskEntry?.self) { group -> [DiskEntry] in
                for name in chunk {
                    group.addTask {
                        let full = (path as NSString).appendingPathComponent(name)
                        let attrs = try? fm.attributesOfItem(atPath: full)
                        let type = attrs?[.type] as? FileAttributeType
                        let isLink = type == .typeSymbolicLink
                        var isDir: ObjCBool = false
                        _ = fm.fileExists(atPath: full, isDirectory: &isDir)
                        let size: Int64
                        if isLink {
                            size = 0
                        } else if isDir.boolValue {
                            size = SystemDataScanner.directoryOrFileSize(atPath: full)
                        } else {
                            size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                        }
                        return DiskEntry(
                            id: full,
                            name: name,
                            path: full,
                            sizeBytes: size,
                            isDirectory: isDir.boolValue && !isLink,
                            isSymbolicLink: isLink
                        )
                    }
                }
                var items: [DiskEntry] = []
                for await item in group {
                    if let item { items.append(item) }
                }
                return items
            }
            all.append(contentsOf: partial)
        }
        return all.sorted { $0.sizeBytes > $1.sizeBytes }
    }

    func delete(_ entries: [DiskEntry], mode: CleanExecutionMode) -> ExecutionResult {
        let items = entries.map { entry in
            ScanItem(
                id: entry.path,
                name: entry.name,
                path: entry.path,
                displayPath: ProtectedPaths.displayPath(for: entry.path),
                sizeBytes: entry.sizeBytes,
                category: .appData,
                tier: .review,
                reason: "空间分析中手动确认删除",
                impact: mode == .permanent ? "永久删除，不可恢复" : "移入废纸篓，可恢复",
                regrows: "不会自动再生",
                lastModified: nil,
                ownerAppName: nil,
                ownerAppInstalled: nil,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        guard !items.isEmpty else {
            return ExecutionResult(succeededCount: 0, skippedCount: 0, freedBytes: 0, trashedFolderPath: nil, skippedReasons: [], mode: mode)
        }
        return SafeTrashExecutor.shared.execute(
            items: items,
            source: .manual,
            mode: mode,
            allowProtectedPaths: Set(items.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        )
    }
}