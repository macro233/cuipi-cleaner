import SwiftUI

struct SystemDataTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p
    @State private var expandedIDs: Set<String> = []

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                // 顶部筛选摘要行
                HStack(spacing: 10) {
                    Text(headerTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(p.ink)
                        .fixedSize(horizontal: true, vertical: false)

                    Text("\(appState.filteredItems.count) 项 · \(ByteFormat.gbString(filteredBytes))")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(p.mute)

                    Spacer()

                    if appState.selectedCategory != nil || appState.selectedTier != nil {
                        CuipiPillButton(title: "显示全部", kind: .neutral, height: 32) {
                            appState.selectedCategory = nil
                            appState.selectedTier = nil
                        }
                    }

                    CuipiPillButton(
                        title: appState.isAnalyzingAI ? "AI 判断中..." : "AI 帮我判断能不能删",
                        icon: "sparkles",
                        kind: .primary,
                        height: 32,
                        isDisabled: appState.isAnalyzingAI || appState.isScanning
                    ) {
                        appState.runAIAnalysis()
                    }

                    if !appState.aiRecommendedItems.isEmpty {
                        CuipiPillButton(
                            title: "一键勾选 AI 推荐（\(appState.aiRecommendedItems.count)）",
                            icon: "checkmark.circle",
                            kind: .success,
                            height: 32
                        ) {
                            appState.selectAllAIRecommended()
                        }
                    }

                    CuipiPillButton(title: "全选安全项", icon: "checkmark.circle", kind: .neutral, height: 32) {
                        appState.selectAllSafe()
                    }

                    CuipiPillButton(title: "全选可选项", kind: .neutral, height: 32) {
                        for item in appState.filteredItems where item.isSelectable {
                            appState.selectedItemIDs.insert(item.id)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 14)

                // 中间条目列表（参考图干净展开行 + 脆皮风 14px 浅灰分组 + 虚线分隔）
                ScrollView {
                    let list = appState.filteredItems
                    if list.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "tray")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(p.mute)
                            Text(appState.isScanning ? "正在扫描系统数据，请稍候..." : "当前筛选条件下没有匹配条目")
                                .font(.system(size: 13.5))
                                .foregroundStyle(p.mute)
                        }
                        .frame(maxWidth: .infinity, minHeight: 340)
                    } else {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { idx, item in
                                    itemRow(item)
                                    if idx < list.count - 1 {
                                        CuipiDashedDivider()
                                            .padding(.horizontal, 14)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                    }
                }

                // 底部操作栏（参考图右下墨黑大胶囊主 CTA + 中性辅按钮）
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已勾选 \(appState.selectedItemIDs.count) 项")
                            .font(.system(size: 13, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(p.ink)
                        Text("预计移入废纸篓 \(ByteFormat.gbString(appState.selectedTotalBytes))（100% 可恢复）")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(p.mute)
                    }

                    Spacer()

                    if !appState.selectedItemIDs.isEmpty {
                        CuipiPillButton(title: "清空勾选", kind: .neutral, height: 36) {
                            appState.clearSelection()
                        }
                    }

                    CuipiPillButton(
                        title: appState.isExecutingClean ? "处理中..." : "移入废纸篓",
                        icon: "trash",
                        kind: .cta,
                        height: 38,
                        isDisabled: appState.selectedItemIDs.isEmpty || appState.isExecutingClean
                    ) {
                        appState.executeManualSelection()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
    }

    private var headerTitle: String {
        if let cat = appState.selectedCategory { return cat.rawValue }
        if let tier = appState.selectedTier { return tier.rawValue }
        return "全部系统数据"
    }

    private var filteredBytes: Int64 {
        appState.filteredItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private func itemRow(_ item: ScanItem) -> some View {
        let isExpanded = expandedIDs.contains(item.id)
        let isChecked = appState.selectedItemIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                // 勾选框（手动/保护项禁用）
                Button {
                    appState.toggleSelection(for: item)
                } label: {
                    Image(systemName: !item.isSelectable ? "lock.fill" : (isChecked ? "checkmark.circle.fill" : "circle"))
                        .font(.system(size: 16, weight: .regular))
                        .foregroundStyle(!item.isSelectable ? p.mute.opacity(0.55) : (isChecked ? p.primary : p.mute))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(!item.isSelectable)

                Image(systemName: item.category.icon)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(p.ink)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(item.name)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        if item.ownerAppRunning {
                            Text("运行中")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.danger)
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .background(Capsule().fill(p.dangerSoft))
                        } else if item.ownerAppInstalled == false && item.category == .appData {
                            Text("疑似残留")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(p.warning)
                                .padding(.horizontal, 6)
                                .frame(height: 18)
                                .background(Capsule().fill(p.warningSoft))
                        }
                    }
                    Text(item.displayPath)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                if let ai = appState.aiJudgments[item.id] {
                    aiBadge(ai.tier)
                } else {
                    tierBadge(item.tier)
                }

                Text(ByteFormat.gbString(item.sizeBytes))
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)
                    .frame(width: 78, alignment: .trailing)

                Button {
                    if isExpanded {
                        expandedIDs.remove(item.id)
                    } else {
                        expandedIDs.insert(item.id)
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.mute)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
            .contentShape(Rectangle())
            .onTapGesture {
                if isExpanded {
                    expandedIDs.remove(item.id)
                } else {
                    expandedIDs.insert(item.id)
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    if let ai = appState.aiJudgments[item.id] {
                        detailLine(label: "AI 结论", value: "\(ai.tier.label)（\(ai.modelName) · 置信度 \(ai.confidence)）")
                        detailLine(label: "可恢复性", value: ai.recoverableNote)
                        detailLine(label: "值不值得删", value: ai.reason)
                        detailLine(label: "删除后果", value: ai.impact)
                        detailLine(label: "再生与预防", value: "\(ai.regrows)；\(ai.prevention)")
                    } else {
                        detailLine(label: "判定理由", value: item.reason)
                        detailLine(label: "删除影响", value: item.impact)
                        detailLine(label: "是否再生", value: "\(item.regrows)（距上次修改约 \(item.daysSinceModified) 天）")
                    }

                    HStack(spacing: 10) {
                        CuipiPillButton(title: "在访达中显示", icon: "folder", kind: .neutral, height: 32) {
                            appState.revealInFinder(path: item.path)
                        }
                        if let cmd = item.manualCommand {
                            CuipiPillButton(title: "复制官方清理命令", icon: "terminal", kind: .selected, height: 32) {
                                appState.copyToPasteboard(cmd)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
                .padding(.leading, 54)
                .padding(.trailing, 18)
                .padding(.bottom, 14)
            }
        }
    }

    private func detailLine(label: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(p.mute)
                .frame(width: 56, alignment: .leading)
            Text(value)
                .font(.system(size: 12))
                .foregroundStyle(p.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func aiBadge(_ tier: AIRecommendedTier) -> some View {
        let fg: Color
        let bg: Color
        switch tier {
        case .safe:
            fg = p.success; bg = p.successSoft
        case .review:
            fg = p.warning; bg = p.warningSoft
        case .keep:
            fg = p.danger; bg = p.dangerSoft
        }
        return Text(tier.label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(bg))
    }

    private func tierBadge(_ tier: SafetyTier) -> some View {
        let fg: Color
        let bg: Color
        switch tier {
        case .safe:
            fg = p.success; bg = p.successSoft
        case .review:
            fg = p.warning; bg = p.warningSoft
        case .manual:
            fg = p.mute; bg = p.chip
        }
        return Text(tier.shortLabel)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(Capsule().fill(bg))
    }
}
