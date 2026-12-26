import Combine
import EventKit
import Foundation
import UIKit

/// The caller owns the association between a task ID and the returned opaque receipt.
@MainActor
final class CalendarSync: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case off, addOnly, full

        var id: Self { self }
    }

    @Published private(set) var mode: Mode
    @Published private(set) var isRequestingAccess = false
    @Published private var lastAuthorization: EKAuthorizationStatus
    @Published private var reminderPreference: Int?

    private let access: any CalendarEventAccess
    private let defaults: UserDefaults
    private var activationObserver: AnyCancellable?

    private static let modeKey = "nianshi.calendar.mode"
    private static let reminderKey = "nianshi.calendar.defaultReminderMinutes"
    private static let reminderMinutesRange = 0...525_600

    convenience init() {
        self.init(access: EventKitCalendarAccess(), defaults: .standard)
    }

    init(access: any CalendarEventAccess, defaults: UserDefaults) {
        self.access = access
        self.defaults = defaults
        mode = defaults.string(forKey: Self.modeKey).flatMap(Mode.init(rawValue:)) ?? .off
        reminderPreference = (defaults.object(forKey: Self.reminderKey) as? Int).flatMap {
            Self.reminderMinutesRange.contains($0) ? $0 : nil
        }
        lastAuthorization = access.authorization
        activationObserver = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in self?.refreshAuthorization() }
            }
    }

    /// Whether this app's selected mode can actually write with the current system authorization.
    var isEnabled: Bool { mode != .off && accessProblem(for: mode) == nil }
    var canUpdate: Bool { mode == .full && isEnabled }

    /// nil means no default alert; 0 means an alert at the event's start. Out-of-range values are ignored.
    var defaultReminderMinutes: Int? {
        get { reminderPreference }
        set {
            if let newValue, !Self.reminderMinutesRange.contains(newValue) { return }
            guard reminderPreference != newValue else { return }
            reminderPreference = newValue
            if let newValue {
                defaults.set(newValue, forKey: Self.reminderKey)
            } else {
                defaults.removeObject(forKey: Self.reminderKey)
            }
        }
    }

    var authorization: EKAuthorizationStatus { access.authorization }
    var authorizationWarning: CalendarSyncError? { accessProblem(for: mode) }

    func refreshAuthorization() {
        let status = authorization
        if lastAuthorization != status { lastAuthorization = status }
    }

    /// Permission prompts occur only in response to an explicit choice in settings.
    func setMode(_ newMode: Mode) async throws {
        guard !isRequestingAccess else { throw CalendarSyncError.requestInProgress }
        defer { refreshAuthorization() }
        if let problem = accessProblem(for: newMode) {
            guard authorization == .notDetermined || (authorization == .writeOnly && newMode == .full) else {
                throw problem
            }
            isRequestingAccess = true
            defer { isRequestingAccess = false }
            do {
                try await access.requestAccess(for: newMode)
            } catch {
                if authorization != .notDetermined, let problem = accessProblem(for: newMode) { throw problem }
                throw CalendarSyncError.requestFailed
            }
            if let problem = accessProblem(for: newMode) { throw problem }
        }
        if mode != newMode {
            mode = newMode
            defaults.set(newMode.rawValue, forKey: Self.modeKey)
        }
    }

    /// Persist the result after every successful upsert. In add-only mode a matching receipt
    /// makes this call a no-op: existing events cannot be read or changed in that mode.
    /// A non-nil receipt that cannot be verified in full mode never causes a replacement insert.
    /// On writes, each nil reminder is omitted, 0 fires at the start, and equal offsets are merged.
    func upsert(
        id: UUID, eventID: String?, title: String, due: Date, hasTime: Bool,
        reminderMinutes: Int?, secondReminderMinutes: Int? = nil
    ) async throws -> String {
        try requireAccess()
        let receipt = try eventID.map { try CalendarEventReceipt($0, for: id) }
        if mode == .addOnly, let receipt { return receipt.encoded }
        let minutes = [reminderMinutes, secondReminderMinutes].compactMap { $0 }
        guard minutes.allSatisfy(Self.reminderMinutesRange.contains) else { throw CalendarSyncError.invalidReminder }

        let calendar = Calendar.current
        let interval = try CalendarEventTiming.interval(for: due, hasTime: hasTime, calendar: calendar)
        let marker = Self.marker(for: id)
        let event: EKEvent
        if mode == .full, let receipt {
            event = try resolve(receipt, marker: marker)
        } else if mode == .full, let existing = try find(near: interval.start, marker: marker) {
            // Recover a just-created event when the caller has not yet persisted its receipt.
            event = existing
        } else {
            event = try access.makeEvent()
        }

        event.title = title
        event.isAllDay = !hasTime
        event.timeZone = hasTime ? calendar.timeZone : nil
        event.startDate = interval.start
        event.endDate = interval.end
        event.url = marker
        var seenMinutes = Set<Int>()
        let alarms = minutes.filter { seenMinutes.insert($0).inserted }.map { EKAlarm(relativeOffset: -Double($0) * 60) }
        event.alarms = alarms.isEmpty ? nil : alarms

        let identifiers: CalendarEventIdentifiers?
        do {
            identifiers = try access.save(event, readIdentifiers: mode == .full)
        } catch let error as CalendarSyncError {
            throw error
        } catch {
            throw accessProblem(for: mode) ?? .saveFailed
        }
        return CalendarEventReceipt(id: id, start: interval.start, identifiers: identifiers).encoded
    }

    /// Removes only a verified event for the supplied task. A missing/stale receipt is reported
    /// rather than deleting a title/date match or silently declaring success.
    func remove(id: UUID, eventID: String) async throws {
        try requireAccess()
        guard mode == .full else { throw CalendarSyncError.addOnlyCannotDelete }
        let receipt = try CalendarEventReceipt(eventID, for: id)
        let event = try resolve(receipt, marker: Self.marker(for: id))
        do {
            try access.remove(event)
        } catch let error as CalendarSyncError {
            throw error
        } catch {
            throw accessProblem(for: mode) ?? .removeFailed
        }
    }

    private func requireAccess() throws {
        refreshAuthorization()
        guard mode != .off else { throw CalendarSyncError.disabled }
        if let problem = accessProblem(for: mode) { throw problem }
    }

    private func accessProblem(for mode: Mode) -> CalendarSyncError? {
        guard mode != .off else { return nil }
        switch authorization {
        case .fullAccess: return nil
        case .writeOnly: return mode == .addOnly ? nil : .fullAccessRequired
        case .notDetermined: return .permissionRequired
        case .restricted: return .permissionRestricted
        case .denied: return .permissionDenied
        default: return .permissionUnavailable
        }
    }

    private func resolve(_ receipt: CalendarEventReceipt, marker: URL) throws -> EKEvent {
        if let identifier = receipt.identifiers?.event,
           let event = access.event(identifier: identifier) {
            // Never trust an EventKit identifier alone, even if it came from our receipt.
            guard Self.isOwned(event, marker: marker) else { throw CalendarSyncError.ownershipMismatch }
            return try requireSingleEvent(event)
        }
        if let identifier = receipt.identifiers?.external,
           let event = try uniqueOwned(access.events(externalIdentifier: identifier), marker: marker) {
            return event
        }
        if let event = try find(near: receipt.start, marker: marker) { return event }
        throw CalendarSyncError.eventNotFound
    }

    private func find(near date: Date, marker: URL) throws -> EKEvent? {
        let padding: TimeInterval = 2 * 24 * 60 * 60
        let start = date.addingTimeInterval(-padding)
        let end = date.addingTimeInterval(padding)
        guard start < date, end > date else { throw CalendarSyncError.invalidDate }
        return try uniqueOwned(access.events(from: start, to: end), marker: marker)
    }

    private func uniqueOwned(_ events: [EKEvent], marker: URL) throws -> EKEvent? {
        let matching = events.filter { Self.isOwned($0, marker: marker) }
        guard matching.count <= 1 else { throw CalendarSyncError.multipleMatches }
        guard let event = matching.first else { return nil }
        return try requireSingleEvent(event)
    }

    private func requireSingleEvent(_ event: EKEvent) throws -> EKEvent {
        guard !event.hasRecurrenceRules, !event.isDetached else { throw CalendarSyncError.recurringEvent }
        return event
    }

    private static func marker(for id: UUID) -> URL {
        URL(string: "nianshi-calendar://event/\(id.uuidString.lowercased())")!
    }

    private static func isOwned(_ event: EKEvent, marker: URL) -> Bool {
        event.url?.absoluteString == marker.absoluteString
    }
}

