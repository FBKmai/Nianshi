import AppIntents
import Foundation

nonisolated enum WidgetFeedTab: String, Codable, CaseIterable, AppEnum, Sendable {
    case todo, idea

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "列表分类"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .todo: "待办",
        .idea: "灵感"
    ]

    var label: String { self == .todo ? "待办" : "灵感" }
}

nonisolated struct WidgetFeedItem: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let kind: WidgetFeedTab
    let title: String
    let notePreview: String
    let due: Date?
    let hasTime: Bool
    let pinned: Bool
    let favorite: Bool
    let priority: Int
    let subtaskDone: Int
    let subtaskTotal: Int
    let hasCalendar: Bool
    let tags: [String]

    init(id: UUID, kind: WidgetFeedTab, title: String, notePreview: String = "",
         due: Date? = nil, hasTime: Bool = false, pinned: Bool = false, favorite: Bool = false,
         priority: Int = 0, subtaskDone: Int = 0, subtaskTotal: Int = 0,
         hasCalendar: Bool = false, tags: [String] = []) {
        self.id = id
        self.kind = kind
        self.title = CaptureSnapshot.sanitize(title, maxChars: 48, maxBytes: 256)
        self.notePreview = kind == .idea ? CaptureSnapshot.sanitize(notePreview, maxChars: 40, maxBytes: 256) : ""
        self.due = due
        self.hasTime = due != nil && hasTime
        self.pinned = pinned
        self.favorite = favorite
        self.priority = min(2, max(0, priority))
        let total = min(99, max(0, subtaskTotal))
        self.subtaskTotal = total
        self.subtaskDone = min(total, max(0, subtaskDone))
        self.hasCalendar = hasCalendar
        self.tags = Array(tags.prefix(16).compactMap { tag -> String? in
            let cleaned = CaptureSnapshot.sanitize(tag, maxChars: 16, maxBytes: 64)
            return cleaned.isEmpty ? nil : cleaned
        }.prefix(2))
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, title, notePreview, due, hasTime, pinned, favorite, priority, subtaskDone, subtaskTotal, hasCalendar, tags
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try values.decode(UUID.self, forKey: .id),
            kind: try values.decode(WidgetFeedTab.self, forKey: .kind),
            title: try values.decode(String.self, forKey: .title),
            notePreview: try values.decodeIfPresent(String.self, forKey: .notePreview) ?? "",
            due: try values.decodeIfPresent(Date.self, forKey: .due),
            hasTime: try values.decodeIfPresent(Bool.self, forKey: .hasTime) ?? false,
            pinned: try values.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
            favorite: try values.decodeIfPresent(Bool.self, forKey: .favorite) ?? false,
            priority: try values.decodeIfPresent(Int.self, forKey: .priority) ?? 0,
            subtaskDone: try values.decodeIfPresent(Int.self, forKey: .subtaskDone) ?? 0,
            subtaskTotal: try values.decodeIfPresent(Int.self, forKey: .subtaskTotal) ?? 0,
            hasCalendar: try values.decodeIfPresent(Bool.self, forKey: .hasCalendar) ?? false,
            tags: try values.decodeIfPresent([String].self, forKey: .tags) ?? []
        )
    }
}

