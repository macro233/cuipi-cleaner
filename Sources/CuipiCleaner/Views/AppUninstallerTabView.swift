import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum UninstallerSubMode: String, CaseIterable, Identifiable {
    case apps = "应用卸载"
    case orphans = "孤立残留"
    case lipo = "架构瘦身"
    case localizations = "语言瘦身"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .apps: return "trash"
        case .orphans: return "tray.full"
        case .lipo: return "cpu"
        case .localizations: return "globe"
        }
    }
}

struct AppUninstallerTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var mode: UninstallerSubMode = .apps

    // 应用卸载状态
    @State private var apps: [InstalledAppInfo] = []
    @State private var isLoadingApps: Bool = false
    @State private var selectedApp: InstalledAppInfo? = nil
    @State private var remnants: [AppRemnantItem] = []
    @State private var isLoadingRemnants: Bool = false
    @State private var checkedRemnantIDs: Set<String> = []
    @State private var filterText: String = ""
    @State private var sortMode: AppSortMode = .sizeDesc
    @State private var isDropTargeted: Bool = false

    // 孤立残留状态
    @State private var orphans: [OrphanedFileItem] = []
    @State private var isScanningOrphans: Bool = false
    @State private var hasScannedOrphans: Bool = false
    @State private var checkedOrphanIDs: Set<String> = []

    // 架构瘦身状态
    @State private var thinnableApps: [ThinnableAppItem] = []
    @State private var isScanningLipo: Bool = false
    @State private var hasScannedLipo: Bool = false
    @State private var thinningAppID: String? = nil

    // 语言瘦身状态
    @State private var localizationApps: [AppLocalizationItem] = []
    @State private var isScanningLoc: Bool = false
    @State private var hasScannedLoc: Bool = false
    @State private var checkedLocIDs: Set<String> = []

    private var filteredApps: [InstalledAppInfo] {
        let localQ = filterText.trimmingCharacters(in: .whitespaces).lowercased()
        let globalQ = appState.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let q = !localQ.isEmpty ? localQ : globalQ
        let base = q.isEmpty ? apps : apps.filter {
            $0.name.lowercased().contains(q)
                || $0.bundleID.lowercased().contains(q)
                || $0.path.lowercased().contains(q)
        }
        switch sortMode {
        case .sizeDesc:
            return base.sorted { $0.bundleSizeBytes > $1.bundleSizeBytes }
        case .nameAsc:
            return base.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private var checkedRemnantBytes: Int64 {
        remnants.filter { checkedRemnantIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    private var checkedOrphanBytes: Int64 {
        orphans.filter { checkedOrphanIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    private var checkedLocBytes: Int64 {
        localizationApps.filter { checkedLocIDs.contains($0.id) }.reduce(0) { $0 + $1.reclaimableBytes }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            modeSwitcherBar

            switch mode {
            case .apps:
                uninstallerSplitView
            case .orphans:
                orphansView
            case .lipo:
                lipoThinningView
            case .localizations:
                localizationView
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleAppDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(p.primary, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(p.primarySoft.opacity(0.45))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.app")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(p.primary)
                            Text("松开以深度扫描该 .app 的全部关联残留")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(p.primary)
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .task {
            if apps.isEmpty {
                await reloadApps()
            }
        }
    }

    // MARK: - 顶部子模式切换栏（cuipi-card-ui 实心分段胶囊）

    private var modeSwitcherBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                ForEach(UninstallerSubMode.allCases) { m in
                    let active = mode == m
                    Button {
                        mode = m
                        autoTriggerScanIfNeeded(for: m)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: m.icon)
                                .font(.system(size: 12, weight: .medium))
                            Text(m.rawValue)
                                .font(.system(size: 12.5, weight: active ? .bold : .medium))
                        }
                        .foregroundStyle(active ? p.primary : p.mute)
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(Capsule().fill(active ? p.page : Color.clear))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(Capsule().fill(p.chip))

            Spacer()

            Text("支持直接拖入任意 .app 扫描残留")
                .font(.system(size: 11.5))
                .foregroundStyle(p.mute)

            CuipiPillButton(title: "刷新", icon: "arrow.clockwise", kind: .neutral, height: 32) {
                refreshCurrentMode()
            }
        }
    }

    // MARK: - 模式 1：应用卸载

    private var uninstallerSplitView: some View {
        HStack(spacing: 14) {
            CuipiCard(padding: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    CuipiSectionHeader(
                        title: "已安装应用",
                        icon: "app.badge",
                        trailingText: "\(apps.count) 个"
                    )

                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                        TextField("筛选应用名...", text: $filterText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Capsule().fill(p.group))

                    HStack(spacing: 6) {
                        ForEach(AppSortMode.allCases) { sm in
                            let active = sortMode == sm
                            Button {
                                sortMode = sm
                            } label: {
                                Text(sm.rawValue)
                                    .font(.system(size: 11.5, weight: active ? .bold : .medium))
                                    .foregroundStyle(active ? p.primary : p.mute)
                                    .padding(.horizontal, 10)
                                    .frame(height: 24)
                                    .background(Capsule().fill(active ? p.primarySoft : p.chip))
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    if isLoadingApps {
                        ProgressView("正在扫描已安装应用...")
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            CuipiGroup {
                                LazyVStack(spacing: 0) {
                                    ForEach(Array(filteredApps.enumerated()), id: \.element.id) { idx, app in
                                        let active = selectedApp?.id == app.id
                                        Button {
                                            selectApp(app)
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                                    .resizable()
                                                    .frame(width: 26, height: 26)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 4) {
                                                        Text(app.name)
                                                            .font(.system(size: 13, weight: active ? .bold : .semibold))
                                                            .foregroundStyle(active ? p.primary : p.ink)
                                                            .lineLimit(1)
                                                        if app.isRunning {
                                                            Circle()
                                                                .fill(p.success)
                                                                .frame(width: 6, height: 6)
                                                        }
                                                    }
                                                    HStack(spacing: 4) {
                                                        Text("v\(app.version)")
                                                            .font(.system(size: 11))
                                                            .foregroundStyle(p.mute)
                                                        if app.homebrewCask != nil {
                                                            Text("brew")
                                                                .font(.system(size: 9.5, weight: .semibold))
                                                                .foregroundStyle(p.warning)
                                                                .padding(.horizontal, 5)
                                                                .frame(height: 15)
                                                                .background(Capsule().fill(p.warningSoft))
                                                        }
                                                    }
                                                }
                                                Spacer()
                                                Text(ByteFormat.gbString(app.bundleSizeBytes))
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(p.mute)
                                            }
                                            .padding(.horizontal, 10)
                                            .frame(height: 48)
                                            .background(active ? p.primarySoft : Color.clear)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if idx < filteredApps.count - 1 {
                                            CuipiDashedDivider().padding(.horizontal, 10)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .frame(width: 280)

            CuipiCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    if let app = selectedApp {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                .resizable()
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(app.name)
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(p.ink)
                                    if app.isRunning {
                                        tagPill("正在运行", fg: p.danger, bg: p.dangerSoft)
                                    }
                                    if let cask = app.homebrewCask {
                                        tagPill("Homebrew · \(cask)", fg: p.warning, bg: p.warningSoft)
                                    }
                                    if app.isAppStoreApp {
                                        tagPill("App Store", fg: p.primary, bg: p.primarySoft)
                                    }
                                }
                                let totalFound = remnants.reduce(0) { $0 + $1.sizeBytes }
                                Text("\(app.bundleID.isEmpty ? app.path : app.bundleID) · \(remnants.count) 处关联 · 共 \(ByteFormat.gbString(totalFound))")
                                    .font(.system(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(p.mute)
                                    .lineLimit(1)
                            }
                            Spacer()
                            CuipiPillButton(title: "在访达中显示", icon: "folder", kind: .neutral, height: 32) {
                                appState.revealInFinder(path: app.path)
                            }
                        }

                        if isLoadingRemnants {
                            ProgressView("正在深度检索 25 处用户/系统目录关联残留...")
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else {
                            ScrollView {
                                CuipiGroup {
                                    VStack(spacing: 0) {
                                        ForEach(Array(remnants.enumerated()), id: \.element.id) { idx, item in
                                            let checked = checkedRemnantIDs.contains(item.id)
                                            HStack(spacing: 10) {
                                                Button {
                                                    if checked { checkedRemnantIDs.remove(item.id) }
                                                    else { checkedRemnantIDs.insert(item.id) }
                                                } label: {
                                                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                        .font(.system(size: 16))
                                                        .foregroundStyle(checked ? p.primary : p.mute)
                                                }
                                                .buttonStyle(.plain)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        Text(item.name)
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(p.ink)
                                                            .lineLimit(1)
                                                        tagPill(
                                                            item.categoryLabel,
                                                            fg: item.isBundleSelf ? p.primary : (item.isSystemScope ? p.warning : p.mute),
                                                            bg: item.isBundleSelf ? p.primarySoft : (item.isSystemScope ? p.warningSoft : p.chip)
                                                        )
                                                    }
                                                    Text(item.displayPath)
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.mute)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                }

                                                Spacer()

                                                Button {
                                                    appState.revealInFinder(path: item.path)
                                                } label: {
                                                    Image(systemName: "arrow.up.right.square")
                                                        .font(.system(size: 13))
                                                        .foregroundStyle(p.mute)
                                                }
                                                .buttonStyle(.plain)
                                                .help("在访达中定位")

                                                Text(ByteFormat.gbString(item.sizeBytes))
                                                    .font(.system(size: 12.5, weight: .bold))
                                                    .monospacedDigit()
                                                    .foregroundStyle(p.ink)
                                                    .frame(width: 72, alignment: .trailing)
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(height: 52)

                                            if idx < remnants.count - 1 {
                                                CuipiDashedDivider().padding(.horizontal, 12)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        HStack {
                            Text("已勾选 \(checkedRemnantIDs.count) 项 · 共 \(ByteFormat.gbString(checkedRemnantBytes))（移入废纸篓可还原）")
                                .font(.system(size: 12))
                                .monospacedDigit()
                                .foregroundStyle(p.mute)
                            Spacer()
                            CuipiPillButton(
                                title: app.isRunning ? "退出并连同残留移入废纸篓" : "连同残留移入废纸篓",
                                icon: "trash",
                                kind: .danger,
                                height: 36,
                                isDisabled: checkedRemnantIDs.isEmpty
                            ) {
                                uninstallChecked(app: app)
                            }
                        }
                    } else {
                        VStack(spacing: 10) {
                            Image(systemName: "app.dashed")
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(p.mute)
                            Text("点击左侧应用，或将任意 .app 拖入窗口，深度扫描本体及 25 处关联残留")
                                .font(.system(size: 13))
                                .foregroundStyle(p.mute)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - 模式 2：孤立残留（Orphaned Files）

    private var orphansView: some View {
        CuipiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "孤立残留文件",
                        icon: "tray.full",
                        trailingText: hasScannedOrphans ? "\(orphans.count) 项 · \(ByteFormat.gbString(orphans.reduce(0) { $0 + $1.sizeBytes }))" : "未扫描"
                    )
                    Spacer()
                    if hasScannedOrphans && !orphans.isEmpty {
                        CuipiPillButton(title: checkedOrphanIDs.count == orphans.count ? "取消全选" : "全选", icon: "checklist", kind: .neutral, height: 32) {
                            if checkedOrphanIDs.count == orphans.count {
                                checkedOrphanIDs.removeAll()
                            } else {
                                checkedOrphanIDs = Set(orphans.map(\.id))
                            }
                        }
                    }
                    CuipiPillButton(title: isScanningOrphans ? "扫描中..." : "扫描孤立残留", icon: "magnifyingglass", kind: .primary, height: 32, isDisabled: isScanningOrphans) {
                        Task { await scanOrphans() }
                    }
                }

                Text("交叉比对已安装应用与 ~/Library 数据目录，找出应用早已卸载但仍占据磁盘的遗留文件（已自动跳过 Apple 系统、云盘与密码管理器）。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)

                if isScanningOrphans {
                    ProgressView("正在比对已安装应用并检索孤立残留...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if orphans.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScannedOrphans ? "checkmark.shield" : "tray.full")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(hasScannedOrphans ? p.success : p.mute)
                        Text(hasScannedOrphans ? "太干净了，暂未发现明显的已卸载应用孤立残留" : "点击右上角「扫描孤立残留」开始检测")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(orphans.enumerated()), id: \.element.id) { idx, item in
                                    let checked = checkedOrphanIDs.contains(item.id)
                                    HStack(spacing: 10) {
                                        Button {
                                            if checked { checkedOrphanIDs.remove(item.id) }
                                            else { checkedOrphanIDs.insert(item.id) }
                                        } label: {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 16))
                                                .foregroundStyle(checked ? p.primary : p.mute)
                                        }
                                        .buttonStyle(.plain)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(item.name)
                                                    .font(.system(size: 13, weight: .semibold))
                                                    .foregroundStyle(p.ink)
                                                    .lineLimit(1)
                                                tagPill(item.categoryLabel, fg: p.mute, bg: p.chip)
                                            }
                                            Text(item.displayPath)
                                                .font(.system(size: 11))
                                                .foregroundStyle(p.mute)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }

                                        Spacer()

                                        Button {
                                            appState.revealInFinder(path: item.path)
                                        } label: {
                                            Image(systemName: "arrow.up.right.square")
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.mute)
                                        }
                                        .buttonStyle(.plain)

                                        Text(ByteFormat.gbString(item.sizeBytes))
                                            .font(.system(size: 12.5, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.ink)
                                            .frame(width: 72, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 52)

                                    if idx < orphans.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    }

                    HStack {
                        Text("已勾选 \(checkedOrphanIDs.count) 项 · 共 \(ByteFormat.gbString(checkedOrphanBytes))（请人工确认无误后清理）")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(p.mute)
                        Spacer()
                        CuipiPillButton(
                            title: "移入废纸篓",
                            icon: "trash",
                            kind: .danger,
                            height: 36,
                            isDisabled: checkedOrphanIDs.isEmpty
                        ) {
                            trashCheckedOrphans()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 模式 3：架构瘦身（Lipo Thinning）

    private var lipoThinningView: some View {
        let arch = PearcleanerToolsService.nativeArchInfo
        return CuipiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "通用二进制架构瘦身",
                        icon: "cpu",
                        trailingText: hasScannedLipo ? "\(thinnableApps.count) 个可瘦身 · 可省 \(ByteFormat.gbString(thinnableApps.reduce(0) { $0 + $1.reclaimableBytes }))" : "未扫描"
                    )
                    Spacer()
                    CuipiPillButton(title: isScanningLipo ? "扫描中..." : "扫描可瘦身应用", icon: "magnifyingglass", kind: .primary, height: 32, isDisabled: isScanningLipo) {
                        Task { await scanLipo() }
                    }
                }

                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 13))
                        .foregroundStyle(p.primary)
                    Text("当前芯片：\(arch.displayLabel)。调用系统 lipo 移除非本机架构切片并自动重新本地签名；已跳过 Mac App Store 与系统应用。")
                        .font(.system(size: 12))
                        .foregroundStyle(p.ink)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.primarySoft))

                if isScanningLipo {
                    ProgressView("正在使用 lipo 检测通用二进制切片（Universal Binary）...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if thinnableApps.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScannedLipo ? "checkmark.circle" : "cpu")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(hasScannedLipo ? p.success : p.mute)
                        Text(hasScannedLipo ? "未发现可瘦身的第三方通用二进制应用" : "点击右上角「扫描可瘦身应用」检测可移除的冗余架构")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(thinnableApps.enumerated()), id: \.element.id) { idx, item in
                                    HStack(spacing: 10) {
                                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.appPath))
                                            .resizable()
                                            .frame(width: 28, height: 28)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text(item.appName)
                                                    .font(.system(size: 13.5, weight: .semibold))
                                                    .foregroundStyle(p.ink)
                                                    .lineLimit(1)
                                                tagPill("移除 \(item.stripArch)", fg: p.warning, bg: p.warningSoft)
                                                if item.isRunning {
                                                    tagPill("运行中", fg: p.danger, bg: p.dangerSoft)
                                                }
                                            }
                                            Text("v\(item.version) · \(item.binaries.count) 个通用二进制 · 原体积 \(ByteFormat.gbString(item.totalSizeBytes))")
                                                .font(.system(size: 11))
                                                .monospacedDigit()
                                                .foregroundStyle(p.mute)
                                        }

                                        Spacer()

                                        Text("可省 \(ByteFormat.gbString(item.reclaimableBytes))")
                                            .font(.system(size: 12.5, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.success)

                                        CuipiPillButton(
                                            title: thinningAppID == item.id ? "瘦身中..." : "立即瘦身",
                                            icon: "scissors",
                                            kind: .neutral,
                                            height: 32,
                                            isDisabled: thinningAppID != nil
                                        ) {
                                            Task { await runThinApp(item) }
                                        }
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 58)

                                    if idx < thinnableApps.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 模式 4：语言瘦身（Unused Localizations）

    private var localizationView: some View {
        CuipiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "多语言包瘦身",
                        icon: "globe",
                        trailingText: hasScannedLoc ? "\(localizationApps.count) 个应用 · 可省 \(ByteFormat.gbString(localizationApps.reduce(0) { $0 + $1.reclaimableBytes }))" : "未扫描"
                    )
                    Spacer()
                    if hasScannedLoc && !localizationApps.isEmpty {
                        CuipiPillButton(title: checkedLocIDs.count == localizationApps.count ? "取消全选" : "全选", icon: "checklist", kind: .neutral, height: 32) {
                            if checkedLocIDs.count == localizationApps.count {
                                checkedLocIDs.removeAll()
                            } else {
                                checkedLocIDs = Set(localizationApps.map(\.id))
                            }
                        }
                    }
                    CuipiPillButton(title: isScanningLoc ? "扫描中..." : "扫描冗余语言", icon: "magnifyingglass", kind: .primary, height: 32, isDisabled: isScanningLoc) {
                        Task { await scanLocalizations() }
                    }
                }

                Text("默认保留简体中文、繁体中文、英文、Base 及当前系统语言，将其他未使用的 .lproj 语言包移入废纸篓（已跳过 Mac App Store 与系统应用）。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)

                if isScanningLoc {
                    ProgressView("正在扫描应用内冗余多语言包...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if localizationApps.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScannedLoc ? "checkmark.circle" : "globe")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(hasScannedLoc ? p.success : p.mute)
                        Text(hasScannedLoc ? "未发现可清理的冗余多语言包" : "点击右上角「扫描冗余语言」开始检测")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(localizationApps.enumerated()), id: \.element.id) { idx, item in
                                    let checked = checkedLocIDs.contains(item.id)
                                    HStack(spacing: 10) {
                                        Button {
                                            if checked { checkedLocIDs.remove(item.id) }
                                            else { checkedLocIDs.insert(item.id) }
                                        } label: {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 16))
                                                .foregroundStyle(checked ? p.primary : p.mute)
                                        }
                                        .buttonStyle(.plain)

                                        Image(nsImage: NSWorkspace.shared.icon(forFile: item.appPath))
                                            .resizable()
                                            .frame(width: 26, height: 26)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(item.appName)（\(item.unusedPaths.count) 个多余语言）")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(p.ink)
                                                .lineLimit(1)
                                            Text(item.unusedCodes.prefix(12).joined(separator: ", ") + (item.unusedCodes.count > 12 ? " ..." : ""))
                                                .font(.system(size: 11))
                                                .foregroundStyle(p.mute)
                                                .lineLimit(1)
                                        }

                                        Spacer()

                                        Text(ByteFormat.gbString(item.reclaimableBytes))
                                            .font(.system(size: 12.5, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.ink)
                                            .frame(width: 72, alignment: .trailing)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(height: 54)

                                    if idx < localizationApps.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    }

                    HStack {
                        Text("已勾选 \(checkedLocIDs.count) 个应用 · 共 \(ByteFormat.gbString(checkedLocBytes))（移入废纸篓可还原）")
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(p.mute)
                        Spacer()
                        CuipiPillButton(
                            title: "清理勾选语言包",
                            icon: "trash",
                            kind: .danger,
                            height: 36,
                            isDisabled: checkedLocIDs.isEmpty
                        ) {
                            trashCheckedLocalizations()
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 辅助组件

    private func tagPill(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 7)
            .frame(height: 19)
            .background(Capsule().fill(bg))
    }

    // MARK: - 动作

    private func autoTriggerScanIfNeeded(for m: UninstallerSubMode) {
        switch m {
        case .apps:
            if apps.isEmpty && !isLoadingApps { Task { await reloadApps() } }
        case .orphans:
            if !hasScannedOrphans && !isScanningOrphans { Task { await scanOrphans() } }
        case .lipo:
            if !hasScannedLipo && !isScanningLipo { Task { await scanLipo() } }
        case .localizations:
            if !hasScannedLoc && !isScanningLoc { Task { await scanLocalizations() } }
        }
    }

    private func refreshCurrentMode() {
        switch mode {
        case .apps: Task { await reloadApps() }
        case .orphans: Task { await scanOrphans() }
        case .lipo: Task { await scanLipo() }
        case .localizations: Task { await scanLocalizations() }
        }
    }

    private func handleAppDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
            return false
        }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            var url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else if let u = item as? URL {
                url = u
            }
            guard let appURL = url, appURL.pathExtension.lowercased() == "app" else { return }
            Task { @MainActor in
                mode = .apps
                if let info = await AppUninstallerService.shared.inspectApp(at: appURL.path) {
                    if !apps.contains(where: { $0.id == info.id }) {
                        apps.insert(info, at: 0)
                    }
                    selectApp(info)
                    appState.showToast("已载入「\(info.name)」，正在扫描关联残留...")
                }
            }
        }
        return true
    }

    private func reloadApps() async {
        isLoadingApps = true
        let list = await AppUninstallerService.shared.loadInstalledApps()
        self.apps = list
        self.isLoadingApps = false
        if selectedApp == nil, let first = list.first {
            selectApp(first)
        }
    }

    private func selectApp(_ app: InstalledAppInfo) {
        selectedApp = app
        isLoadingRemnants = true
        remnants = []
        checkedRemnantIDs = []
        Task {
            let found = await AppUninstallerService.shared.findRemnants(for: app)
            self.remnants = found
            self.checkedRemnantIDs = Set(found.map(\.id))
            self.isLoadingRemnants = false
        }
    }

    private func uninstallChecked(app: InstalledAppInfo) {
        let targets = remnants.filter { checkedRemnantIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        Task {
            if app.isRunning {
                appState.showToast("正在退出「\(app.name)」...")
                await AppUninstallerService.shared.quitRunningApp(app)
            }
            let res = await Task.detached(priority: .userInitiated) {
                AppUninstallerService.shared.moveRemnantsToTrash(targets, app: app)
            }.value
            appState.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
            appState.diskStatus = SystemDataScanner.currentDiskStatus()
            let bundleRemoved = !FileManager.default.fileExists(atPath: app.path)
            if bundleRemoved {
                apps.removeAll { $0.id == app.id }
                selectedApp = apps.first
                if let next = selectedApp { selectApp(next) }
            }
            if res.failures.isEmpty {
                if bundleRemoved {
                    appState.showToast("已将「\(app.name)」及 \(res.succeededCount) 处残留（\(ByteFormat.gbString(res.trashedBytes))）移入废纸篓，清空废纸篓后释放空间")
                } else {
                    appState.showToast("「\(app.name)」本体未能移入废纸篓（已处理 \(res.succeededCount) 项残留），请检查权限后重试")
                }
            } else {
                appState.reportToolResult(res, title: "卸载「\(app.name)」")
            }
            if !bundleRemoved { selectApp(app) }
        }
    }

    private func scanOrphans() async {
        isScanningOrphans = true
        if apps.isEmpty {
            apps = await AppUninstallerService.shared.loadInstalledApps()
        }
        let found = await PearcleanerToolsService.shared.scanOrphanedFiles(installedApps: apps)
        orphans = found
        checkedOrphanIDs = []
        hasScannedOrphans = true
        isScanningOrphans = false
    }

    private func trashCheckedOrphans() {
        let targets = orphans.filter { checkedOrphanIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                PearcleanerToolsService.shared.moveOrphansToTrash(targets)
            }.value
            appState.reportToolResult(res, title: "孤立残留清理")
            await scanOrphans()
        }
    }

    private func scanLipo() async {
        isScanningLipo = true
        if apps.isEmpty {
            apps = await AppUninstallerService.shared.loadInstalledApps()
        }
        let found = await PearcleanerToolsService.shared.scanThinnableApps(installedApps: apps)
        thinnableApps = found
        hasScannedLipo = true
        isScanningLipo = false
    }

    private func runThinApp(_ item: ThinnableAppItem) async {
        thinningAppID = item.id
        if item.isRunning, let match = apps.first(where: { $0.id == item.appPath }) {
            appState.showToast("正在退出「\(item.appName)」以执行架构瘦身...")
            await AppUninstallerService.shared.quitRunningApp(match)
        }
        let res = await PearcleanerToolsService.shared.thinApp(item)
        thinningAppID = nil
        appState.diskStatus = SystemDataScanner.currentDiskStatus()
        if res.succeededCount > 0 {
            appState.showToast("已瘦身「\(item.appName)」，实际释放 \(ByteFormat.gbString(res.freedBytes))")
            thinnableApps.removeAll { $0.id == item.id }
        } else {
            appState.showToast("瘦身「\(item.appName)」失败：\(res.errorMessage ?? "可能需要管理员权限")")
        }
    }

    private func scanLocalizations() async {
        isScanningLoc = true
        if apps.isEmpty {
            apps = await AppUninstallerService.shared.loadInstalledApps()
        }
        let found = await PearcleanerToolsService.shared.scanUnusedLocalizations(installedApps: apps)
        localizationApps = found
        checkedLocIDs = Set(found.map(\.id))
        hasScannedLoc = true
        isScanningLoc = false
    }

    private func trashCheckedLocalizations() {
        let targets = localizationApps.filter { checkedLocIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                PearcleanerToolsService.shared.removeUnusedLocalizations(for: targets)
            }.value
            appState.reportToolResult(res, title: "语言包清理")
            await scanLocalizations()
        }
    }
}
