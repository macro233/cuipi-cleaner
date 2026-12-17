import Charts
import SwiftUI

struct OverviewTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p
    private static let liveSnapshotID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                LiveSystemMetricsBar(
                    monitor: appState.systemMonitor,
                    diskStatus: appState.diskStatus,
                    thresholdGB: appState.autoDaemon.config.thresholdGB
                )

                // 上半部分：环形图 + 三档分类汇总卡片
                CuipiCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        CuipiSectionHeader(
                            title: "系统数据分布",
                            icon: "chart.pie",
                            trailingText: "总计 \(ByteFormat.gbString(appState.totalScannedBytes))"
                        )

                        HStack(spacing: 24) {
                            donutChart
                                .frame(width: 200, height: 200)

                            VStack(spacing: 10) {
                                tierSummaryRow(
                                    tier: .safe,
                                    bytes: appState.safeBytes,
                                    count: appState.items.filter { $0.tier == .safe }.count,
                                    accent: p.success,
                                    soft: p.successSoft,
                                    desc: "缓存、日志、可重建构建产物，可放心清理"
                                )
                                tierSummaryRow(
                                    tier: .review,
                                    bytes: appState.reviewBytes,
                                    count: appState.items.filter { $0.tier == .review }.count,
                                    accent: p.warning,
                                    soft: p.warningSoft,
                                    desc: "应用数据、容器、AI 模型、旧安装包（支持 AI 逐项判断能不能删）"
                                )
                                tierSummaryRow(
                                    tier: .manual,
                                    bytes: appState.manualBytes,
                                    count: appState.items.filter { $0.tier == .manual }.count,
                                    accent: p.mute,
                                    soft: p.chip,
                                    desc: "模拟器运行时与受保护系统容器，禁止直接误删"
                                )
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }

                // 下半部分：空间趋势图 + TOP 空间大户
                HStack(alignment: .top, spacing: 16) {
                    CuipiCard(padding: 20) {
                        VStack(alignment: .leading, spacing: 12) {
                            CuipiSectionHeader(
                                title: "可用空间趋势",
                                icon: "chart.xyaxis.line",
                                trailingText: String(format: "当前 %.1f / %.0f GB", appState.diskStatus.availableGB, appState.diskStatus.totalGB)
                            )
                            trendChart
                                .frame(height: 165)
                        }
                    }
                    .frame(maxWidth: .infinity)

                    CuipiCard(padding: 20) {
                        VStack(alignment: .leading, spacing: 12) {
                            CuipiSectionHeader(
                                title: "体积最大项",
                                icon: "flame",
                                trailingText: "查看全部"
                            )
                            .onTapGesture {
                                appState.selectedCategory = nil
                                appState.selectedTier = nil
                                appState.selectedTab = .systemData
                            }

                            CuipiGroup {
                                VStack(spacing: 0) {
                                    let topItems = Array(appState.items.prefix(4))
                                    if topItems.isEmpty {
                                        Text(appState.isScanning ? "正在扫描本机系统数据..." : "暂无扫描结果")
                                            .font(.system(size: 13))
                                            .foregroundStyle(p.mute)
                                            .frame(maxWidth: .infinity, minHeight: 140)
                                    } else {
                                        ForEach(Array(topItems.enumerated()), id: \.element.id) { idx, item in
                                            HStack(spacing: 10) {
                                                Image(systemName: item.category.icon)
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(p.mute)
                                                    .frame(width: 18)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(item.name)
                                                        .font(.system(size: 13, weight: .semibold))
                                                        .foregroundStyle(p.ink)
                                                        .lineLimit(1)
                                                    Text(item.category.rawValue)
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.mute)
                                                }
                                                Spacer()
                                                Text(ByteFormat.gbString(item.sizeBytes))
                                                    .font(.system(size: 12.5, weight: .bold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(p.ink)
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(height: 44)

                                            if idx < topItems.count - 1 {
                                                CuipiDashedDivider().padding(.horizontal, 12)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 16)
        }
    }

    private var donutChart: some View {
        let totals = appState.categoryTotals()
        return ZStack {
            if totals.isEmpty {
                Circle()
                    .stroke(p.group, lineWidth: 26)
                    .padding(14)
            } else {
                Chart(totals, id: \.category) { entry in
                    SectorMark(
                        angle: .value("大小", Double(entry.bytes)),
                        innerRadius: .ratio(0.64),
                        angularInset: 2
                    )
                    .cornerRadius(6)
                    .foregroundStyle(entry.category.chartColor)
                }
            }

            VStack(spacing: 6) {
                if appState.isScanning {
                    ProgressView()
                        .controlSize(.small)
                    Text("\(Int(appState.scanProgress * 100))%")
                        .font(.system(size: 15, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(p.primary)
                } else if appState.items.isEmpty {
                    CuipiPillButton(title: "开始扫描", icon: "magnifyingglass", kind: .cta, height: 34) {
                        appState.startScan()
                    }
                } else {
                    Text("系统数据")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(p.mute)
                    Text(ByteFormat.gbString(appState.totalScannedBytes))
                        .font(.system(size: 18, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(p.ink)
                }
            }
        }
    }

    private func tierSummaryRow(
        tier: SafetyTier,
        bytes: Int64,
        count: Int,
        accent: Color,
        soft: Color,
        desc: String
    ) -> some View {
        Button {
            appState.selectedTier = tier
            appState.selectedTab = .systemData
        } label: {
            HStack(spacing: 12) {
                Text(tier.rawValue)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(soft))

                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) 项")
                        .font(.system(size: 13, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(p.ink)
                    Text(desc)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                        .lineLimit(1)
                }

                Spacer()

                Text(ByteFormat.gbString(bytes))
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)

                if tier == .safe && bytes > 0 {
                    CuipiPillButton(title: "立即清理", kind: .success, height: 32) {
                        appState.openQuickCleanSafeOnly()
                    }
                } else if tier == .review && count > 0 {
                    CuipiPillButton(
                        title: appState.isAnalyzingAI ? "分析中..." : "AI 判断",
                        icon: "sparkles",
                        kind: .primary,
                        height: 32,
                        isDisabled: appState.isAnalyzingAI
                    ) {
                        appState.selectedTier = .review
                        appState.selectedTab = .systemData
                        appState.runAIAnalysis()
                    }
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(p.mute)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(p.group)
            )
        }
        .buttonStyle(.plain)
    }

    private var trendChart: some View {
        var chartPoints = appState.snapshots
        if appState.diskStatus.totalBytes > 0,
           (chartPoints.last.map { Date().timeIntervalSince($0.date) > 120 } ?? true) {
            chartPoints.append(
                ScanSnapshot(
                    id: Self.liveSnapshotID,
                    date: Date(),
                    totalSystemDataBytes: appState.totalScannedBytes,
                    safeBytes: appState.safeBytes,
                    reviewBytes: appState.reviewBytes,
                    manualBytes: appState.manualBytes,
                    diskAvailableBytes: appState.diskStatus.availableBytes
                )
            )
        }
        return Group {
            if chartPoints.count < 2 {
                VStack(spacing: 8) {
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(p.mute)
                    Text("已记录 \(chartPoints.count) 次扫描快照，后续扫描将自动绘制空间变化趋势")
                        .font(.system(size: 12))
                        .foregroundStyle(p.mute)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.group))
            } else {
                Chart(chartPoints) { snap in
                    let availGB = Double(snap.diskAvailableBytes) / 1_073_741_824.0
                    LineMark(
                        x: .value("时间", snap.date),
                        y: .value("可用 GB", availGB)
                    )
                    .foregroundStyle(p.primary)
                    .interpolationMethod(.catmullRom)

                    AreaMark(
                        x: .value("时间", snap.date),
                        y: .value("可用 GB", availGB)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [p.primary.opacity(0.22), p.primary.opacity(0.01)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.catmullRom)

                    RuleMark(y: .value("自动清理阈值", appState.autoDaemon.config.thresholdGB))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(p.danger.opacity(0.75))
                }
                .chartYAxisLabel("GB")
            }
        }
    }
}

/// 首页顶部实时硬件与网速状态条（独立观察 SystemMonitorService，不触发整页重绘）
private struct LiveSystemMetricsBar: View {
    @ObservedObject var monitor: SystemMonitorService
    let diskStatus: DiskStatus
    let thresholdGB: Double
    @Environment(\.palette) private var p

    var body: some View {
        let isLowDisk = diskStatus.availableGB < thresholdGB
        CuipiCard(padding: 14) {
            HStack(spacing: 12) {
                metricCell(
                    icon: "arrow.down.circle",
                    title: "实时下载",
                    value: SystemMetrics.formatSpeed(monitor.metrics.downloadBytesPerSec),
                    tint: p.primary
                )
                metricCell(
                    icon: "arrow.up.circle",
                    title: "实时上传",
                    value: SystemMetrics.formatSpeed(monitor.metrics.uploadBytesPerSec),
                    tint: p.success
                )
                metricCell(
                    icon: "cpu",
                    title: "CPU 占用",
                    value: String(format: "%.0f%%", monitor.metrics.cpuUsagePercent),
                    tint: p.ink
                )
                metricCell(
                    icon: "memorychip",
                    title: "内存占用",
                    value: String(format: "%.1f / %.0f GB", monitor.metrics.memoryUsedGB, monitor.metrics.memoryTotalGB),
                    tint: p.warning
                )
                metricCell(
                    icon: "internaldrive",
                    title: "磁盘剩余",
                    value: String(format: "%.1f / %.0f GB", diskStatus.availableGB, diskStatus.totalGB),
                    tint: isLowDisk ? p.danger : p.primary,
                    valueColor: isLowDisk ? p.danger : nil
                )
            }
        }
    }

    private func metricCell(icon: String, title: String, value: String, tint: Color, valueColor: Color? = nil) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11))
                    .foregroundStyle(p.mute)
                Text(value)
                    .font(.system(size: 13, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(valueColor ?? p.ink)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.group))
    }
}
