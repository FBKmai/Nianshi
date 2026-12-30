import Foundation

protocol AITransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

// Reject all redirects (including 307/308 and same-origin): never replay a request carrying a key.
final class AINoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct AIURLSessionTransport: AITransport {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.timeoutIntervalForResource = 120
        session = URLSession(configuration: configuration, delegate: AINoRedirects(), delegateQueue: nil)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw AIError.invalidResponse }
        return (data, response)
    }
}

struct AIConnection: Sendable {
    let provider: AIProvider
    let endpoint: AIEndpoint
    let credential: AICredential?

    func request(path: String, fallback: String, cursor: String? = nil) throws -> URLRequest {
        var request = URLRequest(url: try endpoint.url(for: path, fallback: fallback, cursor: cursor))
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if provider.api == .anthropicMessages {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        if provider.authentication != .none {
            guard let credential, credential.origin == endpoint.origin,
                  AICredential.isValid(credential.secret) else { throw AIError.missingKey }
            switch provider.authentication {
            case .bearer: request.setValue("Bearer \(credential.secret)", forHTTPHeaderField: "Authorization")
            case .apiKey: request.setValue(credential.secret, forHTTPHeaderField: "x-api-key")
            case .none: break
            }
        }
        return request
    }
}

struct AIClient: Sendable {
    let transport: any AITransport

    func generate(_ text: String, instructions: String, via connection: AIConnection,
                  timeout: TimeInterval? = nil) async throws -> String {
        let provider = connection.provider
        guard !provider.defaultModel.isEmpty else { throw AIError.missingModel }
        var request = try connection.request(path: provider.generationPath, fallback: provider.api.defaultRoute)
        if let timeout { request.timeoutInterval = timeout }
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do {
            let effort = provider.reasoning == .automatic ? nil : provider.reasoning.rawValue
            let encoder = JSONEncoder()
            switch provider.api {
            case .responses:
                request.httpBody = try encoder.encode(ResponsesRequest(
                    model: provider.defaultModel, instructions: instructions, input: text,
                    reasoning: effort.map { .init(effort: $0) }))
            case .chatCompletions:
                request.httpBody = try encoder.encode(ChatRequest(
                    model: provider.defaultModel,
                    messages: [.init(role: "system", content: instructions), .init(role: "user", content: text)],
                    reasoning_effort: effort))
            case .anthropicMessages:
                request.httpBody = try encoder.encode(AnthropicRequest(
                    model: provider.defaultModel, system: instructions,
                    messages: [.init(role: "user", content: text)],
                    thinking: provider.reasoning.anthropicBudget.map { .init(budget_tokens: $0) }))
            }
        } catch { throw AIError.rejected }

        let data = try await checkedData(for: request)
        let output: String
        do {
            let decoder = JSONDecoder()
            switch provider.api {
            case .responses:
                let envelope = try decoder.decode(ResponsesReply.self, from: data)
                guard envelope.status == nil || envelope.status == "completed" else { throw AIError.noOutput }
                output = envelope.output.filter { $0.type == "message" && ($0.role == nil || $0.role == "assistant") }
                    .flatMap { $0.content ?? [] }.filter { $0.type == "output_text" }
                    .compactMap(\.text).joined()
            case .chatCompletions:
                let choice = try decoder.decode(ChatReply.self, from: data).choices.first
                guard choice?.finish_reason == nil || choice?.finish_reason == "stop" else { throw AIError.noOutput }
                output = choice?.message?.content ?? ""
            case .anthropicMessages:
                let envelope = try decoder.decode(AnthropicReply.self, from: data)
                guard envelope.stop_reason == nil || envelope.stop_reason == "end_turn"
                    || envelope.stop_reason == "stop_sequence" else { throw AIError.noOutput }
                output = envelope.content.filter { $0.type == "text" }.compactMap(\.text).joined()
            }
        } catch let error as AIError { throw error }
        catch { throw AIError.invalidResponse }
        guard !output.aiTrimmed.isEmpty else { throw AIError.noOutput }
        return output
    }

