import Foundation

enum APIError: LocalizedError {
    case missingApiKey
    case audioUnsupported
    case httpError(Int, String)
    case invalidResponse
    case network(String)

    var errorDescription: String? {
        switch self {
        case .missingApiKey:
            return "请先在「设置」页填入 API Key。"
        case .audioUnsupported:
            return "当前模型不支持直接语音输入，请切换为 Gemini 原生音频模型。"
        case .httpError(let status, let detail):
            return TranslationAPI.friendlyHttpError(status: status, detail: detail)
        case .invalidResponse:
            return "模型返回格式异常，请稍后重试。"
        case .network(let msg):
            return msg
        }
    }
}

enum TranslationAPI {
    private static let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 45
        cfg.timeoutIntervalForResource = 60
        return URLSession(configuration: cfg)
    }()

    static func translate(
        profile: ModelProfile,
        settings: AppSettings,
        mode: String,
        targetMode: TargetMode,
        lastForeignLang: ForeignLang,
        detailed: Bool,
        audioBase64: String?,
        text: String?,
        context: [TranslationItem]
    ) async throws -> TranslationResponse {
        let apiKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw APIError.missingApiKey }

        if audioBase64 != nil && !profile.supportsAudio {
            throw APIError.audioUnsupported
        }
        if audioBase64 == nil && (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return TranslationResponse(empty: true)
        }

        let prompt = buildSystemPrompt(
            mode: mode,
            targetMode: targetMode,
            defaultForeign: settings.defaultForeign,
            lastForeignLang: lastForeignLang,
            detailed: detailed,
            contextItems: context
        )

        switch profile.provider {
        case .gemini:
            return try await callGemini(
                profile: profile,
                apiKey: apiKey,
                systemPrompt: prompt,
                audioBase64: audioBase64,
                text: text
            )
        case .openai:
            return try await callOpenAICompatible(
                profile: profile,
                apiKey: apiKey,
                systemPrompt: prompt,
                text: text ?? ""
            )
        }
    }

    static func testConnection(profile: ModelProfile) async -> (ok: Bool, latencyMs: Int, sample: String, error: String?) {
        let apiKey = profile.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else {
            return (false, 0, "", "请先填写 API Key")
        }

        let started = Date()
        do {
            let sample: String
            switch profile.provider {
            case .gemini:
                let root = normalizeRoot(profile.baseUrl, fallback: "https://generativelanguage.googleapis.com")
                let model = profile.model.isEmpty ? "gemini-3.5-flash-lite" : profile.model
                let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
                let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
                guard let url = URL(string: "\(root)/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
                    throw APIError.network("接口地址格式不正确")
                }
                let payload: [String: Any] = [
                    "contents": [
                        ["role": "user", "parts": [["text": "Translate \"Привет\" to Chinese. Reply with translation only."]]]
                    ],
                    "generationConfig": [
                        "maxOutputTokens": 24,
                        "temperature": 0.0
                    ]
                ]
                let data = try await postJSON(url: url, payload: payload, headers: [:], timeout: 22)
                sample = extractGeminiText(from: data).trimmingCharacters(in: .whitespacesAndNewlines)

            case .openai:
                let root = normalizeRoot(profile.baseUrl, fallback: "https://api.openai.com/v1")
                let endpoint = root.hasSuffix("/chat/completions") ? root : "\(root)/chat/completions"
                guard let url = URL(string: endpoint) else {
                    throw APIError.network("接口地址格式不正确")
                }
                let payload: [String: Any] = [
                    "model": profile.model.isEmpty ? "deepseek-chat" : profile.model,
                    "max_tokens": 24,
                    "messages": [
                        ["role": "user", "content": "Translate \"Привет\" to Chinese. Reply with translation only."]
                    ]
                ]
                let data = try await postJSON(
                    url: url,
                    payload: payload,
                    headers: ["Authorization": "Bearer \(apiKey)"],
                    timeout: 22
                )
                sample = extractOpenAIText(from: data).trimmingCharacters(in: .whitespacesAndNewlines)
            }

            let ms = Int(Date().timeIntervalSince(started) * 1000)
            return (true, ms, sample.isEmpty ? "OK" : sample, nil)
        } catch {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            return (false, ms, "", friendlyError(error))
        }
    }

    // MARK: - Providers

    private static func callGemini(
        profile: ModelProfile,
        apiKey: String,
        systemPrompt: String,
        audioBase64: String?,
        text: String?
    ) async throws -> TranslationResponse {
        let root = normalizeRoot(profile.baseUrl, fallback: "https://generativelanguage.googleapis.com")
        let model = profile.model.isEmpty ? "gemini-3.5-flash-lite" : profile.model
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "\(root)/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            throw APIError.network("接口地址格式不正确")
        }

        var parts: [[String: Any]] = []
        if let audioBase64 = audioBase64 {
            parts.append([
                "inlineData": [
                    "mimeType": "audio/wav",
                    "data": audioBase64
                ]
            ])
            parts.append([
                "text": "请根据音频完成自动语种识别与翻译，严格输出 JSON。"
            ])
        } else {
            parts.append([
                "text": "请识别以下文本语种并翻译，严格输出 JSON：\n\(text ?? "")"
            ])
        }

        var genConfig: [String: Any] = [
            "temperature": 0.1,
            "responseMimeType": "application/json"
        ]

        var hasThinkingConfig = false
        let modelLower = model.lowercased()
        if profile.thinkingLevel != .off && !modelLower.contains("2.5") {
            genConfig["thinkingConfig"] = ["thinkingLevel": profile.thinkingLevel.rawValue]
            hasThinkingConfig = true
        } else if profile.thinkingLevel == .off && modelLower.contains("2.5") {
            genConfig["thinkingConfig"] = ["thinkingBudget": 0]
            hasThinkingConfig = true
        }

        func makePayload(includeThinking: Bool) -> [String: Any] {
            var cfg = genConfig
            if !includeThinking {
                cfg.removeValue(forKey: "thinkingConfig")
            }
            return [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": cfg
            ]
        }

        let responseData: Data
        do {
            responseData = try await postJSON(url: url, payload: makePayload(includeThinking: hasThinkingConfig), headers: [:], timeout: 45)
        } catch APIError.httpError(let status, _) where status == 400 && hasThinkingConfig {
            responseData = try await postJSON(url: url, payload: makePayload(includeThinking: false), headers: [:], timeout: 45)
        }

        let rawText = extractGeminiText(from: responseData)
        return parseModelJSON(rawText)
    }

    private static func callOpenAICompatible(
        profile: ModelProfile,
        apiKey: String,
        systemPrompt: String,
        text: String
    ) async throws -> TranslationResponse {
        let root = normalizeRoot(profile.baseUrl, fallback: "https://api.openai.com/v1")
        let endpoint = root.hasSuffix("/chat/completions") ? root : "\(root)/chat/completions"
        guard let url = URL(string: endpoint) else {
            throw APIError.network("接口地址格式不正确")
        }

        let model = profile.model.isEmpty ? "deepseek-chat" : profile.model
        let headers = ["Authorization": "Bearer \(apiKey)"]

        func makePayload(includeJsonFormat: Bool) -> [String: Any] {
            var body: [String: Any] = [
                "model": model,
                "temperature": 0.1,
                "messages": [
                    ["role": "system", "content": systemPrompt],
                    ["role": "user", "content": "请识别语种并翻译，严格输出 JSON：\n\(text)"]
                ]
            ]
            if includeJsonFormat {
                body["response_format"] = ["type": "json_object"]
            }
            return body
        }

        let responseData: Data
        do {
            responseData = try await postJSON(url: url, payload: makePayload(includeJsonFormat: true), headers: headers, timeout: 45)
        } catch APIError.httpError(let status, _) where status == 400 {
            responseData = try await postJSON(url: url, payload: makePayload(includeJsonFormat: false), headers: headers, timeout: 45)
        }

        let rawText = extractOpenAIText(from: responseData)
        return parseModelJSON(rawText)
    }

    // MARK: - HTTP Helper

    private static func postJSON(
        url: URL,
        payload: [String: Any],
        headers: [String: String],
        timeout: TimeInterval
    ) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers {
            req.setValue(v, forHTTPHeaderField: k)
        }
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw APIError.network(friendlyError(error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        if http.statusCode < 200 || http.statusCode >= 300 {
            let text = String(data: data, encoding: .utf8) ?? ""
            throw APIError.httpError(http.statusCode, text)
        }
        return data
    }

    private static func normalizeRoot(_ custom: String, fallback: String) -> String {
        let trimmed = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? fallback : trimmed
        return base.hasSuffix("/") ? String(base.dropLast()) : base
    }

    // MARK: - Prompt & JSON Parsing

    private static func buildSystemPrompt(
        mode: String,
        targetMode: TargetMode,
        defaultForeign: ForeignLang,
        lastForeignLang: ForeignLang,
        detailed: Bool,
        contextItems: [TranslationItem]
    ) -> String {
        let foreignTarget = mode == "converse" ? lastForeignLang.rawValue : defaultForeign.rawValue

        let targetRule: String
        switch targetMode {
        case .trilingual:
            targetRule = "同时输出中文(zh)、俄语(ru)、英语(en)三种语言。primary_target 设为与源语种不同的最常用目标语言。"
        case .zh, .ru, .en:
            targetRule = "固定翻译为 \(targetMode.rawValue)（ZH=简体中文, RU=地道现代俄语, EN=地道自然英语）。primary_target 设为 \"\(targetMode.rawValue)\"。"
        case .auto:
            targetRule = "自动识别源语种(ZH/RU/EN/OTHER)：如果源语种是 RU 或 EN（或其他外语），则翻译成简体中文(primary_target=\"ZH\")；如果源语种是 ZH，则翻译成 \(foreignTarget) (primary_target=\"\(foreignTarget)\")。"
        }

        var contextBlock = ""
        if !contextItems.isEmpty {
            let lines = contextItems.suffix(3).map { item in
                "- [\(item.sourceLang)->\(item.primaryTarget)] \(item.sourceText) => \(item.primaryTranslation)"
            }
            contextBlock = "\n最近对话上下文（仅用于保持人名、术语和指代一致，不要重复翻译上下文）：\n" + lines.joined(separator: "\n") + "\n"
        }

        let detailRule = detailed
            ? "开启精翻模式：若涉及俄语（源语或译文），在 ru_stress 中给出带重音符号(́)的俄语；在 notes 中简明解释关键俄语变格/动词体或英语地道用法；在 examples 中给出 1-2 条实用短例句。"
            : "精简实时模式：ru_stress、notes、examples 留空字符串或空数组即可，追求极速准确。"

        return """
        你是专业的中/俄/英三语同声传译员。你会收到一段人声语音或一段文本。
        严格规则：
        1. 如果音频里只有环境噪音、静默、咳嗽、无意义杂音、听不清或没有实际人声内容，严格只返回：{"empty": true}。绝不要编造、猜测或凭空续写任何句子！
        2. 忠实转写原文（俄语用西里尔字母，中文用简体，英语用标准英文），修正明显口吃但不要擅自添油加醋。
        3. 译文自然地道、符合口语/会议语境，准确处理俄语格变与英俄习惯用语。
        4. \(targetRule)
        5. \(detailRule)\(contextBlock)
        必须严格只输出单个合法 JSON 对象，不要包含 Markdown 代码块或任何多余说明，结构如下：
        {
          "empty": false,
          "source_lang": "ZH | RU | EN | OTHER",
          "source_text": "识别到的原文",
          "primary_target": "ZH | RU | EN",
          "primary_translation": "主译文",
          "zh": "中文译文（三语模式必填，否则可为空字符串）",
          "ru": "俄语译文（三语模式必填，否则可为空字符串）",
          "en": "英语译文（三语模式必填，否则可为空字符串）",
          "ru_stress": "带重音俄语（仅精翻模式）",
          "notes": "语法/词性/用法简注（仅精翻模式）",
          "examples": ["例句1"]
        }
        """
    }

    private static func extractGeminiText(from data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = root["candidates"] as? [[String: Any]],
              let first = candidates.first,
              let content = first["content"] as? [String: Any],
              let parts = content["parts"] as? [[String: Any]] else {
            return ""
        }
        var chunks: [String] = []
        for part in parts {
            if let isThought = part["thought"] as? Bool, isThought { continue }
            if let t = part["text"] as? String {
                chunks.append(t)
            }
        }
        return chunks.joined()
    }

    private static func extractOpenAIText(from data: Data) -> String {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let first = choices.first,
              let message = first["message"] as? [String: Any],
              let content = message["content"] as? String else {
            return ""
        }
        return content
    }

    private static func parseModelJSON(_ raw: String) -> TranslationResponse {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return TranslationResponse(empty: true) }

        if cleaned.hasPrefix("```") {
            cleaned = cleaned
                .replacingOccurrences(of: #"^```[a-zA-Z]*\s*"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\s*```$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        if let start = cleaned.firstIndex(of: "{"),
           let end = cleaned.lastIndex(of: "}"),
           start <= end {
            let slice = String(cleaned[start...end])
            if let jsonData = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: jsonData) as? [String: Any] {
                if let isEmpty = obj["empty"] as? Bool, isEmpty {
                    return TranslationResponse(empty: true)
                }
                let srcText = (obj["source_text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let primaryTrans = (obj["primary_translation"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if srcText.isEmpty && primaryTrans.isEmpty {
                    return TranslationResponse(empty: true)
                }
                return TranslationResponse(
                    empty: false,
                    sourceLang: (obj["source_lang"] as? String ?? "OTHER").uppercased(),
                    sourceText: srcText,
                    primaryTarget: (obj["primary_target"] as? String ?? "ZH").uppercased(),
                    primaryTranslation: primaryTrans,
                    zh: nonEmptyString(obj["zh"]),
                    ru: nonEmptyString(obj["ru"]),
                    en: nonEmptyString(obj["en"]),
                    ruStress: nonEmptyString(obj["ru_stress"]),
                    notes: nonEmptyString(obj["notes"]),
                    examples: obj["examples"] as? [String]
                )
            }
        }

        return TranslationResponse(
            empty: false,
            sourceLang: "OTHER",
            sourceText: "",
            primaryTarget: "ZH",
            primaryTranslation: cleaned
        )
    }

    private static func nonEmptyString(_ val: Any?) -> String? {
        guard let str = val as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func friendlyHttpError(status: Int, detail: String) -> String {
        let lower = detail.lowercased()
        if status == 401 || status == 403 || lower.contains("api_key_invalid") || lower.contains("invalid api key") {
            return "API Key 无效或权限不足，请在「设置」页检查后重试。"
        }
        if status == 404 || lower.contains("not found") {
            return "模型名称不存在或当前接口不支持该模型（HTTP 404）。"
        }
        if status == 429 || lower.contains("quota") || lower.contains("rate limit") {
            return "请求过于频繁或免费额度已达上限（HTTP 429），请稍后再试。"
        }
        if status >= 500 {
            return "模型服务端暂时繁忙（HTTP \(status)），请稍后重试。"
        }
        let snippet = String(detail.prefix(140)).trimmingCharacters(in: .whitespacesAndNewlines)
        return "请求失败（HTTP \(status)）：\(snippet)"
    }

    static func friendlyError(_ error: Error) -> String {
        if let apiErr = error as? APIError, let desc = apiErr.errorDescription {
            return desc
        }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            switch nsErr.code {
            case NSURLErrorTimedOut:
                return "请求超时，请确认 VPN 已连接且网络畅通。"
            case NSURLErrorNotConnectedToInternet:
                return "当前无网络连接，请检查 Wi-Fi 或蜂窝网络。"
            case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost, NSURLErrorCannotFindHost, NSURLErrorSecureConnectionFailed:
                return "无法连接到 API 服务器，调用谷歌接口请确保手机 VPN 已开启。"
            default:
                break
            }
        }
        return error.localizedDescription
    }
}
