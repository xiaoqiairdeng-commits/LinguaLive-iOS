import Foundation

struct PartialTranslation {
    var sourceLang: String?
    var sourceText: String?
    var primaryTarget: String?
    var primaryTranslation: String?
}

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
        cfg.timeoutIntervalForRequest = 24
        cfg.timeoutIntervalForResource = 45
        cfg.waitsForConnectivity = false
        cfg.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: cfg)
    }()

    /// Pre-warms TLS / HTTP2 connection when mic starts so the first sentence translates faster.
    static func prewarmConnection(profile: ModelProfile) {
        let root: String
        switch profile.provider {
        case .gemini:
            root = normalizeRoot(profile.baseUrl, fallback: "https://generativelanguage.googleapis.com")
        case .openai:
            root = normalizeRoot(profile.baseUrl, fallback: "https://api.openai.com/v1")
        }
        guard let url = URL(string: root) else { return }
        var req = URLRequest(url: url, timeoutInterval: 6)
        req.httpMethod = "HEAD"
        Task.detached(priority: .utility) {
            _ = try? await session.data(for: req)
        }
    }

    static func translate(
        profile: ModelProfile,
        resolvedApiKey: String,
        settings: AppSettings,
        mode: String,
        targetMode: TargetMode,
        lastForeignLang: ForeignLang,
        detailed: Bool,
        audioBase64: String?,
        audioMimeType: String = "audio/mp4",
        text: String?,
        context: [TranslationItem],
        onPartial: ((PartialTranslation) -> Void)? = nil
    ) async throws -> TranslationResponse {
        let apiKey = resolvedApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw APIError.missingApiKey }

        if audioBase64 != nil && !profile.supportsAudio {
            throw APIError.audioUnsupported
        }
        if audioBase64 == nil && (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
            return TranslationResponse(empty: true)
        }

        let compactMode = !detailed && targetMode != .trilingual
        let prompt = buildSystemPrompt(
            mode: mode,
            targetMode: targetMode,
            settings: settings,
            lastForeignLang: lastForeignLang,
            detailed: detailed,
            compact: compactMode,
            contextItems: context
        )

        var result: TranslationResponse
        switch profile.provider {
        case .gemini:
            result = try await callGeminiWithAutoFallback(
                profile: profile,
                apiKey: apiKey,
                autoFallback: settings.autoFallback,
                systemPrompt: prompt,
                compactSchema: compactMode,
                audioBase64: audioBase64,
                audioMimeType: audioMimeType,
                text: text,
                onPartial: onPartial
            )
        case .openai:
            result = try await callOpenAICompatible(
                profile: profile,
                apiKey: apiKey,
                systemPrompt: prompt,
                text: text ?? ""
            )
        }

        // Safety net: never leave foreign speech (RU/EN) untranslated as RU->RU or EN->EN!
        if !result.empty && targetMode != .trilingual && !result.sourceText.isEmpty {
            let src = result.sourceLang.uppercased()
            let tgt = result.primaryTarget.uppercased()
            let sameText = result.sourceText.lowercased() == result.primaryTranslation.lowercased()
            if (src == "RU" || src == "EN") && (tgt == src || sameText) {
                if let fixed = try? await repairToChinese(
                    profile: profile,
                    apiKey: apiKey,
                    sourceLang: src,
                    sourceText: result.sourceText,
                    settings: settings
                ) {
                    result.primaryTarget = "ZH"
                    result.primaryTranslation = fixed
                }
            }
        }

        return result
    }

    /// Deep refinement for a single subtitle card (uses high-accuracy Gemini Flash with Russian stress & notes).
    static func refineSubtitle(
        profile: ModelProfile,
        resolvedApiKey: String,
        settings: AppSettings,
        item: TranslationItem,
        context: [TranslationItem]
    ) async throws -> TranslationResponse {
        let apiKey = resolvedApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !apiKey.isEmpty else { throw APIError.missingApiKey }

        var refineProfile = profile
        if refineProfile.provider == .gemini {
            let lower = refineProfile.model.lowercased()
            if lower.contains("lite") {
                refineProfile.model = "gemini-3.8-flash"
                refineProfile.thinkingLevel = .low
            }
        }

        let target: TargetMode
        switch item.primaryTarget.uppercased() {
        case "RU": target = .ru
        case "EN": target = .en
        default: target = .zh
        }

        let prompt = buildSystemPrompt(
            mode: "text",
            targetMode: target,
            settings: settings,
            lastForeignLang: settings.defaultForeign,
            detailed: true,
            compact: false,
            contextItems: context
        )

        let inputText = "[\(item.sourceLang)] \(item.sourceText)"
        switch refineProfile.provider {
        case .gemini:
            return try await callGeminiWithAutoFallback(
                profile: refineProfile,
                apiKey: apiKey,
                autoFallback: true,
                systemPrompt: prompt,
                compactSchema: false,
                audioBase64: nil,
                audioMimeType: "audio/mp4",
                text: inputText,
                onPartial: nil
            )
        case .openai:
            return try await callOpenAICompatible(
                profile: refineProfile,
                apiKey: apiKey,
                systemPrompt: prompt,
                text: inputText
            )
        }
    }

    static func testConnection(profile: ModelProfile, resolvedApiKey: String) async -> (ok: Bool, latencyMs: Int, sample: String, error: String?) {
        let apiKey = resolvedApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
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
                var genConfig: [String: Any] = [
                    "maxOutputTokens": 24,
                    "temperature": 0.0
                ]
                if let thinking = buildThinkingConfig(model: model, level: .off) {
                    genConfig["thinkingConfig"] = thinking
                }
                let payload: [String: Any] = [
                    "contents": [
                        ["role": "user", "parts": [["text": "Translate \"Привет\" to Chinese. Reply with translation only."]]]
                    ],
                    "generationConfig": genConfig
                ]
                let data: Data
                do {
                    data = try await postJSON(url: url, payload: payload, headers: [:], timeout: 18)
                } catch APIError.httpError(let status, _) where status == 400 {
                    var retryPayload = payload
                    retryPayload["generationConfig"] = ["maxOutputTokens": 24, "temperature": 0.0]
                    data = try await postJSON(url: url, payload: retryPayload, headers: [:], timeout: 18)
                }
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
                    timeout: 18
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

    // MARK: - Gemini Provider + Auto-Fallback on 503/429/500

    private static func fallbackModels(for primaryModel: String) -> [String] {
        let lower = primaryModel.lowercased()
        var list = [primaryModel]
        let candidates = ["gemini-3.8-flash", "gemini-3.5-flash-lite", "gemini-2.5-flash-lite"]
        for c in candidates where c != lower {
            list.append(c)
        }
        return list
    }

    private static func callGeminiWithAutoFallback(
        profile: ModelProfile,
        apiKey: String,
        autoFallback: Bool,
        systemPrompt: String,
        compactSchema: Bool,
        audioBase64: String?,
        audioMimeType: String,
        text: String?,
        onPartial: ((PartialTranslation) -> Void)?
    ) async throws -> TranslationResponse {
        let primaryModel = profile.model.isEmpty ? "gemini-3.5-flash-lite" : profile.model
        let modelsToTry = autoFallback ? fallbackModels(for: primaryModel) : [primaryModel]

        var lastError: Error = APIError.invalidResponse
        for (idx, modelName) in modelsToTry.enumerated() {
            var attemptProfile = profile
            attemptProfile.model = modelName
            if idx > 0 {
                attemptProfile.thinkingLevel = modelName.contains("3.8") ? .low : .off
            }
            do {
                return try await callGeminiSingle(
                    profile: attemptProfile,
                    apiKey: apiKey,
                    systemPrompt: systemPrompt,
                    compactSchema: compactSchema,
                    audioBase64: audioBase64,
                    audioMimeType: audioMimeType,
                    text: text,
                    onPartial: onPartial
                )
            } catch let err as APIError {
                lastError = err
                switch err {
                case .httpError(let status, _) where status == 503 || status == 500 || status == 429 || status == 504 || status == 404:
                    continue
                default:
                    throw err
                }
            } catch {
                lastError = error
                throw error
            }
        }
        throw lastError
    }

    private static func buildThinkingConfig(model: String, level: ThinkingLevel) -> [String: Any]? {
        let lower = model.lowercased()
        if lower.contains("2.5") {
            if level == .off {
                return ["thinkingBudget": 0]
            }
            return nil
        }
        switch level {
        case .off:
            return ["thinkingLevel": "minimal"]
        case .low:
            return ["thinkingLevel": "low"]
        case .medium:
            return ["thinkingLevel": "medium"]
        }
    }

    private static func buildCompactResponseSchema() -> [String: Any] {
        [
            "type": "OBJECT",
            "properties": [
                "e": ["type": "BOOLEAN"],
                "sl": ["type": "STRING"],
                "s": ["type": "STRING"],
                "tl": ["type": "STRING"],
                "t": ["type": "STRING"]
            ],
            "required": ["e", "sl", "s", "tl", "t"]
        ]
    }

    private static func callGeminiSingle(
        profile: ModelProfile,
        apiKey: String,
        systemPrompt: String,
        compactSchema: Bool,
        audioBase64: String?,
        audioMimeType: String,
        text: String?,
        onPartial: ((PartialTranslation) -> Void)?
    ) async throws -> TranslationResponse {
        let root = normalizeRoot(profile.baseUrl, fallback: "https://generativelanguage.googleapis.com")
        let model = profile.model
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey

        var parts: [[String: Any]] = []
        if let audioBase64 = audioBase64 {
            parts.append([
                "inlineData": [
                    "mimeType": audioMimeType,
                    "data": audioBase64
                ]
            ])
            parts.append([
                "text": "Listen carefully to the actual spoken language (Russian, Chinese, or English), transcribe accurately, and translate according to the rules."
            ])
        } else {
            parts.append([
                "text": text ?? ""
            ])
        }

        let thinkingCfg = buildThinkingConfig(model: model, level: profile.thinkingLevel)

        func makePayload(includeExtras: Bool) -> [String: Any] {
            var genConfig: [String: Any] = [
                "temperature": 0.1,
                "responseMimeType": "application/json"
            ]
            if compactSchema {
                genConfig["maxOutputTokens"] = 280
            }
            if includeExtras {
                if let thinkingCfg = thinkingCfg {
                    genConfig["thinkingConfig"] = thinkingCfg
                }
                if compactSchema {
                    genConfig["responseSchema"] = buildCompactResponseSchema()
                }
            }
            return [
                "systemInstruction": ["parts": [["text": systemPrompt]]],
                "contents": [["role": "user", "parts": parts]],
                "generationConfig": genConfig
            ]
        }

        if let onPartial = onPartial,
           let streamURL = URL(string: "\(root)/v1beta/models/\(encodedModel):streamGenerateContent?alt=sse&key=\(encodedKey)") {
            do {
                let rawText = try await postGeminiSSE(
                    url: streamURL,
                    payload: makePayload(includeExtras: true),
                    onPartial: onPartial
                )
                return parseModelJSON(rawText)
            } catch APIError.httpError(let status, _) where status == 400 {
                let rawText = try await postGeminiSSE(
                    url: streamURL,
                    payload: makePayload(includeExtras: false),
                    onPartial: onPartial
                )
                return parseModelJSON(rawText)
            }
        }

        guard let url = URL(string: "\(root)/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            throw APIError.network("接口地址格式不正确")
        }

        let responseData: Data
        do {
            responseData = try await postJSON(url: url, payload: makePayload(includeExtras: true), headers: [:], timeout: 24)
        } catch APIError.httpError(let status, _) where status == 400 {
            responseData = try await postJSON(url: url, payload: makePayload(includeExtras: false), headers: [:], timeout: 24)
        }

        let rawText = extractGeminiText(from: responseData)
        return parseModelJSON(rawText)
    }

    private static func repairToChinese(
        profile: ModelProfile,
        apiKey: String,
        sourceLang: String,
        sourceText: String,
        settings: AppSettings
    ) async throws -> String {
        let root = normalizeRoot(profile.baseUrl, fallback: "https://generativelanguage.googleapis.com")
        let model = profile.provider == .gemini ? "gemini-3.5-flash-lite" : profile.model
        guard profile.provider == .gemini else { return sourceText }
        let encodedModel = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
        let encodedKey = apiKey.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? apiKey
        guard let url = URL(string: "\(root)/v1beta/models/\(encodedModel):generateContent?key=\(encodedKey)") else {
            return sourceText
        }
        let payload: [String: Any] = [
            "contents": [[
                "role": "user",
                "parts": [["text": "Translate this \(sourceLang) text to natural Simplified Chinese. Output ONLY the Chinese translation:\n\(sourceText)"]]
            ]],
            "generationConfig": [
                "temperature": 0.1,
                "maxOutputTokens": 200,
                "thinkingConfig": ["thinkingLevel": "minimal"]
            ]
        ]
        let data = try await postJSON(url: url, payload: payload, headers: [:], timeout: 15)
        let text = extractGeminiText(from: data).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? sourceText : text
    }

    private static func postGeminiSSE(
        url: URL,
        payload: [String: Any],
        onPartial: (PartialTranslation) -> Void
    ) async throws -> String {
        var req = URLRequest(url: url, timeoutInterval: 24)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: req)
        } catch {
            throw APIError.network(friendlyError(error))
        }

        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }

        if http.statusCode < 200 || http.statusCode >= 300 {
            var errData = Data()
            do {
                for try await b in bytes {
                    errData.append(b)
                    if errData.count >= 4096 { break }
                }
            } catch {
                // ignore
            }
            let detail = String(data: errData, encoding: .utf8) ?? ""
            throw APIError.httpError(http.statusCode, detail)
        }

        var accumulated = ""
        var lastEmittedSignature = ""

        do {
            for try await line in bytes.lines {
                guard line.hasPrefix("data:") else { continue }
                let jsonStr = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
                if jsonStr.isEmpty || jsonStr == "[DONE]" { continue }
                guard let chunkData = jsonStr.data(using: .utf8) else { continue }
                let piece = extractGeminiText(from: chunkData)
                if piece.isEmpty { continue }
                accumulated += piece

                let partial = extractPartialFields(from: accumulated)
                let sig = "\(partial.sourceLang ?? "")|\(partial.sourceText ?? "")|\(partial.primaryTarget ?? "")|\(partial.primaryTranslation ?? "")"
                if sig != lastEmittedSignature && (partial.sourceText != nil || partial.primaryTranslation != nil) {
                    lastEmittedSignature = sig
                    onPartial(partial)
                }
            }
        } catch {
            if accumulated.isEmpty {
                throw APIError.network(friendlyError(error))
            }
        }

        return accumulated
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
                    ["role": "user", "content": text]
                ]
            ]
            if includeJsonFormat {
                body["response_format"] = ["type": "json_object"]
            }
            return body
        }

        let responseData: Data
        do {
            responseData = try await postJSON(url: url, payload: makePayload(includeJsonFormat: true), headers: headers, timeout: 24)
        } catch APIError.httpError(let status, _) where status == 400 {
            responseData = try await postJSON(url: url, payload: makePayload(includeJsonFormat: false), headers: headers, timeout: 24)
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
        settings: AppSettings,
        lastForeignLang: ForeignLang,
        detailed: Bool,
        compact: Bool,
        contextItems: [TranslationItem]
    ) -> String {
        // Determine target language when user speaks Chinese:
        let zhTarget: String
        switch targetMode {
        case .ru:
            zhTarget = "RU"
        case .en:
            zhTarget = "EN"
        case .auto:
            zhTarget = mode == "converse" ? lastForeignLang.rawValue : settings.defaultForeign.rawValue
        case .zh:
            zhTarget = "ZH"
        case .trilingual:
            zhTarget = settings.defaultForeign.rawValue
        }

        let scenarioHint = settings.scenario.promptHint
        let glossaryClean = settings.glossary.trimmingCharacters(in: .whitespacesAndNewlines)
        let glossaryBlock = glossaryClean.isEmpty ? "" : "\nGlossary / Proper nouns (prioritize accurate recognition & translation): \(glossaryClean)"

        var contextBlock = ""
        if !contextItems.isEmpty {
            let lines = contextItems.suffix(3).map { item in
                "[\(item.sourceLang)->\(item.primaryTarget)] \(item.sourceText) => \(item.primaryTranslation)"
            }
            contextBlock = "\nRecent context (use to resolve incomplete clauses, Russian cases & pronouns; do NOT repeat context): " + lines.joined(separator: " | ")
        }

        if compact {
            let directionRule: String
            if targetMode == .zh {
                directionRule = """
                Direction rule:
                - If spoken/input language is Russian (RU), English (EN), or any non-Chinese language -> ALWAYS translate into natural Simplified Chinese (tl="ZH").
                - If spoken/input is already Chinese (ZH) -> clean transcript as Simplified Chinese (tl="ZH").
                """
            } else {
                directionRule = """
                Bidirectional direction rule (STRICT):
                - If spoken/input language is Russian (RU), English (EN), or any other foreign language -> ALWAYS translate into natural Simplified Chinese (tl="ZH"). NEVER output RU->RU or EN->EN!
                - If spoken/input language is Chinese (ZH) -> ALWAYS translate into \(zhTarget) (tl="\(zhTarget)", where RU=natural modern Russian, EN=natural idiomatic English).
                """
            }

            return """
            You are an expert Russian / English / Chinese simultaneous interpreter.
            Scene: \(scenarioHint)\(glossaryBlock)
            Strict Rules:
            1. If audio contains only silence, ambient noise, cough, clicks, or unintelligible mumble, return ONLY {"e":true,"sl":"","s":"","tl":"","t":""}. NEVER invent or hallucinate speech.
            2. Identify the TRUE spoken language accurately (Russian vs Chinese vs English, including mixed code-switching and accents). NEVER force Russian speech into nonsensical Chinese phonetic homophones! Transcribe Russian strictly in Cyrillic, Chinese in Simplified Chinese, English in standard English.
            3. \(directionRule)
            4. Produce fluent, idiomatic translations that naturally continue incomplete fragments from recent context.\(contextBlock)
            Return ONLY compact single-line JSON:
            {"e":false,"sl":"ZH|RU|EN|OTHER","s":"accurate source transcript","tl":"ZH|RU|EN","t":"idiomatic translation"}
            """
        }

        let targetRule: String
        switch targetMode {
        case .trilingual:
            targetRule = "同时输出中文(zh)、俄语(ru)、英语(en)三种语言。若原文是外语，primary_target 设为 \"ZH\"；若原文是中文，primary_target 设为 \"\(zhTarget)\"。"
        case .zh:
            targetRule = "听到俄语、英语或任何外语，一律精准翻译成自然地道的简体中文（primary_target=\"ZH\"）。"
        case .ru, .en, .auto:
            targetRule = "双向规则：若源语种是俄语(RU)、英语(EN)或其他外语，一律译成简体中文（primary_target=\"ZH\"，绝不允许外语译回原外语）；若源语种是中文(ZH)，一律译成 \(zhTarget)（primary_target=\"\(zhTarget)\"）。"
        }

        let detailRule = detailed
            ? "精翻模式：若涉及俄语（原文或译文），在 ru_stress 中给出带重音符号(́)的俄语；在 notes 中简明解释关键俄语变格/动词体/口语习惯或英语地道用法；在 examples 中给 1-2 条实用短例句。"
            : "精简模式：ru_stress、notes 留空字符串，examples 留空数组。"

        return """
        你是顶尖的俄语 / 英语 / 中文专业同声传译员。
        场景：\(scenarioHint)\(glossaryBlock)
        严格规则：
        1. 若音频仅为噪音、静默或无法辨识杂音，只返回 {"empty": true}，绝不编造。
        2. 准确识别真实语种，严禁把俄语发音空耳成无意义的中文谐音词；俄语用标准西里尔字母，中文用简体中文。
        3. \(targetRule)
        4. \(detailRule)\(contextBlock)
        严格只输出单个合法 JSON：
        {"empty":false,"source_lang":"ZH|RU|EN|OTHER","source_text":"","primary_target":"ZH|RU|EN","primary_translation":"","zh":"","ru":"","en":"","ru_stress":"","notes":"","examples":[]}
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

    private static func extractPartialFields(from raw: String) -> PartialTranslation {
        PartialTranslation(
            sourceLang: extractPartialJSONString(raw, keys: ["sl", "source_lang"]),
            sourceText: extractPartialJSONString(raw, keys: ["s", "source_text"]),
            primaryTarget: extractPartialJSONString(raw, keys: ["tl", "primary_target"]),
            primaryTranslation: extractPartialJSONString(raw, keys: ["t", "primary_translation"])
        )
    }

    private static func extractPartialJSONString(_ raw: String, keys: [String]) -> String? {
        for key in keys {
            let pattern = "\"\(key)\"\\s*:\\s*\""
            guard let range = raw.range(of: pattern, options: .regularExpression) else { continue }
            var result = ""
            var idx = range.upperBound
            var escaped = false
            while idx < raw.endIndex {
                let ch = raw[idx]
                if escaped {
                    switch ch {
                    case "n": result.append("\n")
                    case "t": result.append("\t")
                    case "r": break
                    case "\"": result.append("\"")
                    case "\\": result.append("\\")
                    default: result.append(ch)
                    }
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    break
                } else {
                    result.append(ch)
                }
                idx = raw.index(after: idx)
            }
            let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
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
                if (obj["empty"] as? Bool == true) || (obj["e"] as? Bool == true) {
                    return TranslationResponse(empty: true)
                }
                let srcText = (nonEmptyString(obj["s"]) ?? nonEmptyString(obj["source_text"]) ?? "")
                let primaryTrans = (nonEmptyString(obj["t"]) ?? nonEmptyString(obj["primary_translation"]) ?? "")
                if srcText.isEmpty && primaryTrans.isEmpty {
                    return TranslationResponse(empty: true)
                }
                let srcLang = (nonEmptyString(obj["sl"]) ?? nonEmptyString(obj["source_lang"]) ?? "OTHER").uppercased()
                let tgtLang = (nonEmptyString(obj["tl"]) ?? nonEmptyString(obj["primary_target"]) ?? "ZH").uppercased()

                return TranslationResponse(
                    empty: false,
                    sourceLang: srcLang,
                    sourceText: srcText,
                    primaryTarget: tgtLang,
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

        // Tolerant recovery for truncated/malformed JSON so raw `{ "sl": ...` NEVER leaks to UI!
        if cleaned.contains("\"e\":true") || cleaned.contains("\"e\": true") || cleaned.contains("\"empty\":true") || cleaned.contains("\"empty\": true") {
            return TranslationResponse(empty: true)
        }
        let recovered = extractPartialFields(from: cleaned)
        if let trans = recovered.primaryTranslation, !trans.isEmpty {
            return TranslationResponse(
                empty: false,
                sourceLang: (recovered.sourceLang ?? "OTHER").uppercased(),
                sourceText: recovered.sourceText ?? "",
                primaryTarget: (recovered.primaryTarget ?? "ZH").uppercased(),
                primaryTranslation: trans
            )
        }
        if let src = recovered.sourceText, !src.isEmpty {
            return TranslationResponse(
                empty: false,
                sourceLang: (recovered.sourceLang ?? "OTHER").uppercased(),
                sourceText: src,
                primaryTarget: (recovered.primaryTarget ?? "ZH").uppercased(),
                primaryTranslation: src
            )
        }

        // If raw output looks like broken JSON markup with no usable text, drop it quietly
        if cleaned.hasPrefix("{") || cleaned.contains("\"sl\"") || cleaned.contains("\"source_lang\"") {
            return TranslationResponse(empty: true)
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
        if status == 400 && lower.contains("location") {
            return "当前 VPN 节点地区不支持 Gemini API，请切换至日本 / 新加坡 / 美国节点。"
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
                return "请求超时，请切换延迟更低的日本 / 新加坡 VPN 节点。"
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