nonisolated struct WidgetFeed: Codable, Equatable, Sendable {
    let tasks: [WidgetFeedItem]
    let ideas: [WidgetFeedItem]
    let openTaskCount: Int
    let overdueTaskCount: Int
    let openIdeaCount: Int
    let doneTodayCount: Int
    let totalTodayCount: Int
    let hidden: Bool
    let updatedAt: Date

    init(tasks: [WidgetFeedItem], ideas: [WidgetFeedItem],
         openTaskCount: Int, overdueTaskCount: Int, openIdeaCount: Int,
         doneTodayCount: Int, totalTodayCount: Int,
         hidden: Bool, updatedAt: Date = .now) {
        self.hidden = hidden
        if hidden {
            self.tasks = []
            self.ideas = []
        } else {
            self.tasks = Array(tasks.filter { !$0.title.isEmpty }.prefix(6))
            self.ideas = Array(ideas.filter { !$0.title.isEmpty }.prefix(6))
        }
        self.openTaskCount = min(999, max(0, openTaskCount))
        self.overdueTaskCount = min(999, max(0, overdueTaskCount))
        self.openIdeaCount = min(999, max(0, openIdeaCount))
        self.doneTodayCount = min(999, max(0, doneTodayCount))
        self.totalTodayCount = min(999, max(0, totalTodayCount))
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case tasks, ideas, openTaskCount, overdueTaskCount, openIdeaCount, doneTodayCount, totalTodayCount, hidden, updatedAt
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            tasks: try values.decodeIfPresent([WidgetFeedItem].self, forKey: .tasks) ?? [],
            ideas: try values.decodeIfPresent([WidgetFeedItem].self, forKey: .ideas) ?? [],
            openTaskCount: try values.decode(Int.self, forKey: .openTaskCount),
            overdueTaskCount: try values.decode(Int.self, forKey: .overdueTaskCount),
            openIdeaCount: try values.decode(Int.self, forKey: .openIdeaCount),
            doneTodayCount: try values.decode(Int.self, forKey: .doneTodayCount),
            totalTodayCount: try values.decode(Int.self, forKey: .totalTodayCount),
            hidden: try values.decode(Bool.self, forKey: .hidden),
            updatedAt: try values.decode(Date.self, forKey: .updatedAt)
        )
    }

    func hasSameContent(as other: Self) -> Bool {
        tasks == other.tasks
            && ideas == other.ideas
            && openTaskCount == other.openTaskCount
            && overdueTaskCount == other.overdueTaskCount
            && openIdeaCount == other.openIdeaCount
            && doneTodayCount == other.doneTodayCount
            && totalTodayCount == other.totalTodayCount
            && hidden == other.hidden
    }

    static let empty = Self(tasks: [], ideas: [], openTaskCount: 0, overdueTaskCount: 0,
                            openIdeaCount: 0, doneTodayCount: 0, totalTodayCount: 0,
                            hidden: false, updatedAt: .distantPast)
}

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

    static func sanitize(_ text: String, maxChars: Int, maxBytes: Int) -> String {
        guard text.utf8.count <= 4096 else { return "" }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Reject likely credentials BEFORE truncation, so not even a key prefix is shared.
        let credential = #"(?i)(?<![a-z0-9])sk-|AIza[\w-]+|bearer |api[ _-]?key|密钥|(?:token|password|secret)\s*[:=：]|[a-z0-9_-]{24,}"#
        guard line.range(of: credential, options: .regularExpression) == nil else { return "" }
        let summary = String(line.prefix(maxChars)).trimmingCharacters(in: .whitespaces)
        // A single grapheme cluster can contain arbitrarily many combining marks.
        return summary.utf8.count <= maxBytes ? summary : ""
    }

    private static func headline(_ title: String) -> String {
        sanitize(title, maxChars: 32, maxBytes: 256)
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
    private static func load<T: Decodable>(_ type: T.Type, from url: URL?, maxBytes: Int = 4096) -> T? {
        guard let url, let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: maxBytes + 1), data.count <= maxBytes else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    private static func auxiliary(_ name: String, in container: URL?) -> URL? {
        container.map { fileURL(in: $0).deletingLastPathComponent().appending(path: name) }
    }

    enum TabScope: String, Codable, Sendable { case direct, configurable }

    private struct StoredTab: Codable { let tab: WidgetFeedTab }

    static func feed(in container: URL? = sharedContainer) -> WidgetFeed {
        load(WidgetFeed.self, from: auxiliary("widget-feed-v1.json", in: container), maxBytes: 16384) ?? .empty
    }

    @discardableResult
    static func saveFeed(_ feed: WidgetFeed, in container: URL? = sharedContainer) -> Bool {
        save(feed, to: auxiliary("widget-feed-v1.json", in: container))
    }

    static func widgetTab(for scope: TabScope, in container: URL? = sharedContainer) -> WidgetFeedTab {
        load(StoredTab.self, from: auxiliary("widget-tab-\(scope.rawValue)-v1.json", in: container))?.tab ?? .todo
    }

    @discardableResult
    static func saveWidgetTab(_ tab: WidgetFeedTab, for scope: TabScope, in container: URL? = sharedContainer) -> Bool {
        save(StoredTab(tab: tab), to: auxiliary("widget-tab-\(scope.rawValue)-v1.json", in: container))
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
