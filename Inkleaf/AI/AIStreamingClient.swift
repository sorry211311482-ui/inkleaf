import Foundation

/// A value-only parser. Keep bytes until a line is complete, so network chunk and UTF-8 boundaries can differ.
struct AISSEParser {
    enum Event: Equatable {
        case text(String)
        case done
    }

    let format: AIAPIFormat
    let model: String
    private var line: [UInt8] = []
    private var dataLines: [String] = []
    private var eventName = ""
    private var firstLine = true
    private var previousWasCR = false

    init(format: AIAPIFormat, model: String) {
        self.format = format
        self.model = model
    }

    mutating func consume(_ byte: UInt8) throws -> Event? {
        if byte == 10, previousWasCR {
            previousWasCR = false
            return nil
        }
        previousWasCR = byte == 13
        if byte == 10 || byte == 13 { return try consumeLine() }
        line.append(byte)
        return nil
    }

    mutating func finish() throws -> Event? {
        if !line.isEmpty, let event = try consumeLine() { return event }
        return try emitEvent()
    }

    private mutating func consumeLine() throws -> Event? {
        guard var value = String(bytes: line, encoding: .utf8) else {
            throw AIError.decodingFailed("流式数据不是有效的 UTF-8。")
        }
        line.removeAll(keepingCapacity: true)
        if firstLine, value.hasPrefix("\u{FEFF}") { value.removeFirst() }
        firstLine = false
        if value.isEmpty { return try emitEvent() }
        let parts = value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let field = parts[0]
        var contents = parts.count == 2 ? parts[1] : ""
        if contents.first == " " { contents.removeFirst() }
        switch field {
        case "data": dataLines.append(String(contents))
        case "event": eventName = String(contents)
        default: break
        }
        return nil
    }

    private mutating func emitEvent() throws -> Event? {
        let raw = dataLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = eventName
        dataLines.removeAll(keepingCapacity: true)
        eventName = ""
        guard !raw.isEmpty else { return nil }
        if raw == "[DONE]" { return .done }
        guard let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any] else {
            throw AIError.decodingFailed("流式事件不是有效的 JSON。")
        }
        let type = (object["type"] as? String) ?? name
        if type == "error" || name == "error" || object["error"] is [String: Any] {
            throw AIStreamingClient.providerError(object, model: model)
        }
        switch format {
        case .openAICompatible:
            let choices = object["choices"] as? [[String: Any]]
            let delta = choices?.first?["delta"] as? [String: Any]
            let text = (delta?["content"] as? String) ?? (delta?["refusal"] as? String)
            return text.flatMap { $0.isEmpty ? nil : .text($0) }
        case .anthropic:
            if type == "message_stop" { return .done }
            guard type == "content_block_delta",
                  let delta = object["delta"] as? [String: Any],
                  delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String, !text.isEmpty else { return nil }
            return .text(text)
        }
    }
}

struct AIStreamingClient: Sendable {
    private static let privateSession: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    private let session: URLSession

    init(session: URLSession? = nil) {
        self.session = session ?? Self.privateSession
    }

