import Foundation

/// 快速清理（一键腾出 20G / 50G / 100G）阶梯凑单引擎
/// 铁律：只自动勾第一梯队（纯安全项）；凑不够时绝不把高风险/用户文件硬塞进自动勾选，
/// 而是明确展示差额并把体积最大的「需确认」候选置顶由用户手工勾补。
enum QuickCleanPlanner {
    static func buildPlan(targetGB: Double, from items: [ScanItem]) -> QuickCleanPlan {
        let targetBytes = Int64(targetGB * 1_073_741_824.0)

        // 第一梯队：可安全清理且当前未运行，按体积降序 + 久未修改优先
        let safeCandidates = items
            .filter { $0.tier == .safe && $0.isSelectable }
            .sorted { a, b in
                if a.sizeBytes != b.sizeBytes { return a.sizeBytes > b.sizeBytes }
                return a.daysSinceModified > b.daysSinceModified
            }

        var selected: [ScanItem] = []
        var accumulated: Int64 = 0
        for item in safeCandidates {
            if accumulated >= targetBytes { break }
            selected.append(item)
            accumulated += item.sizeBytes
        }

        // 若安全项凑不够，提取体积最大的「需确认」候选供用户手工补充（默认不勾选）
        let reviewCandidates = items
            .filter { $0.tier == .review && $0.isSelectable }
            .sorted { $0.sizeBytes > $1.sizeBytes }
            .prefix(25)

        return QuickCleanPlan(
            targetGB: targetGB,
            targetBytes: targetBytes,
            autoSelectedItems: selected,
            suggestedReviewItems: Array(reviewCandidates)
        )
    }
}
