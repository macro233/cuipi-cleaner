import SwiftUI

struct InstallerToolView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var items: [InstallerFileItem] = []
    @State private var checkedIDs: Set<String> = []
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var isDeleting = false
    @State private var mode: CleanExecutionMode = .permanent
    @State private var showPermanentConfirm = false
    @State private var didAutoScan = false

    private var checkedItems: [InstallerFileItem] {
        items.filter { checkedIDs.contains($0.id) }
    }

    private var checkedBytes: Int64 {
        checkedItems.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        CuipiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CuipiSectionHeader(
                        title: "安装包清理",
                        icon: "shippingbox",
                        trailingText: items.isEmpty ? nil : "\(items.count) 个 · \(ByteFormat.gbString(items.reduce(0) { $0 + $1.sizeBytes }))"
                    )
                    CuipiPillButton(title: isScanning ? "扫描中..." : "扫描安装包", icon: "magnifyingglass", kind: .primary, height: 30, isDisabled: isScanning) {
                        startScan()
                    }
                }

                Text("只扫描下载、桌面、Homebrew 缓存、邮件附件与 Telegram 下载目录中的 dmg / pkg / mpkg / iso / xip 及安装包压缩包，不扫描文稿目录。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)

                if isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在扫描常见安装包位置...")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else if items.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScanned ? "checkmark.seal" : "shippingbox")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.mute)
                        Text(hasScanned ? "没有发现遗留的安装包" : "点击「扫描安装包」查找可删除的安装镜像")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                        if !hasScanned {
                            CuipiPillButton(title: "扫描安装包", icon: "magnifyingglass", kind: .primary, height: 32) {
                                startScan()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                                    itemRow(item)
                                    if idx < items.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 12)
                                    }
                                }
                            }
                        }
                        .padding(.bottom, 4)
                    }
                    .frame(maxHeight: .infinity)
                }

                footerBar
            }
        }
        .onAppear {
            mode = appState.cleanExecutionMode
            if !didAutoScan {
                didAutoScan = true
                startScan()
            }
        }
        .onChange(of: mode) { _, newValue in
            appState.cleanExecutionMode = newValue
        }
        .confirmationDialog(
            "永久删除 \(checkedItems.count) 个安装包？",
            isPresented: $showPermanentConfirm,
            titleVisibility: .visible
        ) {
            Button("永久删除并释放 \(ByteFormat.gbString(checkedBytes))", role: .destructive) {
                deleteChecked()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("已安装的软件不会受影响；以后需要重装时必须重新下载安装包。")
        }
    }

    private func itemRow(_ item: InstallerFileItem) -> some View {
        let checked = checkedIDs.contains(item.id)
        return HStack(spacing: 10) {
            Button {
                if checked { checkedIDs.remove(item.id) } else { checkedIDs.insert(item.id) }
            } label: {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(checked ? p.primary : p.mute)
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(item.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ToolTag(text: item.fileExtension.uppercased(), fg: p.primary, bg: p.primarySoft)
                    if item.isArchive {
                        ToolTag(text: "压缩包", fg: p.warning, bg: p.warningSoft)
                    }
                    if item.ageDays < 7 {
                        ToolTag(text: "7 天内", fg: p.warning, bg: p.warningSoft)
                    }
                }
                Text("\(item.sourceLabel) · \(item.displayPath)")
                    .font(.system(size: 11))
                    .foregroundStyle(p.mute)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            Text(item.ageText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.mute)
                .frame(width: 62, alignment: .trailing)
            Text(ByteFormat.gbString(item.sizeBytes))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(p.ink)
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 48)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(checkedItems.count) 个 · \(ByteFormat.gbString(checkedBytes))")
                    .font(.system(size: 12.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)
                Text(mode.note)
                    .font(.system(size: 11))
                    .foregroundStyle(mode == .permanent ? p.warning : p.mute)
            }
            Spacer()
            Button {
                let target = Set(items.filter { !$0.isArchive && $0.ageDays >= 7 }.map(\.id))
                checkedIDs = checkedIDs == target ? [] : target
            } label: {
                Text("全选 7 天前")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(p.primarySoft))
            }
            .buttonStyle(.plain)
            ToolModePicker(mode: $mode)
            CuipiPillButton(
                title: isDeleting ? "处理中..." : (mode == .permanent ? "永久删除所选" : "移入废纸篓"),
                icon: mode == .permanent ? "trash.slash" : "trash",
                kind: .cta,
                height: 34,
                isDisabled: checkedItems.isEmpty || isDeleting || isScanning
            ) {
                if mode == .permanent {
                    showPermanentConfirm = true
                } else {
                    deleteChecked()
                }
            }
        }
    }

    private func startScan() {
        guard !isScanning else { return }
        isScanning = true
        Task {
            let found = await InstallerCleanupService.shared.scan()
            items = found
            checkedIDs = Set(found.filter { !$0.isArchive && $0.ageDays >= 7 }.map(\.id))
            isScanning = false
            hasScanned = true
            if found.isEmpty {
                appState.showToast("没有发现遗留的安装包")
            }
        }
    }

    private func deleteChecked() {
        let targets = checkedItems
        guard !targets.isEmpty, !isDeleting else { return }
        isDeleting = true
        appState.cleanExecutionMode = mode
        let currentMode = mode
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                InstallerCleanupService.shared.delete(targets, mode: currentMode)
            }.value
            let removed = Set(result.removedPaths)
            items.removeAll { removed.contains(URL(fileURLWithPath: $0.path).standardizedFileURL.path) }
            checkedIDs = checkedIDs.intersection(Set(items.map(\.id)))
            isDeleting = false
            appState.reportToolResult(result, title: "安装包清理")
        }
    }
}