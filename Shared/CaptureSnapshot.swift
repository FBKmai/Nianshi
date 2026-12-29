import Foundation

/// Only pass a display-safe result or review headline as `title`. Never pass the draft,
/// transcript, notes, errors, provider settings or credentials (even as a fallback).
nonisolated struct CaptureSnapshot: Codable, Equatable, Sendable {
    enum Phase: String, Codable, Sendable {
        case idle, setup, starting, recording, processing, result, review, failed
    }

    enum Category: String, Codable, Sendable {
        case idea, task, reminder
    }

    enum Failure: String, Codable, Sendable {
        case activity, session, input, engine, speech, silence, storage, timeout
    }

    let phase: Phase
    let category: Category?
    let title: String
    let count: Int
    let date: Date
    let failure: Failure?

    init(phase: Phase, category: Category? = nil, title: String = "", count: Int = 0,
         date: Date = .now, failure: Failure? = nil) {
        let hasSummary = phase == .result || phase == .review
        self.phase = phase
        self.category = hasSummary ? category : nil
        self.title = hasSummary ? Self.headline(title) : ""
        self.count = hasSummary ? min(99, max(0, count)) : 0
        self.date = date
        self.failure = phase == .failed ? failure : nil
    }

    private enum CodingKeys: String, CodingKey { case phase, category, title, count, date, failure }

    // Reapply the same privacy and size limits to files written by an older build.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let phase = try values.decode(Phase.self, forKey: .phase)
        // Unknown or malformed reasons fall back to a generic failure, never raw text.
        let failure = phase == .failed ? (try? values.decodeIfPresent(Failure.self, forKey: .failure)) : nil
        self.init(phase: phase,
                  category: try values.decodeIfPresent(Category.self, forKey: .category),
                  title: try values.decode(String.self, forKey: .title),
                  count: try values.decode(Int.self, forKey: .count),
                  date: try values.decode(Date.self, forKey: .date),
                  failure: failure)
    }

    private static func headline(_ title: String) -> String {
        guard title.utf8.count <= 4096 else { return "" }
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Reject likely credentials BEFORE truncation, so not even a key prefix is shared.
        let credential = #"(?i)(?<![a-z0-9])sk-|AIza[\w-]+|bearer |api[ _-]?key|密钥|(?:token|password|secret)\s*[:=：]|[a-z0-9_-]{24,}"#
        guard line.range(of: credential, options: .regularExpression) == nil else { return "" }
        let summary = String(line.prefix(32)).trimmingCharacters(in: .whitespaces)
        // A single grapheme cluster can contain arbitrarily many combining marks.
        return summary.utf8.count <= 256 ? summary : ""
    }

    static let empty = Self(phase: .idle, date: .distantPast)

    // Only in-flight work has a deadline. Keep the last outcome until replaced.
    var expiresAt: Date? {
        switch phase {
        case .starting: return date.addingTimeInterval(12)
        case .recording, .processing: return date.addingTimeInterval(120)
        case .idle, .setup, .result, .review, .failed: return nil
        }
    }

    func resolved(at now: Date) -> Self {
        guard phase != .idle else { return .empty }
        guard let expiresAt else { return self }
        guard date <= now else { return .empty } // Invalid start time after a clock change.
        return now < expiresAt ? self : Self(phase: .failed, date: expiresAt, failure: .timeout)
    }
}

nonisolated enum CaptureSnapshotStore {
    static let widgetKind = "Nianshi.QuickCapture"
    static let directKind = "Nianshi.DirectCapture"

    // The signed container is authoritative. Never fall back to private defaults or a guessed group.
    private static var sharedContainer: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "NianshiAppGroupID") as? String,
              group.hasPrefix("group."), group != "group.", !group.contains("$") else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    static func fileURL(in container: URL) -> URL {
        container.appending(path: "Library/Application Support/QuickCapture/snapshot-v1.json")
    }

    static var isAvailable: Bool { sharedContainer != nil }

    // The host must distinguish a real idle entry from a missing file. Otherwise
    // first launch with permissions granted never writes anything for the widget.
    static var storedSnapshot: CaptureSnapshot? {
        storedSnapshot(in: sharedContainer)
    }

    // Read a small, typed file from the group. Never treat group data as a command.
    private static func load<T: Decodable>(_ type: T.Type, from url: URL?) -> T? {
        guard let url, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 4097), data.count <= 4096 else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func auxiliary(_ name: String, in container: URL?) -> URL? {
        container.map { fileURL(in: $0).deletingLastPathComponent().appending(path: name) }
    }

    static func appearance(in container: URL? = sharedContainer) -> CaptureAppearance {
        load(CaptureAppearance.self, from: auxiliary("direct-style.json", in: container)) ?? CaptureAppearance()
    }

    static func saveAppearance(_ value: CaptureAppearance, in container: URL? = sharedContainer) -> Bool {
        save(value, to: auxiliary("direct-style.json", in: container))
    }

    // A real timeline request and a successful snapshot decode are different facts.
    // Previews never write these receipts. Keep the two kinds and misrouted taps separate.
    enum Signal: String { case direct, configurable, extensionTap }
    struct Receipt: Codable, Equatable {
        let date: Date
        let readSnapshot: Bool
    }

    static func receipt(_ signal: Signal, in container: URL? = sharedContainer) -> Receipt? {
        load(Receipt.self, from: auxiliary("widget-\(signal.rawValue)-v5.json", in: container))
    }

    static func report(_ signal: Signal, readSnapshot: Bool, in container: URL? = sharedContainer) {
        _ = save(Receipt(date: .now, readSnapshot: readSnapshot),
                 to: auxiliary("widget-\(signal.rawValue)-v5.json", in: container))
    }

    @discardableResult
    static func write(_ snapshot: CaptureSnapshot) -> Bool {
        write(snapshot, to: sharedContainer, at: .now)
    }

    static func read(from container: URL?, at now: Date) -> CaptureSnapshot {
        storedSnapshot(in: container)?.resolved(at: now) ?? .empty
    }

    static func storedSnapshot(in container: URL?) -> CaptureSnapshot? {
        load(CaptureSnapshot.self, from: container.map { fileURL(in: $0) })
    }

    static func write(_ snapshot: CaptureSnapshot, to container: URL?, at now: Date) -> Bool {
        save(snapshot.resolved(at: now), to: container.map { fileURL(in: $0) })
    }

    private static func save<T: Encodable>(_ value: T, to url: URL?) -> Bool {
        guard let url else { return false }
        do {
            let data = try JSONEncoder().encode(value)
            // Exclude our own directory before writing, so atomic file replacement
            // cannot lose the backup exclusion or affect other App Group data.
            var directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return true
        } catch {
            return false
        }
    }
}
