import Foundation
import XCTest
@testable import Nianshi

final class AITests: XCTestCase {
    @MainActor
    func testInitialConfigurationUsesUnconfiguredS2A() async throws {
        let configuration = AIConfiguration.initial()
        let transport = StubTransport([])
        let keys = MemoryKeys()
        let service = AIService(configuration: configuration, keyStore: keys, transport: transport)
        XCTAssertEqual(configuration.activeProvider?.name, "s2a")
        XCTAssertEqual(configuration.activeProvider?.baseURL, "")
        XCTAssertEqual(configuration.activeProvider?.models, ["gpt-6.3-astra", "gpt-6.2-sol"])
        XCTAssertEqual(service.currentModel, "gpt-6.3-astra")
        XCTAssertFalse(service.isConfigured)
        XCTAssertTrue(keys.values.isEmpty)
        XCTAssertTrue(configuration.providers.contains { $0.baseURL == "https://api.openai.com/v1" })
        XCTAssertTrue(configuration.providers.contains { $0.baseURL == "https://api.anthropic.com/v1" })
        do {
            _ = try await service.parse("提醒我归档", now: Date())
            XCTFail("A draft provider must not send a request")
        } catch { XCTAssertEqual(error as? AIError, .invalidBaseURL) }
        let requests = await transport.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testRootAndV1PathsAndRejectOffOriginOverrides() throws {
        let root = try AIEndpoint(baseURL: "https://S2A.Example.test:443/")
        XCTAssertEqual(root.origin, "https://s2a.example.test:443")
        XCTAssertEqual(try root.url(for: "", fallback: "responses").absoluteString,
                       "https://s2a.example.test/responses")
        let versioned = try AIEndpoint(baseURL: "https://s2a.example.test/v1/")
        XCTAssertEqual(versioned.origin, root.origin)
        XCTAssertEqual(try versioned.url(for: "", fallback: "chat/completions").path, "/v1/chat/completions")
        XCTAssertEqual(try versioned.url(for: "internal/list", fallback: "models").path, "/v1/internal/list")
        XCTAssertEqual(try versioned.url(for: "/codex/responses", fallback: "responses").path, "/codex/responses")
        for path in ["https://other.example.test/responses", "//other.example.test", "../models",
                     "%2F%2Fother.example.test", "/%2e%2e/models", "/models?next=a", "\\other.example.test"] {
            XCTAssertThrowsError(try versioned.url(for: path, fallback: "models")) { error in
                XCTAssertEqual(error as? AIError, .invalidPath)
            }
        }
        for url in ["http://s2a.example.test", "https://name:key@s2a.example.test", "https://s2a.example.test?key=secret",
                    "https://s2a.example.test#fragment", "https://s2a.example.test:0", "https://s2a.example.test:65536"] {
            XCTAssertThrowsError(try AIEndpoint(baseURL: url))
        }
    }

    @MainActor
    func testResponsesExtractsIndependentProposalsInLocalTime() async throws {
        let output = """
        ```json
        {"proposals":[
          {"id":"ignored","kind":"task","title":" 发资料 ","note":"给小陈","dueDate":"2026-12-27","dueTime":"09:30","reminderMinutes":15,"subtasks":["检查附件"],"tags":["工作","工作"]},
          {"kind":"idea","title":"做一个读书清单","needsReview":true},
          {"kind":"task","title":"整理照片","dueDate":"2026-12-28"}
        ]}
        ```
        """
        let transport = StubTransport([try responses(output)])
        var provider = AIPreset.s2a.makeProvider()
        provider.baseURL = "https://s2a.example.test"
        provider.reasoning = .high
        let zone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let (service, _) = makeService(provider, transport: transport, zone: zone)
        try service.saveProvider(provider, keyChange: .replace("test-bearer"))
        let now = try iso("2026-12-26T08:00:00Z")
        let proposals = try await service.parse("发资料；想做读书清单；整理照片", now: now)
        XCTAssertEqual(proposals.map(\.title), ["发资料", "做一个读书清单", "整理照片"])
        XCTAssertEqual(Set(proposals.map(\.id)).count, 3)
        XCTAssertEqual(proposals.first?.kind, .task)
        XCTAssertEqual(proposals.first?.due, try iso("2026-12-27T01:30:00Z"))
        XCTAssertEqual(proposals.first?.hasTime, true)
        XCTAssertEqual(proposals.first?.reminderMinutes, 15)
        XCTAssertEqual(proposals.first?.note, "给小陈")
        XCTAssertEqual(proposals.first?.subtasks, ["检查附件"])
        XCTAssertEqual(proposals.first?.tags, ["工作"])
        let idea = try XCTUnwrap(proposals.dropFirst().first)
        XCTAssertEqual(idea.kind, .idea)
        XCTAssertNil(idea.due)
        XCTAssertTrue(idea.needsReview)
        XCTAssertEqual(proposals.last?.due, try iso("2026-12-27T16:00:00Z"))
        XCTAssertEqual(proposals.last?.hasTime, false)

        let sent = await transport.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.url?.path, "/responses")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-bearer")
        XCTAssertNil(request.value(forHTTPHeaderField: "x-api-key"))
        let body = try requestBody(request)
        XCTAssertEqual(body["model"] as? String, "gpt-6.3-astra")
        XCTAssertEqual(body["input"] as? String, "发资料；想做读书清单；整理照片")
        XCTAssertEqual((body["reasoning"] as? [String: String])?["effort"], "high")
        XCTAssertEqual(body["store"] as? Bool, false)
        XCTAssertTrue((body["instructions"] as? String)?.contains("2026-12-26 (Saturday) 16:00:00 +08:00") == true)
        XCTAssertFalse(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("test-bearer"))
    }