struct CalendarEventTiming {
    static func interval(for due: Date, hasTime: Bool, calendar: Calendar) throws -> DateInterval {
        guard due.timeIntervalSinceReferenceDate.isFinite else { throw CalendarSyncError.invalidDate }
        if hasTime {
            let end = due.addingTimeInterval(30 * 60)
            guard end.timeIntervalSinceReferenceDate.isFinite, end > due else { throw CalendarSyncError.invalidDate }
            return DateInterval(start: due, end: end)
        }
        guard let day = calendar.dateInterval(of: .day, for: due), day.duration >= 1, day.contains(due) else {
            throw CalendarSyncError.invalidDate
        }
        // EventKit includes the day containing an all-day endDate. Passing the next
        // midnight would include that entire day, so use the last second of this day.
        return DateInterval(start: day.start, end: day.end.addingTimeInterval(-1))
    }
}

struct CalendarEventIdentifiers {
    let event: String?
    let external: String?
}

/// Receipts use a versioned, delimiter-safe format; write-only receipts omit both identifiers.
/// The date lets full access recover links after an ID changes or from an earlier add-only save.
struct CalendarEventReceipt {
    let id: UUID
    let start: Date
    let identifiers: CalendarEventIdentifiers?

    init(id: UUID, start: Date, identifiers: CalendarEventIdentifiers?) {
        self.id = id
        self.start = start
        self.identifiers = identifiers
    }

