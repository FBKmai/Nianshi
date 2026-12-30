import Foundation
import Security

// MARK: - Saved settings (never contains secrets)

enum AIAPI: String, Codable, CaseIterable, Identifiable, Sendable {
    case responses, chatCompletions, anthropicMessages

    var id: Self { self }
    var label: String {
        switch self {
        case .responses: return "OpenAI Responses"
        case .chatCompletions: return "OpenAI Chat Completions"
        case .anthropicMessages: return "Anthropic Messages"
        }
    }
    var defaultRoute: String {
        switch self {
        case .responses: return "responses"
        case .chatCompletions: return "chat/completions"
        case .anthropicMessages: return "messages"
        }
    }
}

enum AIAuthentication: String, Codable, CaseIterable, Identifiable, Sendable {
    case bearer, apiKey, none

    var id: Self { self }
    var label: String {
        switch self {
        case .bearer: return "Bearer"
        case .apiKey: return "x-api-key"
        case .none: return "不鉴权"
        }
    }
}

enum AIReasoning: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, low, medium, high, xhigh

    var id: Self { self }
    var label: String {
        switch self {
        case .automatic: return "供应商默认"
        case .low: return "低"
        case .medium: return "中"
        case .high: return "高"
        case .xhigh: return "极高"
        }
    }
    var anthropicBudget: Int? {
        switch self {
        case .automatic: return nil
        case .low: return 1024
        case .medium: return 2048
        case .high: return 4096
        case .xhigh: return 6144
        }
    }
}

