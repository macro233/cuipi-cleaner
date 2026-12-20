import SwiftUI

/// 快速清理（20G / 50G / 100G）预览确认弹窗
struct QuickCleanSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss

    let plan: QuickCleanPlan
    @State private var chosenIDs: Set<String> = []
    @State private var executionMode: CleanExecutionMode = .permanent

    private var allDisplayItems: [ScanItem] {
        plan.autoSelectedItems + plan.suggestedReviewItems
    }

    private var selectedItems: [ScanItem] {
        allDisplayItems.filter { chosenIDs.contains($0.id) }
    }

    private var selectedBytes: Int64 {
        selectedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    private var progressRatio: Double {
        guard plan.targetBytes > 0 else { return 0 }
        return min(1.0, Double(selectedBytes) / Double(plan.targetBytes))
    }

    var body: some View {
        ZStack {
            p.canvas.ignoresSafeArea()

            CuipiCard(padding: 22) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        CuipiSectionHeader(
                            title: plan.suggestedReviewItems.isEmpty
                                ? "一键清理 \(ByteFormat.gbString(plan.targetBytes)) 安全项预览"
                                : "快速腾出 \(Int(plan.targetGB)) GB 方案预览",
                            icon: "bolt"
                        )
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(p.mute)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(p.chip))
                        }
                        .buttonStyle(.plain)
                    }

                    // 进度汇总面板
                    CuipiGroup(padding: 14) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("已凑齐 \(ByteFormat.gbString(selectedBytes)) / 目标 \(Int(plan.targetGB)) GB")
                                    .font(.system(size: 14, weight: .bold))
                                    .monospacedDigit()
                                    .foregroundStyle(p.ink)
                                Spacer()
                                let projected = appState.diskStatus.availableGB + Double(selectedBytes) / 1_073_741_824.0
                                Text(String(format: "清理后预计可用 %.1f GB", projected))
                                    .font(.system(size: 12, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(p.primary)
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(p.chip)
                                    Capsule()
                                        .fill(progressRatio >= 1.0 ? p.success : p.primarySolid)
                                        .frame(width: max(8, geo.size.width * progressRatio))
                                }
                            }
                            .frame(height: 8)

                            if !plan.isFullyMetBySafeItems {
                                Text("纯安全项共 \(ByteFormat.gbString(plan.autoSelectedBytes))，距目标还差 \(ByteFormat.gbString(plan.shortfallBytes))。为防误删，系统未自动勾选高风险项，你可以在下方按需手动勾补。")
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.warning)
                            }
                        }
                    }

                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            // 梯队 1：自动选中的安全项
                            Text("第一梯队：可安全清理（已自动勾选 \(plan.autoSelectedItems.count) 项）")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.ink)

                            if plan.autoSelectedItems.isEmpty {
                                CuipiGroup(padding: 14) {
                                    Text("当前没有发现大体积纯安全缓存项。")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(p.mute)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            } else {
                                CuipiGroup {
                                    VStack(spacing: 0) {
                                        ForEach(Array(plan.autoSelectedItems.enumerated()), id: \.element.id) { idx, item in
                                            candidateRow(item)
                                            if idx < plan.autoSelectedItems.count - 1 {
                                                CuipiDashedDivider().padding(.horizontal, 12)
                                            }
                                        }
                                    }
                                }
                            }

                            // 梯队 3：手动勾补大项
                            if !plan.suggestedReviewItems.isEmpty {
                                Text("按需手动勾补：大体积「需确认」候选（默认不勾选）")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(p.ink)

                                CuipiGroup {
                                    VStack(spacing: 0) {
                                        ForEach(Array(plan.suggestedReviewItems.enumerated()), id: \.element.id) { idx, item in
                                            candidateRow(item)
                                            if idx < plan.suggestedReviewItems.count - 1 {
                                                CuipiDashedDivider().padding(.horizontal, 12)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("清理方式")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.mute)
                        ForEach(CleanExecutionMode.allCases) { mode in
                            let active = executionMode == mode
                            Button {
                                executionMode = mode
                                appState.cleanExecutionMode = mode
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(mode.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    Text(mode.shortTitle)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(active ? p.primary : p.mute)
                                }
                                .foregroundStyle(active ? p.primary : p.ink)
                                .padding(.horizontal, 12)
                                .frame(height: 42)
                                .background(
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .fill(active ? p.primarySoft : p.group)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        Text(executionMode.note)
                            .font(.system(size: 12))
                            .foregroundStyle(executionMode == .permanent ? p.warning : p.mute)
                        Spacer()
                        CuipiPillButton(title: "取消", kind: .neutral, height: 38) {
                            dismiss()
                        }
                        CuipiPillButton(
                            title: executionMode == .permanent
                                ? "永久删除并释放 \(ByteFormat.gbString(selectedBytes))"
                                : "移入废纸篓（\(ByteFormat.gbString(selectedBytes))）",
                            icon: executionMode == .permanent ? "trash.slash" : "trash",
                            kind: .cta,
                            height: 38,
                            isDisabled: selectedItems.isEmpty
                        ) {
                            appState.cleanExecutionMode = executionMode
                            appState.executeClean(targets: selectedItems, source: .quickClean, mode: executionMode)
                            dismiss()
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 680, height: 640)
        .onAppear {
            chosenIDs = Set(plan.autoSelectedItems.map(\.id))
            executionMode = appState.cleanExecutionMode
        }
    }

    private func candidateRow(_ item: ScanItem) -> some View {
        let checked = chosenIDs.contains(item.id)
        return Button {
            if checked {
                chosenIDs.remove(item.id)
            } else {
                chosenIDs.insert(item.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(checked ? p.primary : p.mute)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                    Text("\(item.category.rawValue) · \(item.displayPath)")
                        .font(.system(size: 11))
                        .foregroundStyle(p.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(ByteFormat.gbString(item.sizeBytes))
                    .font(.system(size: 12.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
