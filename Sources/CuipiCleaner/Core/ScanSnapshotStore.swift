import Foundation

/// 持久化每次扫描快照，用于首页「空间趋势图」
final class ScanSnapshotStore {
    static let shared = ScanSnapshotStore()
    private let fileURL: URL

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("snapshots.json")
    }

    func load() -> [ScanSnapshot] {
        guard let data = try? Data(contentsOf: fileURL),
              let list = try? JSONDecoder().decode([ScanSnapshot].self, from: data) else {
            return []
        }
        return list.sorted { $0.date < $1.date }
    }

    func append(items: [ScanItem], disk: DiskStatus) -> [ScanSnapshot] {
        var list = load()
        let safeBytes = items.filter { $0.tier == .safe }.reduce(0) { $0 + $1.sizeBytes }
        let reviewBytes = items.filter { $0.tier == .review }.reduce(0) { $0 + $1.sizeBytes }
        let manualBytes = items.filter { $0.tier == .manual }.reduce(0) { $0 + $1.sizeBytes }
        let total = safeBytes + reviewBytes + manualBytes

        let snap = ScanSnapshot(
            id: UUID(),
            date: Date(),
            totalSystemDataBytes: total,
            safeBytes: safeBytes,
            reviewBytes: reviewBytes,
            manualBytes: manualBytes,
            diskAvailableBytes: disk.availableBytes
        )
        list.append(snap)
        if list.count > 30 {
            list = Array(list.suffix(30))
        }
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: fileURL, options: .atomic)
        }
        return list
    }
}
