import AppKit
import SwiftUI

struct AppUninstallerTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var apps: [InstalledAppInfo] = []
    @State private var isLoadingApps: Bool = false
    @State private var selectedApp: InstalledAppInfo? = nil
    @State private var remnants: [AppRemnantItem] = []
    @State private var isLoadingRemnants: Bool = false
    @State private var checkedRemnantIDs: Set<String> = []
    @State private var filterText: String = ""

    private var filteredApps: [InstalledAppInfo] {
        let localQ = filterText.trimmingCharacters(in: .whitespaces).lowercased()
        let globalQ = appState.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let q = !localQ.isEmpty ? localQ : globalQ
        if q.isEmpty { return apps }
        return apps.filter {
            $0.name.lowercased().contains(q)
                || $0.bundleID.lowercased().contains(q)
                || $0.path.lowercased().contains(q)
        }
    }

    private var checkedBytes: Int64 {
        remnants.filter { checkedRemnantIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        HStack(spacing: 14) {
            // 左侧：已装应用列表
            CuipiCard(padding: 16) {
                VStack(alignment: .leading, spacing: 12) {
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
                                                    Text(app.name)
                                                        .font(.system(size: 13, weight: active ? .bold : .semibold))
                                                        .foregroundStyle(active ? p.primary : p.ink)
                                                        .lineLimit(1)
                                                    Text("v\(app.version)")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.mute)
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

            // 右侧：关联残留文件清单与一键卸载
            CuipiCard(padding: 18) {
                VStack(alignment: .leading, spacing: 14) {
                    if let app = selectedApp {
                        HStack(spacing: 12) {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path))
                                .resizable()
                                .frame(width: 38, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(app.name)
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(p.ink)
                                    if app.isRunning {
                                        Text("正在运行")
                                            .font(.system(size: 11, weight: .semibold))
                                            .foregroundStyle(p.danger)
                                            .padding(.horizontal, 8)
                                            .frame(height: 20)
                                            .background(Capsule().fill(p.dangerSoft))
                                    }
                                }
                                Text("\(app.bundleID.isEmpty ? app.path : app.bundleID) · 共扫出 \(remnants.count) 处关联文件")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.mute)
                                    .lineLimit(1)
                            }
                            Spacer()
                            CuipiPillButton(title: "在访达中显示", icon: "folder", kind: .neutral, height: 32) {
                                appState.revealInFinder(path: app.path)
                            }
                        }

                        if isLoadingRemnants {
                            ProgressView("正在深度检索关联残留...")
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
                                                        Text(item.categoryLabel)
                                                            .font(.system(size: 10.5, weight: .semibold))
                                                            .foregroundStyle(item.isBundleSelf ? p.primary : p.mute)
                                                            .padding(.horizontal, 6)
                                                            .frame(height: 18)
                                                            .background(Capsule().fill(item.isBundleSelf ? p.primarySoft : p.chip))
                                                    }
                                                    Text(item.displayPath)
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
                            Text("已勾选 \(checkedRemnantIDs.count) 项 · 共 \(ByteFormat.gbString(checkedBytes))（移入废纸篓可还原）")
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
                            Text("点击左侧任意应用，自动扫描本体及全部关联缓存、容器、偏好设置与后台启动项")
                                .font(.system(size: 13))
                                .foregroundStyle(p.mute)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .task {
            if apps.isEmpty {
                await reloadApps()
            }
        }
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
                if res.skippedCount > 0 {
                    appState.showToast("「\(app.name)」已移入废纸篓，另有 \(res.skippedCount) 项被跳过")
                } else {
                    appState.showToast("已将「\(app.name)」及 \(res.succeededCount) 处残留（\(ByteFormat.gbString(res.freedBytes))）移入废纸篓")
                }
                apps.removeAll { $0.id == app.id }
                selectedApp = apps.first
                if let next = selectedApp { selectApp(next) }
            } else {
                appState.showToast("「\(app.name)」本体未能移入废纸篓（已处理 \(res.succeededCount) 项残留，\(res.skippedCount) 项被跳过），请检查权限后重试")
                selectApp(app)
            }
        }
    }
}
