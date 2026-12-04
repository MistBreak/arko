import Foundation

public struct DiaSlashSkill: Identifiable, Sendable, Equatable {
    public let id: String
    public let command: String
    public let titleZh: String
    public let titleEn: String
    public let instructionTemplate: String
}

/// Dia-aligned Browser AI Service: compiles multi-tab AXTree context, expands slash skills,
/// and communicates with OpenAI / Anthropic / Gemini / Ollama endpoints.
public struct DiaAIService: Sendable {
    public static let builtinSkills: [DiaSlashSkill] = [
        DiaSlashSkill(
            id: "summarize",
            command: "/summarize",
            titleZh: "总结当前页",
            titleEn: "Summarize Page",
            instructionTemplate: "请提炼当前标签页的核心论点、关键数据与可执行结论（使用结构化要点）："
        ),
        DiaSlashSkill(
            id: "translate",
            command: "/translate",
            titleZh: "双语精译",
            titleEn: "Translate",
            instructionTemplate: "请将当前选中内容或页面摘要准确翻译为中文，并保留关键专业术语原文："
        ),
        DiaSlashSkill(
            id: "extract",
            command: "/extract",
            titleZh: "提取结构化信息",
            titleEn: "Extract Data",
            instructionTemplate: "请从当前页面的语义节点与正文中提取关键字段，输出清晰的 Markdown 表格："
        ),
        DiaSlashSkill(
            id: "compare",
            command: "/compare",
            titleZh: "分屏多页对比",
            titleEn: "Compare Tabs",
            instructionTemplate: "请横向对比上下文中所有打开标签页（含分屏页）的异同、优缺点与核心指标："
        ),
        DiaSlashSkill(
            id: "explain",
            command: "/explain",
            titleZh: "通俗解释",
            titleEn: "Explain Simply",
            instructionTemplate: "请用通俗清晰的第一性原理解释当前页面的核心技术或概念："
        )
    ]

    public init() {}

    public static func expandPrompt(
        userPrompt: String,
        contexts: [DiaTabContextPayload]
    ) -> (systemPrompt: String, compiledUserMessage: String) {
        let trimmed = userPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var effectivePrompt = trimmed

        for skill in builtinSkills {
            if trimmed == skill.command || trimmed.hasPrefix(skill.command + " ") {
                let rest = String(trimmed.dropFirst(skill.command.count)).trimmingCharacters(in: .whitespaces)
                effectivePrompt = rest.isEmpty
                    ? skill.instructionTemplate
                    : "\(skill.instructionTemplate)\n附加要求：\(rest)"
                break
            }
        }

        let systemPrompt = """
        You are Dia-Core inside Arko Native Browser (Swift 6 + Custom Chromium M159 Fork).
        Use the provided native Chromium AXTree semantic tab snapshots (`[@tab ...]`, `[e1]..[eN]`) faithfully.
        Respond concisely in Markdown matching the user's language.
        """

        guard !contexts.isEmpty else {
            return (systemPrompt, effectivePrompt)
        }

        let contextSection = contexts
            .map { $0.renderAgentPromptBlock() }
            .joined(separator: "\n\n---\n\n")

        let compiled = """
        <browser_context>
        \(contextSection)
        </browser_context>

        \(effectivePrompt)
        """
        return (systemPrompt, compiled)
    }

    public func generateReply(
        userPrompt: String,
        contexts: [DiaTabContextPayload],
        settings: DiaAISettings
    ) async throws -> String {
        let (systemPrompt, compiledUser) = Self.expandPrompt(userPrompt: userPrompt, contexts: contexts)
        let apiKey = settings.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        // Local semantic diagnostic mode when BYOK key is not yet configured (except keyless local Ollama)
        if apiKey.isEmpty && settings.provider != .ollama {
            return Self.buildLocalSemanticPreview(
                userPrompt: userPrompt,
                contexts: contexts,
                provider: settings.provider
            )
        }

        switch settings.provider {
        case .openaiCompatible, .ollama:
            return try await callOpenAICompatible(
                systemPrompt: systemPrompt,
                userMessage: compiledUser,
                settings: settings
            )
        case .anthropic:
            return try await callAnthropic(
                systemPrompt: systemPrompt,
                userMessage: compiledUser,
                settings: settings
            )
        case .gemini:
            return try await callGemini(
                systemPrompt: systemPrompt,
                userMessage: compiledUser,
                settings: settings
            )
        }
    }