    init(_ encoded: String, for id: UUID) throws {
        let fields = encoded.split(separator: "|", omittingEmptySubsequences: false)
        guard fields.count == 5, fields[0] == "nianshi-calendar-v1",
              UUID(uuidString: String(fields[1])) == id,
              let value = Double(fields[2]), value.isFinite else {
            throw CalendarSyncError.invalidLink
        }
        let event = try Self.decode(fields[3])
        let external = try Self.decode(fields[4])
        self.init(
            id: id,
            start: Date(timeIntervalSinceReferenceDate: value),
            identifiers: event == nil && external == nil ? nil : .init(event: event, external: external)
        )
    }

    var encoded: String {
        ["nianshi-calendar-v1", id.uuidString, String(start.timeIntervalSinceReferenceDate),
         Self.encode(identifiers?.event), Self.encode(identifiers?.external)].joined(separator: "|")
    }

    private static func encode(_ text: String?) -> String {
        text.map { Data($0.utf8).base64EncodedString() } ?? ""
    }

    private static func decode(_ text: Substring) throws -> String? {
        guard !text.isEmpty else { return nil }
        guard let data = Data(base64Encoded: String(text)), let string = String(data: data, encoding: .utf8),
              !string.isEmpty else { throw CalendarSyncError.invalidLink }
        return string
    }
}

/// The EventKit boundary keeps permission changes and store failures testable without prompts.
@MainActor
protocol CalendarEventAccess: AnyObject {
    var authorization: EKAuthorizationStatus { get }
    func requestAccess(for mode: CalendarSync.Mode) async throws
    func makeEvent() throws -> EKEvent
    func event(identifier: String) -> EKEvent?
    func events(externalIdentifier: String) -> [EKEvent]
    func events(from: Date, to: Date) -> [EKEvent]
    func save(_ event: EKEvent, readIdentifiers: Bool) throws -> CalendarEventIdentifiers?
    func remove(_ event: EKEvent) throws
}

@MainActor
private final class EventKitCalendarAccess: CalendarEventAccess {
    // Instantiate on first use; do not query event data before full authorization.
    private lazy var store = EKEventStore()

