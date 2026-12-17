import SwiftUI

/// 核心需求 2：低磁盘空间自动清除守护设置页（默认 < 50 GB 触发）
struct AutoGuardTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                CuipiCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        CuipiSectionHeader(
                            title: "低空间自动清除守护",
                            icon: "shield.lefthalf.filled",
                            trailingText: appState.autoDaemon.config.enabled ? "运行中" : "已暂停"
                        )

                        CuipiGroup {
                            VStack(spacing: 0) {
                                // 行 1：总开关
                                settingRow(
                                    title: "启用低空间自动清除",
                                    subtitle: "菜单栏后台低功耗定时检查，当主盘可用空间低于设定阈值时自动触发"
                                ) {
                                    Toggle("", isOn: Binding(
                                        get: { appState.autoDaemon.config.enabled },
                                        set: { val in
                                            appState.setAutoCleanEnabled(val)
                                        }
                                    ))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 行 2：触发阈值（默认 50 GB，支持自定义）
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("触发阈值（空闲空间低于此值时启动）")
                                                .font(.system(size: 13.5, weight: .semibold))
                                                .foregroundStyle(p.ink)
                                            Text(String(format: "当前可用 %.1f GB（物理空闲 %.1f GB / 共 %.0f GB），低于 %.0f GB 触发，清至 %.0f GB 即停止",
                                                        appState.diskStatus.availableGB,
                                                        appState.diskStatus.realFreeGB,
                                                        appState.diskStatus.totalGB,
                                                        appState.autoDaemon.config.thresholdGB,
                                                        appState.autoDaemon.config.thresholdGB + appState.autoDaemon.config.bufferGB))
                                                .font(.system(size: 11.5))
                                                .monospacedDigit()
                                                .foregroundStyle(p.mute)
                                        }
                                        Spacer()
                                        Text("\(Int(appState.autoDaemon.config.thresholdGB)) GB")
                                            .font(.system(size: 16, weight: .bold))
                                            .monospacedDigit()
                                            .foregroundStyle(p.primary)
                                    }

                                    Slider(
                                        value: $appState.autoDaemon.config.thresholdGB,
                                        in: 10...200,
                                        step: 5
                                    )

                                    HStack(spacing: 8) {
                                        ForEach([20.0, 50.0, 80.0, 100.0], id: \.self) { preset in
                                            let active = appState.autoDaemon.config.thresholdGB == preset
                                            CuipiPillButton(
                                                title: "\(Int(preset)) GB",
                                                kind: active ? .selected : .neutral,
                                                height: 32
                                            ) {
                                                appState.autoDaemon.config.thresholdGB = preset
                                            }
                                        }
                                    }
                                }
                                .padding(14)

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 行 3：执行模式选择
                                settingRow(
                                    title: "自动清除执行方式",
                                    subtitle: "稳妥模式仅移入废纸篓发通知；全自动释放仅针对 100% 可重建缓存直接释放空间"
                                ) {
                                    Picker("", selection: $appState.autoDaemon.config.mode) {
                                        ForEach(AutoCleanMode.allCases) { mode in
                                            Text(mode.shortTitle).tag(mode)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 220)
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 行 4：检查频率与冷却
                                settingRow(
                                    title: "检查频率与防抖冷却",
                                    subtitle: String(format: "每 %.0f 分钟检测一次；单轮后冷却 %.0f 小时不重复打扰",
                                                     appState.autoDaemon.config.checkIntervalMinutes,
                                                     appState.autoDaemon.config.cooldownHours)
                                ) {
                                    CuipiPillButton(
                                        title: appState.autoDaemon.isEvaluating ? "检测清理中..." : "立即试检一次",
                                        icon: "play",
                                        kind: .cta,
                                        height: 34,
                                        isDisabled: appState.autoDaemon.isEvaluating
                                    ) {
                                        appState.triggerAutoCheckNow()
                                    }
                                }
                            }
                        }

                        // 最近执行状态条
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Image(systemName: "clock")
                                    .font(.system(size: 13))
                                    .foregroundStyle(p.mute)
                                Text("\(appState.autoDaemon.shortStatusText) · \(appState.autoDaemon.config.lastActionSummary)")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.ink)
                            }
                            if appState.autoDaemon.config.mode == .safeTrashWithNotify {
                                Text("提示：稳妥模式仅将缓存移入废纸篓，需清空废纸篓或切换「全自动释放」才会立即增加可用空间")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(p.mute)
                                    .padding(.leading, 21)
                            }
                        }
                        .padding(.horizontal, 4)
                    }
                }

                // 自动清除绝对安全白名单说明卡片
                CuipiCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        CuipiSectionHeader(
                            title: "自动清除安全边界（白名单）",
                            icon: "lock.shield",
                            trailingText: "当前白名单共 \(ByteFormat.gbString(appState.autoWhitelistBytes))"
                        )

                        CuipiGroup(padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("后台无人值守仅允许触碰以下 100% 可重建目录，绝不碰个人文件、应用配置、聊天记录或正在运行的应用：")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(p.ink)
                                Text("• ~/Library/Caches、~/Library/HTTPStorages、~/Library/Saved Application State（未运行应用）\n• ~/Library/Logs 应用运行日志\n• Xcode DerivedData、Homebrew 缓存、~/.npm、~/.pnpm-store、~/.pub-cache、~/.gradle/caches、~/.cargo 缓存")
                                    .font(.system(size: 12))
                                    .foregroundStyle(p.mute)
                                    .lineSpacing(4)
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(p.ink)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(p.mute)
            }
            Spacer()
            control()
        }
        .padding(14)
    }
}
