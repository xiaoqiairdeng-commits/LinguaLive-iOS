import Foundation

enum AppTab: String, CaseIterable, Identifiable {
    case listen
    case converse
    case text
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .listen: return "听译"
        case .converse: return "对话"
        case .text: return "文本"
        case .settings: return "设置"
        }
    }

    var systemImage: String {
        switch self {
        case .listen: return "waveform"
        case .converse: return "person.2.wave.2"
        case .text: return "character.book.closed"
        case .settings: return "slider.horizontal.3"
        }
    }
}

enum EngineMode: String, Codable, CaseIterable, Identifiable {
    case cloud
    case local

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cloud: return "云端 AI"
        case .local: return "本地极速"
        }
    }

    var shortTitle: String {
        switch self {
        case .cloud: return "云端"
        case .local: return "本地"
        }
    }
}

enum LocalListenLang: String, Codable, CaseIterable, Identifiable {
    case ru = "RU"
    case en = "EN"
    case zh = "ZH"

    var id: String { rawValue }

    var shortBadge: String {
        switch self {
        case .ru: return "听俄语"
        case .en: return "听英语"
        case .zh: return "听中文"
        }
    }

    var localeIdentifier: String {
        switch self {
        case .ru: return "ru-RU"
        case .en: return "en-US"
        case .zh: return "zh-CN"
        }
    }
}

enum ModelProvider: String, Codable, CaseIterable, Identifiable {
    case gemini
    case openai

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gemini: return "Gemini 原生"
        case .openai: return "OpenAI 兼容"
        }
    }
}

enum ThinkingLevel: String, Codable, CaseIterable, Identifiable {
    case off
    case low
    case medium

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "关闭"
        case .low: return "低"
        case .medium: return "中"
        }
    }
}

struct ModelProfile: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var provider: ModelProvider
    var model: String
    var baseUrl: String
    var apiKey: String
    var thinkingLevel: ThinkingLevel
    var supportsAudio: Bool

    static let defaultProfiles: [ModelProfile] = [
        ModelProfile(
            id: "gemini-38-flash",
            name: "Gemini 3.8 Flash",
            provider: .gemini,
            model: "gemini-3.8-flash",
            baseUrl: "",
            apiKey: "",
            thinkingLevel: .low,
            supportsAudio: true
        ),
        ModelProfile(
            id: "gemini-35-lite",
            name: "Gemini 3.5 Lite",
            provider: .gemini,
            model: "gemini-3.5-flash-lite",
            baseUrl: "",
            apiKey: "",
            thinkingLevel: .off,
            supportsAudio: true
        ),
        ModelProfile(
            id: "gemini-25-lite",
            name: "Gemini 2.5 Lite",
            provider: .gemini,
            model: "gemini-2.5-flash-lite",
            baseUrl: "",
            apiKey: "",
            thinkingLevel: .off,
            supportsAudio: true
        ),
        ModelProfile(
            id: "deepseek-chat",
            name: "DeepSeek Chat",
            provider: .openai,
            model: "deepseek-chat",
            baseUrl: "https://api.deepseek.com/v1",
            apiKey: "",
            thinkingLevel: .off,
            supportsAudio: false
        )
    ]
}

/// Direction routing mode:
/// - `.ru`: ZH -> RU; RU/EN/other -> ZH (bidirectional smart mode targeting Russian)
/// - `.en`: ZH -> EN; RU/EN/other -> ZH (bidirectional smart mode targeting English)
/// - `.zh`: All foreign speech/text -> ZH
/// - `.trilingual`: ZH + RU + EN output together
/// - `.auto`: Uses settings.defaultForeign for ZH -> foreign; RU/EN -> ZH
enum TargetMode: String, Codable, CaseIterable, Identifiable {
    case ru = "RU"
    case en = "EN"
    case zh = "ZH"
    case trilingual = "TRILINGUAL"
    case auto = "AUTO"

    var id: String { rawValue }

    /// Primary UI buttons shown on Listen & Text views
    static let primaryCases: [TargetMode] = [.ru, .en, .zh, .trilingual]

    var shortTitle: String {
        switch self {
        case .ru: return "中↔俄"
        case .en: return "中↔英"
        case .zh: return "译中"
        case .trilingual: return "三语"
        case .auto: return "智能"
        }
    }
}

enum ForeignLang: String, Codable, CaseIterable, Identifiable {
    case ru = "RU"
    case en = "EN"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ru: return "俄语"
        case .en: return "英语"
        }
    }
}

enum TranslationScenario: String, Codable, CaseIterable, Identifiable {
    case daily
    case academic
    case business

    var id: String { rawValue }

