import CryptoKit
import Foundation

/// AI 顾问服务（只发脱敏元数据，绝不发文件内容；只给建议，不持有任何删除权限）
final class AIAdvisorService {
    static let shared = AIAdvisorService()

    private let configURL: URL
    private let cacheURL: URL
    private let cacheTTLSeconds: TimeInterval = 30 * 24 * 3600
    private let promptVersion = "v2"

    private struct CacheEntry: Codable {
        let key: String
        let judgment: AIJudgment
        let cachedAt: Date
    }

    private struct MetadataPayload: Encodable {
        let id: String
        let path: String
        let size_mb: Double
        let category: String
        let days_since_modified: Int
        let owner_app: String
        let app_installed: String
        let app_running: Bool
        let top_subdirs: [String]
    }

    private struct AIResponseWrapper: Decodable {
        struct Entry: Decodable {
            let id: String
            let tier: String
            let confidence: String?
            let reason: String
            let impact: String
            let regrows: String?
            let prevention: String?
            let recoverable_note: String?
        }
        let results: [Entry]
    }

    private init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = appSupport.appendingPathComponent("CuipiCleaner", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        configURL = dir.appendingPathComponent("ai_config.json")
        cacheURL = dir.appendingPathComponent("ai_cache.json")
    }

    // MARK: - 配置持久化

    func loadConfig() -> AIConfig {
        guard let data = try? Data(contentsOf: configURL),
              var cfg = try? JSONDecoder().decode(AIConfig.self, from: data) else {
            return AIConfig()
        }
        // 自动迁移旧预设 deepseek-chat -> deepseek-flash，并补齐 DeepSeek V4 Pro 预设
        var changed = false
        if let idx = cfg.models.firstIndex(where: { $0.id == "preset-deepseek-flash" }),
           cfg.models[idx].modelName == "deepseek-chat" {
            cfg.models[idx].modelName = "deepseek-flash"
            cfg.models[idx].name = "DeepSeek V4.1 Flash（默认）"
            changed = true
        }
        if !cfg.models.contains(where: { $0.id == "preset-deepseek-v4-pro" }) {
            let v4Pro = AIModelProfile.defaultProfiles.first { $0.id == "preset-deepseek-v4-pro" }!
            cfg.models.insert(v4Pro, at: min(1, cfg.models.count))
            changed = true
        }
        if changed {
            saveConfig(cfg)
        }
        return cfg
    }

    func saveConfig(_ config: AIConfig) {
        if let data = try? JSONEncoder().encode(config) {
            try? data.write(to: configURL, options: .atomic)
        }
    }

    // MARK: - 30 天本地缓存