    private static func buildLocalSemanticPreview(
        userPrompt: String,
        contexts: [DiaTabContextPayload],
        provider: DiaAIProviderKind
    ) -> String {
        var lines: [String] = [
            "### ⚡️ Dia Native AI（本地语义预览模式）",
            "当前已实时挂载 **\(contexts.count)** 个标签页的原生 `AXTree` 语义快照："
        ]
        for ctx in contexts {
            lines.append("- **`\(ctx.title)`** (`\(ctx.url)`) — 已提取 **\(ctx.elements.count)** 个可交互节点")
            if !ctx.selectedText.isEmpty {
                lines.append("  - 划词引用：`\"\(ctx.selectedText)\"`")
            }
        }
        lines.append("")
        lines.append("> 你的指令：`\(userPrompt)`")
        lines.append("> 在右上角 **AI 设置** 中填入 `\(provider.rawValue)` API Key（或切换至本地 `Ollama`）即可启用云端/本地大模型实时生成。")
        return lines.joined(separator: "\n")
    }

    private func callOpenAICompatible(
        systemPrompt: String,
        userMessage: String,
        settings: DiaAISettings
    ) async throws -> String {
        let base = settings.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let endpointBase = base.isEmpty
            ? (settings.provider == .ollama ? "http://127.0.0.1:11434/v1" : "https://api.openai.com/v1")
            : base
        guard let url = URL(string: "\(endpointBase)/chat/completions") else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !settings.apiKey.isEmpty {
            req.setValue("Bearer \(settings.apiKey)", forHTTPHeaderField: "Authorization")
        }

        let body: [String: Any] = [
            "model": settings.model.isEmpty ? "gpt-4.1" : settings.model,
            "messages": [
                ["role": "system", "content": systemPrompt],
                ["role": "user", "content": userMessage]
            ],
            "temperature": 0.3
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP Error"
            throw NSError(domain: "DiaAIService", code: 1, userInfo: [NSLocalizedDescriptionKey: errText])
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let choices = json?["choices"] as? [[String: Any]]
        let message = choices?.first?["message"] as? [String: Any]
        return (message?["content"] as? String) ?? "(Empty response)"
    }

    private func callAnthropic(
        systemPrompt: String,
        userMessage: String,
        settings: DiaAISettings
    ) async throws -> String {
        let base = settings.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let endpointBase = base.isEmpty ? "https://api.anthropic.com/v1" : base
        guard let url = URL(string: "\(endpointBase)/messages") else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(settings.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body: [String: Any] = [
            "model": settings.model.isEmpty ? "claude-sonnet-4-5" : settings.model,
            "max_tokens": 2048,
            "system": systemPrompt,
            "messages": [
                ["role": "user", "content": userMessage]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP Error"
            throw NSError(domain: "DiaAIService", code: 2, userInfo: [NSLocalizedDescriptionKey: errText])
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let blocks = json?["content"] as? [[String: Any]]
        return blocks?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? "(Empty response)"
    }

    private func callGemini(
        systemPrompt: String,
        userMessage: String,
        settings: DiaAISettings
    ) async throws -> String {
        let model = settings.model.isEmpty ? "gemini-2.5-pro" : settings.model
        let base = settings.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let endpointBase = base.isEmpty ? "https://generativelanguage.googleapis.com/v1beta" : base
        guard let url = URL(string: "\(endpointBase)/models/\(model):generateContent?key=\(settings.apiKey)") else {
            throw URLError(.badURL)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "systemInstruction": ["parts": [["text": systemPrompt]]],
            "contents": [["role": "user", "parts": [["text": userMessage]]]]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let errText = String(data: data, encoding: .utf8) ?? "HTTP Error"
            throw NSError(domain: "DiaAIService", code: 3, userInfo: [NSLocalizedDescriptionKey: errText])
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let candidates = json?["candidates"] as? [[String: Any]]
        let content = candidates?.first?["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]]
        return parts?.compactMap { $0["text"] as? String }.joined(separator: "\n") ?? "(Empty response)"
    }
}
