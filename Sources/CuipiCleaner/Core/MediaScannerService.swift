import Foundation

enum MediaKind: String, CaseIterable, Identifiable {
    case screenshot = "屏幕截图"
    case screenRecording = "屏幕录制"
    case largeImage = "大体积图片（≥3 MB）"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .screenshot: return "camera.viewfinder"
        case .screenRecording: return "video"
        case .largeImage: return "photo"
        }
    }
}

struct MediaFileItem: Identifiable, Hashable {
    let id: String // path
    let name: String
    let path: String
    let displayPath: String
    let sizeBytes: Int64
    let modifiedDate: Date
    let kind: MediaKind
}

/// 专门扫描桌面 / 下载 / 图片目录的 macOS 截图、录屏与大体积图片（默认只读，永不自动删，需用户勾选进废纸篓）
final class MediaScannerService {
    static let shared = MediaScannerService()
    private init() {}

    func scanMedia() async -> [MediaFileItem] {
        await Task.detached(priority: .userInitiated) {
            let home = ProtectedPaths.home
            let fm = FileManager.default
            let searchDirs = [
                "\(home)/Desktop",
                "\(home)/Downloads",
                "\(home)/Pictures"
            ]

            let imageExts: Set<String> = ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp"]
            let videoExts: Set<String> = ["mov", "mp4"]
            let minLargeImageBytes: Int64 = 3 * 1_048_576
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]

            var found: [MediaFileItem] = []

            for dir in searchDirs {
                guard let entries = try? fm.contentsOfDirectory(atPath: dir) else { continue }
                for entry in entries {
                    if entry.hasPrefix(".") { continue }
                    // 绝不进入 Photos Library.photoslibrary
                    if entry.hasSuffix(".photoslibrary") { continue }

                    let full = (dir as NSString).appendingPathComponent(entry)
                    let url = URL(fileURLWithPath: full)
                    guard let vals = try? url.resourceValues(forKeys: keys),
                          vals.isRegularFile == true else { continue }

                    let ext = (entry as NSString).pathExtension.lowercased()
                    let size = Int64(vals.fileSize ?? 0)
                    let mdate = vals.contentModificationDate ?? Date()
                    let lower = entry.lowercased()

                    let isScreenshotName = lower.contains("截屏")
                        || lower.contains("screenshot")
                        || lower.contains("screen shot")
                        || lower.contains("snipaste")
                        || lower.contains("cleanshot")
                    let isRecordingName = lower.contains("录屏")
                        || lower.contains("screen recording")
                        || lower.contains("屏幕录制")

                    if imageExts.contains(ext) && isScreenshotName {
                        found.append(MediaFileItem(
                            id: full,
                            name: entry,
                            path: full,
                            displayPath: ProtectedPaths.displayPath(for: full),
                            sizeBytes: size,
                            modifiedDate: mdate,
                            kind: .screenshot
                        ))
                    } else if videoExts.contains(ext) && isRecordingName {
                        found.append(MediaFileItem(
                            id: full,
                            name: entry,
                            path: full,
                            displayPath: ProtectedPaths.displayPath(for: full),
                            sizeBytes: size,
                            modifiedDate: mdate,
                            kind: .screenRecording
                        ))
                    } else if imageExts.contains(ext) && size >= minLargeImageBytes {
                        found.append(MediaFileItem(
                            id: full,
                            name: entry,
                            path: full,
                            displayPath: ProtectedPaths.displayPath(for: full),
                            sizeBytes: size,
                            modifiedDate: mdate,
                            kind: .largeImage
                        ))
                    }
                }
            }

            return found.sorted { $0.sizeBytes > $1.sizeBytes }
        }.value
    }

    func moveMediaToTrash(_ items: [MediaFileItem]) -> ExecutionResult {
        let scanItems = items.map { item in
            ScanItem(
                id: item.path,
                name: item.name,
                path: item.path,
                displayPath: item.displayPath,
                sizeBytes: item.sizeBytes,
                category: .appData,
                tier: .review,
                reason: "媒体文件：\(item.kind.rawValue)",
                impact: "移入废纸篓，可恢复",
                regrows: "不会自动再生",
                lastModified: item.modifiedDate,
                ownerAppName: nil,
                ownerAppInstalled: nil,
                ownerAppRunning: false,
                isAutoCleanWhitelist: false,
                manualCommand: nil
            )
        }
        guard !scanItems.isEmpty else {
            return ExecutionResult(succeededCount: 0, skippedCount: 0, freedBytes: 0, trashedFolderPath: nil, skippedReasons: [], mode: .trash)
        }
        return SafeTrashExecutor.shared.execute(
            items: scanItems,
            source: .manual,
            mode: .trash,
            allowProtectedPaths: Set(scanItems.map { URL(fileURLWithPath: $0.path).standardizedFileURL.path })
        )
    }
}