    func cacheCount() -> Int {
        loadCacheMap().count
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: cacheURL)
    }

    private func loadCacheMap() -> [String: CacheEntry] {
        guard let data = try? Data(contentsOf: cacheURL),
              let entries = try? JSONDecoder().decode([CacheEntry].self, from: data) else {
            return [:]
        }
        let now = Date()
        var map: [String: CacheEntry] = [:]
        for e in entries where now.timeIntervalSince(e.cachedAt) < cacheTTLSeconds {
            map[e.key] = e
        }
        return map
    }

    private func saveCacheMap(_ map: [String: CacheEntry]) {
        let list = Array(map.values)
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    private func cacheKey(for item: ScanItem, model: AIModelProfile) -> String {
        // 大小按 10% 桶取整，避免缓存微涨几 MB 导致缓存失效
        let sizeMB = max(1, Int(item.sizeBytes / 1_048_576))
        let bucket = (sizeMB / max(1, sizeMB / 10)) * max(1, sizeMB / 10)
        let installedStr = item.ownerAppInstalled.map { $0 ? "1" : "0" } ?? "u"
        let raw = "\(item.displayPath)|\(bucket)|\(installedStr)|\(model.modelName)|\(promptVersion)"
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 连通性测试

    func testConnection(profile: AIModelProfile, apiKey: String) async -> (ok: Bool, message: String) {
        if profile.protocolType != .ollama && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (false, "请先填写 API Key")
        }
        do {
            let reply = try await sendChatRequest(
                profile: profile,
                apiKey: apiKey,
                systemPrompt: "You are a connectivity checker.",
                userPrompt: "Reply with OK only."
            )
            let preview = reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40)
            return (true, "连接成功（\(profile.modelName) 返回：\(preview)）")
        } catch {
            return (false, "连接失败：\(error.localizedDescription)")
        }
    }

    /// 实时拉取 OpenAI 兼容接口或本地 Ollama 的可用模型 ID 列表
    func fetchAvailableModels(profile: AIModelProfile, apiKey: String) async throws -> [String] {
        let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        switch profile.protocolType {
        case .openAICompatible:
            let endpoint = base.hasSuffix("/models") ? base : "\(base)/models"
            guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
            var req = URLRequest(url: url, timeoutInterval: 15)
            if !apiKey.isEmpty {
                req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            }
            let (data, _) = try await URLSession.shared.data(for: req)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = json["data"] as? [[String: Any]] else { return [] }
            return arr.compactMap { $0["id"] as? String }.sorted()

        case .ollama:
            guard let url = URL(string: "\(base)/api/tags") else { throw URLError(.badURL) }
            let (data, _) = try await URLSession.shared.data(from: url)
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let arr = json["models"] as? [[String: Any]] else { return [] }
            return arr.compactMap { $0["name"] as? String }.sorted()

        case .anthropic:
            return ["claude-3-5-haiku-latest", "claude-3-7-sonnet-latest", "claude-sonnet-4-20250514"]
        }
    }

    // MARK: - 批量分析「需确认」条目

    func analyzeReviewItems(
        _ items: [ScanItem],
        config: AIConfig,
        progress: @escaping @Sendable (String) -> Void
    ) async -> (judgments: [String: AIJudgment], cachedHits: Int, apiCalls: Int, failedBatches: Int) {
        let model = config.activeModel
        let apiKey = AIKeychainManager.shared.loadKey(forModelID: model.id)
        if model.protocolType != .ollama && apiKey.isEmpty {
            return ([:], 0, 0, 1)
        }

        let minBytes = Int64(config.minItemSizeMB * 1_048_576.0)
        // 对所有「需确认」且 >= 门槛的条目进行 AI 分析（包括正在运行的软件/AI 工具，让 AI 明确给出能不能删及是否需先退出）
        let eligible = items.filter {
            $0.tier == .review && $0.sizeBytes >= minBytes
        }

        var cacheMap = loadCacheMap()
        var results: [String: AIJudgment] = [:]
        var toQuery: [ScanItem] = []
        var cachedHits = 0

        for item in eligible {
            let key = cacheKey(for: item, model: model)
            if let hit = cacheMap[key] {
                results[item.id] = hit.judgment
                cachedHits += 1
            } else {
                toQuery.append(item)
            }
        }

        if toQuery.isEmpty {
            return (results, cachedHits, 0, 0)
        }

        let batchSize = max(5, min(25, config.batchSize))
        let batches = stride(from: 0, to: toQuery.count, by: batchSize).map {
            Array(toQuery[$0..<min($0 + batchSize, toQuery.count)])
        }

        var apiCalls = 0
        var failedBatches = 0

        for (idx, batch) in batches.enumerated() {
            progress("AI 正在分析第 \(idx + 1)/\(batches.count) 批（共 \(toQuery.count) 项）...")
            let payloads = batch.map { item in
                let subdirs = Self.topSubdirNames(atPath: item.path)
                return MetadataPayload(
                    id: item.id,
                    path: item.displayPath,
                    size_mb: Double(item.sizeBytes) / 1_048_576.0,
                    category: item.category.rawValue,
                    days_since_modified: item.daysSinceModified,
                    owner_app: item.ownerAppName ?? "unknown",
                    app_installed: item.ownerAppInstalled.map { $0 ? "installed" : "not_installed" } ?? "unknown",
                    app_running: item.ownerAppRunning,
                    top_subdirs: subdirs
                )
            }

            guard let payloadData = try? JSONEncoder().encode(payloads),
                  let payloadJSON = String(data: payloadData, encoding: .utf8) else {
                failedBatches += 1
                continue
            }

            let systemPrompt = """
            你是资深 macOS 系统存储与安全清理专家。用户会提供一组「需确认」目录/文件的脱敏元数据（不含任何文件内容），包含路径、体积、最后修改天数、所属应用、是否已安装、是否正在运行（app_running）以及一级子目录名（top_subdirs）。
            用户核心诉求：帮我逐项判断「能不能删、值不值得删、是不是那种删了回不来但也无所谓的东西」，重点识别正在运行的软件、AI 工具/IDE、模型权重和卸载残留。

            必须严格只输出合法 JSON 对象，格式如下：
            {"results":[{"id":"原id","tier":"safe|review|keep","confidence":"high|medium|low","recoverable_note":"可自动重建 / 删了回不来但无所谓 / 删了不可恢复且重要","reason":"一句大白话结论（直接说明能不能删、值不值得删；若正在运行且可删需提醒先退出软件）","impact":"删了的具体后果","regrows":"会再生/不会再生/视使用情况","prevention":"简短预防建议"}]}

            判断铁律：
            1. 【正在运行的软件与 AI 工具（app_running=true）】绝不能一刀切忽略，要看目录本质：
               - 若是整个 Application Support / Containers 主目录（含用户配置、AI 对话历史、登录态、MCP/插件、扩展，如 Cursor/Antigravity/Trae/ChatGPT/Claude/WeChat/Chrome 等）→ 必须判 `keep`（AI：别删），明确说明删了会丢失登录态、对话记录或配置；
               - 若路径或 top_subdirs 明确属于纯缓存/日志/更新包/编译产物（如 Cache、GPUCache、Code Cache、CachedData、logs、Crashpad、Updates、ShipIt）→ 判 `safe`，并在 reason 中注明「先退出该软件再删，删了会自动重建」。
            2. 【AI 模型权重与缓存（Ollama/LM Studio/HuggingFace/Whisper/Torch）】体积大、可重下但耗时；若久未修改（>30天）可判 `review` 或 `safe`，写明「删了可重新下载，值不值得看你最近还用不用离线模型」。
            3. 【已卸载软件残留（app_installed=not_installed）】除非疑似系统组件或用户文档，否则判 `safe`（✓ AI 推荐删），直接说明「软件已卸载，删了回不来但完全无所谓，白占空间」。
            4. 【旧安装包（.dmg/.pkg）与旧版 Xcode DeviceSupport/模拟器数据】通常判 `safe`，写明「安装完就无用了，删了回不来但无所谓」。
            5. 【拿不准或含数据库/本地工程/聊天记录/密钥的目录】宁可保守判 `review` 或 `keep`，绝不激进判 `safe`。
            """

            do {
                apiCalls += 1
                let rawText = try await sendChatRequest(
                    profile: model,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    userPrompt: "请评估以下条目：\n\(payloadJSON)"
                )
                let parsed = parseJudgments(from: rawText, modelName: model.modelName)
                for item in batch {
                    if let j = parsed[item.id] {
                        results[item.id] = j
                        let key = cacheKey(for: item, model: model)
                        cacheMap[key] = CacheEntry(key: key, judgment: j, cachedAt: Date())
                    }
                }
            } catch {
                failedBatches += 1
            }
        }

        saveCacheMap(cacheMap)
        return (results, cachedHits, apiCalls, failedBatches)
    }

    // MARK: - 网络层（OpenAI 兼容 / Anthropic / Ollama）

    private func sendChatRequest(
        profile: AIModelProfile,
        apiKey: String,
        systemPrompt: String,
        userPrompt: String
    ) async throws -> String {
        let base = profile.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var request: URLRequest

        switch profile.protocolType {
        case .openAICompatible:
            let endpoint = base.hasSuffix("/chat/completions") ? base : "\(base)/chat/completions"
            guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
            request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")

            let body: [String: Any] = [
                "model": profile.modelName,
                "temperature": 0.1,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

        case .anthropic:
            let endpoint = base.hasSuffix("/messages") ? base : "\(base)/messages"
            guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
            request = URLRequest(url: url, timeoutInterval: 30)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

            let body: [String: Any] = [
                "model": profile.modelName,
                "max_tokens": 2048,
                "system": systemPrompt,
                "messages": [
                    ["role": "user", "content": userPrompt]
                ]
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)

        case .ollama:
            let endpoint = base.hasSuffix("/api/chat") ? base : "\(base)/api/chat"
            guard let url = URL(string: endpoint) else { throw URLError(.badURL) }
            request = URLRequest(url: url, timeoutInterval: 90)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")

            let body: [String: Any] = [
                "model": profile.modelName,
                "stream": false,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": userPrompt]
                ]
            ]
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        guard (200...299).contains(http.statusCode) else {
            let errBody = String(data: data, encoding: .utf8) ?? "HTTP \(http.statusCode)"
            throw NSError(domain: "AIAdvisor", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode): \(errBody.prefix(160))"])
        }

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }

        switch profile.protocolType {
        case .openAICompatible:
            if let choices = json["choices"] as? [[String: Any]],
               let first = choices.first,
               let msg = first["message"] as? [String: Any],
               let content = msg["content"] as? String {
                return content
            }
        case .anthropic:
            if let contentArr = json["content"] as? [[String: Any]],
               let text = contentArr.first?["text"] as? String {
                return text
            }
        case .ollama:
            if let msg = json["message"] as? [String: Any],
               let content = msg["content"] as? String {
                return content
            }
        }

        throw URLError(.cannotParseResponse)
    }

    private func parseJudgments(from raw: String, modelName: String) -> [String: AIJudgment] {
        // 提取首尾大括号，兼容模型包裹 ```json ... ``` 的情况
        guard let start = raw.firstIndex(of: "{"),
              let end = raw.lastIndex(of: "}") else {
            return [:]
        }
        let jsonSlice = String(raw[start...end])
        guard let data = jsonSlice.data(using: .utf8),
              let wrapper = try? JSONDecoder().decode(AIResponseWrapper.self, from: data) else {
            return [:]
        }

        var map: [String: AIJudgment] = [:]
        let now = Date()
        for entry in wrapper.results {
            let tier = AIRecommendedTier(rawValue: entry.tier.lowercased()) ?? .review
            map[entry.id] = AIJudgment(
                itemID: entry.id,
                tier: tier,
                confidence: entry.confidence ?? "medium",
                reason: entry.reason,
                impact: entry.impact,
                regrows: entry.regrows ?? "视使用情况",
                prevention: entry.prevention ?? "定期复查该目录体积",
                recoverableNote: entry.recoverable_note ?? (tier == .safe ? "可自动重建或删了也无所谓" : "删除前请确认是否有重要数据"),
                modelName: modelName,
                judgedAt: now
            )
        }
        return map
    }

    /// 仅提取最多 6 个一级子目录名（只读目录名、绝不读取任何文件内容），帮助 AI 精准区分缓存与核心数据
    private static func topSubdirNames(atPath path: String) -> [String] {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir),
              isDir.boolValue,
              let entries = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            return []
        }
        return Array(entries.filter { !$0.hasPrefix(".") }.prefix(6))
    }
}
