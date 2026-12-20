import SwiftUI

private enum SystemDataSortMode: String, CaseIterable, Identifiable {
    case sizeDesc = "体积最大"
    case aiPriority = "AI 推荐优先"
    case oldestFirst = "最久未用"
    case nameAsc = "名称 A-Z"

    var id: String { rawValue }
}

private enum AIQuickFilter: String, CaseIterable, Identifiable {
    case all = "全部"
    case safeOnly = "可安全清理"
    case aiSafe = "AI 推荐删"
    case aiReview = "需你决定"
    case aiKeep = "AI 别删"
    case manual = "手动/保护"

    var id: String { rawValue }
}

struct SystemDataTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var expandedIDs: Set<String> = []
    @State private var sortMode: SystemDataSortMode = .sizeDesc
    @State private var groupByCategory: Bool = false
    @State private var collapsedCategories: Set<ScanCategory> = []
    @State private var aiFilter: AIQuickFilter = .all
    @State private var showPermanentConfirm = false

    private var displayedItems: [ScanItem] {
        let base = appState.filteredItems.filter { item in
            switch aiFilter {
            case .all:
                return true
            case .safeOnly:
                return item.tier == .safe
            case .aiSafe:
                return appState.aiJudgments[item.id]?.tier == .safe
            case .aiReview:
                return appState.aiJudgments[item.id]?.tier == .review || (item.tier == .review && appState.aiJudgments[item.id] == nil)
            case .aiKeep:
                return appState.aiJudgments[item.id]?.tier == .keep
            case .manual:
                return item.tier == .manual
            }
        }

        return base.sorted { a, b in
            switch sortMode {
            case .sizeDesc:
                return a.sizeBytes > b.sizeBytes
            case .aiPriority:
                let ra = priorityRank(for: a)
                let rb = priorityRank(for: b)
                if ra != rb { return ra < rb }
                return a.sizeBytes > b.sizeBytes
            case .oldestFirst:
                if a.daysSinceModified != b.daysSinceModified {
                    return a.daysSinceModified > b.daysSinceModified
                }
                return a.sizeBytes > b.sizeBytes
            case .nameAsc:
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
        }
    }

    private func priorityRank(for item: ScanItem) -> Int {
        if let ai = appState.aiJudgments[item.id] {
            switch ai.tier {
            case .safe: return 0
            case .review: return 2
            case .keep: return 4
            }
        }
        switch item.tier {
        case .safe: return 1
        case .review: return 3
        case .manual: return 5
        }
    }

    private var groupedByCategory: [(category: ScanCategory, items: [ScanItem], bytes: Int64)] {
        let list = displayedItems
        return ScanCategory.allCases.compactMap { cat in
            let sub = list.filter { $0.category == cat }
            guard !sub.isEmpty else { return nil }
            let sum = sub.reduce(0) { $0 + $1.sizeBytes }
            return (cat, sub, sum)
        }
        .sorted { $0.bytes > $1.bytes }
    }

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                FDAStatusBanner()
                    .padding(.horizontal, 20)
                    .padding(.top, 14)

                // 顶部标题 + 核心动作
                HStack(spacing: 8) {
                    Text(headerTitle)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(p.ink)
                        .fixedSize(horizontal: true, vertical: false)

                    Text("\(displayedItems.count) 项 · \(ByteFormat.gbString(displayedItems.reduce(0) { $0 + $1.sizeBytes }))")
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(p.mute)

                    Spacer()

                    CuipiPillButton(
                        title: appState.isAnalyzingAI ? "AI 判断中..." : "AI 帮我判断能不能删",
                        icon: "sparkles",
                        kind: .primary,
                        height: 32,
                        isDisabled: appState.isAnalyzingAI || appState.isScanning
                    ) {
                        aiFilter = .all
                        sortMode = .aiPriority
                        appState.runAIAnalysis()
                    }

                    if !appState.aiRecommendedItems.isEmpty {
                        CuipiPillButton(
                            title: "一键勾 AI 推荐 (\(appState.aiRecommendedItems.count))",
                            icon: "checkmark.circle",
                            kind: .success,
                            height: 32
                        ) {
                            appState.selectAllAIRecommended()
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 10)

                // 筛选胶囊栏（AI 结论 / 安全档位快筛）
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AIQuickFilter.allCases) { f in
                            let active = aiFilter == f
                            CuipiPillButton(
                                title: f.rawValue,
                                kind: active ? .selected : .neutral,
                                height: 32
                            ) {
                                aiFilter = f
                                if f != .all { appState.selectedTier = nil }
                            }
                        }

                        if appState.selectedCategory != nil || appState.selectedTier != nil {
                            CuipiPillButton(title: "清除左侧筛选", kind: .neutral, height: 32) {
                                appState.selectedCategory = nil
                                appState.selectedTier = nil
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.bottom, 8)

                // 排序 + 分组 + 批量勾选栏
                HStack(spacing: 8) {
                    Menu {
                        ForEach(SystemDataSortMode.allCases) { mode in
                            Button {
                                sortMode = mode
                            } label: {
                                if sortMode == mode {
                                    Label(mode.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(mode.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.arrow.down")
                                .font(.system(size: 11.5, weight: .medium))
                            Text("排序：\(sortMode.rawValue)")
                                .font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(p.chipInk)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(p.chip))
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()

                    CuipiPillButton(
                        title: groupByCategory ? "按分类分组" : "平铺列表",
                        icon: groupByCategory ? "folder" : "list.bullet",
                        kind: groupByCategory ? .selected : .neutral,
                        height: 32
                    ) {
                        groupByCategory.toggle()
                    }

                    Spacer()

                    CuipiPillButton(title: "全选安全项", icon: "checkmark.circle", kind: .neutral, height: 32) {
                        appState.selectAllSafe()
                    }

                    CuipiPillButton(title: "全选可选项", kind: .neutral, height: 32) {
                        for item in displayedItems where item.isSelectable {
                            appState.selectedItemIDs.insert(item.id)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                // 主列表区（支持平铺或按 7 大分类折叠分组）
                ScrollView {
                    let list = displayedItems
                    if list.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "tray")
                                .font(.system(size: 28, weight: .light))
                                .foregroundStyle(p.mute)
                            Text(appState.isScanning ? "正在扫描系统数据，请稍候..." : "当前筛选条件下没有匹配条目")
                                .font(.system(size: 13.5))
                                .foregroundStyle(p.mute)
                            CuipiPillButton(title: "显示全部条目", kind: .selected, height: 32) {
                                aiFilter = .all
                                appState.searchText = ""
                                appState.selectedCategory = nil
                                appState.selectedTier = nil
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 300)
                    } else if groupByCategory {
                        VStack(spacing: 12) {
                            ForEach(groupedByCategory, id: \.category) { group in
                                let isCollapsed = collapsedCategories.contains(group.category)
                                CuipiGroup {
                                    VStack(spacing: 0) {
                                        // 分类折叠头
                                        HStack(spacing: 8) {
                                            Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                                                .font(.system(size: 11, weight: .bold))
                                                .foregroundStyle(p.mute)
                                                .frame(width: 16)
                                            Image(systemName: group.category.icon)
                                                .font(.system(size: 14))
                                                .foregroundStyle(group.category.chartColor)
                                            Text(group.category.rawValue)
                                                .font(.system(size: 13.5, weight: .bold))
                                                .foregroundStyle(p.ink)
                                            Text("\(group.items.count) 项")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(p.mute)
                                            Spacer()
                                            Text(ByteFormat.gbString(group.bytes))
                                                .font(.system(size: 13, weight: .bold))
                                                .monospacedDigit()
                                                .foregroundStyle(p.ink)
                                        }
                                        .padding(.horizontal, 14)
                                        .frame(height: 44)
                                        .contentShape(Rectangle())
                                        .onTapGesture {
                                            if isCollapsed { collapsedCategories.remove(group.category) }
                                            else { collapsedCategories.insert(group.category) }
                                        }

                                        if !isCollapsed {
                                            CuipiDashedDivider().padding(.horizontal, 14)
                                            ForEach(Array(group.items.enumerated()), id: \.element.id) { idx, item in
                                                itemRow(item)
                                                if idx < group.items.count - 1 {
                                                    CuipiDashedDivider().padding(.horizontal, 14)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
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

                // 底部操作栏
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已勾选 \(appState.selectedItemIDs.count) 项")
                            .font(.system(size: 13, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(p.ink)
                        Text(appState.cleanExecutionMode == .permanent
                             ? "将永久删除 \(ByteFormat.gbString(appState.selectedTotalBytes))（立即释放，不可恢复）"
                             : "预计移入废纸篓 \(ByteFormat.gbString(appState.selectedTotalBytes))（清空废纸篓后释放）")
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(appState.cleanExecutionMode == .permanent ? p.warning : p.mute)
                    }

                    HStack(spacing: 6) {
                        ForEach(CleanExecutionMode.allCases) { mode in
                            let active = appState.cleanExecutionMode == mode
                            Button {
                                appState.cleanExecutionMode = mode
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: mode == .permanent ? "trash.slash" : "trash")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text(mode == .permanent ? "直接删除" : "废纸篓")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .foregroundStyle(active ? p.primary : p.chipInk)
                                .padding(.horizontal, 10)
                                .frame(height: 28)
                                .background(Capsule().fill(active ? p.primarySoft : p.chip))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Spacer()

                    if !appState.selectedItemIDs.isEmpty {
                        CuipiPillButton(title: "清空勾选", kind: .neutral, height: 36) {
                            appState.clearSelection()
                        }
                    }

                    CuipiPillButton(
                        title: appState.isExecutingClean
                            ? "处理中..."
                            : (appState.cleanExecutionMode == .permanent ? "永久删除" : "移入废纸篓"),
                        icon: appState.cleanExecutionMode == .permanent ? "trash.slash" : "trash",
                        kind: .cta,
                        height: 38,
                        isDisabled: appState.selectedItemIDs.isEmpty || appState.isExecutingClean
                    ) {
                        if appState.cleanExecutionMode == .permanent {
                            showPermanentConfirm = true
                        } else {
                            appState.executeManualSelection()
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .confirmationDialog(
            "永久删除 \(appState.selectedItemIDs.count) 项？",
            isPresented: $showPermanentConfirm,
            titleVisibility: .visible
        ) {
            Button("永久删除并释放 \(ByteFormat.gbString(appState.selectedTotalBytes))", role: .destructive) {
                appState.executeManualSelection()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("文件将被直接删除，无法从废纸篓恢复。系统级目录会自动弹出一次管理员授权；若失败会显示具体原因。")
        }
    }

    private var headerTitle: String {
        if let cat = appState.selectedCategory { return cat.rawValue }
        if let tier = appState.selectedTier { return tier.rawValue }
        return "全部系统数据"
    }

    private func itemRow(_ item: ScanItem) -> some View {
        let isExpanded = expandedIDs.contains(item.id)
        let isChecked = appState.selectedItemIDs.contains(item.id)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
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
                    if let ai = appState.aiJudgments[item.id] {
                        Text("\(ai.recoverableNote) · \(ai.reason)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(ai.tier == .safe ? p.success : p.mute)
                            .lineLimit(1)
                    } else {
                        Text(item.displayPath)
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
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
                    if isExpanded { expandedIDs.remove(item.id) }
                    else { expandedIDs.insert(item.id) }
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
                if isExpanded { expandedIDs.remove(item.id) }
                else { expandedIDs.insert(item.id) }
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
                .frame(width: 64, alignment: .leading)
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
