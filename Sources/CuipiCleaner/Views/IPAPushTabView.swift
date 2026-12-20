import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// IPA 推送：选择 Xcode 账号 → 选择 IPA/源码工程 → Wi-Fi 签名安装到 iPhone，并可每 3 天自动续签
struct IPAPushTabView: View {
    @StateObject private var svc = IPAPushService.shared
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    @State private var isDropTargeted = false
    @State private var isRefreshing = false

    var body: some View {
        CuipiCard(padding: 0) {
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        settingsGroup
                        dropZone
                        if let error = svc.inspectionError {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(p.danger)
                        }
                        if let info = svc.inspected {
                            inspectionCard(info)
                        }
                        entriesSection
                        logSection
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
                }
            }
        }
        .task {
            await svc.refreshDevices()
            await svc.refreshAccounts()
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers)
        }
    }

    // MARK: 头部

    private var header: some View {
        HStack(spacing: 10) {
            CuipiSectionHeader(
                title: "IPA 推送",
                icon: "iphone.and.arrow.forward",
                trailingText: headerTrailing
            )
            if svc.isBusy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(svc.busyTitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                        .lineLimit(1)
                }
            }
            CuipiPillButton(title: "刷新设备", icon: "arrow.clockwise", kind: .neutral, height: 34, isDisabled: isRefreshing) {
                refreshAll()
            }
            CuipiPillButton(title: "选 IPA", icon: "doc.badge.plus", kind: .cta, height: 34) {
                pick(ipaOnly: true)
            }
            CuipiPillButton(title: "选源码工程", icon: "hammer", kind: .neutral, height: 34) {
                pick(ipaOnly: false)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }

    private var headerTrailing: String {
        if let d = svc.currentDevice { return "\(d.name) · iOS \(d.osVersion)" }
        return "未发现 iPhone"
    }

    // MARK: 设备 / 账号

    private var settingsGroup: some View {
        CuipiGroup {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Image(systemName: "iphone")
                        .font(.system(size: 14))
                        .foregroundStyle(p.mute)
                        .frame(width: 20)
                    Text("接收设备")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Spacer()
                    if svc.devices.isEmpty {
                        Text(svc.discoveryHint ?? "未发现 · 解锁手机并连同一 Wi-Fi")
                            .font(.system(size: 12))
                            .foregroundStyle(p.warning)
                            .lineLimit(1)
                    } else {
                        Menu {
                            ForEach(svc.devices) { device in
                                Button {
                                    svc.selectDevice(device.udid)
                                } label: {
                                    Text(device.displayName)
                                }
                            }
                        } label: {
                            pillMenuLabel(svc.currentDevice?.displayName ?? "选择设备")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)

                CuipiDashedDivider().padding(.horizontal, 14)

                HStack(spacing: 12) {
                    Image(systemName: "signature")
                        .font(.system(size: 14))
                        .foregroundStyle(p.mute)
                        .frame(width: 20)
                    Text("签名账号")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.ink)
                    Spacer()
                    if svc.accounts.isEmpty {
                        Text("Xcode 里还没有登录 Apple ID")
                            .font(.system(size: 12))
                            .foregroundStyle(p.warning)
                    } else {
                        Menu {
                            ForEach(svc.accounts) { account in
                                Button {
                                    svc.selectAccount(account.identityHash)
                                } label: {
                                    Text(account.displayName)
                                }
                            }
                        } label: {
                            pillMenuLabel(svc.currentAccount?.displayName ?? "选择账号")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 46)
            }
        }
    }

    private func pillMenuLabel(_ text: String) -> some View {
        HStack(spacing: 6) {
            Text(text)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(p.ink)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 260, alignment: .leading)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(p.mute)
        }
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Capsule().fill(p.chip))
    }

    private func refreshAll() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await svc.refreshDevices()
            await svc.refreshAccounts()
            isRefreshing = false
        }
    }

    // MARK: 拖放区

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(isDropTargeted ? p.primary : p.mute)
            Text("把 .ipa 或 Xcode 工程拖到这里")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(p.ink)
            Text("IPA 会自动用所选账号签名后无线安装；工程则直接编译安装")
                .font(.system(size: 11.5))
                .foregroundStyle(p.mute)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 104)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(isDropTargeted ? p.primarySoft : p.group)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                .foregroundStyle(isDropTargeted ? p.primary : p.dash)
        )
        .contentShape(Rectangle())
        .onTapGesture { pick(ipaOnly: true) }
    }

    // MARK: 已选 IPA

    private func inspectionCard(_ info: IpaInspection) -> some View {
        CuipiGroup {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(info.displayName)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(p.ink)
                        Text("v\(info.version)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.primary)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(Capsule().fill(p.primarySoft))
                        Text(info.isSigned ? "已签名" : "未签名")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(info.isSigned ? p.success : p.warning)
                            .padding(.horizontal, 7)
                            .frame(height: 19)
                            .background(Capsule().fill(info.isSigned ? p.successSoft : p.warningSoft))
                    }
                    Text(info.bundleID)
                        .font(.system(size: 11.5))
                        .foregroundStyle(p.mute)
                        .textSelection(.enabled)
                    if let exp = info.profileExpiry {
                        Text("现有证书到期：\(exp.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 11))
                            .foregroundStyle(p.mute)
                    }
                }
                Spacer()
                CuipiPillButton(
                    title: svc.isBusy ? "处理中…" : "签名并推送到 iPhone",
                    icon: "paperplane",
                    kind: .primary,
                    height: 34,
                    isDisabled: svc.isBusy || svc.currentDevice == nil || svc.currentAccount == nil
                ) {
                    Task { await svc.signAndPush(inspection: info) }
                }
            }
            .padding(14)
        }
    }

    // MARK: 已推送列表

    private var entriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("已推送应用")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.ink)

            if svc.entries.isEmpty {
                Text("还没有推送记录。拖入一个 IPA 试试。")
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)
            } else {
                CuipiGroup {
                    VStack(spacing: 0) {
                        ForEach(Array(svc.entries.enumerated()), id: \.element.id) { idx, entry in
                            entryRow(entry)
                            if idx < svc.entries.count - 1 {
                                CuipiDashedDivider().padding(.horizontal, 14)
                            }
                        }
                    }
                }
            }
        }
    }

    private func entryRow(_ entry: PushedApp) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(entry.displayName)
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(p.ink)
                    Text("v\(entry.version)")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(p.mute)
                }
                Text(entry.bundleID)
                    .font(.system(size: 11))
                    .foregroundStyle(p.mute)
                    .lineLimit(1)
                Text(statusLine(entry))
                    .font(.system(size: 11))
                    .foregroundStyle(expiryColor(entry))
            }
            Spacer()
            HStack(spacing: 6) {
                Text("每3天续签")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(p.mute)
                Toggle("", isOn: Binding(
                    get: { entry.autoRefresh },
                    set: { svc.setAutoRefresh(entry, enabled: $0) }
                ))
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
            }
            CuipiPillButton(
                title: "立即重推",
                icon: "paperplane",
                kind: .selected,
                height: 30,
                isDisabled: svc.isBusy
            ) {
                Task { await svc.repush(entry) }
            }
            Button {
                svc.removeEntry(entry)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12))
                    .foregroundStyle(p.mute)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.plain)
            .help("移除记录与本地签名产物")
        }
        .padding(.horizontal, 14)
        .frame(height: 66)
    }

    private func statusLine(_ entry: PushedApp) -> String {
        var parts: [String] = []
        if let last = entry.lastInstalledAt {
            parts.append("上次推送 \(last.formatted(date: .abbreviated, time: .shortened))")
        }
        if let exp = entry.profileExpiry {
            parts.append(exp > Date() ? "证书剩 \(daysLeft(exp)) 天" : "证书已过期")
        }
        return parts.joined(separator: " · ")
    }

    private func expiryColor(_ entry: PushedApp) -> Color {
        guard let exp = entry.profileExpiry else { return p.mute }
        return daysLeft(exp) <= 2 ? p.danger : p.mute
    }

    private func daysLeft(_ date: Date) -> Int {
        max(0, Int(ceil(date.timeIntervalSinceNow / 86400)))
    }

    // MARK: 日志

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("运行日志")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.ink)
            CuipiGroup(padding: 10) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 3) {
                        if svc.logLines.isEmpty {
                            Text("等待操作…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(p.mute)
                        } else {
                            ForEach(Array(svc.logLines.suffix(40).enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(line.hasPrefix("✗") ? p.danger : p.ink)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
                .frame(maxHeight: 150)
            }
        }
    }

    // MARK: 交互

    private func pick(ipaOnly: Bool) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = !ipaOnly
        panel.canChooseFiles = true
        if ipaOnly {
            panel.allowedContentTypes = [UTType(filenameExtension: "ipa") ?? .data]
        } else {
            panel.allowedContentTypes = [UTType(filenameExtension: "xcodeproj") ?? .folder,
                                         UTType(filenameExtension: "xcworkspace") ?? .folder]
        }
        if panel.runModal() == .OK, let url = panel.url {
            handle(url: url)
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        _ = provider.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in handle(url: url) }
        }
        return true
    }

    private func handle(url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "ipa" {
            Task { await svc.inspect(url: url) }
        } else if ext == "xcodeproj" || ext == "xcworkspace" {
            Task { await svc.pushProject(url: url) }
        } else {
            svc.appendLog("✗ 不支持的文件类型：.\(ext)（请选择 .ipa 或 Xcode 工程）")
        }
    }
}