struct AIProvider: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var name = ""
    var api: AIAPI = .responses
    var authentication: AIAuthentication = .bearer
    var baseURL = ""
    var generationPath = ""
    var modelsPath = ""
    var models: [String] = []
    var discoveredModels: [String] = []
    var defaultModel = ""
    var backupModel: String? = nil
    var reasoning: AIReasoning = .automatic
    var favoriteIDs: [String]? = nil
    var modelNames: [String: String]? = nil

    func modelName(for id: String) -> String {
        if let title = modelNames?[id], !title.aiTrimmed.isEmpty { return title + " · " + id }
        return id
    }
    mutating func star(_ id: String) {
        guard !id.isEmpty else { return }
        var ids = favoriteIDs ?? []
        if ids.contains(id) { ids.removeAll { $0 == id } } else { ids.insert(id, at: 0) }
        favoriteIDs = ids
    }

    var modelOptions: [String] { Self.uniqueModels(models + discoveredModels + [defaultModel, backupModel ?? ""]) }

    static func uniqueModels(_ input: [String]) -> [String] {
        var seen = Set<String>()
        return input.map(\.aiTrimmed).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

enum AIPreset: String, CaseIterable, Identifiable, Sendable {
    case custom, openAI, anthropic, s2a

    var id: Self { self }
    var label: String {
        switch self {
        case .custom: return "自定义"
        case .openAI: return "OpenAI"
        case .anthropic: return "Anthropic"
        case .s2a: return "s2a"
        }
    }

    func makeProvider() -> AIProvider {
        switch self {
        case .custom:
            return AIProvider(name: "自定义供应商")
        case .openAI:
            return AIProvider(name: label, baseURL: "https://api.openai.com/v1")
        case .anthropic:
            return AIProvider(name: label, api: .anthropicMessages, authentication: .apiKey,
                              baseURL: "https://api.anthropic.com/v1")
        case .s2a:
            return AIProvider(name: label, models: ["gpt-6.3-astra", "gpt-6.2-sol"],
                              defaultModel: "gpt-6.3-astra")
        }
    }
}

struct AIConfiguration: Codable, Equatable, Sendable {
    var providers: [AIProvider]
    var activeID: UUID?

    static func initial() -> Self {
        let providers = [AIPreset.s2a, .openAI, .anthropic].map { $0.makeProvider() }
        return Self(providers: providers, activeID: providers.first?.id)
    }

    var activeProvider: AIProvider? { providers.first { $0.id == activeID } }
}

// MARK: - Validated URLs and credential scope

struct AIEndpoint: Sendable {
    private let components: URLComponents
    let origin: String

    init(baseURL: String) throws {
        guard var components = URLComponents(string: baseURL.aiTrimmed),
              components.scheme?.lowercased() == "https",
              let host = components.host?.lowercased(), !host.isEmpty,
              host.utf8.allSatisfy({ Self.hostCharacters.contains($0) }),
              components.percentEncodedHost?.lowercased() == host,
              components.user == nil, components.password == nil,
              components.percentEncodedQuery == nil, components.percentEncodedFragment == nil,
              (1...65535).contains(components.port ?? 443), components.url != nil else {
            throw AIError.invalidBaseURL
        }
        components.scheme = "https"
        components.host = host
        if components.port == 443 { components.port = nil }
        let basePath = try Self.path(components.percentEncodedPath)
        components.percentEncodedPath = basePath.isEmpty ? "" : "/" + basePath.joined(separator: "/")
        self.components = components
        let originHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        origin = "https://\(originHost):\(components.port ?? 443)"
    }

    func url(for override: String, fallback: String, cursor: String? = nil) throws -> URL {
        let route = override.aiTrimmed.isEmpty ? fallback : override.aiTrimmed
        let suffix = try Self.path(route)
        // Only a local path can be overridden. A leading slash replaces the base path, not the host.
        var result = components
        let prefix: [String]
        if route.hasPrefix("/") { prefix = [] }
        else { prefix = try Self.path(components.percentEncodedPath) }
        result.percentEncodedPath = "/" + (prefix + suffix).joined(separator: "/")
        if let cursor { result.queryItems = [URLQueryItem(name: "after_id", value: cursor)] }
        guard let url = result.url else { throw AIError.invalidPath }
        return url
    }

    static func validateOverride(_ input: String) throws { _ = try path(input.aiTrimmed) }

    private static let hostCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789.-:[]".utf8)
    private static let pathCharacters = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~".utf8)

    private static func path(_ input: String) throws -> [String] {
        guard !input.contains("//") else { throw AIError.invalidPath }
        let parts = input.split(separator: "/").map(String.init)
        guard parts.allSatisfy({ part in
            part != "." && part != ".." && part.utf8.allSatisfy { pathCharacters.contains($0) }
        }) else { throw AIError.invalidPath }
        return parts
    }
}

struct AICredential: Codable, Sendable {
    let origin: String
    let secret: String

    static func isValid(_ secret: String) -> Bool {
        !secret.isEmpty && secret.utf8.allSatisfy { (33...126).contains($0) }
    }
}

enum AIKeyChange {
    case keep, replace(String), remove
}

protocol AIKeyStore {
    func credential(for id: UUID) throws -> AICredential?
    func write(_ credential: AICredential?, for id: UUID) throws
}

struct AIKeychain: AIKeyStore {
    private let service = "com.nianshi.ai.provider-key.v1"

    // Background widget voice classification can run right after the user locks the screen.
    // AfterFirstUnlockThisDeviceOnly keeps keys device-local while allowing locked-screen reads.
    var accessibility: CFString { kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly }

    private func query(_ id: UUID) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString,
         kSecAttrSynchronizable as String: false]
    }

    func updateAttributes(for data: Data) -> [String: Any] {
        [kSecValueData as String: data,
         kSecAttrAccessible as String: accessibility]
    }

    func addAttributes(for id: UUID, data: Data) -> [String: Any] {
        var item = query(id)
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = accessibility
        return item
    }

    func credential(for id: UUID) throws -> AICredential? {
        var lookup = query(id)
        lookup[kSecReturnData as String] = true
        lookup[kSecReturnAttributes as String] = true
        lookup[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(lookup as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess,
              let dictionary = item as? [String: Any],
              let data = dictionary[kSecValueData as String] as? Data,
              let credential = try? JSONDecoder().decode(AICredential.self, from: data) else {
            throw AIError.keychain
        }
        // Best-effort in-place upgrade for keys originally saved with WhenUnlockedThisDeviceOnly.
        if (dictionary[kSecAttrAccessible as String] as? String) != (accessibility as String) {
            _ = SecItemUpdate(query(id) as CFDictionary, [kSecAttrAccessible as String: accessibility] as CFDictionary)
        }
        return credential
    }

    func write(_ credential: AICredential?, for id: UUID) throws {
        let lookup = query(id)
        guard let credential else {
            let status = SecItemDelete(lookup as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw AIError.keychain }
            return
        }
        guard let data = try? JSONEncoder().encode(credential) else { throw AIError.keychain }
        let updated = SecItemUpdate(lookup as CFDictionary, updateAttributes(for: data) as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw AIError.keychain }
        guard SecItemAdd(addAttributes(for: id, data: data) as CFDictionary, nil) == errSecSuccess else {
            throw AIError.keychain
        }
    }
}

enum AIError: LocalizedError, Equatable, Sendable {
    case noProvider, unknownProvider, missingName, missingModel, missingKey, invalidKey, keychain
    case invalidBaseURL, invalidPath, emptyText, invalidResponse, noOutput, invalidProposals, modelListIncomplete
    case emptyBreakdownTitle, invalidBreakdown
    case changed, transport, transientTransport, timeout, redirected, unauthorized, notFound, rateLimited, rejected, server, transientServer, http

    var errorDescription: String? {
        switch self {
        case .noProvider: return "请先选择一个 AI 供应商。"
        case .unknownProvider: return "找不到此供应商。"
        case .missingName: return "请填写供应商名称。"
        case .missingModel: return "请先选择或填写默认模型。"
        case .missingKey: return "请为当前接口地址保存密钥，或选择不鉴权。"
        case .invalidKey: return "密钥格式无效，请重新输入。"
        case .keychain: return "无法访问设备钥匙串，请解锁设备后重试。"
        case .invalidBaseURL: return "请输入有效的 HTTPS 基础地址，不含用户名、密码、查询参数或片段。"
        case .invalidPath: return "接口路径无效，请使用普通路径，不含完整网址、查询参数或跳转片段。"
        case .emptyText: return "没有可供整理的文字。"
        case .invalidResponse: return "供应商返回了无法识别的响应，请检查协议和路径。"
        case .noOutput: return "模型未返回完整文字，请重试或调整模型设置。"
        case .invalidProposals: return "模型未返回有效的条目数据，请重试。"
        case .modelListIncomplete: return "模型列表分页未能完成，已保留原列表。"
        case .emptyBreakdownTitle: return "请先填写要拆解的事项标题。"
        case .invalidBreakdown: return "模型未返回有效的实施步骤，请重试。"
        case .changed: return "供应商配置已更改，请重试。"
        case .transport, .transientTransport: return "无法连接供应商，请检查网络和接口设置。"
        case .timeout: return "连接超时，请稍后重试。"
        case .redirected: return "接口返回了重定向。为保护密钥，请直接填写最终接口地址。"
        case .unauthorized: return "供应商拒绝鉴权，请检查密钥、鉴权方式和权限。"
        case .notFound: return "找不到接口或模型，请检查路径、协议和模型名。"
        case .rateLimited: return "请求达到供应商限制，请稍后重试。"
        case .rejected: return "供应商拒绝了请求，请检查模型名、协议和思考强度。"
        case .server, .transientServer: return "供应商暂时无法处理请求，请稍后重试。"
        case .http: return "供应商请求失败，请检查接口设置。"
        }
    }

    var allowsBackupModel: Bool {
        switch self {
        case .timeout, .rateLimited, .transientTransport, .transientServer: return true
        default: return false
        }
    }

    static func message(for error: Error) -> String {
        (error as? Self)?.errorDescription ?? "AI 请求失败，请稍后重试。"
    }
}

extension String {
    var aiTrimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