    var title: String {
        switch self {
        case .daily: return "日常"
        case .academic: return "学术"
        case .business: return "商务"
        }
    }

    var promptHint: String {
        switch self {
        case .daily:
            return "Daily conversation: natural colloquial phrasing."
        case .academic:
            return "Academic lecture & engineering/scientific context: accurate technical terminology."
        case .business:
            return "Business meeting & negotiation: clear, polite, formal tone."
        }
    }
}

enum ChatBackgroundType: String, Codable, CaseIterable, Identifiable {
    case none
    case white
    case aurora
    case sunset
    case forest
    case rose
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "纯黑"
        case .white: return "纯白"
        case .aurora: return "极光"
        case .sunset: return "暮光"
        case .forest: return "松林"
        case .rose: return "微醺"
        case .custom: return "相册"
        }
    }
}

struct AppSettings: Codable, Equatable {
    var engineMode: EngineMode = .cloud
    var defaultForeign: ForeignLang = .ru
    var silenceMs: Double = 450
    var maxChunkSec: Double = 5.0
    var vadThreshold: Double = 0.018
    var ttsSpeed: Double = 1.0
    var bgType: ChatBackgroundType = .none
    var bgDim: Double = 0.52
    var bgBlur: Double = 0.0
    var scenario: TranslationScenario = .daily
    var glossary: String = ""
    var autoFallback: Bool = true

    enum CodingKeys: String, CodingKey {
        case engineMode, defaultForeign, silenceMs, maxChunkSec, vadThreshold, ttsSpeed
        case bgType, bgDim, bgBlur, scenario, glossary, autoFallback
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        engineMode = try c.decodeIfPresent(EngineMode.self, forKey: .engineMode) ?? .cloud
        defaultForeign = try c.decodeIfPresent(ForeignLang.self, forKey: .defaultForeign) ?? .ru
        silenceMs = try c.decodeIfPresent(Double.self, forKey: .silenceMs) ?? 450
        maxChunkSec = try c.decodeIfPresent(Double.self, forKey: .maxChunkSec) ?? 5.0
        vadThreshold = try c.decodeIfPresent(Double.self, forKey: .vadThreshold) ?? 0.018
        ttsSpeed = try c.decodeIfPresent(Double.self, forKey: .ttsSpeed) ?? 1.0
        bgType = try c.decodeIfPresent(ChatBackgroundType.self, forKey: .bgType) ?? .none
        bgDim = try c.decodeIfPresent(Double.self, forKey: .bgDim) ?? 0.52
        bgBlur = try c.decodeIfPresent(Double.self, forKey: .bgBlur) ?? 0.0
        scenario = try c.decodeIfPresent(TranslationScenario.self, forKey: .scenario) ?? .daily
        glossary = try c.decodeIfPresent(String.self, forKey: .glossary) ?? ""
        autoFallback = try c.decodeIfPresent(Bool.self, forKey: .autoFallback) ?? true
    }
}

struct TranslationItem: Identifiable, Codable, Equatable {
    var id: String
    var createdAt: Date
    var mode: String
    var pending: Bool
    var elapsedSec: String?
    var sourceLang: String
    var sourceText: String
    var primaryTarget: String
    var primaryTranslation: String
    var zh: String?
    var ru: String?
    var en: String?
    var ruStress: String?
    var notes: String?
    var examples: [String]?

    static func placeholder(id: String, mode: String, fallbackText: String?) -> TranslationItem {
        TranslationItem(
            id: id,
            createdAt: Date(),
            mode: mode,
            pending: true,
            elapsedSec: nil,
            sourceLang: "...",
            sourceText: fallbackText ?? "正在识别并翻译...",
            primaryTarget: "",
            primaryTranslation: "",
            zh: nil,
            ru: nil,
            en: nil,
            ruStress: nil,
            notes: nil,
            examples: nil
        )
    }

    static func langLabel(_ code: String) -> String {
        switch code.uppercased() {
        case "ZH": return "中文"
        case "RU": return "俄语"
        case "EN": return "英语"
        case "OTHER": return "外语"
        default: return code.isEmpty ? "?" : code
        }
    }
}

struct TranslationResponse {
    var empty: Bool = false
    var sourceLang: String = "OTHER"
    var sourceText: String = ""
    var primaryTarget: String = "ZH"
    var primaryTranslation: String = ""
    var zh: String?
    var ru: String?
    var en: String?
    var ruStress: String?
    var notes: String?
    var examples: [String]?
}

struct PersistedState: Codable {
    var activeProfileId: String
    var profiles: [ModelProfile]
    var settings: AppSettings
    var history: [TranslationItem]
    var favorites: [TranslationItem]
}
