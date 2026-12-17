import Foundation
import SwiftUI

// MARK: - 7 大系统数据分类

enum ScanCategory: String, CaseIterable, Identifiable, Codable, Hashable {
    case appCaches = "应用缓存"
    case logs = "日志与崩溃报告"
    case devTools = "开发者工具与包缓存"
    case simulators = "模拟器与虚拟运行时"
    case aiModels = "AI 模型与工具"
    case appData = "应用数据与容器"
    case installers = "旧安装包与镜像"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .appCaches: return "internaldrive"
        case .logs: return "doc.text"
        case .devTools: return "hammer"
        case .simulators: return "iphone"
        case .aiModels: return "cpu"
        case .appData: return "shippingbox"
        case .installers: return "arrow.down.doc"
        }
    }

    var chartColor: Color {
        switch self {
        case .appCaches: return Color(hex: 0x1A73E8)
        case .logs: return Color(hex: 0x0EA5E9)
        case .devTools: return Color(hex: 0x6366F1)
        case .simulators: return Color(hex: 0x8B5CF6)
        case .aiModels: return Color(hex: 0xEC4899)
        case .appData: return Color(hex: 0xF59E0B)
        case .installers: return Color(hex: 0x10B981)
        }
    }
}

// MARK: - 三档安全分类

enum SafetyTier: String, CaseIterable, Identifiable, Codable, Hashable {
    case safe = "可安全清理"
    case review = "需确认"
    case manual = "手动处理"

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .safe: return "放心删"
        case .review: return "需确认"
        case .manual: return "手动/保护"
        }
    }

    var icon: String {
        switch self {
        case .safe: return "checkmark.circle"
        case .review: return "exclamationmark.circle"
        case .manual: return "lock.shield"
        }
    }
}

// MARK: - 扫描条目模型

struct ScanItem: Identifiable, Hashable, Codable {
    let id: String
    let name: String
    let path: String
    let displayPath: String
    let sizeBytes: Int64
    let category: ScanCategory
    let tier: SafetyTier
    let reason: String
    let impact: String
    let regrows: String
    let lastModified: Date?
    let ownerAppName: String?
    let ownerAppInstalled: Bool?
    let ownerAppRunning: Bool
    /// 是否属于「100% 可重建缓存白名单」（自动清除守护仅允许碰此标志为 true 的项）
    let isAutoCleanWhitelist: Bool
    /// 手动处理项附带的官方清理命令（如 xcrun simctl）
    let manualCommand: String?

    var isSelectable: Bool {
        tier != .manual && !ownerAppRunning
    }

    var daysSinceModified: Int {
        guard let lastModified else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: lastModified, to: Date()).day ?? 0)
    }
}

// MARK: - 磁盘概览与快照

struct DiskStatus: Equatable {
    let totalBytes: Int64
    let availableBytes: Int64
    let usedBytes: Int64
    let realFreeBytes: Int64

    var usedRatio: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(totalBytes)))
    }

    var totalGB: Double {
        Double(totalBytes) / 1_073_741_824.0
    }

    var availableGB: Double {
        Double(availableBytes) / 1_073_741_824.0
    }

    var realFreeGB: Double {
        Double(realFreeBytes) / 1_073_741_824.0
    }

    static let empty = DiskStatus(totalBytes: 0, availableBytes: 0, usedBytes: 0, realFreeBytes: 0)
}

struct ScanSnapshot: Codable, Identifiable {
    let id: UUID
    let date: Date
    let totalSystemDataBytes: Int64
    let safeBytes: Int64
    let reviewBytes: Int64
    let manualBytes: Int64
    let diskAvailableBytes: Int64
}

// MARK: - 快速清理计划（20G / 50G / 100G）

struct QuickCleanPlan {
    let targetGB: Double
    let targetBytes: Int64
    /// 梯队 1：自动选中的安全可清项
    let autoSelectedItems: [ScanItem]
    /// 梯队 3：若安全项不够，置顶推荐的大体积「需确认」候选（默认不勾选，绝不硬塞）
    let suggestedReviewItems: [ScanItem]

    var autoSelectedBytes: Int64 {
        autoSelectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var shortfallBytes: Int64 {
        max(0, targetBytes - autoSelectedBytes)
    }

    var isFullyMetBySafeItems: Bool {
        shortfallBytes == 0
    }
}

// MARK: - 自动清除配置（默认 < 50GB 触发）

enum AutoCleanMode: String, CaseIterable, Identifiable, Codable {
    case safeTrashWithNotify = "稳妥模式（移入废纸篓并通知确认）"
    case autoPurgeRebuildable = "全自动释放（仅直接释放纯可重建缓存）"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .safeTrashWithNotify: return "稳妥模式"
        case .autoPurgeRebuildable: return "全自动释放"
        }
    }
}

struct AutoCleanConfig: Codable, Equatable {
    var enabled: Bool = false
    var thresholdGB: Double = 50.0
    var bufferGB: Double = 10.0
    var cooldownHours: Double = 6.0
    var checkIntervalMinutes: Double = 30.0
    var mode: AutoCleanMode = .safeTrashWithNotify
    var lastTriggeredAt: Date? = nil
    var lastActionSummary: String = "尚未触发"
}

// MARK: - 审计记录

enum CleanTriggerSource: String, Codable {
    case manual = "手动清理"
    case quickClean = "快速腾空间"
    case autoGuard = "自动守护"
}

struct AuditRecord: Codable, Identifiable {
    let id: UUID
    let timestamp: Date
    let source: CleanTriggerSource
    let itemCount: Int
    let freedBytes: Int64
    let trashedFolderPath: String?
    let modeNote: String
    let samplePaths: [String]
}

// MARK: - 格式化工具

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useGB, .useMB, .useKB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: max(0, bytes))
    }

    static func gbString(_ bytes: Int64) -> String {
        let gb = Double(max(0, bytes)) / 1_073_741_824.0
        if gb >= 10 {
            return String(format: "%.1f GB", gb)
        } else if gb >= 0.1 {
            return String(format: "%.2f GB", gb)
        } else {
            return string(bytes)
        }
    }
}
