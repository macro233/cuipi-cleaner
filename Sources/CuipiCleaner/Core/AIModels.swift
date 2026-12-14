import Foundation

enum AIProviderProtocol: String, CaseIterable, Identifiable, Codable {
    case openAICompatible = "OpenAI 兼容"
    case anthropic = "Anthropic Claude"
    case ollama = "本地 Ollama"

    var id: String { rawValue }
}

struct AIModelProfile: Identifiable, Codable, Equatable, Hashable {
    let id: String
    var name: String
    var protocolType: AIProviderProtocol
    var baseURL: String
    var modelName: String
    var isBuiltIn: Bool

    static let defaultProfiles: [AIModelProfile] = [
        AIModelProfile(
            id: "preset-deepseek-flash",
            name: "DeepSeek V4.1 Flash（默认）",
            protocolType: .openAICompatible,
            baseURL: "https://api.deepseek.com/v1",
            modelName: "deepseek-flash",
            isBuiltIn: true
        ),
        AIModelProfile(
            id: "preset-deepseek-v4-pro",
            name: "DeepSeek V4 Pro",
            protocolType: .openAICompatible,
            baseURL: "https://api.deepseek.com/v1",
            modelName: "deepseek-v4-pro",
            isBuiltIn: true
        ),
        AIModelProfile(
            id: "preset-gpt-4o-mini",
            name: "OpenAI GPT-4o-mini",
            protocolType: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            modelName: "gpt-4o-mini",
            isBuiltIn: true
        ),
        AIModelProfile(
            id: "preset-claude-haiku",
            name: "Claude 3.5 Haiku",
            protocolType: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            modelName: "claude-3-5-haiku-latest",
            isBuiltIn: true
        ),
        AIModelProfile(
            id: "preset-ollama-local",
            name: "本地 Ollama（离线）",
            protocolType: .ollama,
            baseURL: "http://127.0.0.1:11434",
            modelName: "qwen2.5:7b",
            isBuiltIn: true
        )
    ]
}

struct AIConfig: Codable, Equatable {
    var enabled: Bool = false
    var activeModelID: String = "preset-deepseek-flash"
    var models: [AIModelProfile] = AIModelProfile.defaultProfiles
    /// 仅对 >= 此体积（MB）的「需确认」条目调用 AI，默认 10 MB 省费用
    var minItemSizeMB: Double = 10.0
    var batchSize: Int = 15
    /// 每日自动运行一次 AI 推荐分析（仅对未命中缓存的需确认项）
    var dailyAutoAnalyze: Bool = false
    var lastDailyAnalyzeAt: Date? = nil

    var activeModel: AIModelProfile {
        models.first(where: { $0.id == activeModelID }) ?? models.first ?? AIModelProfile.defaultProfiles[0]
    }
}

enum AIRecommendedTier: String, Codable {
    case safe
    case review
    case keep

    var label: String {
        switch self {
        case .safe: return "✓ AI 推荐删"
        case .review: return "AI：需你决定"
        case .keep: return "AI：别删"
        }
    }
}

struct AIJudgment: Codable, Hashable {
    let itemID: String
    let tier: AIRecommendedTier
    let confidence: String
    let reason: String
    let impact: String
    let regrows: String
    let prevention: String
    let recoverableNote: String
    let modelName: String
    let judgedAt: Date
}
