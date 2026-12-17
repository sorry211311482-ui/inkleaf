import Foundation
import SwiftUI

/// 在应用启动时把正式的原生 AI 控制器、侧边栏视图与设置页绑定到 `AIModuleHooks`。
enum AIModuleBootstrap {
    @MainActor static var installedController: AIChatController?

    @MainActor
    static var activeController: AIChatController {
        installedController ?? AIChatController.shared
    }

    @MainActor
    static func install() {
        let controller = makeController()
        installedController = controller

        AIModuleHooks.makeSidebarView = { notebookID, notebookName, isDocumentReadOnly, callbacks in
            AnyView(
                EditorAISidebarHostView(
                    controller: controller,
                    notebookID: notebookID,
                    notebookName: notebookName,
                    isDocumentReadOnly: isDocumentReadOnly,
                    callbacks: callbacks
                )
            )
        }

        AIModuleHooks.makeSettingsView = {
            AnyView(AISettingsSheet(controller: controller))
        }

        AIModuleHooks.dispatchQuickAction = { notebookID, notebookName, isDocumentReadOnly, action, quote, pageContext in
            controller.loadNotebook(
                id: notebookID,
                name: notebookName,
                isReadOnlyDocument: isDocumentReadOnly
            )
            controller.triggerQuickAction(action, quote: quote, pageContext: pageContext)
        }

        AIModuleHooks.focusMessage = { notebookID, notebookName, isDocumentReadOnly, conversationID, messageID in
            controller.loadNotebook(
                id: notebookID,
                name: notebookName,
                isReadOnlyDocument: isDocumentReadOnly
            )
            controller.focusMessage(conversationID: conversationID, messageID: messageID)
        }
    }

    @MainActor
    private static func makeController() -> AIChatController {
        let arguments = CommandLine.arguments
        let marginFixture = PerformanceProbe.seededMarginNoteCount > 0
        guard marginFixture || arguments.contains("-mockAIService") else {
            return AIChatController.shared
        }

        let keychain = InMemoryAIKeychainStore()
        if marginFixture || arguments.contains("-seedMockAIKey") {
            keychain.saveAPIKey("AIza-mock-gemini-key", for: .gemini)
            keychain.saveAPIKey("sk-mock-openrouter-key", for: .openRouter)
        }

        let suiteName = "com.example.inkleaf.uitest.ai"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)

        let sessionConfig = URLSessionConfiguration.ephemeral
        sessionConfig.protocolClasses = [MockAIServiceURLProtocol.self]
        let mockSession = URLSession(configuration: sessionConfig)

        return AIChatController(
            keychain: keychain,
            configurationStore: AIConfigurationStore(defaults: defaults),
            client: AIStreamingClient(session: mockSession),
            conversationStore: AIConversationStore(),
            usageStore: AIUsageStore(defaults: defaults),
            localGeminiAPIKeyProvider: { nil }
        )
    }
}

/// 负责在视图出现或切换笔记本时通过 `.task` 安全加载对应笔记本的 AI 会话，避免在 `body` 内修改状态。
private struct EditorAISidebarHostView: View {
    let controller: AIChatController
    let notebookID: UUID
    let notebookName: String
    let isDocumentReadOnly: Bool
    let callbacks: AINotebookActionCallbacks

    private var loadKey: String {
        "\(notebookID.uuidString)-\(isDocumentReadOnly)"
    }

    var body: some View {
        EditorAISidebarView(controller: controller, callbacks: callbacks)
            .task(id: loadKey) {
                controller.loadNotebook(
                    id: notebookID,
                    name: notebookName,
                    isReadOnlyDocument: isDocumentReadOnly
                )
                controller.bindPageActions(callbacks)
            }
            .onChange(of: callbacks.currentPageIDProvider()) { _, _ in
                controller.cancelPagePreparation()
            }
            .onDisappear {
                controller.unbindPageActions(notebookID: notebookID)
            }
    }
}

/// 仅供 UI 测试启动参数 `-mockAIService` 使用的本地确定性 SSE/连接测试桩，不参与正常用户流量。
private final class MockAIServiceURLProtocol: URLProtocol {
    private var fixtureStream: Task<Void, Never>?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        if request.httpMethod?.uppercased() == "GET", url.path.hasSuffix("/models") {
            let isOpenAI = (url.host ?? "").contains("openai.com")
            let rawJSON = isOpenAI
                ? #"{"data":[{"id":"gpt-6.2-sol"},{"id":"gpt-6.2-astra"},{"id":"gpt-6.1-terra"},{"id":"gpt-5.5"},{"id":"text-embedding-3-small"}]}"#
                : #"{"data":[{"id":"models/gemini-4-hydrogen"},{"id":"models/gemini-4-neon"},{"id":"models/gemini-4-carbon"},{"id":"models/gemini-3.8-flash"},{"id":"models/text-embedding-004"}]}"#
            let payload = Data(rawJSON.utf8)
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: payload)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let bodyData = readBody(from: request)
        let bodyJSON = bodyData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let isStreaming = (bodyJSON?["stream"] as? Bool) ?? false
        let isAnthropic = url.path.hasSuffix("/messages")

        if !isStreaming {
            let payload: Data
            if isAnthropic {
                payload = Data(#"{"content":[{"type":"text","text":"OK"}]}"#.utf8)
            } else {
                payload = Data(#"{"choices":[{"message":{"content":"OK"}}]}"#.utf8)
            }
            let response = HTTPURLResponse(
                url: url,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: payload)
            client?.urlProtocolDidFinishLoading(self)
            return
        }

        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "text/event-stream"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

        let chunks = [
            "**参考译文**：通过缩放因子 $\\frac{1}{\\sqrt{d_k}}$ 可避免点积过大。\n\n",
            "$$\\text{Attention}(Q,K,V)=\\text{softmax}\\left(\\frac{QK^T}{\\sqrt{d_k}}\\right)V$$\n\n",
            "Q: 为什么要除以 √dk？\n",
            "A: 抑制点积方差随维度增大而落入 softmax 梯度消失区。"
        ]

        var events: [String] = []
        for chunk in chunks {
            if isAnthropic {
                let obj: [String: Any] = [
                    "type": "content_block_delta",
                    "delta": ["type": "text_delta", "text": chunk]
                ]
                if let data = try? JSONSerialization.data(withJSONObject: obj),
                   let json = String(data: data, encoding: .utf8) {
                    events.append("event: content_block_delta\ndata: \(json)\n\n")
                }
            } else {
                let obj: [String: Any] = [
                    "choices": [["delta": ["content": chunk]]]
                ]
                if let data = try? JSONSerialization.data(withJSONObject: obj),
                   let json = String(data: data, encoding: .utf8) {
                    events.append("data: \(json)\n\n")
                }
            }
        }
        events.append(isAnthropic ? "event: message_stop\ndata: {\"type\":\"message_stop\"}\n\n" : "data: [DONE]\n\n")
        // Give the multi-card UI test a window to tap another underline during the live reply.
        if PerformanceProbe.seededMarginNoteCount > 0 {
            fixtureStream = Task { [weak self, events] in
                for (index, event) in events.enumerated() {
                    if index > 0 { try? await Task.sleep(for: .seconds(1)) }
                    guard let self, !Task.isCancelled else { return }
                    self.client?.urlProtocol(self, didLoad: Data(event.utf8))
                }
                guard let self, !Task.isCancelled else { return }
                self.client?.urlProtocolDidFinishLoading(self)
            }
            return
        }
        client?.urlProtocol(self, didLoad: Data(events.joined().utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        fixtureStream?.cancel()
        fixtureStream = nil
    }

    private func readBody(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}