    func models(via connection: AIConnection) async throws -> [String] {
        var ids: [String] = []
        var cursor: String?
        var seenCursors = Set<String>()
        // Query only the configured path, never a provider-supplied link.
        for _ in 0..<20 {
            var request = try connection.request(path: connection.provider.modelsPath, fallback: "models", cursor: cursor)
            request.httpMethod = "GET"
            let data = try await checkedData(for: request)
            guard let page = try? JSONDecoder().decode(ModelsReply.self, from: data) else {
                throw AIError.invalidResponse
            }
            ids.append(contentsOf: page.data.map(\.id).filter { id in
                !id.isEmpty && id.utf8.count <= 256 && id.utf8.allSatisfy { (33...126).contains($0) }
            })
            if connection.provider.api != .anthropicMessages || page.has_more != true {
                return AIProvider.uniqueModels(ids)
            }
            guard let next = page.last_id, !next.aiTrimmed.isEmpty, next.utf8.count <= 512,
                  seenCursors.insert(next).inserted else { throw AIError.modelListIncomplete }
            cursor = next
        }
        throw AIError.modelListIncomplete
    }

    private func checkedData(for request: URLRequest) async throws -> Data {
        try Task.checkCancellation()
        let exchange: (Data, HTTPURLResponse)
        do {
            exchange = try await transport.send(request)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch let error as URLError where error.code == .timedOut {
            throw AIError.timeout
        } catch let error as URLError where error.code == .networkConnectionLost
            || error.code == .cannotConnectToHost || error.code == .notConnectedToInternet {
            throw AIError.transientTransport
        } catch {
            // Never surface NSError, URL, headers, or provider body; any could contain a credential.
            throw AIError.transport
        }
        try Task.checkCancellation()
        let (data, response) = exchange
        switch response.statusCode {
        case 200..<300:
            guard data.count <= 2_000_000 else { throw AIError.invalidResponse }
            return data
        case 300..<400: throw AIError.redirected
        case 401, 403: throw AIError.unauthorized
        case 404: throw AIError.notFound
        case 408: throw AIError.timeout
        case 429: throw AIError.rateLimited
        case 400, 422: throw AIError.rejected
        case 500, 502, 503, 504, 529: throw AIError.transientServer
        case 500..<600: throw AIError.server
        default: throw AIError.http
        }
    }
}

// MARK: - Wire formats

private struct Message: Encodable {
    let role: String
    let content: String
}

private struct ResponsesRequest: Encodable {
    struct Reasoning: Encodable { let effort: String }
    let model: String
    let instructions: String
    let input: String
    let reasoning: Reasoning?
    var store = false
}

private struct ChatRequest: Encodable {
    let model: String
    let messages: [Message]
    let reasoning_effort: String?
    var store = false
}

private struct AnthropicRequest: Encodable {
    struct Thinking: Encodable {
        var type = "enabled"
        let budget_tokens: Int
    }
    let model: String
    let system: String
    let messages: [Message]
    let thinking: Thinking?
    var max_tokens = 8192
}

private struct ContentBlock: Decodable {
    let type: String
    let text: String?
}

private struct ResponsesReply: Decodable {
    struct Output: Decodable {
        let type: String
        let role: String?
        let content: [ContentBlock]?
    }
    let status: String?
    let output: [Output]
}

private struct ChatReply: Decodable {
    struct Choice: Decodable {
        struct Reply: Decodable { let content: String? }
        let message: Reply?
        let finish_reason: String?
    }
    let choices: [Choice]
}

private struct AnthropicReply: Decodable {
    let content: [ContentBlock]
    let stop_reason: String?
}

private struct ModelsReply: Decodable {
    struct Model: Decodable { let id: String }
    let data: [Model]
    let has_more: Bool?
    let last_id: String?
}
