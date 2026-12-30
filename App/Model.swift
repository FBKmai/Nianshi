import Foundation
import SwiftData

enum EntryKind: String, Codable, CaseIterable, Sendable {
    case task, idea
    var label: String { self == .task ? "待办" : "灵感" }
    var symbol: String { self == .task ? "checkmark.circle" : "lightbulb" }
}

struct Proposal: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var kind: EntryKind
    var title: String
    var note: String = ""
    var due: Date? = nil
    var hasTime: Bool = false
    var reminderMinutes: Int? = nil
    var subtasks: [String] = []
    var tags: [String] = []
    var needsReview: Bool = false
    var priority: Int = 0
    var secondReminderMinutes: Int? = nil

    var cleanedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    func requiresConfirmation(at reference: Date) -> Bool {
        needsReview || cleanedTitle.isEmpty || (reminderMinutes != nil && due == nil) ||
        (due.map { Deadline.at($0, timed: hasTime) <= reference } ?? false)
    }
}

enum Deadline {
    static func at(_ date: Date, timed: Bool, calendar: Calendar = .current) -> Date {
        if timed { return date }
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: 1, to: start) ?? date
    }

    static func remaining(_ due: Date, timed: Bool, now: Date, calendar: Calendar = .current) -> String {
        let delta = at(due, timed: timed, calendar: calendar).timeIntervalSince(now)
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)).day ?? 0
        if delta <= 0 {
            if !timed || delta <= -86400 { return "已逾期 \(max(1, -days)) 天" }
            let minutes = Int(-delta / 60)
            if minutes == 0 { return "刚刚到期" }
            return minutes < 60 ? "已逾期 \(minutes) 分钟" : "已逾期 \(minutes / 60) 小时"
        }
        if !timed { return days == 0 ? "今天截止" : "还剩 \(days) 天" }
        if delta >= 86400 { return "还剩 \(Int(delta / 86400)) 天 \(Int(delta / 3600) % 24) 小时" }
        let seconds = Int(ceil(delta))
        return String(format: "%02d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
    }

    static func label(_ date: Date, timed: Bool, relative: Bool = true) -> String {
        let calendar = Calendar.current
        let day: String
        if relative && calendar.isDateInToday(date) { day = "今天" }
        else if relative && calendar.isDateInTomorrow(date) { day = "明天" }
        else { day = date.formatted(.dateTime.year(.defaultDigits).month(.defaultDigits).day().locale(Locale(identifier: "zh_CN"))) }
        guard timed else { return day }
        return day + String(format: " %02d:%02d", calendar.component(.hour, from: date), calendar.component(.minute, from: date))
    }
}

// A date without a clock is a civil day, not a fixed instant. Preserve its
// Gregorian label through time-zone changes, including travel across midnight.
enum CivilDay {
    static func key(_ date: Date, zone: TimeZone = .current) -> Int {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        return cal.component(.year, from: date) * 10000 + cal.component(.month, from: date) * 100 + cal.component(.day, from: date)
    }
    static func date(_ key: Int, zone: TimeZone = .current) -> Date? {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = zone
        let parts = DateComponents(year: key / 10000, month: key / 100 % 100, day: key % 100, hour: 12)
        return cal.date(from: parts).map { cal.startOfDay(for: $0) }
    }
}

@Model final class Record {
    @Attribute(.unique) var id: UUID
    var created: Date
    var rawKind: String
    var title: String
    var note: String
    var original: String
    private var instant: Date?
    private var dayKey: Int?
    var due: Date? {
        if !hasTime, let dayKey { return CivilDay.date(dayKey) ?? instant }
        return instant
    }
    var favorite: Bool = false
    var archivedAt: Date?
    var priority: Int = 0
    var secondReminderMinutes: Int?
    var sourceDate: Date?
    // Only recordings made from the Home Screen may appear in its snapshot.
    var widgetBatch: UUID?
    var widgetOrder: Int?
    var hasTime: Bool
    var reminderMinutes: Int?
    var tags: [String]
    var subtasks: [String]
    var checked: [Int]
    var completedAt: Date?
    var pinned: Bool
    var wantsCalendar: Bool
    var calendarID: String?
    var syncError: String?
    var pendingSync: Bool
    var deletedAt: Date?

    init(_ p: Proposal, source: String = "", link: Bool = false) {
        id = p.id; created = Date(); rawKind = p.kind.rawValue
        title = p.cleanedTitle; note = p.note; original = source
        instant = p.due; hasTime = p.due != nil && p.hasTime
        dayKey = p.hasTime ? nil : p.due.map { CivilDay.key($0) }
        priority = p.priority; secondReminderMinutes = p.secondReminderMinutes
        reminderMinutes = p.reminderMinutes; tags = p.tags; subtasks = p.subtasks
        checked = []; pinned = false; wantsCalendar = link && p.due != nil
        pendingSync = link && p.due != nil
    }

    var kind: EntryKind { EntryKind(rawValue: rawKind) ?? .task }
    var isDone: Bool { completedAt != nil }
    var deadline: Date? { due.map { Deadline.at($0, timed: hasTime) } }
    var shouldLink: Bool { wantsCalendar && due != nil && !isDone && deletedAt == nil && archivedAt == nil }
    var proposal: Proposal {
        Proposal(id: id, kind: kind, title: title, note: note, due: due, hasTime: hasTime,
                 reminderMinutes: reminderMinutes, subtasks: subtasks, tags: tags, priority: priority, secondReminderMinutes: secondReminderMinutes)
    }
    func apply(_ p: Proposal, link: Bool, checks: [Int]) {
        rawKind = p.kind.rawValue; title = p.cleanedTitle; note = p.note
        instant = p.due; hasTime = p.due != nil && p.hasTime
        dayKey = p.hasTime ? nil : p.due.map { CivilDay.key($0) }
        priority = p.priority; secondReminderMinutes = p.secondReminderMinutes
        wantsCalendar = link && due != nil
        reminderMinutes = p.reminderMinutes; tags = p.tags
        subtasks = p.subtasks; checked = checks.filter { p.subtasks.indices.contains($0) }
    }
    func matches(_ text: String) -> Bool {
        text.isEmpty || ([title, note, original] + tags + subtasks).contains { $0.localizedCaseInsensitiveContains(text) }
    }
}

@Model final class Scratchpad {
    var text: String
    var reference: Date
    init() { text = ""; reference = Date() }
}

/// Never append a new widget recording to an existing draft or send that draft
/// to a provider. Only the app has access to this inbox.
@Model final class VoiceMemo {
    @Attribute(.unique) var id: UUID
    var reference: Date
    var text: String
    var problem: String?
    var suggestionData: Data?
    // Optional for lightweight migration: existing voice memos stay in the inbox.
    var deletedAt: Date?

    init(text: String, reference: Date) {
        id = UUID(); self.text = text; self.reference = reference
    }

    var suggestions: [Proposal] {
        guard let suggestionData else { return [] }
        return (try? JSONDecoder().decode([Proposal].self, from: suggestionData)) ?? []
    }
}
