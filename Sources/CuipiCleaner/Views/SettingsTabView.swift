import SwiftUI

/// 设置页：开机自启 + 顶部栏常驻 + AI 模型与参数配置（默认 DeepSeek Flash，支持增删自定义模型）
struct SettingsTabView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.palette) private var p
    @AppStorage("cuipi.menubar.enabled") private var menuBarEnabled: Bool = true
    @AppStorage("cuipi.menubar.showNetwork") private var showNetwork: Bool = true
    @AppStorage("cuipi.menubar.showDisk") private var showDisk: Bool = true
    @AppStorage("cuipi.menubar.showCPU") private var showCPU: Bool = false
    @AppStorage("cuipi.menubar.showMemory") private var showMemory: Bool = true

    @State private var apiKeyDraft: String = ""
    @State private var isTestingConnection: Bool = false
    @State private var testFeedback: (ok: Bool, text: String)? = nil
    @State private var fetchedModels: [String] = []
    @State private var isFetchingModels: Bool = false

    // 添加自定义模型表单状态
    @State private var showAddModelForm: Bool = false
    @State private var newName: String = ""
    @State private var newProtocol: AIProviderProtocol = .openAICompatible
    @State private var newBaseURL: String = "https://api.deepseek.com/v1"
    @State private var newModelName: String = ""
    @State private var newAPIKey: String = ""

    private var activeModel: AIModelProfile {
        appState.aiConfig.activeModel
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                // 卡片 1：常规与常驻（需求 1 & 2）
                CuipiCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 14) {
                        CuipiSectionHeader(title: "常规与顶部栏常驻", icon: "gearshape")

                        CuipiGroup {
                            VStack(spacing: 0) {
                                settingRow(
                                    title: "开机自启",
                                    subtitle: "登录 macOS 时自动在后台启动脆皮清理（配合低空间自动守护使用）"
                                ) {
                                    Toggle("", isOn: Binding(
                                        get: { appState.launchAtLogin },
                                        set: { appState.setLaunchAtLogin($0) }
                                    ))
                                    .toggleStyle(.switch)
                                    .labelsHidden()
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                settingRow(
                                    title: "顶部栏常驻小标签",
                                    subtitle: "在 macOS 顶部菜单栏实时显示网速、磁盘、CPU 与内存，点击弹出快捷控制卡"
                                ) {
                                    Toggle("", isOn: $menuBarEnabled)
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                }

                                if menuBarEnabled {
                                    CuipiDashedDivider().padding(.horizontal, 14)

                                    HStack(spacing: 8) {
                                        Text("顶部栏显示内容")
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(p.ink)
                                        Spacer()
                                        CuipiPillButton(title: "实时网速", kind: showNetwork ? .selected : .neutral, height: 32) {
                                            showNetwork.toggle()
                                        }
                                        CuipiPillButton(title: "磁盘剩余", kind: showDisk ? .selected : .neutral, height: 32) {
                                            showDisk.toggle()
                                        }
                                        CuipiPillButton(title: "CPU", kind: showCPU ? .selected : .neutral, height: 32) {
                                            showCPU.toggle()
                                        }
                                        CuipiPillButton(title: "剩余内存", kind: showMemory ? .selected : .neutral, height: 32) {
                                            showMemory.toggle()
                                        }
                                    }
                                    .padding(14)
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                settingRow(
                                    title: "界面外观主题",
                                    subtitle: "默认浅色脆皮卡片风，支持一键切换暗色模式"
                                ) {
                                    Picker("", selection: $appState.isDarkTheme) {
                                        Text("浅色").tag(false)
                                        Text("暗色").tag(true)
                                    }
                                    .pickerStyle(.segmented)
                                    .frame(width: 150)
                                }
                            }
                        }
                    }
                }

                // 卡片 2：AI 配置（需求 3：默认 DeepSeek Flash + 可增删自定义模型）
                CuipiCard(padding: 20) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack {
                            CuipiSectionHeader(
                                title: "AI 智能判断配置",
                                icon: "cpu",
                                trailingText: "当前：\(activeModel.name)"
                            )
                        }

                        CuipiGroup {
                            VStack(spacing: 0) {
                                settingRow(
                                    title: "启用 AI 顾问（专攻「需确认」档）",
                                    subtitle: "仅发送脱敏元数据（不含文件内容与用户名），AI 只给建议与推荐打勾，绝不自动删除"
                                ) {
                                    Toggle("", isOn: $appState.aiConfig.enabled)
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                settingRow(
                                    title: "每日自动 AI 扫描推荐",
                                    subtitle: "每天首次打开时自动用 AI 分析新增的「需确认」大项并标出 ✓ AI 推荐删"
                                ) {
                                    Toggle("", isOn: $appState.aiConfig.dailyAutoAnalyze)
                                        .toggleStyle(.switch)
                                        .labelsHidden()
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 模型列表选择 + 添加自定义模型入口
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack {
                                        Text("模型列表（默认 DeepSeek Flash，可自由切换或新增）")
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(p.ink)
                                        Spacer()
                                        CuipiPillButton(
                                            title: showAddModelForm ? "收起表单" : "添加自定义模型",
                                            icon: showAddModelForm ? "chevron.up" : "plus",
                                            kind: .selected,
                                            height: 32
                                        ) {
                                            showAddModelForm.toggle()
                                        }
                                    }

                                    VStack(spacing: 6) {
                                        ForEach(appState.aiConfig.models) { model in
                                            let isCurrent = model.id == appState.aiConfig.activeModelID
                                            let hasKey = model.protocolType == .ollama || AIKeychainManager.shared.hasKey(forModelID: model.id)
                                            HStack(spacing: 10) {
                                                Image(systemName: isCurrent ? "checkmark.circle.fill" : "circle")
                                                    .font(.system(size: 15))
                                                    .foregroundStyle(isCurrent ? p.primary : p.mute)

                                                VStack(alignment: .leading, spacing: 2) {
                                                    HStack(spacing: 6) {
                                                        Text(model.name)
                                                            .font(.system(size: 13, weight: .semibold))
                                                            .foregroundStyle(p.ink)
                                                        Text(model.protocolType.rawValue)
                                                            .font(.system(size: 10.5, weight: .medium))
                                                            .foregroundStyle(p.mute)
                                                            .padding(.horizontal, 6)
                                                            .frame(height: 18)
                                                            .background(Capsule().fill(p.chip))
                                                    }
                                                    Text("\(model.modelName) · \(model.baseURL)")
                                                        .font(.system(size: 11))
                                                        .foregroundStyle(p.mute)
                                                        .lineLimit(1)
                                                        .truncationMode(.middle)
                                                }

                                                Spacer()

                                                Text(hasKey ? (model.protocolType == .ollama ? "免 Key" : "已配 Key") : "未配 Key")
                                                    .font(.system(size: 11, weight: .semibold))
                                                    .foregroundStyle(hasKey ? p.success : p.mute)

                                                if !model.isBuiltIn {
                                                    Button {
                                                        appState.deleteCustomModel(id: model.id)
                                                        syncKeyDraft()
                                                    } label: {
                                                        Image(systemName: "trash")
                                                            .font(.system(size: 12))
                                                            .foregroundStyle(p.danger)
                                                            .frame(width: 28, height: 28)
                                                    }
                                                    .buttonStyle(.plain)
                                                    .help("删除该自定义模型")
                                                }
                                            }
                                            .padding(.horizontal, 12)
                                            .frame(height: 50)
                                            .background(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .fill(isCurrent ? p.page : Color.clear)
                                            )
                                            .contentShape(Rectangle())
                                            .onTapGesture {
                                                appState.aiConfig.activeModelID = model.id
                                                syncKeyDraft()
                                            }
                                        }
                                    }
                                }
                                .padding(14)

                                // 添加自定义模型表单
                                if showAddModelForm {
                                    CuipiDashedDivider().padding(.horizontal, 14)
                                    addModelFormView
                                        .padding(14)
                                }

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 当前选中模型的参数与 API Key 配置
                                activeModelConfigSection
                                    .padding(14)

                                CuipiDashedDivider().padding(.horizontal, 14)

                                // 扫描体积门槛与 30 天缓存控制
                                settingRow(
                                    title: "AI 分析体积门槛与本地缓存",
                                    subtitle: "仅分析 ≥ \(Int(appState.aiConfig.minItemSizeMB)) MB 的「需确认」项（当前已缓存 \(appState.aiCacheCount) 条，30 天内复扫 0 费用）"
                                ) {
                                    HStack(spacing: 8) {
                                        Picker("", selection: $appState.aiConfig.minItemSizeMB) {
                                            Text("≥ 10 MB").tag(10.0)
                                            Text("≥ 1 MB").tag(1.0)
                                            Text("≥ 50 MB").tag(50.0)
                                        }
                                        .frame(width: 100)

                                        CuipiPillButton(title: "清空缓存", kind: .neutral, height: 32) {
                                            appState.clearAICache()
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .onAppear {
            syncKeyDraft()
        }
    }

    // MARK: - 当前模型 API Key 与 Base URL 配置区

    private var activeModelConfigSection: some View {
        let idx = appState.aiConfig.models.firstIndex(where: { $0.id == activeModel.id })
        return VStack(alignment: .leading, spacing: 10) {
            Text("配置「\(activeModel.name)」参数（API Key 仅存 macOS 钥匙串）")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.ink)

            if let idx {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("接口地址 Base URL")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.mute)
                        TextField("https://api.deepseek.com/v1", text: $appState.aiConfig.models[idx].baseURL)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .padding(.horizontal, 10)
                            .frame(height: 34)
                            .background(RoundedRectangle(cornerRadius: 10).fill(p.page))
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("模型名称 Model ID")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(p.mute)
                        HStack(spacing: 6) {
                            TextField("deepseek-flash", text: $appState.aiConfig.models[idx].modelName)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .padding(.horizontal, 10)
                                .frame(height: 34)
                                .background(RoundedRectangle(cornerRadius: 10).fill(p.page))

                            if !fetchedModels.isEmpty {
                                Menu {
                                    ForEach(fetchedModels, id: \.self) { mid in
                                        Button(mid) {
                                            appState.aiConfig.models[idx].modelName = mid
                                        }
                                    }
                                } label: {
                                    Image(systemName: "chevron.down.circle")
                                        .font(.system(size: 15))
                                        .foregroundStyle(p.primary)
                                        .frame(width: 30, height: 34)
                                }
                                .menuStyle(.borderlessButton)
                                .frame(width: 30)
                            }
                        }
                    }
                    .frame(width: 230)
                }
            }

            if activeModel.protocolType != .ollama {
                HStack(spacing: 10) {
                    SecureField("输入 \(activeModel.name) 的 API Key...", text: $apiKeyDraft)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(p.page))

                    CuipiPillButton(title: "保存到钥匙串", kind: .primary, height: 36) {
                        AIKeychainManager.shared.saveKey(apiKeyDraft, forModelID: activeModel.id)
                        appState.aiConfig.enabled = true
                        appState.showToast("已安全保存 \(activeModel.name) API Key 到钥匙串")
                    }

                    CuipiPillButton(
                        title: isFetchingModels ? "拉取中..." : "拉取模型",
                        icon: "list.bullet",
                        kind: .neutral,
                        height: 36,
                        isDisabled: isFetchingModels
                    ) {
                        fetchModelsFromAPI()
                    }

                    CuipiPillButton(
                        title: isTestingConnection ? "测试中..." : "测试连通性",
                        icon: "bolt.horizontal",
                        kind: .neutral,
                        height: 36,
                        isDisabled: isTestingConnection
                    ) {
                        runConnectionTest()
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Text("本地 Ollama 无需 API Key，确保本机已启动 ollama serve 即可。")
                        .font(.system(size: 12))
                        .foregroundStyle(p.mute)
                    Spacer()
                    CuipiPillButton(
                        title: isTestingConnection ? "测试中..." : "测试本地 Ollama",
                        kind: .neutral,
                        height: 34,
                        isDisabled: isTestingConnection
                    ) {
                        runConnectionTest()
                    }
                }
            }

            if let fb = testFeedback {
                Text(fb.text)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(fb.ok ? p.success : p.danger)
            }
        }
    }

    // MARK: - 添加自定义模型表单

    private var addModelFormView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("新增自定义 AI 模型")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(p.ink)

            HStack(spacing: 10) {
                TextField("显示名称（如：硅基流动 Qwen）", text: $newName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.page))

                Picker("", selection: $newProtocol) {
                    ForEach(AIProviderProtocol.allCases) { proto in
                        Text(proto.rawValue).tag(proto)
                    }
                }
                .frame(width: 150)
            }

            HStack(spacing: 10) {
                TextField("Base URL（如：https://api.siliconflow.cn/v1）", text: $newBaseURL)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.page))

                TextField("Model ID（如：Qwen/Qwen2.5-7B-Instruct）", text: $newModelName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .padding(.horizontal, 10)
                    .frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 10).fill(p.page))
            }

            HStack(spacing: 10) {
                if newProtocol != .ollama {
                    SecureField("API Key（可选，稍后也可填）", text: $newAPIKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5))
                        .padding(.horizontal, 10)
                        .frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 10).fill(p.page))
                } else {
                    Spacer()
                }

                CuipiPillButton(
                    title: "确认添加",
                    icon: "checkmark",
                    kind: .cta,
                    height: 34,
                    isDisabled: newName.trimmingCharacters(in: .whitespaces).isEmpty
                        || newModelName.trimmingCharacters(in: .whitespaces).isEmpty
                ) {
                    appState.addCustomModel(
                        name: newName,
                        protocolType: newProtocol,
                        baseURL: newBaseURL,
                        modelName: newModelName,
                        apiKey: newAPIKey
                    )
                    newName = ""
                    newModelName = ""
                    newAPIKey = ""
                    showAddModelForm = false
                    syncKeyDraft()
                }
            }
        }
    }

    private func syncKeyDraft() {
        apiKeyDraft = AIKeychainManager.shared.loadKey(forModelID: activeModel.id)
        testFeedback = nil
        fetchedModels = []
    }

    private func fetchModelsFromAPI() {
        isFetchingModels = true
        let profile = activeModel
        let key = apiKeyDraft
        Task {
            do {
                let list = try await AIAdvisorService.shared.fetchAvailableModels(profile: profile, apiKey: key)
                self.fetchedModels = list
                self.testFeedback = (true, list.isEmpty ? "接口未返回模型列表" : "已拉取 \(list.count) 个可用模型，点输入框右侧箭头选择")
            } catch {
                self.testFeedback = (false, "拉取模型失败：\(error.localizedDescription)")
            }
            self.isFetchingModels = false
        }
    }

    private func runConnectionTest() {
        isTestingConnection = true
        testFeedback = nil
        let profile = activeModel
        let key = apiKeyDraft
        Task {
            let res = await AIAdvisorService.shared.testConnection(profile: profile, apiKey: key)
            self.isTestingConnection = false
            self.testFeedback = (res.ok, res.message)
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
