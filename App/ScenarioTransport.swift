#if DEBUG
import Foundation

// Offline integration boundary for XCTest. This code and the transport never
// enter the Release app. No requests leave the simulator in replay mode.
actor ScenarioTransport: AITransport {
    private let reply: String
    private let original: String
    private var failFirst: Bool
    private init(reply: String, original: String, failFirst: Bool) {
        self.reply = reply; self.original = original; self.failFirst = failFirst
    }
    @MainActor static func makeService() -> AIService? {
        let env = ProcessInfo.processInfo.environment
        guard let reply = env["NS_SCENARIO_REPLY"], let text = env["NS_SCENARIO_TEXT"] else { return nil }
        let provider = AIProvider(name: "离线回放", authentication: .none, baseURL: "https://example.invalid", defaultModel: "offline")
        return AIService(configuration: AIConfiguration(providers: [provider], activeID: provider.id), keyStore: AIKeychain(),
                         transport: ScenarioTransport(reply: reply, original: text, failFirst: env["NS_FAIL_FIRST"] == "1"))
    }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let body = request.httpBody, let object = try JSONSerialization.jsonObject(with: body) as? [String: Any],
              object["input"] as? String == original, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil) else { throw AIError.rejected }
        try await Task.sleep(for: .milliseconds(450))
        if failFirst { failFirst = false; throw URLError(.notConnectedToInternet) }
        let content = [["type":"output_text", "text":reply]]
        let message: [String: Any] = ["type":"message", "role":"assistant", "content":content]
        return (try JSONSerialization.data(withJSONObject: ["output":[message]]), response)
    }
}
#endif
