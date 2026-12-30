import Combine
import Foundation

@MainActor
final class AIService: ObservableObject {
    @Published private(set) var configuration: AIConfiguration

    private static let storageKey = "nianshi.ai.configuration.v1"
    private let defaults: UserDefaults?
    private let keyStore: any AIKeyStore
    private let client: AIClient
    private let timeZone: () -> TimeZone
    private var revisions: [UUID: UUID] = [:]

    convenience init() {
        let defaults = UserDefaults.standard
        let configuration = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(AIConfiguration.self, from: $0) } ?? .initial()
        self.init(configuration: configuration, keyStore: AIKeychain(), transport: AIURLSessionTransport(),
                  defaults: defaults)
    }

    // Dependency injection for offline tests; never touches real preferences or Keychain by default here.
    init(configuration: AIConfiguration, keyStore: any AIKeyStore, transport: any AITransport,
         defaults: UserDefaults? = nil, timeZone: @escaping () -> TimeZone = { .current }) {
        self.configuration = configuration
        self.keyStore = keyStore
        self.client = AIClient(transport: transport)
        self.defaults = defaults
        self.timeZone = timeZone
    }

    var isConfigured: Bool {
        guard let provider = configuration.activeProvider, !provider.defaultModel.aiTrimmed.isEmpty else { return false }
        return (try? connection(for: provider)) != nil
    }

    var currentModel: String { configuration.activeProvider?.defaultModel ?? "" }

    func parse(_ text: String, now: Date, timeout: TimeInterval? = nil) async throws -> [Proposal] {
        let text = text.aiTrimmed
        guard !text.isEmpty else { throw AIError.emptyText }
        let provider = try activeProvider()
        guard !provider.defaultModel.isEmpty else { throw AIError.missingModel }
        let revision = revisions[provider.id]
        let connection = try connection(for: provider)
        let zone = timeZone()
        let output = try await generateWithBackup(
            text, instructions: AIProposalDecoder.instructions(now: now, timeZone: zone),
            via: connection, revision: revision, timeout: timeout)
        return try AIProposalDecoder.decode(output, timeZone: zone)
    }

    func breakDown(title: String, note: String) async throws -> [String] {
        let title = title.aiTrimmed
        guard !title.isEmpty else { throw AIError.emptyBreakdownTitle }
        let provider = try activeProvider()
        guard !provider.defaultModel.isEmpty else { throw AIError.missingModel }
        let revision = revisions[provider.id]
        let connection = try connection(for: provider)
        let input = try AIBreakdown.input(title: title, note: note.aiTrimmed)
        let output = try await generateWithBackup(input, instructions: AIBreakdown.instructions,
                                                  via: connection, revision: revision)
        return try AIBreakdown.decode(output)
    }

    func hasStoredKey(for provider: AIProvider) -> Bool {
        guard provider.authentication != .none, let endpoint = try? AIEndpoint(baseURL: provider.baseURL),
              let credential = try? keyStore.credential(for: provider.id) else { return false }
        return credential.origin == endpoint.origin && AICredential.isValid(credential.secret)
    }

    func selectProvider(_ id: UUID?) {
        guard id == nil || configuration.providers.contains(where: { $0.id == id }) else { return }
        var next = configuration
        next.activeID = id
        persist(next)
    }

    func saveProvider(_ draft: AIProvider, keyChange: AIKeyChange) throws {
        var provider = draft
        provider.name = provider.name.aiTrimmed
        provider.baseURL = provider.baseURL.aiTrimmed
        provider.generationPath = provider.generationPath.aiTrimmed
        provider.modelsPath = provider.modelsPath.aiTrimmed
        provider.models = AIProvider.uniqueModels(provider.models)
        provider.defaultModel = provider.defaultModel.aiTrimmed
        let backupModel = provider.backupModel?.aiTrimmed ?? ""
        provider.backupModel = backupModel.isEmpty || backupModel == provider.defaultModel ? nil : backupModel
        guard !provider.name.isEmpty else { throw AIError.missingName }
        try AIEndpoint.validateOverride(provider.generationPath)
        try AIEndpoint.validateOverride(provider.modelsPath)
        let endpoint: AIEndpoint?
        if provider.baseURL.isEmpty { endpoint = nil }
        else { endpoint = try AIEndpoint(baseURL: provider.baseURL) }
        let existing = configuration.providers.first { $0.id == provider.id }
        let previousOrigin = existing.flatMap { try? AIEndpoint(baseURL: $0.baseURL).origin }
        let originChanged = previousOrigin != endpoint?.origin
        let listingChanged = originChanged || existing?.baseURL != provider.baseURL || existing?.api != provider.api
            || existing?.authentication != provider.authentication || existing?.modelsPath != provider.modelsPath
        provider.discoveredModels = listingChanged ? [] : existing?.discoveredModels ?? []

        // Changing the origin discards the old key unless the user explicitly enters a new one.
        if provider.authentication == .none {
            if existing != nil { try writeKey(nil, for: provider.id) }
        } else {
            switch keyChange {
            case .keep:
                if existing != nil && originChanged { try writeKey(nil, for: provider.id) }
            case .remove:
                try writeKey(nil, for: provider.id)
                provider.discoveredModels = []
            case .replace(let entered):
                guard let endpoint else { throw AIError.invalidBaseURL }
                let secret = entered.aiTrimmed
                guard AICredential.isValid(secret) else { throw AIError.invalidKey }
                try writeKey(AICredential(origin: endpoint.origin, secret: secret), for: provider.id)
                provider.discoveredModels = []
            }
        }

        var next = configuration
        if let index = next.providers.firstIndex(where: { $0.id == provider.id }) {
            next.providers[index] = provider
        } else {
            if next.providers.isEmpty { next.activeID = provider.id }
            next.providers.append(provider)
        }
        revisions[provider.id] = UUID()
        persist(next)
    }

    func deleteProvider(_ id: UUID) throws {
        guard configuration.providers.contains(where: { $0.id == id }) else { throw AIError.unknownProvider }
        try writeKey(nil, for: id)
        var next = configuration
        next.providers.removeAll { $0.id == id }
        if next.activeID == id { next.activeID = next.providers.first?.id }
        revisions[id] = nil
        persist(next)
    }

    @discardableResult
    func refreshModels() async throws -> Int {
        let provider = try activeProvider()
        let revision = revisions[provider.id]
        let models = try await client.models(via: connection(for: provider))
        try validateSnapshot(provider.id, revision: revision)
        var next = configuration
        guard let index = next.providers.firstIndex(where: { $0.id == provider.id }) else { throw AIError.changed }
        next.providers[index].discoveredModels = models
        persist(next)
        return models.count
    }

    func testConnection() async throws {
        let provider = try activeProvider()
        guard !provider.defaultModel.isEmpty else { throw AIError.missingModel }
        let revision = revisions[provider.id]
        _ = try await client.generate("请回复 OK。", instructions: "这是连接测试。只返回 OK。",
                                      via: connection(for: provider))
        try validateSnapshot(provider.id, revision: revision)
    }

    private func generateWithBackup(_ input: String, instructions: String, via connection: AIConnection,
                                    revision: UUID?, timeout: TimeInterval? = nil) async throws -> String {
        let provider = connection.provider
        let output: String
        do {
            output = try await client.generate(input, instructions: instructions, via: connection, timeout: timeout)
        } catch let error as AIError where error.allowsBackupModel {
            guard let model = provider.backupModel, !model.isEmpty, model != provider.defaultModel else { throw error }
            // Do not replay after settings changed or the caller cancelled; reuse the exact origin and credential.
            try validateSnapshot(provider.id, revision: revision)
            var backup = provider
            backup.defaultModel = model
            let sameEndpoint = AIConnection(provider: backup, endpoint: connection.endpoint,
                                            credential: connection.credential)
            output = try await client.generate(input, instructions: instructions, via: sameEndpoint, timeout: timeout)
        }
        try validateSnapshot(provider.id, revision: revision)
        return output
    }

    private func activeProvider() throws -> AIProvider {
        guard let provider = configuration.activeProvider else { throw AIError.noProvider }
        return provider
    }

    private func connection(for provider: AIProvider) throws -> AIConnection {
        let endpoint = try AIEndpoint(baseURL: provider.baseURL)
        try AIEndpoint.validateOverride(provider.generationPath)
        try AIEndpoint.validateOverride(provider.modelsPath)
        var credential: AICredential?
        if provider.authentication != .none {
            do { credential = try keyStore.credential(for: provider.id) }
            catch { throw AIError.keychain }
            guard let credential, credential.origin == endpoint.origin, AICredential.isValid(credential.secret) else {
                throw AIError.missingKey
            }
        }
        return AIConnection(provider: provider, endpoint: endpoint, credential: credential)
    }

    private func writeKey(_ credential: AICredential?, for id: UUID) throws {
        do { try keyStore.write(credential, for: id) }
        catch { throw AIError.keychain }
    }

    private func validateSnapshot(_ id: UUID, revision: UUID?) throws {
        try Task.checkCancellation()
        guard configuration.activeID == id, configuration.activeProvider != nil,
              revisions[id] == revision else { throw AIError.changed }
    }

    private func persist(_ next: AIConfiguration) {
        if let defaults, let data = try? JSONEncoder().encode(next) { defaults.set(data, forKey: Self.storageKey) }
        configuration = next
    }
}
