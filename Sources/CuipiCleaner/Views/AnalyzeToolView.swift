import AppKit
import SwiftUI

struct AnalyzeToolView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var currentPath: String = ProtectedPaths.home
    @State private var entries: [DiskEntry] = []
    @State private var checkedIDs: Set<String> = []
    @State private var isLoading = false
    @State private var isDeleting = false
    @State private var mode: CleanExecutionMode = .permanent
    @State private var showPermanentConfirm = false
    @State private var loadToken = 0

    private var checkedEntries: [DiskEntry] {
        entries.filter { checkedIDs.contains($0.id) }
    }

    private var checkedBytes: Int64 {
        checkedEntries.reduce(0) { $0 + $1.sizeBytes }
    }

    private var maxSize: Int64 {
        max(entries.first?.sizeBytes ?? 1, 1)
    }

    private var breadcrumbs: [(title: String, path: String)] {
        var list: [(String, String)] = [("个人文件夹", ProtectedPaths.home)]
        let home = ProtectedPaths.home
        guard currentPath != home else { return list }
        var partial = home
        for comp in currentPath.dropFirst(home.count).split(separator: "/") {
            partial += "/" + comp
            list.append((String(comp), partial))
        }
        return list
    }

    var body: some View {
        CuipiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    CuipiSectionHeader(
                        title: "磁盘空间分析",
                        icon: "chart.bar.xaxis",
                        trailingText: entries.isEmpty ? nil : "\(entries.count) 项 · 共 \(ByteFormat.gbString(entries.reduce(0) { $0 + $1.sizeBytes }))"
                    )
                    Spacer()
                    CuipiPillButton(title: isLoading ? "计算中..." : "刷新", icon: "arrow.clockwise", kind: .neutral, height: 28, isDisabled: isLoading) {
                        DiskAnalyzerService.shared.clearCache()
                        load()
                    }
                    CuipiPillButton(title: "在访达中显示", icon: "folder", kind: .neutral, height: 28) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: currentPath)])
                    }
                }

                breadcrumbBar

                if isLoading {
                    VStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在计算目录体积，首次进入大目录可能需要几秒...")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else if entries.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "folder")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.mute)
                        Text("该目录为空，或没有访问权限（可开启完全磁盘访问后刷新）")
                            .font(.system(size: 12.5))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, minHeight: 240)
                } else {
                    ScrollView {
                        CuipiGroup {
                            LazyVStack(spacing: 0) {
                                ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
                                    entryRow(entry)
                                    if idx < entries.count - 1 {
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
            if entries.isEmpty { load() }
        }
        .onChange(of: mode) { _, newValue in
            appState.cleanExecutionMode = newValue
        }
        .confirmationDialog(
            "永久删除 \(checkedEntries.count) 个文件或文件夹？",
            isPresented: $showPermanentConfirm,
            titleVisibility: .visible
        ) {
            Button("永久删除并释放 \(ByteFormat.gbString(checkedBytes))", role: .destructive) {
                deleteChecked()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("空间分析中删除的内容不会进入废纸篓，删除后无法恢复。请确认不是正在使用的应用数据。")
        }
    }

    private var breadcrumbBar: some View {
        HStack(spacing: 6) {
            Button {
                goUp()
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(currentPath == ProtectedPaths.home ? p.mute : p.primary)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(currentPath == ProtectedPaths.home ? p.chip : p.primarySoft))
            }
            .buttonStyle(.plain)
            .disabled(currentPath == ProtectedPaths.home)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(Array(breadcrumbs.enumerated()), id: \.offset) { idx, crumb in
                        if idx > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(p.mute)
                        }
                        let isLast = idx == breadcrumbs.count - 1
                        Button {
                            navigate(to: crumb.path)
                        } label: {
                            Text(crumb.title)
                                .font(.system(size: 11.5, weight: isLast ? .bold : .medium))
                                .foregroundStyle(isLast ? p.ink : p.primary)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .disabled(isLast)
                    }
                }
                .padding(.vertical, 4)
            }

            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 32)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(p.chip.opacity(0.6)))
    }

    private func entryRow(_ entry: DiskEntry) -> some View {
        let isProtected = ProtectedPaths.isCriticalDirectory(entry.path)
        let isSensitive = !isProtected && ProtectedPaths.isHardProtected(path: entry.path)
        let checked = checkedIDs.contains(entry.id)
        let ratio = Double(entry.sizeBytes) / Double(maxSize)

        return HStack(spacing: 10) {
            Button {
                if checked { checkedIDs.remove(entry.id) } else { checkedIDs.insert(entry.id) }
            } label: {
                Image(systemName: isProtected ? "lock.fill" : (checked ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 14))
                    .foregroundStyle(isProtected ? p.mute : (checked ? p.primary : p.mute))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(isProtected)
            .help(isProtected ? "关键目录本身不能删除，可进入后选择具体子项" : (isSensitive ? "位于敏感位置，删除前请确认" : ""))

            Image(systemName: entry.isSymbolicLink ? "link" : (entry.isDirectory ? "folder.fill" : "doc.fill"))
                .font(.system(size: 13))
                .foregroundStyle(entry.isDirectory ? p.primary : p.mute)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(entry.name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if entry.isSymbolicLink {
                        ToolTag(text: "链接", fg: p.mute, bg: p.chip)
                    }
                    if isProtected {
                        ToolTag(text: "关键目录", fg: p.warning, bg: p.warningSoft)
                    } else if isSensitive {
                        ToolTag(text: "敏感位置", fg: p.warning, bg: p.warningSoft)
                    }
                    Spacer(minLength: 0)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(p.chip)
                        Capsule()
                            .fill(entry.isDirectory ? p.primary.opacity(0.55) : p.success.opacity(0.55))
                            .frame(width: max(2, geo.size.width * ratio))
                    }
                }
                .frame(height: 5)
            }

            Text(ByteFormat.gbString(entry.sizeBytes))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(p.ink)
                .frame(width: 68, alignment: .trailing)

            Button {
                if entry.isDirectory { navigate(to: entry.path) }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(entry.isDirectory ? p.mute : Color.clear)
                    .frame(width: 18, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!entry.isDirectory)
        }
        .padding(.horizontal, 12)
        .frame(height: 50)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if entry.isDirectory { navigate(to: entry.path) }
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(checkedEntries.count) 项 · \(ByteFormat.gbString(checkedBytes))")
                    .font(.system(size: 12.5, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(p.ink)
                Text(mode.note)
                    .font(.system(size: 11))
                    .foregroundStyle(mode == .permanent ? p.warning : p.mute)
            }
            Spacer()
            ToolModePicker(mode: $mode)
            CuipiPillButton(
                title: isDeleting ? "处理中..." : (mode == .permanent ? "永久删除所选" : "移入废纸篓"),
                icon: mode == .permanent ? "trash.slash" : "trash",
                kind: .cta,
                height: 34,
                isDisabled: checkedEntries.isEmpty || isDeleting || isLoading
            ) {
                if mode == .permanent {
                    showPermanentConfirm = true
                } else {
                    deleteChecked()
                }
            }
        }
    }

    private func goUp() {
        guard currentPath != ProtectedPaths.home else { return }
        let parent = URL(fileURLWithPath: currentPath).deletingLastPathComponent().path
        let safeParent = parent.hasPrefix(ProtectedPaths.home) ? parent : ProtectedPaths.home
        navigate(to: safeParent)
    }

    private func navigate(to path: String) {
        guard path.hasPrefix(ProtectedPaths.home) else { return }
        currentPath = URL(fileURLWithPath: path).standardizedFileURL.path
        checkedIDs.removeAll()
        load()
    }

    private func load() {
        let path = currentPath
        loadToken += 1
        let token = loadToken
        isLoading = true
        Task {
            let list = await DiskAnalyzerService.shared.listDirectory(path)
            guard token == loadToken else { return }
            entries = list
            isLoading = false
        }
    }

    private func deleteChecked() {
        let targets = checkedEntries
        guard !targets.isEmpty, !isDeleting else { return }
        isDeleting = true
        appState.cleanExecutionMode = mode
        let currentMode = mode
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                DiskAnalyzerService.shared.delete(targets, mode: currentMode)
            }.value
            DiskAnalyzerService.shared.clearCache()
            isDeleting = false
            appState.reportToolResult(result, title: "空间分析")
            checkedIDs.removeAll()
            load()
        }
    }
}