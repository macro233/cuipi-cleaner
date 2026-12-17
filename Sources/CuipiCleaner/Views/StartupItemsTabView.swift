import AppKit
import SwiftUI

struct StartupItemsTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var items: [StartupItemInfo] = []
    @State private var isLoading: Bool = false
    @State private var selectedSource: StartupSource? = nil
    @State private var showAppleItems: Bool = false
    @State private var busyIDs: Set<String> = []
    @State private var localFilter: String = ""

    private var visibleItems: [StartupItemInfo] {
        items.filter { showAppleItems || !$0.isApple }
    }

    private var filteredItems: [StartupItemInfo] {
        var list = visibleItems
        if let source = selectedSource {
            list = list.filter { $0.source == source }
        }
        let q = [localFilter, appState.searchText]
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
            .first { !$0.isEmpty } ?? ""
        if !q.isEmpty {
            list = list.filter {
                $0.name.lowercased().contains(q)
                    || $0.label.lowercased().contains(q)
                    || $0.displayPath.lowercased().contains(q)
            }
        }
        return list
    }

    private var orphanUserAgents: [StartupItemInfo] {
        visibleItems.filter { $0.source == .userAgent && $0.state == .orphaned && !$0.isApple }
    }

    private var hasLoginItems: Bool {
        selectedSource == .loginItem || filteredItems.contains { $0.source == .loginItem }
    }

    var body: some View {
        HStack(spacing: 14) {
            sourceListCard
                .frame(width: 280)

            itemListCard
                .frame(maxWidth: .infinity)
        }
        .task {
            if items.isEmpty {
                await reload()
            }
        }
    }

    // MARK: - 左侧来源分类

    private var sourceListCard: some View {
        CuipiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                CuipiSectionHeader(title: "启动项", icon: "power", trailingText: "\(visibleItems.count) 项")

                CuipiGroup {
                    VStack(spacing: 0) {
                        sourceRow(title: "全部", icon: "square.grid.2x2", count: visibleItems.count, source: nil)
                        ForEach(StartupSource.allCases) { source in
                            CuipiDashedDivider().padding(.horizontal, 10)
                            sourceRow(
                                title: source.rawValue,
                                icon: source.icon,
                                count: visibleItems.filter { $0.source == source }.count,
                                source: source
                            )
                        }
                    }
                }

                Spacer(minLength: 0)

                Text("用户启动代理可直接开关；系统项操作时会弹管理员密码；登录项由 macOS 统一管理。")
                    .font(.system(size: 11))
                    .foregroundStyle(p.mute)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func sourceRow(title: String, icon: String, count: Int, source: StartupSource?) -> some View {
        let active = selectedSource == source
        return Button {
            selectedSource = source
        } label: {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(active ? p.primary : p.mute)
                Text(title)
                    .font(.system(size: 13, weight: active ? .bold : .medium))
                    .foregroundStyle(active ? p.primary : p.ink)
                Spacer()
                Text("\(count)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(p.mute)
            }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(active ? p.primarySoft : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 右侧清单

    private var itemListCard: some View {
        CuipiCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: selectedSource?.icon ?? "power")
                        .font(.system(size: 16))
                        .foregroundStyle(p.ink)
                    Text(selectedSource?.rawValue ?? "全部启动项")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(p.ink)
                    Text("\(filteredItems.count) 项")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(p.mute)
                    Spacer()

                    CuipiPillButton(
                        title: "显示 Apple 项",
                        icon: showAppleItems ? "apple.logo" : "eye.slash",
                        kind: showAppleItems ? .selected : .neutral,
                        height: 32
                    ) {
                        showAppleItems.toggle()
                    }

                    CuipiPillButton(
                        title: "清理失效项\(orphanUserAgents.isEmpty ? "" : "（\(orphanUserAgents.count)）")",
                        icon: "bandage",
                        kind: .neutral,
                        height: 32,
                        isDisabled: orphanUserAgents.isEmpty
                    ) {
                        cleanOrphans()
                    }

                    CuipiPillButton(
                        title: "刷新",
                        icon: "arrow.clockwise",
                        kind: .neutral,
                        height: 32,
                        isDisabled: isLoading
                    ) {
                        Task { await reload() }
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(p.mute)
                    TextField("筛选启动项名称、标识或路径...", text: $localFilter)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Capsule().fill(p.group))

                if isLoading {
                    ProgressView("正在扫描启动项...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredItems.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "power.dotted")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(p.mute)
                        Text("没有匹配的启动项")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filteredItems.enumerated()), id: \.element.id) { idx, item in
                                    itemRow(item)
                                    if idx < filteredItems.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                    }

                    footer(orphans: orphanUserAgents)
                }

                if hasLoginItems {
                    HStack(spacing: 8) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                        Text("登录项由 macOS 的「登录项与扩展」统一管理，这里仅展示并支持跳转。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                        Spacer()
                        CuipiPillButton(title: "打开系统设置", icon: "gearshape", kind: .neutral, height: 32) {
                            openLoginItemsSettings()
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.group))
                }
            }
        }
    }

    private func itemRow(_ item: StartupItemInfo) -> some View {
        HStack(spacing: 10) {
            itemIcon(item)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                    Text(item.source.rawValue)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.mute)
                        .padding(.horizontal, 6)
                        .frame(height: 18)
                        .background(Capsule().fill(p.chip))
                    if item.isApple {
                        Text("系统")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.chipInk)
                            .padding(.horizontal, 6)
                            .frame(height: 18)
                            .background(Capsule().fill(p.group))
                    }
                }
                Text("\(item.label) · \(item.displayPath)")
                    .font(.system(size: 11))
                    .foregroundStyle(p.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            statusBadge(item.state)

            if item.isManageable && item.state != .orphaned {
                if busyIDs.contains(item.id) {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 40)
                } else {
                    Toggle("", isOn: Binding(
                        get: { item.state != .disabled },
                        set: { newValue in toggle(item, enabled: newValue) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                }
            }

            Button {
                reveal(item)
            } label: {
                Image(systemName: "folder")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(p.mute)
                    .frame(width: 32, height: 28)
                    .background(Capsule().fill(p.chip))
            }
            .buttonStyle(.plain)
            .help("在访达中显示")
        }
        .padding(.horizontal, 12)
        .frame(height: 52)
    }

    @ViewBuilder
    private func itemIcon(_ item: StartupItemInfo) -> some View {
        if let bundlePath = item.appBundlePath,
           FileManager.default.fileExists(atPath: bundlePath) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: bundlePath))
                .resizable()
                .frame(width: 26, height: 26)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(p.chip)
                Image(systemName: item.source.icon)
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)
            }
            .frame(width: 26, height: 26)
        }
    }

    private func statusBadge(_ state: StartupLoadState) -> some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusColor(state))
                .frame(width: 7, height: 7)
            Text(state.label)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(statusColor(state))
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func statusColor(_ state: StartupLoadState) -> Color {
        switch state {
        case .loaded: return p.success
        case .unloaded: return p.mute
        case .disabled: return p.warning
        case .orphaned: return p.danger
        case .registered: return p.primary
        case .unknown: return p.mute
        }
    }

    private func footer(orphans: [StartupItemInfo]) -> some View {
        HStack(spacing: 8) {
            if orphans.isEmpty {
                Text("失效项：启动配置还在，但程序已被删除，可安全清理")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)
            } else {
                Text("发现 \(orphans.count) 个失效启动项，清理后移入废纸篓可还原")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.danger)
            }
            Spacer()
            if !orphans.isEmpty {
                CuipiPillButton(title: "清理失效项", icon: "trash", kind: .danger, height: 32) {
                    cleanOrphans()
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(p.group))
    }

    // MARK: - 动作

    private func reload() async {
        isLoading = true
        let scanned = await StartupItemsService.shared.scan()
        items = scanned
        isLoading = false
    }

    private func toggle(_ item: StartupItemInfo, enabled: Bool) {
        busyIDs.insert(item.id)
        Task {
            let result = await StartupItemsService.shared.setEnabled(item, enabled: enabled)
            let newState = await StartupItemsService.shared.refreshState(for: item)
            if let idx = items.firstIndex(where: { $0.id == item.id }) {
                items[idx] = item.with(state: newState)
            }
            busyIDs.remove(item.id)
            appState.showToast(result.message)
        }
    }

    private func cleanOrphans() {
        let targets = orphanUserAgents
        guard !targets.isEmpty else { return }
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                StartupItemsService.shared.trashOrphanUserAgents(targets)
            }.value
            appState.auditRecords = SafeTrashExecutor.shared.loadAuditRecords()
            appState.showToast("已清理 \(result.succeededCount) 个失效启动项（移入废纸篓可还原）")
            await reload()
        }
    }

    private func reveal(_ item: StartupItemInfo) {
        let path = item.plistPath ?? item.appBundlePath ?? item.executablePath
        guard let path else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func openLoginItemsSettings() {
        let urls = [
            "x-apple.systempreferences:com.apple.LoginItems-Settings.extension",
            "x-apple.systempreferences:com.apple.preferences.users"
        ]
        for string in urls {
            if let url = URL(string: string), NSWorkspace.shared.open(url) { return }
        }
    }
}