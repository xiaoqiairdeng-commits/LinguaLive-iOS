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

enum TargetMode: String, Codable, CaseIterable, Identifiable {
    case auto = "AUTO"
    case zh = "ZH"
    case ru = "RU"
    case en = "EN"
    case trilingual = "TRILINGUAL"

    var id: String { rawValue }

    var shortTitle: String {
        switch self {
        case .auto: return "智能"
        case .zh: return "中"
        case .ru: return "俄"
        case .en: return "英"
        case .trilingual: return "三语"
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
    var defaultForeign: ForeignLang = .ru
    var silenceMs: Double = 450
    var maxChunkSec: Double = 5.0
    var vadThreshold: Double = 0.018
    var ttsSpeed: Double = 1.0
    var bgType: ChatBackgroundType = .none
    var bgDim: Double = 0.52
    var bgBlur: Double = 0.0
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