    @MainActor
    func testChatCompletionsWithXAPIKeyAndProbe() async throws {
        let reply = try StubTransport.Reply.json([
            "choices": [["message": ["content": #"{"proposals":[]}"#], "finish_reason": "stop"]]
        ])
        let transport = StubTransport([reply, reply])
        var provider = AIPreset.openAI.makeProvider()
        provider.baseURL = "https://openai.example.test/v1"
        provider.api = .chatCompletions
        provider.authentication = .apiKey
        provider.defaultModel = "manual-chat-model"
        provider.generationPath = "/custom/chat"
        provider.reasoning = .medium
        let (service, _) = makeService(provider, transport: transport)
        try service.saveProvider(provider, keyChange: .replace("test-header"))
        let proposals = try await service.parse("没有事项", now: Date())
        XCTAssertTrue(proposals.isEmpty)
        try await service.testConnection()
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.url?.path, "/custom/chat")
        XCTAssertEqual(request.value(forHTTPHeaderField: "x-api-key"), "test-header")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
        let body = try requestBody(request)
        XCTAssertEqual(body["reasoning_effort"] as? String, "medium")
        XCTAssertEqual(body["model"] as? String, "manual-chat-model")
        let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
        XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
        XCTAssertEqual(messages.last?["content"], "没有事项")
        let probe = try requestBody(XCTUnwrap(requests.last))
        XCTAssertEqual((probe["messages"] as? [[String: String]])?.last?["content"], "请回复 OK。")
    }

    @MainActor
    func testAnthropicThinkingAndScopedModelPagination() async throws {
        let generated = try StubTransport.Reply.json([
            "stop_reason": "end_turn", "content": [
                ["type": "thinking", "thinking": "not a proposal"],
                ["type": "text", "text": #"{"proposals":[{"kind":"idea","title":"样例"}]}"#]
            ]
        ])
        let pageOne = try StubTransport.Reply.json([
            "data": [["id": "first"]], "has_more": true, "last_id": "https://elsewhere.example.test/?x=1&y=2"
        ])
        let pageTwo = try StubTransport.Reply.json(["data": [["id": "first"], ["id": "second"]], "has_more": false])
        let newList = try StubTransport.Reply.json(["data": [["id": "latest"]], "has_more": false])
        let transport = StubTransport([generated, pageOne, pageTwo, newList])
        var provider = AIPreset.anthropic.makeProvider()
        provider.baseURL = "https://anthropic.example.test/v1"
        provider.authentication = .bearer
        provider.defaultModel = "selected"
        provider.models = ["manual"]
        provider.modelsPath = "/api/model-list"
        provider.reasoning = .low
        let (service, _) = makeService(provider, transport: transport)
        try service.saveProvider(provider, keyChange: .replace("test-anthropic"))
        let proposals = try await service.parse("一个想法", now: Date())
        XCTAssertEqual(proposals.map(\.title), ["样例"])
        let initialCount = try await service.refreshModels()
        XCTAssertEqual(initialCount, 2)
        XCTAssertEqual(service.configuration.activeProvider?.modelOptions, ["manual", "first", "second", "selected"])
        let updatedCount = try await service.refreshModels()
        XCTAssertEqual(updatedCount, 1)
        XCTAssertEqual(service.configuration.activeProvider?.modelOptions, ["manual", "latest", "selected"])

        let requests = await transport.requests
        XCTAssertEqual(requests.map { $0.url?.path }, ["/v1/messages", "/api/model-list", "/api/model-list", "/api/model-list"])
        let first = try XCTUnwrap(requests.first)
        let body = try requestBody(first)
        let thinking = try XCTUnwrap(body["thinking"] as? [String: Any])
        XCTAssertEqual(thinking["type"] as? String, "enabled")
        XCTAssertEqual(thinking["budget_tokens"] as? Int, 1024)
        XCTAssertGreaterThan(body["max_tokens"] as? Int ?? 0, 1024)
        XCTAssertEqual(first.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        for request in requests.dropFirst() {
            XCTAssertEqual(request.url?.host, "anthropic.example.test")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-anthropic")
        }
        let pageTwoRequest = try XCTUnwrap(requests.dropFirst(2).first?.url)
        let components = try XCTUnwrap(URLComponents(url: pageTwoRequest, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.queryItems, [URLQueryItem(name: "after_id", value: "https://elsewhere.example.test/?x=1&y=2")])
    }

    @MainActor
    func testOriginChangeInvalidatesKeyEvenIfStaleCredentialExists() async throws {
        let transport = StubTransport([try responses("OK"), try responses("OK")])
        var provider = AIPreset.s2a.makeProvider()
        provider.baseURL = "https://first.example.test"
        let (service, keys) = makeService(provider, transport: transport)
        try service.saveProvider(provider, keyChange: .replace("first-fake-secret"))
        let stored = try XCTUnwrap(keys.values[provider.id])
        XCTAssertTrue(service.isConfigured)
        let configJSON = String(decoding: try JSONEncoder().encode(service.configuration), as: UTF8.self)
        XCTAssertFalse(configJSON.contains(stored.secret))
        XCTAssertEqual(try JSONDecoder().decode(AIConfiguration.self, from: Data(configJSON.utf8)), service.configuration)

        provider.baseURL = "https://FIRST.example.test:443/v1"
        try service.saveProvider(provider, keyChange: .keep)
        try await service.testConnection()
        provider.baseURL = "https://first.example.test:8443"
        try service.saveProvider(provider, keyChange: .keep)
        XCTAssertNil(keys.values[provider.id])
        XCTAssertFalse(service.isConfigured)
        // Simulate a stale item left after an interrupted update; even this must not be sent.
        keys.values[provider.id] = stored
        do {
            try await service.testConnection()
            XCTFail("A key bound to port 443 must never be sent to port 8443")
        } catch { XCTAssertEqual(error as? AIError, .missingKey) }

        provider.baseURL = "https://second.example.test"
        try service.saveProvider(provider, keyChange: .keep)
        XCTAssertNil(keys.values[provider.id])
        keys.values[provider.id] = stored
        XCTAssertFalse(service.hasStoredKey(for: provider))
        do {
            try await service.testConnection()
            XCTFail("A key bound to the first host must never be sent to the second")
        } catch { XCTAssertEqual(error as? AIError, .missingKey) }
        provider.authentication = .none
        try service.saveProvider(provider, keyChange: .keep)
        XCTAssertTrue(service.isConfigured)
        try await service.testConnection()
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 2)
        XCTAssertEqual(requests.first?.url?.path, "/v1/responses")
        XCTAssertEqual(requests.last?.url?.host, "second.example.test")
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(requests.last?.value(forHTTPHeaderField: "x-api-key"))
    }

    @MainActor
    func testMultipleSavedProvidersKeepIndependentKeys() throws {
        let transport = StubTransport([])
        var first = AIPreset.s2a.makeProvider()
        first.baseURL = "https://same.example.test"
        var second = AIPreset.s2a.makeProvider()
        second.name = "备用"
        second.baseURL = first.baseURL
        second.defaultModel = "backup-model"
        let (service, keys) = makeService(first, transport: transport)
        try service.saveProvider(first, keyChange: .replace("test-first"))
        try service.saveProvider(second, keyChange: .replace("test-second"))
        XCTAssertEqual(service.currentModel, first.defaultModel)
        service.selectProvider(second.id)
        XCTAssertEqual(service.currentModel, "backup-model")
        XCTAssertEqual(keys.values[second.id]?.secret, "test-second")
        try service.deleteProvider(second.id)
        XCTAssertNil(keys.values[second.id])
        XCTAssertEqual(keys.values[first.id]?.secret, "test-first")
        XCTAssertEqual(service.configuration.activeID, first.id)
    }

    @MainActor
    func testRedirectAndNetworkErrorsNeverExposeProviderResponseOrUnderlyingError() async throws {
        let secret = "fake-sensitive-value"
        let transport = StubTransport([
            .http(307, Data(secret.utf8), ["Location": "https://elsewhere.example.test/\(secret)"]),
            .http(401, Data(secret.utf8), [:]),
            .failure(secret),
            .http(200, Data(secret.utf8), [:])
        ])
        var provider = AIPreset.s2a.makeProvider()
        provider.baseURL = "https://s2a.example.test"
        let (service, _) = makeService(provider, transport: transport)
        try service.saveProvider(provider, keyChange: .replace(secret))
        for expected in [AIError.redirected, .unauthorized, .transport, .invalidResponse] {
            do {
                try await service.testConnection()
                XCTFail("Expected a sanitized error")
            } catch {
                XCTAssertEqual(error as? AIError, expected)
                XCTAssertFalse(error.localizedDescription.contains(secret))
                XCTAssertFalse(AIError.message(for: error).contains("elsewhere.example.test"))
            }
        }
        let requests = await transport.requests
        XCTAssertEqual(requests.count, 4)
        XCTAssertTrue(requests.allSatisfy { $0.url?.host == "s2a.example.test" })
    }

    func testRedirectDelegateRejectsSameAndCrossOriginRequests() throws {
        let original = try XCTUnwrap(URL(string: "https://origin.example.test/responses"))
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: original) // Never resumed; manually exercise the delegate policy.
        let delegate = AINoRedirects()
        for path in ["https://origin.example.test/other", "https://other.example.test/responses"] {
            let redirected = try XCTUnwrap(URL(string: path))
            let response = try XCTUnwrap(HTTPURLResponse(url: original, statusCode: 307,
                                                        httpVersion: nil, headerFields: ["Location": path]))
            let rejected = expectation(description: "redirect rejected")
            delegate.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                newRequest: URLRequest(url: redirected)) { request in
                XCTAssertNil(request)
                rejected.fulfill()
            }
            wait(for: [rejected], timeout: 1)
        }
    }

    func testDecoderFlagsNoDateInvalidDateAndAmbiguousWallClock() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let output = """
        {"proposals":[
          {"kind":"task","title":"只有时间","dueTime":"09:00","reminderMinutes":5},
          {"kind":"task","title":"非法日期","dueDate":"2026-02-30"},
          {"kind":"task","title":"跳过的时间","dueDate":"2026-03-08","dueTime":"02:30"},
          {"kind":"task","title":"重复的时间","dueDate":"2026-11-01","dueTime":"01:30"},
          {"kind":"task","title":"明确的偏移","dueDate":"2026-11-01","dueTime":"01:30","timeZone":"-07:00"},
          {"kind":"task","title":"未知时区","dueDate":"2026-11-01","dueTime":"01:30","timeZone":"Mars/Test"},
          {"kind":"idea","title":"没有期限"}
        ]}
        """
        let proposals = try AIProposalDecoder.decode(output, timeZone: zone)
        XCTAssertEqual(proposals.map(\.needsReview), [true, true, true, true, false, true, false])
        XCTAssertEqual(proposals.map(\.hasTime), [false, false, false, false, true, false, false])
        XCTAssertNil(proposals[0].due)
        XCTAssertNil(proposals[0].reminderMinutes)
        XCTAssertNil(proposals[1].due)
        XCTAssertEqual(proposals[2].due, try iso("2026-03-08T08:00:00Z"))
        XCTAssertEqual(proposals[3].due, try iso("2026-11-01T07:00:00Z"))
        XCTAssertEqual(proposals[4].due, try iso("2026-11-01T08:30:00Z"))
        XCTAssertNil(proposals[6].due)
    }

    @MainActor
    func testIncompleteModelOutputDoesNotYieldPartialEntries() async throws {
        let truncated = try StubTransport.Reply.json([
            "status": "incomplete", "output": [["type": "message", "content": [
                ["type": "output_text", "text": #"{"proposals":[]}"#]
            ]]]
        ])
        let transport = StubTransport([truncated, try responses("not JSON")])
        var provider = AIPreset.s2a.makeProvider()
        provider.baseURL = "https://s2a.example.test"
        provider.authentication = .none
        let (service, _) = makeService(provider, transport: transport)
        for expected in [AIError.noOutput, .invalidProposals] {
            do {
                _ = try await service.parse("一个想法", now: Date())
                XCTFail("Expected to reject incomplete or invalid content")
            } catch { XCTAssertEqual(error as? AIError, expected) }
        }
        let requests = await transport.requests
        let body = try requestBody(XCTUnwrap(requests.first))
        XCTAssertNil(body["reasoning"])
    }

    @MainActor
    private func makeService(_ provider: AIProvider, transport: StubTransport,
                             zone: TimeZone = TimeZone(secondsFromGMT: 0)!) -> (AIService, MemoryKeys) {
        let keys = MemoryKeys()
        let configuration = AIConfiguration(providers: [provider], activeID: provider.id)
        return (AIService(configuration: configuration, keyStore: keys, transport: transport, timeZone: { zone }), keys)
    }

    private func responses(_ text: String) throws -> StubTransport.Reply {
        let items: [[String: Any]] = [
            ["type": "reasoning"],
            ["type": "message", "role": "assistant", "content": [["type": "output_text", "text": text]]]
        ]
        return try .json(["status": "completed", "output": items])
    }

    private func requestBody(_ request: URLRequest) throws -> [String: Any] {
        let body = try XCTUnwrap(request.httpBody)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    private func iso(_ input: String) throws -> Date { try XCTUnwrap(ISO8601DateFormatter().date(from: input)) }
}

private final class MemoryKeys: AIKeyStore {
    var values: [UUID: AICredential] = [:]
    func credential(for id: UUID) throws -> AICredential? { values[id] }
    func write(_ credential: AICredential?, for id: UUID) throws { values[id] = credential }
}

private actor StubTransport: AITransport {
    enum Reply: Sendable {
        case http(Int, Data, [String: String])
        case failure(String)

        static func json(_ object: [String: Any]) throws -> Self {
            .http(200, try JSONSerialization.data(withJSONObject: object), [:])
        }
    }

    private var queue: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ queue: [Reply]) { self.queue = queue }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard let url = request.url, !queue.isEmpty else { throw URLError(.badURL) }
        switch queue.removeFirst() {
        case .failure(let secret):
            throw NSError(domain: "offline-stub", code: 1, userInfo: [NSLocalizedDescriptionKey: secret])
        case .http(let status, let data, let headers):
            guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)
            else { throw URLError(.badServerResponse) }
            return (data, response)
        }
    }
}
