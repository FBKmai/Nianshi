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

    let phase: Phase
    let category: Category?
    let title: String
    let count: Int
    let date: Date

    init(phase: Phase, category: Category? = nil, title: String = "", count: Int = 0, date: Date = .now) {
        let hasSummary = phase == .result || phase == .review
        self.phase = phase
        self.category = hasSummary ? category : nil
        self.title = hasSummary ? Self.headline(title) : ""
        self.count = hasSummary ? min(99, max(0, count)) : 0
        self.date = date
    }

    private enum CodingKeys: String, CodingKey { case phase, category, title, count, date }

    // Reapply the same privacy and size limits to files written by an older build.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(phase: try values.decode(Phase.self, forKey: .phase),
                  category: try values.decodeIfPresent(Category.self, forKey: .category),
                  title: try values.decode(String.self, forKey: .title),
                  count: try values.decode(Int.self, forKey: .count),
                  date: try values.decode(Date.self, forKey: .date))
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
        return now < expiresAt ? self : Self(phase: .failed, date: expiresAt)
    }
}

nonisolated enum CaptureSnapshotStore {
    static let widgetKind = "Nianshi.QuickCapture"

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

    // Only the extension writes this empty receipt, after decoding a real timeline
    // (not a gallery preview). No content or assistant selection is logged.
    private static func receipt(in container: URL) -> URL {
        fileURL(in: container).deletingLastPathComponent().appending(path: "widget-read-v4")
    }

    static var lastWidgetRead: Date? {
        guard let container = sharedContainer else { return nil }
        return try? receipt(in: container).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    static func acknowledgeRead() {
        guard let container = sharedContainer else { return }
        try? Data().write(to: receipt(in: container), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @discardableResult
    static func write(_ snapshot: CaptureSnapshot) -> Bool {
        write(snapshot, to: sharedContainer, at: .now)
    }

    // Use a single open file across atomic replacements. A corrupt file must not
    // allocate unbounded memory or cause a reader to delete a newer writer's file.
    static func read(from container: URL?, at now: Date) -> CaptureSnapshot {
        storedSnapshot(in: container)?.resolved(at: now) ?? .empty
    }

    static func storedSnapshot(in container: URL?) -> CaptureSnapshot? {
        guard let container, let file = try? FileHandle(forReadingFrom: fileURL(in: container)) else { return nil }
        defer { try? file.close() }
        let limit = 4096
        guard let data = try? file.read(upToCount: limit + 1), data.count <= limit,
              let snapshot = try? JSONDecoder().decode(CaptureSnapshot.self, from: data)
        else { return nil }
        return snapshot
    }

    static func write(_ snapshot: CaptureSnapshot, to container: URL?, at now: Date) -> Bool {
        guard let container else { return false }
        let url = fileURL(in: container)
        do {
            let data = try JSONEncoder().encode(snapshot.resolved(at: now))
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
