import SwiftUI

/// 主窗口：严格融合参考图布局（顶栏品牌+搜索、左侧純白 20px 浮卡控制台+墨黑大胶囊主按钮、
/// 右侧下划线横向 Tab + 干净条目列表）与脆皮卡片风令牌体系。
struct MainView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    var body: some View {
        ZStack(alignment: .bottom) {
            p.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                topHeaderBar
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                HStack(alignment: .top, spacing: 22) {
                    leftControlCard
                        .frame(width: 286)

                    rightWorkspace
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 22)
            }

            if let toast = appState.toastMessage {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 14, weight: .medium))
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 18)
                .frame(height: 38)
                .background(Capsule().fill(p.ctaSolid))
                .shadow(color: p.shadowPrimary, radius: 14, x: 0, y: 6)
                .padding(.bottom, 24)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: appState.toastMessage)
        .sheet(isPresented: $appState.showQuickCleanSheet) {
            if let plan = appState.activeQuickPlan {
                QuickCleanSheet(plan: plan)
                    .environmentObject(appState)
                    .environment(\.palette, p)
            }
        }
        .sheet(item: $appState.cleanReport) { report in
            CleanReportSheet(report: report)
                .environmentObject(appState)
                .environment(\.palette, p)
        }
    }

    // MARK: - 顶栏（参考图左上圆形黑标 + 粗体名 + 右侧胶囊搜索与工具）

    private var topHeaderBar: some View {
        HStack(spacing: 14) {
            HStack(spacing: 10) {
                if let url = Bundle.main.url(forResource: "BrandLogo", withExtension: "png"),
                   let nsImg = NSImage(contentsOf: url) {
                    Image(nsImage: nsImg)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(p.ink)
                        .frame(width: 28, height: 28)
                } else {
                    ZStack {
                        Circle()
                            .fill(p.ctaSolid)
                            .frame(width: 30, height: 30)
                        Image(systemName: "sparkles")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.ctaInk)
                    }
                }
                Text("脆皮清理")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(p.ink)
                    .fixedSize(horizontal: true, vertical: false)

                // 当前剩余空间胶囊提示
                let availGB = appState.diskStatus.availableGB
                let totalGB = appState.diskStatus.totalGB
                let isLow = availGB < appState.autoDaemon.config.thresholdGB
                HStack(spacing: 5) {
                    Circle()
                        .fill(isLow ? p.danger : p.success)
                        .frame(width: 7, height: 7)
                    Text(String(format: "剩余 %.1f / %.0f GB", availGB, totalGB))
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isLow ? p.danger : p.ink)
                }
                .padding(.horizontal, 11)
                .frame(height: 28)
                .background(Capsule().fill(isLow ? p.dangerSoft : p.page))
                .help(String(format: "含系统可清除空间 %.1f GB · 物理空闲 %.1f GB", availGB, appState.diskStatus.realFreeGB))
            }

            Spacer()

            // 参考图风格胶囊搜索框
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(p.mute)
                TextField("搜索路径、应用名或分类...", text: $appState.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .foregroundStyle(p.ink)
                    .onChange(of: appState.searchText) { _, newValue in
                        if !newValue.isEmpty {
                            let searchableTabs: Set<MainTab> = [.systemData, .uninstaller, .startupItems, .media, .updater]
                            if !searchableTabs.contains(appState.selectedTab) {
                                appState.selectedTab = .systemData
                            }
                        }
                    }
                if !appState.searchText.isEmpty {
                    Button {
                        appState.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(width: 260, height: 36)
            .background(Capsule().fill(p.page))

            CuipiPillButton(
                title: appState.isScanning ? "扫描中..." : (appState.items.isEmpty ? "开始扫描" : "重新扫描"),
                icon: "arrow.clockwise",
                kind: .neutral,
                height: 36,
                isDisabled: appState.isScanning
            ) {
                appState.startScan()
            }

            Button {
                appState.isDarkTheme.toggle()
            } label: {
                Image(systemName: appState.isDarkTheme ? "sun.max" : "moon")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(p.ink)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(p.page))
            }
            .buttonStyle(.plain)
            .help(appState.isDarkTheme ? "切换浅色主题" : "切换暗色主题")
        }
    }

    // MARK: - 左侧纯白 20px 浮卡控制台（融合参考图左侧滤镜卡片 + 脆皮风）

    private var leftControlCard: some View {
        CuipiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        // 区块 1：快速腾空间（核心需求 1）
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("快速腾空间")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(p.ink)
                                    .fixedSize(horizontal: true, vertical: false)
                                Spacer()
                                if appState.safeBytes > 0 {
                                    Button {
                                        appState.openQuickCleanSafeOnly()
                                    } label: {
                                        Text("一键清 \(ByteFormat.gbString(appState.safeBytes))")
                                            .font(.system(size: 11.5, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .frame(height: 24)
                                            .background(Capsule().fill(p.success))
                                    }
                                    .buttonStyle(.plain)
                                    .help("立即预览并清理全部「可安全清理」项")
                                } else {
                                    Text("0 KB 可清")
                                        .font(.system(size: 12, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(p.mute)
                                }
                            }

                            HStack(spacing: 8) {
                                ForEach([20.0, 50.0, 100.0], id: \.self) { gb in
                                    let active = appState.quickTargetGB == gb
                                    Button {
                                        appState.quickTargetGB = gb
                                    } label: {
                                        Text("\(Int(gb)) GB")
                                            .font(.system(size: 13, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(active ? p.primary : p.chipInk)
                                            .frame(maxWidth: .infinity)
                                            .frame(height: 34)
                                            .background(Capsule().fill(active ? p.primarySoft : p.chip))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // 区块 2：AI 删除判断（推荐打勾 / 一键采纳）
                        VStack(alignment: .leading, spacing: 8) {
                            CuipiSectionHeader(
                                title: "AI 删除判断",
                                trailingText: appState.aiJudgments.isEmpty
                                    ? "未分析"
                                    : "已判 \(appState.aiJudgments.count) · 荐删 \(appState.aiRecommendedItems.count)"
                            )

                            CuipiGroup(padding: 10) {
                                VStack(spacing: 8) {
                                    CuipiPillButton(
                                        title: appState.isAnalyzingAI ? "AI 正在逐项判断..." : "AI 帮我判断能不能删",
                                        icon: "sparkles",
                                        kind: .primary,
                                        height: 34,
                                        fullWidth: true,
                                        isDisabled: appState.isAnalyzingAI || appState.isScanning
                                    ) {
                                        appState.selectedTab = .systemData
                                        appState.runAIAnalysis()
                                    }

                                    if !appState.aiRecommendedItems.isEmpty {
                                        CuipiPillButton(
                                            title: "一键勾选 AI 推荐（\(ByteFormat.gbString(appState.aiRecommendedBytes))）",
                                            icon: "checkmark.circle",
                                            kind: .success,
                                            height: 32,
                                            fullWidth: true
                                        ) {
                                            appState.selectAllAIRecommended()
                                        }
                                    } else {
                                        Text("专攻「需确认」文件：区分删了回不来但无所谓 vs 重要数据")
                                            .font(.system(size: 11))
                                            .foregroundStyle(p.mute)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                }
                            }
                        }

                        // 区块 3：安全档位快筛
                        VStack(alignment: .leading, spacing: 8) {
                            CuipiSectionHeader(
                                title: "安全档位",
                                trailingText: appState.selectedTier == nil ? "全部 \(appState.items.count) 项" : "清除筛选"
                            )
                            .onTapGesture {
                                appState.selectedTier = nil
                            }

                            HStack(spacing: 8) {
                                ForEach(SafetyTier.allCases) { tier in
                                    let selected = appState.selectedTier == tier
                                    Button {
                                        appState.selectedTier = (selected ? nil : tier)
                                        appState.selectedTab = .systemData
                                    } label: {
                                        VStack(spacing: 4) {
                                            Image(systemName: tier.icon)
                                                .font(.system(size: 14, weight: .regular))
                                            Text(tier.shortLabel)
                                                .font(.system(size: 11, weight: .semibold))
                                                .lineLimit(1)
                                        }
                                        .foregroundStyle(selected ? p.primary : p.ink)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 46)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(selected ? p.primarySoft : p.group)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        // 区块 4：系统数据 7 大分类（恢复核心分类与实时体积）
                        VStack(alignment: .leading, spacing: 8) {
                            CuipiSectionHeader(
                                title: "系统数据分类",
                                trailingText: appState.selectedCategory == nil ? nil : "全部"
                            )
                            .onTapGesture {
                                appState.selectedCategory = nil
                            }

                            CuipiGroup {
                                VStack(spacing: 0) {
                                    let totalsMap = Dictionary(
                                        uniqueKeysWithValues: appState.categoryTotals().map { ($0.category, $0.bytes) }
                                    )
                                    let allCats = ScanCategory.allCases
                                    ForEach(Array(allCats.enumerated()), id: \.element) { idx, cat in
                                        let bytes = totalsMap[cat] ?? 0
                                        let isSelected = appState.selectedCategory == cat
                                        Button {
                                            appState.selectedCategory = isSelected ? nil : cat
                                            appState.selectedTab = .systemData
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: cat.icon)
                                                    .font(.system(size: 13, weight: .regular))
                                                    .foregroundStyle(isSelected ? p.primary : p.mute)
                                                    .frame(width: 18)
                                                Text(cat.rawValue)
                                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                                    .foregroundStyle(isSelected ? p.primary : p.ink)
                                                    .lineLimit(1)
                                                Spacer()
                                                Text(ByteFormat.gbString(bytes))
                                                    .font(.system(size: 12, weight: .medium))
                                                    .monospacedDigit()
                                                    .foregroundStyle(p.mute)
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(height: 34)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if idx < allCats.count - 1 {
                                            CuipiDashedDivider().padding(.horizontal, 12)
                                        }
                                    }
                                }
                            }
                        }

                        // 区块 5：低空间自动清除快捷开关（核心需求 2）
                        let availGB = appState.diskStatus.availableGB
                        let thresholdGB = appState.autoDaemon.config.thresholdGB
                        let isBelowThreshold = availGB < thresholdGB
                        CuipiGroup(padding: 12) {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 10) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("低空间自动清除")
                                            .font(.system(size: 13, weight: .bold))
                                            .foregroundStyle(p.ink)
                                        Text(isBelowThreshold
                                             ? String(format: "剩余 %.1f GB（已低于 %.0f GB）", availGB, thresholdGB)
                                             : String(format: "低于 %.0f GB 自动触发", thresholdGB))
                                            .font(.system(size: 11.5))
                                            .monospacedDigit()
                                            .foregroundStyle(isBelowThreshold ? p.danger : p.mute)
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: { appState.autoDaemon.config.enabled },
                                        set: { newVal in
                                            appState.setAutoCleanEnabled(newVal)
                                        }
                                    ))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                }

                                if appState.autoDaemon.config.enabled {
                                    CuipiDashedDivider()

                                    Text(appState.autoDaemon.shortStatusText)
                                        .font(.system(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(p.mute)
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        CuipiPillButton(
                                            title: appState.autoDaemon.isEvaluating ? "清理中..." : "立即触发",
                                            icon: "bolt.circle",
                                            kind: isBelowThreshold ? .primary : .neutral,
                                            height: 32,
                                            fullWidth: true,
                                            isDisabled: appState.autoDaemon.isEvaluating
                                        ) {
                                            appState.triggerAutoCheckNow()
                                        }

                                        CuipiPillButton(
                                            title: "设置",
                                            kind: .neutral,
                                            height: 32
                                        ) {
                                            appState.selectedTab = .autoGuard
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 底部固定：参考图标志性深墨黑大胶囊主 CTA（永不被挤出视野）
                CuipiPillButton(
                    title: "立即凑单腾出 \(Int(appState.quickTargetGB)) GB",
                    icon: "bolt",
                    kind: .cta,
                    height: 42,
                    fullWidth: true,
                    isDisabled: appState.isScanning
                ) {
                    appState.openQuickClean(targetGB: appState.quickTargetGB)
                }
            }
        }
    }

    private func quickNavRow(icon: String, title: String, badge: String, tab: MainTab) -> some View {
        let active = appState.selectedTab == tab
        return Button {
            appState.selectedTab = tab
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(active ? p.primary : p.mute)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 12.5, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? p.primary : p.ink)
                    .lineLimit(1)
                Spacer()
                Text(badge)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(p.mute)
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧主工作区（参考图横向 Tab + 下划线指示条）

    private var rightWorkspace: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 16) {
                        ForEach(MainTab.allCases) { tab in
                            let active = appState.selectedTab == tab
                            Button {
                                appState.selectedTab = tab
                            } label: {
                                Text(tab.rawValue)
                                    .font(.system(size: 13.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? p.ink : p.mute)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .padding(.bottom, 8)
                                    .overlay(alignment: .bottom) {
                                        Rectangle()
                                            .fill(active ? p.ink : Color.clear)
                                            .frame(height: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if appState.isScanning || appState.isAnalyzingAI {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                        Text(appState.isAnalyzingAI ? appState.aiStatusText : appState.scanStatusText)
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                            .lineLimit(1)
                    }
                }
            }
            .padding(.horizontal, 4)

            Group {
                switch appState.selectedTab {
                case .overview:
                    OverviewTabView()
                case .systemData:
                    SystemDataTabView()
                case .tools:
                    ToolsTabView()
                case .uninstaller:
                    AppUninstallerTabView()
                case .startupItems:
                    StartupItemsTabView()
                case .media:
                    MediaCleanerTabView()
                case .updater:
                    GitHubUpdaterTabView()
                case .ipaPush:
                    IPAPushTabView()
                case .autoGuard:
                    AutoGuardTabView()
                case .audit:
                    AuditTabView()
                case .settings:
                    SettingsTabView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