    var authorization: EKAuthorizationStatus { EKEventStore.authorizationStatus(for: .event) }

    func requestAccess(for mode: CalendarSync.Mode) async throws {
        switch mode {
        case .off: break
        case .addOnly: _ = try await store.requestWriteOnlyAccessToEvents()
        case .full: _ = try await store.requestFullAccessToEvents()
        }
    }

    func makeEvent() throws -> EKEvent {
        guard let calendar = store.defaultCalendarForNewEvents else { throw CalendarSyncError.noDefaultCalendar }
        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        return event
    }

    func event(identifier: String) -> EKEvent? { store.event(withIdentifier: identifier) }

    func events(externalIdentifier: String) -> [EKEvent] {
        store.calendarItems(withExternalIdentifier: externalIdentifier).compactMap { $0 as? EKEvent }
    }

    func events(from: Date, to: Date) -> [EKEvent] {
        store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
    }

    func save(_ event: EKEvent, readIdentifiers: Bool) throws -> CalendarEventIdentifiers? {
        // Under write-only access the default calendar is virtual; let EventKit validate the save.
        if readIdentifiers, event.calendar?.allowsContentModifications != true {
            throw CalendarSyncError.calendarReadOnly
        }
        try store.save(event, span: .thisEvent, commit: true)
        guard readIdentifiers else { return nil }
        return CalendarEventIdentifiers(event: event.eventIdentifier, external: event.calendarItemExternalIdentifier)
    }

    func remove(_ event: EKEvent) throws {
        guard event.calendar?.allowsContentModifications == true else { throw CalendarSyncError.calendarReadOnly }
        try store.remove(event, span: .thisEvent, commit: true)
    }
}

enum CalendarSyncError: LocalizedError, Equatable {
    case disabled, permissionRequired, permissionDenied, permissionRestricted, permissionUnavailable
    case fullAccessRequired, requestInProgress, requestFailed, noDefaultCalendar, calendarReadOnly
    case invalidReminder, invalidDate, invalidLink, ownershipMismatch, eventNotFound, multipleMatches
    case recurringEvent, addOnlyCannotDelete, saveFailed, removeFailed

    var errorDescription: String? {
        switch self {
        case .disabled: return "念时的日历联动已关闭。"
        case .permissionRequired: return "尚未授权日历。请在日历同步设置中选择联动方式。"
        case .permissionDenied: return "日历权限已被拒绝。请在系统设置中允许念时访问日历。"
        case .permissionRestricted: return "系统限制了日历访问，念时无法请求该权限。"
        case .permissionUnavailable: return "当前日历权限不可用，请检查念时的系统设置。"
        case .fullAccessRequired: return "当前只有添加权限。要更新或删除事件，请允许完全访问，或选择「仅添加」。"
        case .requestInProgress: return "正在请求日历权限，请稍候。"
        case .requestFailed: return "无法请求日历权限，请稍后重试或检查系统设置。"
        case .noDefaultCalendar: return "找不到系统默认日历，请先在系统中设置可写的默认日历。"
        case .calendarReadOnly: return "该日历不可写，念时无法修改其中的事件。"
        case .invalidReminder: return "每条提醒的提前分钟数必须在 0 至 525600 之间。"
        case .invalidDate: return "事件日期无效，无法写入日历。"
        case .invalidLink: return "日历关联已失效，或不属于这条念时条目。未修改系统日历。"
        case .ownershipMismatch: return "无法确认该日历事件由这条念时条目创建。未修改系统日历。"
        case .eventNotFound: return "找不到原日历事件，可能已被移走或删除。未修改系统日历。"
        case .multipleMatches: return "找到多个关联事件，无法安全确定要修改哪一个。未修改系统日历。"
        case .recurringEvent: return "该事件已成为重复事件，念时不会自动修改或删除它。"
        case .addOnlyCannotDelete: return "「仅添加」无法删除已添加的事件。请在系统日历中手动删除。"
        case .saveFailed: return "无法保存日历事件，请检查日历权限和可写状态后重试。"
        case .removeFailed: return "无法删除日历事件，请检查日历权限和可写状态后重试。"
        }
    }
}
