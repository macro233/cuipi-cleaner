import AppKit
import SwiftUI

struct MediaCleanerTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var mediaItems: [MediaFileItem] = []
    @State private var isScanning: Bool = false
    @State private var selectedKind: MediaKind? = nil
    @State private var checkedIDs: Set<String> = []
    @State private var previewItem: MediaFileItem? = nil

    private var filtered: [MediaFileItem] {
        let q = appState.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        return mediaItems.filter { item in
            if let kind = selectedKind, item.kind != kind { return false }
            if !q.isEmpty {
                return item.name.lowercased().contains(q) || item.displayPath.lowercased().contains(q)
            }
            return true
        }
    }

    private var allFilteredChecked: Bool {
        !filtered.isEmpty && filtered.allSatisfy { checkedIDs.contains($0.id) }
    }

    private var checkedBytes: Int64 {
        mediaItems.filter { checkedIDs.contains($0.id) }.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    CuipiSectionHeader(
                        title: "截图、录屏与大图片清理",
                        icon: "photo.on.rectangle.angled",
                        trailingText: "\(filtered.count) 项 · \(ByteFormat.gbString(filtered.reduce(0) { $0 + $1.sizeBytes }))"
                    )
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 10)

                // 第一行：分类筛选胶囊
                HStack(spacing: 8) {
                    CuipiPillButton(title: "全部", kind: selectedKind == nil ? .selected : .neutral, height: 32) {
                        selectedKind = nil
                    }
                    ForEach(MediaKind.allCases) { kind in
                        CuipiPillButton(
                            title: kind.rawValue,
                            icon: kind.icon,
                            kind: selectedKind == kind ? .selected : .neutral,
                            height: 32
                        ) {
                            selectedKind = (selectedKind == kind ? nil : kind)
                        }
                    }
                    Spacer()
                    CuipiPillButton(title: "重新扫描", icon: "arrow.clockwise", kind: .neutral, height: 32) {
                        Task { await runScan() }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 8)

                // 第二行：全选 / 反选 / 清空 / 7天前截图 常规批量操作栏
                HStack(spacing: 8) {
                    CuipiPillButton(
                        title: allFilteredChecked ? "取消全选" : "全选当前 (\(filtered.count))",
                        icon: allFilteredChecked ? "checkmark.circle.fill" : "checkmark.circle",
                        kind: allFilteredChecked ? .selected : .neutral,
                        height: 32,
                        isDisabled: filtered.isEmpty
                    ) {
                        toggleSelectAllFiltered()
                    }
                    CuipiPillButton(
                        title: "反选",
                        kind: .neutral,
                        height: 32,
                        isDisabled: filtered.isEmpty
                    ) {
                        invertSelectionFiltered()
                    }
                    CuipiPillButton(
                        title: "选 7 天前截图",
                        kind: .neutral,
                        height: 32,
                        isDisabled: mediaItems.isEmpty
                    ) {
                        let cutoff = Date().addingTimeInterval(-7 * 86400)
                        for item in mediaItems where item.kind == .screenshot && item.modifiedDate < cutoff {
                            checkedIDs.insert(item.id)
                        }
                    }
                    if !checkedIDs.isEmpty {
                        CuipiPillButton(title: "清空勾选", kind: .neutral, height: 32) {
                            checkedIDs.removeAll()
                        }
                    }
                    Spacer()
                    Text("点击缩略图或眼睛图标可查看大图")
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)

                if isScanning {
                    ProgressView("正在扫描桌面、下载与图片目录中的截图与大图...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filtered.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "photo")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.mute)
                        Text("未发现符合条件的截图、录屏或大图片（已自动排除系统照片图库）")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(filtered.enumerated()), id: \.element.id) { idx, item in
                                    let checked = checkedIDs.contains(item.id)
                                    HStack(spacing: 12) {
                                        Button {
                                            toggleItem(item)
                                        } label: {
                                            Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                                                .font(.system(size: 16))
                                                .foregroundStyle(checked ? p.primary : p.mute)
                                                .frame(width: 24, height: 24)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            previewItem = item
                                        } label: {
                                            thumbnailView(for: item)
                                        }
                                        .buttonStyle(.plain)
                                        .help("查看大图预览")

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.name)
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(p.ink)
                                                .lineLimit(1)
                                            Text("\(item.kind.rawValue) · \(item.displayPath)")
                                                .font(.system(size: 11))
                                                .foregroundStyle(p.mute)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }
                                        .contentShape(Rectangle())
                                        .onTapGesture(count: 2) {
                                            NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                                        }
                                        .onTapGesture(count: 1) {
                                            previewItem = item
                                        }

                                        Spacer()

                                        Text(ByteFormat.string(item.sizeBytes))
                                            .font(.system(size: 12.5, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.ink)

                                        Button {
                                            previewItem = item
                                        } label: {
                                            Image(systemName: "eye")
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.primary)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .help("查看大图预览")

                                        Button {
                                            NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                                        } label: {
                                            Image(systemName: "arrow.up.forward.square")
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.mute)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .help("用系统默认应用打开")

                                        Button {
                                            appState.revealInFinder(path: item.path)
                                        } label: {
                                            Image(systemName: "folder")
                                                .font(.system(size: 13))
                                                .foregroundStyle(p.mute)
                                                .frame(width: 28, height: 28)
                                        }
                                        .buttonStyle(.plain)
                                        .help("在访达中显示")
                                    }
                                    .padding(.horizontal, 14)
                                    .frame(height: 58)

                                    if idx < filtered.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 14)
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 14)
                    }
                }

                HStack {
                    Text("已勾选 \(checkedIDs.count) 项 · \(ByteFormat.string(checkedBytes))（移入废纸篓可随时还原）")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(p.mute)
                    Spacer()
                    CuipiPillButton(
                        title: "移入废纸篓",
                        icon: "trash",
                        kind: .cta,
                        height: 36,
                        isDisabled: checkedIDs.isEmpty
                    ) {
                        trashChecked()
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
        .sheet(item: $previewItem) { item in
            mediaPreviewSheet(for: item)
        }
        .task {
            if mediaItems.isEmpty {
                await runScan()
            }
        }
    }

    // MARK: - 内置大图查看弹窗（支持上一张/下一张、直接勾选、系统打开、定位访达）

    private func mediaPreviewSheet(for item: MediaFileItem) -> some View {
        let list = filtered
        let currentIndex = list.firstIndex(where: { $0.id == item.id }) ?? 0
        let checked = checkedIDs.contains(item.id)

        return ZStack {
            p.canvas.ignoresSafeArea()

            CuipiCard(padding: 20) {
                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                            Text("\(item.kind.rawValue) · \(ByteFormat.string(item.sizeBytes)) · \(item.displayPath)")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.mute)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        Text("\(currentIndex + 1) / \(max(1, list.count))")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(p.mute)
                        Button {
                            previewItem = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(p.mute)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(p.chip))
                        }
                        .buttonStyle(.plain)
                    }

                    // 预览画布
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(p.group)
                        if item.kind != .screenRecording, let img = NSImage(contentsOfFile: item.path) {
                            Image(nsImage: img)
                                .resizable()
                                .scaledToFit()
                                .padding(12)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "video")
                                    .font(.system(size: 40, weight: .light))
                                    .foregroundStyle(p.mute)
                                Text("屏幕录制视频请点击下方「系统打开」播放")
                                    .font(.system(size: 13))
                                    .foregroundStyle(p.mute)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 底部切换与操作栏
                    HStack(spacing: 10) {
                        CuipiPillButton(
                            title: "上一张",
                            icon: "chevron.left",
                            kind: .neutral,
                            height: 34,
                            isDisabled: currentIndex <= 0
                        ) {
                            if currentIndex > 0 { previewItem = list[currentIndex - 1] }
                        }

                        CuipiPillButton(
                            title: "下一张",
                            icon: "chevron.right",
                            kind: .neutral,
                            height: 34,
                            isDisabled: currentIndex >= list.count - 1
                        ) {
                            if currentIndex < list.count - 1 { previewItem = list[currentIndex + 1] }
                        }

                        Spacer()

                        CuipiPillButton(title: "系统打开", icon: "arrow.up.forward.square", kind: .neutral, height: 34) {
                            NSWorkspace.shared.open(URL(fileURLWithPath: item.path))
                        }

                        CuipiPillButton(title: "访达定位", icon: "folder", kind: .neutral, height: 34) {
                            appState.revealInFinder(path: item.path)
                        }

                        CuipiPillButton(
                            title: checked ? "已勾选待删" : "勾选待删",
                            icon: checked ? "checkmark.circle.fill" : "circle",
                            kind: checked ? .selected : .primary,
                            height: 34
                        ) {
                            toggleItem(item)
                        }
                    }
                }
            }
            .padding(20)
        }
        .frame(width: 760, height: 580)
    }

    private func toggleItem(_ item: MediaFileItem) {
        if checkedIDs.contains(item.id) {
            checkedIDs.remove(item.id)
        } else {
            checkedIDs.insert(item.id)
        }
    }

    private func toggleSelectAllFiltered() {
        if allFilteredChecked {
            for item in filtered { checkedIDs.remove(item.id) }
        } else {
            for item in filtered { checkedIDs.insert(item.id) }
        }
    }

    private func invertSelectionFiltered() {
        for item in filtered {
            if checkedIDs.contains(item.id) {
                checkedIDs.remove(item.id)
            } else {
                checkedIDs.insert(item.id)
            }
        }
    }

    @ViewBuilder
    private func thumbnailView(for item: MediaFileItem) -> some View {
        if item.kind != .screenRecording, let img = NSImage(contentsOfFile: item.path) {
            Image(nsImage: img)
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else {
            Image(systemName: item.kind.icon)
                .font(.system(size: 16))
                .foregroundStyle(p.mute)
                .frame(width: 40, height: 40)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.chip))
        }
    }

    private func runScan() async {
        isScanning = true
        mediaItems = await MediaScannerService.shared.scanMedia()
        checkedIDs.removeAll()
        isScanning = false
    }

    private func trashChecked() {
        let targets = mediaItems.filter { checkedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        let ids = Set(targets.map(\.id))
        Task {
            let res = await Task.detached(priority: .userInitiated) {
                MediaScannerService.shared.moveMediaToTrash(targets)
            }.value
            mediaItems.removeAll { ids.contains($0.id) }
            checkedIDs.subtract(ids)
            appState.diskStatus = SystemDataScanner.currentDiskStatus()
            appState.showToast("已将 \(res.succeededCount) 张图片/截图（\(ByteFormat.string(res.freedBytes))）移入废纸篓")
        }
    }
}
