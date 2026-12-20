import SwiftUI

struct MaintenanceToolView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var tasks: [MaintenanceTask] = []
    @State private var selectedIDs: Set<String> = []
    @State private var runningIDs: Set<String> = []
    @State private var runs: [String: MaintenanceRun] = [:]
    @State private var isRunning = false
    @State private var hasLoaded = false

    private var selectedTasks: [MaintenanceTask] {
        tasks.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        CuipiCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    CuipiSectionHeader(
                        title: "系统维护",
                        icon: "wrench.and.screwdriver",
                        trailingText: "已选 \(selectedTasks.count) 项"
                    )
                    CuipiPillButton(title: isRunning ? "执行中..." : "执行所选维护", icon: "play.fill", kind: .cta, height: 32, isDisabled: selectedTasks.isEmpty || isRunning) {
                        runSelected()
                    }
                }

                Text("刷新 DNS、QuickLook、图标缓存与 LaunchServices 数据库等；命令均为 macOS 自带工具，Intel 与 Apple Silicon 通用。需要管理员权限的任务会弹出系统授权。")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)

                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(tasks.enumerated()), id: \.element.id) { idx, task in
                            taskRow(task, index: idx)
                        }
                    }
                    .padding(.bottom, 4)
                }
                .frame(maxHeight: .infinity)

                HStack(spacing: 8) {
                    Text("只读建议：维护前请先保存正在编辑的文档；重建缓存期间 Dock、图标或「打开方式」可能短暂刷新。")
                        .font(.system(size: 11))
                        .foregroundStyle(p.mute)
                    Spacer()
                    CuipiPillButton(title: "全选推荐", kind: .neutral, height: 28) {
                        selectedIDs = Set(tasks.filter(\.isRecommended).map(\.id))
                    }
                    CuipiPillButton(title: "清空选择", kind: .neutral, height: 28) {
                        selectedIDs.removeAll()
                    }
                }
            }
        }
        .onAppear {
            guard !hasLoaded else { return }
            hasLoaded = true
            tasks = SystemMaintenanceService.shared.catalog
            selectedIDs = Set(tasks.filter(\.isRecommended).map(\.id))
        }
    }

    private func taskRow(_ task: MaintenanceTask, index: Int) -> some View {
        let checked = selectedIDs.contains(task.id)
        let running = runningIDs.contains(task.id)
        let run = runs[task.id]

        return CuipiGroup(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        if checked { selectedIDs.remove(task.id) } else { selectedIDs.insert(task.id) }
                    } label: {
                        Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 16))
                            .foregroundStyle(checked ? p.primary : p.mute)
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.plain)
                    .disabled(isRunning)

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Image(systemName: task.icon)
                                .font(.system(size: 12))
                                .foregroundStyle(p.ink)
                            Text("\(index + 1). \(task.title)")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(p.ink)
                            if task.requiresAdmin {
                                ToolTag(text: "需管理员授权", fg: p.primary, bg: p.primarySoft)
                            }
                            if task.isRecommended {
                                ToolTag(text: "推荐", fg: p.success, bg: p.successSoft)
                            }
                            Spacer()
                            if running {
                                ProgressView().controlSize(.small)
                            }
                        }
                        Text(task.detail)
                            .font(.system(size: 11.5))
                            .foregroundStyle(p.mute)
                            .fixedSize(horizontal: false, vertical: true)
                        if let effect = task.sideEffect {
                            Text("提示：\(effect)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(p.warning)
                        }
                    }
                }

                if let run {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: run.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(run.success ? p.success : p.danger)
                        Text(run.message.isEmpty ? (run.success ? "已完成" : "失败") : run.message)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(run.success ? p.mute : p.danger)
                            .lineLimit(3)
                            .truncationMode(.tail)
                        Spacer()
                        Text(String(format: "%.1fs", run.elapsed))
                            .font(.system(size: 10.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(p.mute)
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(run.success ? p.successSoft.opacity(0.55) : p.dangerSoft.opacity(0.6))
                    )
                }
            }
        }
        .opacity(selectedIDs.contains(task.id) || run != nil ? 1.0 : 0.78)
    }

    private func runSelected() {
        let targets = selectedTasks
        guard !targets.isEmpty, !isRunning else { return }
        isRunning = true
        runs.removeAll()
        Task {
            for task in targets {
                runningIDs.insert(task.id)
                let run = await SystemMaintenanceService.shared.run(task)
                runs[task.id] = run
                runningIDs.remove(task.id)
            }
            isRunning = false
            let okCount = targets.filter { runs[$0.id]?.success == true }.count
            let failCount = targets.count - okCount
            if failCount == 0 {
                appState.showToast("系统维护完成：\(okCount) 项全部成功")
            } else {
                appState.showToast("系统维护完成：成功 \(okCount) 项，失败 \(failCount) 项")
            }
        }
    }
}