    func testConnection(configuration input: AIConfiguration, apiKey: String) async -> AIConnectionTestResult {
        let configuration = AIConfigurationStore.normalized(input)
        do {
            let probe = AIMessage(role: .user, content: "Reply with OK")
            let request = try makeRequest(configuration: configuration, apiKey: apiKey,
                                          messages: [probe], image: nil, streaming: false)
            let started = DispatchTime.now().uptimeNanoseconds
            let (data, response) = try await session.data(for: request, delegate: AIRedirectPolicy())
            let latency = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
            try Self.check(response, model: configuration.model)
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AIError.decodingFailed("连接测试未收到有效的 JSON。")
            }
            if object["error"] is [String: Any] || object["type"] as? String == "error" {
                throw Self.providerError(object, model: configuration.model)
            }
            let preview: String?
            switch configuration.apiFormat {
            case .openAICompatible:
                let choices = object["choices"] as? [[String: Any]]
                let message = choices?.first?["message"] as? [String: Any]
                preview = message?["content"] as? String
            case .anthropic:
                let blocks = object["content"] as? [[String: Any]]
                preview = blocks?.compactMap { $0["text"] as? String }.joined()
            }
            guard let preview, !preview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw AIError.decodingFailed("连接测试未收到文本回复。")
            }
            return .success(latencyMs: latency, replyPreview: String(preview.prefix(80)))
        } catch {
            return .failure(Self.map(error).localizedDescription)
        }
    }

    /// 从服务商 `/models` 接口拉取当前账号实际可用的最新对话模型列表。
    func fetchAvailableModels(configuration input: AIConfiguration, apiKey: String) async throws -> [String] {
        let configuration = AIConfigurationStore.normalized(input)
        do {
            guard let base = AIConfigurationStore.normalizedBaseURL(configuration.baseURL) else {
                throw AIError.invalidBaseURL(configuration.baseURL)
            }
            let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty, configuration.provider.requiresAPIKey {
                throw AIError.missingAPIKey(provider: configuration.provider)
            }
            let url = base.appendingPathComponent("models")
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if configuration.apiFormat == .anthropic {
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
                if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
            } else if !key.isEmpty {
                request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
            }
            if configuration.provider == .openRouter {
                request.setValue("https://inkleaf.local", forHTTPHeaderField: "HTTP-Referer")
                request.setValue("Inkleaf", forHTTPHeaderField: "X-Title")
            }

            let (data, response) = try await session.data(for: request, delegate: AIRedirectPolicy())
            try Self.check(response, model: configuration.model)
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw AIError.decodingFailed("模型列表响应不是有效的 JSON。")
            }
            if object["error"] is [String: Any] || object["type"] as? String == "error" {
                throw Self.providerError(object, model: configuration.model)
            }

            let rawIDs: [String]
            if let dataList = object["data"] as? [[String: Any]] {
                rawIDs = dataList.compactMap { $0["id"] as? String }
            } else if let modelList = object["models"] as? [[String: Any]] {
                rawIDs = modelList.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
            } else {
                throw AIError.decodingFailed("模型列表响应缺少 data 字段。")
            }

            let models = Self.curateFetchedModels(rawIDs, provider: configuration.provider)
            guard !models.isEmpty else {
                throw AIError.decodingFailed("服务商未返回可用的对话模型。")
            }
            return models
        } catch {
            throw Self.map(error)
        }
    }

    /// 清洗 `/models` 返回的原始 ID：去除 Google `models/` 前缀、过滤非对话专用模型，
    /// 并优先把推荐最新系列排在前面，方便 iPad 端一键点选。
    static func curateFetchedModels(_ rawIDs: [String], provider: AIProviderPreset) -> [String] {
        let excludedTokens = [
            "embedding", "tts", "whisper", "dall-e", "imagen", "veo",
            "moderation", "aqa", "bison", "gecko", "transcribe", "audio-preview",
            "realtime", "computer-use", "robotics", "lyria", "chirp", "gemma-2b"
        ]
        var seen: Set<String> = []
        var cleaned: [String] = []
        for raw in rawIDs {
            var id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if id.hasPrefix("models/") {
                id = String(id.dropFirst("models/".count))
            }
            guard !id.isEmpty else { continue }
            let lower = id.lowercased()
            if excludedTokens.contains(where: { lower.contains($0) }) { continue }
            if provider == .gemini, !lower.contains("gemini") { continue }
            guard seen.insert(id).inserted else { continue }
            cleaned.append(id)
        }

        let recommendedOrder = Dictionary(
            uniqueKeysWithValues: provider.recommendedModels.enumerated().map { ($0.element, $0.offset) }
        )
        let sorted = cleaned.sorted { lhs, rhs in
            let leftRank = recommendedOrder[lhs] ?? Int.max
            let rightRank = recommendedOrder[rhs] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs.localizedStandardCompare(rhs) == .orderedDescending
        }
        return Array(sorted.prefix(24))
    }

    func streamChat(
        configuration input: AIConfiguration,
        apiKey: String,
        messages: [AIMessage],
        image: AIImageAttachment? = nil,
        onDelta: @Sendable (String) async -> Void
    ) async throws {
        let configuration = AIConfigurationStore.normalized(input)
        do {
            let request = try makeRequest(configuration: configuration, apiKey: apiKey,
                                          messages: messages, image: image, streaming: true)
            let (bytes, response) = try await session.bytes(for: request, delegate: AIRedirectPolicy())
            defer { bytes.task.cancel() }
            try Self.check(response, model: configuration.model)
            var parser = AISSEParser(format: configuration.apiFormat, model: configuration.model)
            var receivedText = false
            for try await byte in bytes {
                if let event = try parser.consume(byte) {
                    try Task.checkCancellation()
                    switch event {
                    case .text(let text):
                        receivedText = true
                        await onDelta(text)
                    case .done:
                        guard receivedText else { throw AIError.decodingFailed("模型没有返回文本。") }
                        return
                    }
                }
            }
            try Task.checkCancellation()
            if case .text(let text) = try parser.finish() {
                receivedText = true
                await onDelta(text)
            }
            guard receivedText else { throw AIError.decodingFailed("模型没有返回文本。") }
        } catch {
            throw Self.map(error)
        }
    }

    private func makeRequest(
        configuration: AIConfiguration,
        apiKey: String,
        messages: [AIMessage],
        image: AIImageAttachment?,
        streaming: Bool
    ) throws -> URLRequest {
        guard let base = AIConfigurationStore.normalizedBaseURL(configuration.baseURL) else {
            throw AIError.invalidBaseURL(configuration.baseURL)
        }
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty, configuration.provider.requiresAPIKey {
            throw AIError.missingAPIKey(provider: configuration.provider)
        }
        let anthropic = configuration.apiFormat == .anthropic
        let url = anthropic ? base.appendingPathComponent("messages")
            : base.appendingPathComponent("chat").appendingPathComponent("completions")
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: streaming ? 60 : 15)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streaming ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
        if anthropic {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            if !key.isEmpty { request.setValue(key, forHTTPHeaderField: "x-api-key") }
        } else if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
        if configuration.provider == .openRouter {
            request.setValue("https://inkleaf.local", forHTTPHeaderField: "HTTP-Referer")
            request.setValue("Inkleaf", forHTTPHeaderField: "X-Title")
        }

        let dialogue = messages.filter { $0.role != .system && !$0.isError }
        let imageIndex = dialogue.lastIndex { $0.role == .user }
        var turns: [[String: Any]] = dialogue.enumerated().map { index, message in
            var text = message.content
            if let quote = message.quote {
                text += "\n\n引用（\(quote.sourceBadge)）\n\(quote.text)"
            }
            var content: Any = text
            if let image, index == imageIndex {
                let jpeg = image.jpegData.base64EncodedString()
                let block: [String: Any] = anthropic
                    ? ["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg]]
                    : ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(jpeg)"]]
                content = [["type": "text", "text": text], block]
            }
            return ["role": message.role.rawValue, "content": content]
        }
        var body: [String: Any] = ["model": configuration.model, "stream": streaming]
        if streaming {
            let prompt = ([configuration.systemPrompt] + messages.filter { $0.role == .system }.map(\.content))
                .joined(separator: "\n\n")
            if anthropic {
                body["system"] = prompt
                body["max_tokens"] = 4096
            } else {
                turns.insert(["role": "system", "content": prompt], at: 0)
            }
            body["temperature"] = configuration.temperature
        } else {
            body["max_tokens"] = 16
        }
        body["messages"] = turns
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func check(_ response: URLResponse, model: String) throws {
        guard let response = response as? HTTPURLResponse else {
            throw AIError.decodingFailed("未收到 HTTP 响应。")
        }
        guard (200..<300).contains(response.statusCode) else {
            throw httpError(response.statusCode, model: model)
        }
    }

    fileprivate static func providerError(_ object: [String: Any], model: String) -> AIError {
        let payload = (object["error"] as? [String: Any]) ?? object
        if let code = payload["code"] as? Int {
            return httpError(code, model: model)
        }
        let code = (payload["code"] as? String) ?? (payload["type"] as? String) ?? ""
        if let status = Int(code) { return httpError(status, model: model) }
        switch code {
        case "authentication_error", "invalid_api_key": return httpError(401, model: model)
        case "permission_error": return httpError(403, model: model)
        case "not_found_error", "model_not_found": return httpError(404, model: model)
        case "rate_limit_error", "rate_limit_exceeded", "insufficient_quota": return httpError(429, model: model)
        case "invalid_request_error": return httpError(400, model: model)
        case "overloaded_error": return httpError(529, model: model)
        case "api_error": return httpError(500, model: model)
        default: return .decodingFailed("服务商在响应中报告了错误。")
        }
    }

    private static func httpError(_ code: Int, model: String) -> AIError {
        switch code {
        case 401: return .unauthorized("")
        case 403: return .unauthorized("权限不足（403），请检查 API Key 或模型权限。")
        case 404: return .modelNotFound(model)
        case 429: return .rateLimited("")
        default: return .httpError(statusCode: code, message: "")
        }
    }

    private static func map(_ error: Error) -> AIError {
        if Task.isCancelled || error is CancellationError { return .cancelled }
        if let error = error as? AIError { return error }
        switch (error as? URLError)?.code {
        case .cancelled: return .cancelled
        case .timedOut: return .timedOut
        case .appTransportSecurityRequiresSecureConnection:
            return .networkUnavailable("系统禁止连接此 HTTP 地址，请改用 HTTPS。")
        default: return .networkUnavailable("")
        }
    }
}

/// Follow redirects only on the configured origin. Auth headers and notebook content stay on that origin.
private final class AIRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let from = task.originalRequest?.url, let to = request.url,
              from.scheme == to.scheme, from.host?.lowercased() == to.host?.lowercased(),
              (from.port ?? (from.scheme == "https" ? 443 : 80))
                == (to.port ?? (to.scheme == "https" ? 443 : 80)),
              to.user == nil, to.password == nil else { return nil }
        return request
    }
}
