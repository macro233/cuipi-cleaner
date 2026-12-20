import AppKit
import SwiftUI

struct FDAStatusBanner: View {
    @Environment(\.palette) private var p
    @State private var granted = ProtectedPaths.hasFullDiskAccess

    var body: some View {
        Group {
            if !granted {
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(p.warning)

                    VStack(alignment: .leading, spacing: 2) {
                        Text("未开启「完全磁盘访问权限」")
                            .font(.system(size: 12.5, weight: .bold))
                            .foregroundStyle(p.ink)
                        Text("macOS 会拦截其他应用的缓存与容器，导致删除失败。授权后无需重启，点「重新检测」即可。")
                            .font(.system(size: 11))
                            .foregroundStyle(p.mute)
                            .lineLimit(2)
                    }

                    Spacer()

                    CuipiPillButton(title: "重新检测", kind: .neutral, height: 28) {
                        granted = ProtectedPaths.hasFullDiskAccess
                    }
                    CuipiPillButton(title: "去开启", icon: "gearshape", kind: .primary, height: 28) {
                        ProtectedPaths.openFullDiskAccessSettings()
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(p.warningSoft)
                )
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    granted = ProtectedPaths.hasFullDiskAccess
                }
            }
        }
    }
}

struct CleanReportSheet: View {
    @Environment(\.palette) private var p
    @Environment(\.dismiss) private var dismiss
    let report: CleanReport

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                CuipiSectionHeader(title: report.title, icon: report.failures.isEmpty ? "checkmark.circle" : "exclamationmark.triangle")
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(p.mute)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(p.chip))
                }
                .buttonStyle(.plain)
            }

            CuipiGroup(padding: 14) {
                HStack(spacing: 18) {
                    statBlock(title: "成功", value: "\(report.succeededCount) 项", tint: p.success)
                    if report.mode == .permanent {
                        statBlock(title: "立即释放", value: ByteFormat.gbString(report.freedBytes), tint: p.primary)
                    } else {
                        statBlock(title: "已移入废纸篓", value: ByteFormat.gbString(report.trashedBytes), tint: p.warning)
                    }
                    statBlock(title: "未完成", value: "\(report.failures.count) 项", tint: report.failures.isEmpty ? p.mute : p.danger)
                    Spacer()
                }
            }

            if !report.failures.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(report.failures) { failure in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Text(failure.name)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                    if failure.needsFullDiskAccess {
                                        tag("需完全磁盘访问", fg: p.warning, bg: p.warningSoft)
                                    } else if failure.needsAdmin {
                                        tag("需管理员权限", fg: p.primary, bg: p.primarySoft)
                                    }
                                    Spacer()
                                }
                                Text(failure.path)
                                    .font(.system(size: 11))
                                    .foregroundStyle(p.mute)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(failure.reason)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.danger)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(p.group))
                        }
                    }
                }
                .frame(maxHeight: 260)
            } else {
                Text(report.mode == .permanent
                     ? "所选内容已全部删除，磁盘空间已立即释放。"
                     : "所选内容已全部移入废纸篓，清空废纸篓后释放磁盘空间。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(p.mute)
            }

            HStack(spacing: 8) {
                if let folder = report.trashedFolderPath {
                    CuipiPillButton(title: "打开废纸篓批次", icon: "folder", kind: .neutral, height: 34) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
                    }
                }
                if report.needsFullDiskAccess {
                    CuipiPillButton(title: "完全磁盘访问权限", icon: "lock.open", kind: .primary, height: 34) {
                        ProtectedPaths.openFullDiskAccessSettings()
                    }
                }
                if report.needsAdmin {
                    CuipiPillButton(title: "App 管理权限", icon: "gearshape", kind: .neutral, height: 34) {
                        ProtectedPaths.openAppManagementSettings()
                    }
                }
                Spacer()
                CuipiPillButton(title: "完成", kind: .cta, height: 36) {
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 620)
        .background(p.canvas)
    }

    private func statBlock(title: String, value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(p.mute)
            Text(value)
                .font(.system(size: 16, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(tint)
        }
    }

    private func tag(_ text: String, fg: Color, bg: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(fg)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(Capsule().fill(bg))
    }
}