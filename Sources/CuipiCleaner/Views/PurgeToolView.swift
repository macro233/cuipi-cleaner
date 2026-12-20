import AppKit
import SwiftUI

struct PurgeToolView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var roots: [String] = ProjectPurgeService.shared.loadRoots()
    @State private var artifacts: [ProjectArtifact] = []
    @State private var checkedIDs: Set<String> = []
    @State private var isScanning = false
    @State private var hasScanned = false
    @State private var isDeleting = false
    @State private var mode: CleanExecutionMode = .permanent
    @State private var showPermanentConfirm = false

    private struct ProjectGroup: Identifiable {
        let id: String
        let root: String
        let name: String
        let artifacts: [ProjectArtifact]
        var totalBytes: Int64 { artifacts.reduce(0) { $0 + $1.sizeBytes } }
    }

    private var groups: [ProjectGroup] {
        Dictionary(grouping: artifacts, by: \.projectRoot)
            .map { root, list in
                ProjectGroup(
                    id: root,
                    root: root,
                    name: (root as NSString).lastPathComponent,
                    artifacts: list.sorted { $0.sizeBytes > $1.sizeBytes }
                )
            }
            .sorted { $0.totalBytes > $1.totalBytes }
    }

    private var selectableIDs: Set<String> {
        Set(artifacts.filter(\.isSelectable).map(\.id))
    }

    private var checkedArtifacts: [ProjectArtifact] {
        artifacts.filter { checkedIDs.contains($0.id) && $0.isSelectable }
    }

    private var checkedBytes: Int64 {
        checkedArtifacts.reduce(0) { $0 + $1.sizeBytes }
    }

    var body: some View {
        CuipiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                CuipiSectionHeader(
                    title: "项目构建垃圾",
                    icon: "hammer",
                    trailingText: artifacts.isEmpty ? nil : "\(artifacts.count) 项 · \(ByteFormat.gbString(artifacts.reduce(0) { $0 + $1.sizeBytes }))"
                )

                Text("扫描 node_modules、target、.build、build、dist 等可重建产物；最近 7 天有活动、含 Git 跟踪文件或密钥的目录默认跳过。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)

                rootsBar

                if isScanning {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("正在扫描项目目录（最多 6 层）...")
                            .font(.system(size: 12))
                            .foregroundStyle(p.mute)
                        Spacer()
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else if artifacts.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: hasScanned ? "checkmark.seal" : "hammer")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.mute)
                        Text(hasScanned ? "没有发现可清理的项目构建产物" : "点击「扫描项目目录」查找可重建的构建产物")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                        if !hasScanned {
                            CuipiPillButton(title: "扫描项目目录", icon: "magnifyingglass", kind: .primary, height: 32) {
                                startScan()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 220)
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            ForEach(groups) { group in
                                projectGroupCard(group)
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
        }
        .onChange(of: mode) { _, newValue in
            appState.cleanExecutionMode = newValue
        }
        .confirmationDialog(
            "永久删除 \(checkedArtifacts.count) 项构建产物？",
            isPresented: $showPermanentConfirm,
            titleVisibility: .visible
        ) {
            Button("永久删除并释放 \(ByteFormat.gbString(checkedBytes))", role: .destructive) {
                deleteChecked()
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("这些目录可在下次构建时重新生成，但本次删除不可恢复。")
        }
    }

    private var rootsBar: some View {
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(roots, id: \.self) { root in
                        HStack(spacing: 4) {
                            Image(systemName: "folder")
                                .font(.system(size: 10))
                            Text(ProtectedPaths.displayPath(for: root))
                                .font(.system(size: 11.5, weight: .medium))
                                .lineLimit(1)
                            Button {
                                roots.removeAll { $0 == root }
                                ProjectPurgeService.shared.saveRoots(roots)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .buttonStyle(.plain)
                        }
                        .foregroundStyle(p.chipInk)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Capsule().fill(p.chip))
                    }
                    if roots.isEmpty {
                        Text("尚未添加扫描目录，默认目录不存在时可手动添加项目文件夹")
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                    }
                }
            }

            CuipiPillButton(title: "添加目录", icon: "plus", kind: .neutral, height: 30) {
                addRoots()
            }
            CuipiPillButton(title: isScanning ? "扫描中..." : "扫描项目目录", icon: "magnifyingglass", kind: .primary, height: 30, isDisabled: isScanning) {
                startScan()
            }
        }
    }

    private func projectGroupCard(_ group: ProjectGroup) -> some View {
        CuipiGroup {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(p.primary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(group.name)
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                        Text(ProtectedPaths.displayPath(for: group.root))
                            .font(.system(size: 10.5))
                            .foregroundStyle(p.mute)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Text(ByteFormat.gbString(group.totalBytes))
                        .font(.system(size: 12, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(p.ink)
                    let groupSelectable = group.artifacts.filter(\.isSelectable).map(\.id)
                    let allChecked = !groupSelectable.isEmpty && groupSelectable.allSatisfy { checkedIDs.contains($0) }
                    Button {
                        if allChecked {
                            checkedIDs.subtract(groupSelectable)
                        } else {
                            checkedIDs.formUnion(groupSelectable)
                        }
                    } label: {
                        Text(allChecked ? "取消本组" : "全选本组")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.primary)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background(Capsule().fill(p.primarySoft))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .frame(height: 46)

                CuipiDashedDivider().padding(.horizontal, 12)

                ForEach(Array(group.artifacts.enumerated()), id: \.element.id) { idx, artifact in
                    artifactRow(artifact)
                    if idx < group.artifacts.count - 1 {
                        CuipiDashedDivider().padding(.horizontal, 12)
                    }
                }
            }
        }
    }

    private func artifactRow(_ artifact: ProjectArtifact) -> some View {
        let checked = checkedIDs.contains(artifact.id)
        return HStack(spacing: 10) {
            Button {
                if checked { checkedIDs.remove(artifact.id) } else { checkedIDs.insert(artifact.id) }
            } label: {
                Image(systemName: !artifact.isSelectable ? "lock.fill" : (checked ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 15))
                    .foregroundStyle(!artifact.isSelectable ? p.mute.opacity(0.55) : (checked ? p.primary : p.mute))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(!artifact.isSelectable)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(artifact.kind)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(p.ink)
                    if artifact.isRecent && artifact.isSelectable {
                        ToolTag(text: "7 天内有活动", fg: p.warning, bg: p.warningSoft)
                    }
                }
                if let note = artifact.protectionNote {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(p.danger)
                        .lineLimit(1)
                } else {
                    Text(artifact.displayPath)
                        .font(.system(size: 11))
                        .foregroundStyle(p.mute)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer()

            Text(artifact.ageText)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(p.mute)
                .frame(width: 62, alignment: .trailing)
            Text(ByteFormat.gbString(artifact.sizeBytes))
                .font(.system(size: 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(p.ink)
                .frame(width: 68, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: 46)
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("已选 \(checkedArtifacts.count) 项 · \(ByteFormat.gbString(checkedBytes))")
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
                isDisabled: checkedArtifacts.isEmpty || isDeleting || isScanning
            ) {
                if mode == .permanent {
                    showPermanentConfirm = true
                } else {
                    deleteChecked()
                }
            }
        }
    }

    private func addRoots() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: ProtectedPaths.home)
        panel.prompt = "添加扫描目录"
        guard panel.runModal() == .OK else { return }
        var updated = roots
        for url in panel.urls {
            let path = url.standardizedFileURL.path
            if !updated.contains(path) {
                updated.append(path)
            }
        }
        roots = updated
        ProjectPurgeService.shared.saveRoots(roots)
    }

    private func startScan() {
        guard !isScanning else { return }
        isScanning = true
        let currentRoots = roots
        Task {
            let found = await ProjectPurgeService.shared.scan(roots: currentRoots)
            artifacts = found
            checkedIDs = Set(found.filter { $0.isSelectable && !$0.isRecent }.map(\.id))
            isScanning = false
            hasScanned = true
            if found.isEmpty {
                appState.showToast("没有发现可清理的项目构建产物")
            } else {
                appState.showToast("发现 \(found.count) 项构建产物，已默认勾选 7 天未活动的 \(checkedIDs.count) 项")
            }
        }
    }

    private func deleteChecked() {
        let targets = checkedArtifacts
        guard !targets.isEmpty, !isDeleting else { return }
        isDeleting = true
        appState.cleanExecutionMode = mode
        let currentMode = mode
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ProjectPurgeService.shared.delete(targets, mode: currentMode)
            }.value
            let removed = Set(result.removedPaths)
            artifacts.removeAll { removed.contains(URL(fileURLWithPath: $0.path).standardizedFileURL.path) }
            checkedIDs = checkedIDs.filter { id in artifacts.contains { $0.id == id } }
            isDeleting = false
            appState.reportToolResult(result, title: "项目垃圾清理")
        }
    }
}