import SwiftUI

enum ToolsSubMode: String, CaseIterable, Identifiable {
    case purge = "项目垃圾"
    case installers = "安装包"
    case maintenance = "系统维护"
    case analyze = "空间分析"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .purge: return "hammer"
        case .installers: return "shippingbox"
        case .maintenance: return "wrench.and.screwdriver"
        case .analyze: return "chart.bar.xaxis"
        }
    }
}

struct ToolsTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p
    @State private var mode: ToolsSubMode = .purge

    private var archLabel: String {
        #if arch(x86_64)
        return "Intel x86_64 已适配"
        #elseif arch(arm64)
        return "Apple Silicon 已适配"
        #else
        return "已适配当前架构"
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(ToolsSubMode.allCases) { m in
                        let active = mode == m
                        Button {
                            mode = m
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

                Text("Mole 免费命令行功能拆解 · \(archLabel)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)
            }

            FDAStatusBanner()

            switch mode {
            case .purge:
                PurgeToolView()
            case .installers:
                InstallerToolView()
            case .maintenance:
                MaintenanceToolView()
            case .analyze:
                AnalyzeToolView()
            }
        }
    }
}

// MARK: - 共用小组件

struct ToolModePicker: View {
    @Environment(\.palette) private var p
    @Binding var mode: CleanExecutionMode

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CleanExecutionMode.allCases) { item in
                let active = mode == item
                Button {
                    mode = item
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: item == .permanent ? "trash.slash" : "trash")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(item == .permanent ? "直接删除" : "废纸篓")
                            .font(.system(size: 11.5, weight: .semibold))
                    }
                    .foregroundStyle(active ? p.primary : p.chipInk)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule().fill(active ? p.primarySoft : p.chip))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ToolTag: View {
    let text: String
    let fg: Color
    let bg: Color

    var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(bg))
    }
}