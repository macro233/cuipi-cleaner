import SwiftUI

struct AuditTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return df
    }()

    var body: some View {
        CuipiCard(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                CuipiSectionHeader(
                    title: "清理审计与恢复记录",
                    icon: "clock.arrow.circlepath",
                    trailingText: "共 \(appState.auditRecords.count) 条"
                )

                if appState.auditRecords.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "doc.plaintext")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(p.mute)
                        Text("还没有执行过清理操作。所有手动、快速腾空间或自动守护记录都会保存在这里。")
                            .font(.system(size: 13))
                            .foregroundStyle(p.mute)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        CuipiGroup {
                            VStack(spacing: 0) {
                                ForEach(Array(appState.auditRecords.enumerated()), id: \.element.id) { idx, record in
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                Text(record.source.rawValue)
                                                    .font(.system(size: 11.5, weight: .semibold))
                                                    .foregroundStyle(p.primary)
                                                    .padding(.horizontal, 8)
                                                    .frame(height: 22)
                                                    .background(Capsule().fill(p.primarySoft))
                                                Text(Self.dateFormatter.string(from: record.timestamp))
                                                    .font(.system(size: 12))
                                                    .monospacedDigit()
                                                    .foregroundStyle(p.mute)
                                            }
                                            Text("\(record.itemCount) 项 · \(record.modeNote)")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundStyle(p.ink)
                                            if !record.samplePaths.isEmpty {
                                                Text(record.samplePaths.joined(separator: "，"))
                                                    .font(.system(size: 11.5))
                                                    .foregroundStyle(p.mute)
                                                    .lineLimit(1)
                                                    .truncationMode(.tail)
                                            }
                                        }
                                        Spacer()
                                        Text(ByteFormat.gbString(record.freedBytes))
                                            .font(.system(size: 14, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.success)
                                        if let trashPath = record.trashedFolderPath {
                                            CuipiPillButton(title: "打开废纸篓批次", icon: "folder", kind: .neutral, height: 32) {
                                                appState.revealInFinder(path: trashPath)
                                            }
                                        }
                                    }
                                    .padding(14)

                                    if idx < appState.auditRecords.count - 1 {
                                        CuipiDashedDivider().padding(.horizontal, 14)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
