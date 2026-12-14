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
        let fm = FileManager.default
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let trashDir = (ProtectedPaths.home as NSString)
            .appendingPathComponent(".Trash/脆皮图片清理_\(formatter.string(from: Date()))")
        try? fm.createDirectory(atPath: trashDir, withIntermediateDirectories: true)

        var ok = 0
        var skipped = 0
        var freed: Int64 = 0
        for item in items {
            let src = URL(fileURLWithPath: item.path)
            guard fm.fileExists(atPath: item.path) else { skipped += 1; continue }
            let dst = URL(fileURLWithPath: (trashDir as NSString).appendingPathComponent(item.name))
            do {
                try fm.moveItem(at: src, to: dst)
                ok += 1
                freed += item.sizeBytes
            } catch {
                do {
                    try fm.trashItem(at: src, resultingItemURL: nil)
                    ok += 1
                    freed += item.sizeBytes
                } catch {
                    skipped += 1
                }
            }
        }
        return ExecutionResult(succeededCount: ok, skippedCount: skipped, freedBytes: freed, trashedFolderPath: ok > 0 ? trashDir : nil, skippedReasons: [])
    }
}
