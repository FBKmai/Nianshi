import EventKit
import Foundation
import XCTest
@testable import Nianshi

final class CalendarTests: XCTestCase {
    @MainActor
    func testStartsOffAndPersistsSelectedModeAndReminder() async throws {
        let (sync, access, defaults) = fixture(authorization: .fullAccess)
        XCTAssertEqual(sync.mode, .off)
        XCTAssertFalse(sync.isEnabled)
        XCTAssertFalse(sync.canUpdate)
        XCTAssertNil(sync.defaultReminderMinutes)
        await expect(.disabled) {
            _ = try await sync.upsert(id: UUID(), eventID: nil, title: "关闭", due: Date(), hasTime: false, reminderMinutes: nil)
        }
        try await sync.setMode(.full)
        sync.defaultReminderMinutes = 0
        sync.defaultReminderMinutes = -1
        sync.defaultReminderMinutes = 525_601
        XCTAssertTrue(sync.isEnabled)
        XCTAssertTrue(sync.canUpdate)
        XCTAssertEqual(CalendarSync(access: access, defaults: defaults).mode, .full)
        XCTAssertEqual(CalendarSync(access: access, defaults: defaults).defaultReminderMinutes, 0)

        sync.defaultReminderMinutes = nil
        try await sync.setMode(.off)
        let relaunched = CalendarSync(access: access, defaults: defaults)
        XCTAssertEqual(relaunched.mode, .off)
        XCTAssertNil(relaunched.defaultReminderMinutes)
        XCTAssertTrue(access.requests.isEmpty)
        XCTAssertTrue(access.items.isEmpty)
    }

    @MainActor
    func testDeniedPermissionKeepsModeOffAndDoesNotRepromptFromUpsert() async {
        let (sync, access, _) = fixture(authorization: .notDetermined)
        access.nextAuthorization = .denied
        await expect(.permissionDenied) { try await sync.setMode(.full) }
        XCTAssertEqual(access.requests, [.full])
        XCTAssertEqual(sync.mode, .off)
        XCTAssertFalse(sync.isEnabled)
        await expect(.disabled) {
            _ = try await sync.upsert(id: UUID(), eventID: nil, title: "未授权", due: Date(), hasTime: true, reminderMinutes: nil)
        }
        XCTAssertEqual(access.requests, [.full])
        XCTAssertEqual(access.reads, 0)
    }

    @MainActor
    func testFailedFullUpgradeKeepsAddOnlyAndRevocationDisablesOperations() async throws {
        let (sync, access, _) = fixture(authorization: .notDetermined)
        access.nextAuthorization = .writeOnly
        try await sync.setMode(.addOnly)
        await expect(.fullAccessRequired) { try await sync.setMode(.full) }
        XCTAssertEqual(access.requests, [.addOnly, .full])
        XCTAssertEqual(sync.mode, .addOnly)
        XCTAssertTrue(sync.isEnabled)
        XCTAssertFalse(sync.canUpdate)

        access.authorization = .denied
        sync.refreshAuthorization()
        XCTAssertEqual(sync.authorizationWarning, .permissionDenied)
        XCTAssertFalse(sync.isEnabled)
        await expect(.permissionDenied) {
            _ = try await sync.upsert(id: UUID(), eventID: nil, title: "权限已撤销", due: Date(), hasTime: false, reminderMinutes: nil)
        }
        XCTAssertEqual(access.saveCount, 0)
        XCTAssertEqual(access.reads, 0)
    }

    @MainActor
    func testAddOnlyReceiptSuppressesRepeatAcrossInstancesAndDoesNotRead() async throws {
        let (sync, access, defaults) = fixture(authorization: .writeOnly)
        try await sync.setMode(.addOnly)
        let id = UUID()
        let due = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let receipt = try await sync.upsert(
            id: id, eventID: nil, title: "原始", due: due, hasTime: true,
            reminderMinutes: 15, secondReminderMinutes: 0
        )
        XCTAssertFalse(receipt.isEmpty)
        XCTAssertNil(try CalendarEventReceipt(receipt, for: id).identifiers)
        let relaunched = CalendarSync(access: access, defaults: defaults)
        let repeated = try await relaunched.upsert(
            id: id, eventID: receipt, title: "不能更新", due: due, hasTime: false,
            reminderMinutes: nil, secondReminderMinutes: 60
        )
        XCTAssertEqual(repeated, receipt)
        let original = try XCTUnwrap(access.items.values.first)
        XCTAssertEqual(original.title, "原始")
        XCTAssertEqual(original.alarms?.map(\.relativeOffset).sorted(), [-900, 0])
        XCTAssertEqual(access.saveCount, 1)
        await expect(.addOnlyCannotDelete) { try await relaunched.remove(id: id, eventID: receipt) }
        await expect(.invalidLink) {
            _ = try await relaunched.upsert(id: UUID(), eventID: receipt, title: "错绑", due: due, hasTime: true, reminderMinutes: nil)
        }
        access.authorization = .fullAccess
        relaunched.refreshAuthorization()
        XCTAssertFalse(relaunched.canUpdate)
        let repeatedWithFullPermission = try await relaunched.upsert(
            id: id, eventID: receipt, title: "仍为仅添加", due: due, hasTime: false,
            reminderMinutes: nil, secondReminderMinutes: 30
        )
        XCTAssertEqual(repeatedWithFullPermission, receipt)
        XCTAssertEqual(original.alarms?.map(\.relativeOffset).sorted(), [-900, 0])
        XCTAssertEqual(access.saveCount, 1)
        XCTAssertEqual(access.reads, 0)
        XCTAssertEqual(access.removed.count, 0)
    }

    @MainActor
    func testFullUpsertUpdatesExistingEventAndSetsOneOrNoAlarm() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let receipt = try await sync.upsert(id: id, eventID: nil, title: "有时分", due: due, hasTime: true, reminderMinutes: 0)
        let event = try XCTUnwrap(access.items.values.first)
        XCTAssertFalse(event.isAllDay)
        XCTAssertEqual(event.startDate, due)
        XCTAssertEqual(event.endDate, due.addingTimeInterval(30 * 60))
        XCTAssertEqual(event.alarms?.count, 1)
        XCTAssertEqual(event.alarms?.first?.relativeOffset, 0)

        let newDue = due.addingTimeInterval(7 * 24 * 60 * 60)
        let updated = try await sync.upsert(id: id, eventID: receipt, title: "改为全天", due: newDue, hasTime: false, reminderMinutes: 45)
        let day = try XCTUnwrap(Calendar.current.dateInterval(of: .day, for: newDue))
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(event.title, "改为全天")
        XCTAssertEqual(event.startDate, day.start)
        let end = try XCTUnwrap(event.endDate)
        XCTAssertEqual(end, day.end.addingTimeInterval(-1))
        XCTAssertTrue(Calendar.current.isDate(end, inSameDayAs: day.start))
        XCTAssertEqual(event.alarms?.count, 1)
        XCTAssertEqual(event.alarms?.first?.relativeOffset, -45 * 60)
        XCTAssertEqual(access.items.count, 1)

        let withoutAlarm = try await sync.upsert(id: id, eventID: updated, title: "无提醒", due: newDue, hasTime: false, reminderMinutes: nil)
        XCTAssertTrue(event.alarms?.isEmpty ?? true)
        try await sync.remove(id: id, eventID: withoutAlarm)
        XCTAssertEqual(access.removed.map(ObjectIdentifier.init), [ObjectIdentifier(event)])
        XCTAssertTrue(access.items.isEmpty)
    }

    @MainActor
    func testFullUpsertStoresTwoRemindersDeduplicatesAndReplacesExistingAlarms() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(
            id: id, eventID: nil, title: "两条提醒", due: due, hasTime: true,
            reminderMinutes: 0, secondReminderMinutes: 525_600
        )
        let event = try XCTUnwrap(access.items.values.first)
        XCTAssertEqual(event.alarms?.map(\.relativeOffset).sorted(), [-31_536_000, 0])

        let deduplicated = try await sync.upsert(
            id: id, eventID: receipt, title: "重复准时", due: due, hasTime: true,
            reminderMinutes: 0, secondReminderMinutes: 0
        )
        XCTAssertEqual(event.alarms?.map(\.relativeOffset), [0])

        let secondOnly = try await sync.upsert(
            id: id, eventID: deduplicated, title: "仅第二条提醒", due: due, hasTime: true,
            reminderMinutes: nil, secondReminderMinutes: 5
        )
        XCTAssertEqual(event.alarms?.map(\.relativeOffset), [-300])

        _ = try await sync.upsert(
            id: id, eventID: secondOnly, title: "无提醒", due: due, hasTime: true,
            reminderMinutes: nil, secondReminderMinutes: nil
        )
        XCTAssertTrue(event.alarms?.isEmpty ?? true)
        XCTAssertEqual(access.items.count, 1)
    }

    @MainActor
    func testBothReminderSlotsRejectOutOfRangeValuesBeforeReadingOrSaving() async throws {
        for mode in [CalendarSync.Mode.full, .addOnly] {
            let (sync, access, _) = fixture(authorization: mode == .full ? .fullAccess : .writeOnly)
            try await sync.setMode(mode)
            for minutes in [-1, 525_601] {
                await expect(.invalidReminder) {
                    _ = try await sync.upsert(
                        id: UUID(), eventID: nil, title: "第一条提醒无效", due: Date(), hasTime: true,
                        reminderMinutes: minutes, secondReminderMinutes: 0
                    )
                }
                await expect(.invalidReminder) {
                    _ = try await sync.upsert(
                        id: UUID(), eventID: nil, title: "第二条提醒无效", due: Date(), hasTime: false,
                        reminderMinutes: 0, secondReminderMinutes: minutes
                    )
                }
            }
            XCTAssertEqual(access.reads, 0)
            XCTAssertEqual(access.saveCount, 0)
        }
    }

    @MainActor
    func testDowngradedFullAccessDoesNotWriteUntilAddOnlyIsSelectedAndKeepsReceiptIdempotent() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(
            id: id, eventID: nil, title: "原始", due: due, hasTime: true,
            reminderMinutes: 15, secondReminderMinutes: 0
        )
        let readsBeforeDowngrade = access.reads
        access.authorization = .writeOnly
        sync.refreshAuthorization()
        XCTAssertFalse(sync.isEnabled)
        XCTAssertFalse(sync.canUpdate)
        await expect(.fullAccessRequired) {
            _ = try await sync.upsert(
                id: id, eventID: receipt, title: "不能更新", due: due, hasTime: true,
                reminderMinutes: 15, secondReminderMinutes: 30
            )
        }

        try await sync.setMode(.addOnly)
        let repeated = try await sync.upsert(
            id: id, eventID: receipt, title: "仍不能更新", due: due, hasTime: true,
            reminderMinutes: 15, secondReminderMinutes: 30
        )
        XCTAssertTrue(sync.isEnabled)
        XCTAssertFalse(sync.canUpdate)
        XCTAssertEqual(repeated, receipt)
        XCTAssertEqual(access.reads, readsBeforeDowngrade)
        XCTAssertEqual(access.saveCount, 1)
        XCTAssertEqual(access.items.values.first?.alarms?.map(\.relativeOffset).sorted(), [-900, 0])
    }

    @MainActor
    func testFullAccessDeduplicatesRetryWithoutReceiptButNotOtherTasks() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let first = try await sync.upsert(id: id, eventID: nil, title: "同名", due: due, hasTime: true, reminderMinutes: nil)
        let retry = try await sync.upsert(id: id, eventID: nil, title: "同名", due: due, hasTime: true, reminderMinutes: nil)
        XCTAssertEqual(first, retry)
        XCTAssertEqual(access.items.count, 1)
        _ = try await sync.upsert(id: UUID(), eventID: nil, title: "同名", due: due, hasTime: true, reminderMinutes: nil)
        XCTAssertEqual(access.items.count, 2)
    }

    @MainActor
    func testFullAccessCanRecoverAnAddOnlyReceiptWithoutCreatingAnotherEvent() async throws {
        let (sync, access, _) = fixture(authorization: .writeOnly)
        try await sync.setMode(.addOnly)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(
            id: id, eventID: nil, title: "最初", due: due, hasTime: false, reminderMinutes: 10
        )
        access.nextAuthorization = .fullAccess
        try await sync.setMode(.full)
        XCTAssertEqual(access.requests, [.full])
        let updated = try await sync.upsert(
            id: id, eventID: receipt, title: "升级后", due: due, hasTime: false,
            reminderMinutes: 0, secondReminderMinutes: 15
        )
        XCTAssertTrue(sync.canUpdate)
        XCTAssertEqual(access.items.count, 1)
        XCTAssertEqual(access.saveCount, 2)
        XCTAssertEqual(access.items.values.first?.title, "升级后")
        XCTAssertEqual(access.items.values.first?.alarms?.map(\.relativeOffset).sorted(), [-900, 0])
        XCTAssertNotNil(try CalendarEventReceipt(updated, for: id).identifiers?.event)
    }

    @MainActor
    func testStaleIdentifierRecoveredByExternalIdentifierEvenAfterDateMoves() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(id: id, eventID: nil, title: "待完成", due: due, hasTime: true, reminderMinutes: nil)
        let oldIdentifier = try XCTUnwrap(CalendarEventReceipt(receipt, for: id).identifiers?.event)
        let event = try XCTUnwrap(access.items.removeValue(forKey: oldIdentifier))
        event.startDate = due.addingTimeInterval(10 * 24 * 60 * 60)
        event.endDate = event.startDate.addingTimeInterval(30 * 60)
        access.items["moved-id"] = event
        try await sync.remove(id: id, eventID: receipt)
        XCTAssertEqual(access.removed.map(ObjectIdentifier.init), [ObjectIdentifier(event)])
        XCTAssertTrue(access.items.isEmpty)
    }

    @MainActor
    func testWrongIdentifierCannotUpdateOrDeleteAnUnrelatedEvent() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(id: id, eventID: nil, title: "同名", due: due, hasTime: true, reminderMinutes: nil)
        let identifier = try XCTUnwrap(CalendarEventReceipt(receipt, for: id).identifiers?.event)
        let unrelated = try access.makeEvent()
        unrelated.title = "同名"
        unrelated.startDate = due
        unrelated.endDate = due.addingTimeInterval(30 * 60)
        access.items[identifier] = unrelated
        await expect(.ownershipMismatch) { try await sync.remove(id: id, eventID: receipt) }
        await expect(.ownershipMismatch) {
            _ = try await sync.upsert(id: id, eventID: receipt, title: "不应改写", due: due, hasTime: true, reminderMinutes: nil)
        }
        await expect(.invalidLink) { try await sync.remove(id: UUID(), eventID: receipt) }
        XCTAssertEqual(unrelated.title, "同名")
        XCTAssertEqual(access.saveCount, 1)
        XCTAssertTrue(access.removed.isEmpty)
    }

    @MainActor
    func testMissingReceiptTargetDoesNotSilentlyCreateOrDeleteAnything() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(id: id, eventID: nil, title: "已被删除", due: due, hasTime: true, reminderMinutes: nil)
        access.items = [:]
        await expect(.eventNotFound) {
            _ = try await sync.upsert(id: id, eventID: receipt, title: "不应补建", due: due, hasTime: true, reminderMinutes: nil)
        }
        await expect(.eventNotFound) { try await sync.remove(id: id, eventID: receipt) }
        XCTAssertEqual(access.saveCount, 1)
        XCTAssertTrue(access.removed.isEmpty)
    }

    @MainActor
    func testAmbiguousRecoveryDoesNotDeleteEitherCandidate() async throws {
        let (sync, access, _) = fixture(authorization: .writeOnly)
        try await sync.setMode(.addOnly)
        let id = UUID()
        let due = Date()
        let receipt = try await sync.upsert(id: id, eventID: nil, title: "原事件", due: due, hasTime: true, reminderMinutes: nil)
        let original = try XCTUnwrap(access.items.values.first)
        let copy = try access.makeEvent()
        copy.url = original.url
        copy.startDate = original.startDate
        copy.endDate = original.endDate
        access.items["copy"] = copy
        access.authorization = .fullAccess
        try await sync.setMode(.full)
        await expect(.multipleMatches) { try await sync.remove(id: id, eventID: receipt) }
        XCTAssertEqual(access.items.count, 2)
        XCTAssertTrue(access.removed.isEmpty)
    }

    @MainActor
    func testMissingDefaultCalendarDoesNotSave() async throws {
        let (sync, access, _) = fixture(authorization: .fullAccess)
        try await sync.setMode(.full)
        let id = UUID()
        let due = Date()
        access.hasDefaultCalendar = false
        await expect(.noDefaultCalendar) {
            _ = try await sync.upsert(id: id, eventID: nil, title: "没有默认日历", due: due, hasTime: true, reminderMinutes: nil)
        }
        XCTAssertEqual(access.saveCount, 0)
    }

    @MainActor
    func testNewAllDayEventDoesNotSpillIntoTheNextYear() async throws {
        let (sync, access, _) = fixture(authorization: .writeOnly)
        try await sync.setMode(.addOnly)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let due = try XCTUnwrap(calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 31, hour: 23, minute: 59, second: 59
        )))
        let nextMidnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 1, day: 1)))

        _ = try await sync.upsert(
            id: UUID(), eventID: nil, title: "跨年边界", due: due, hasTime: false, reminderMinutes: nil
        )

        let event = try XCTUnwrap(access.items.values.first)
        let start = try XCTUnwrap(event.startDate)
        let end = try XCTUnwrap(event.endDate)
        XCTAssertTrue(event.isAllDay)
        XCTAssertEqual(start, calendar.startOfDay(for: due))
        XCTAssertEqual(end, nextMidnight.addingTimeInterval(-1))
        XCTAssertTrue(calendar.isDate(end, inSameDayAs: start))
        XCTAssertLessThan(end, nextMidnight)
    }

    func testAllDayStopsBeforeNextLocalMidnightAcrossDaylightSavingChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, day, hours) in [(3, 9, 23), (11, 2, 25)] {
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: month, day: day, hour: 12)))
            let interval = try CalendarEventTiming.interval(for: noon, hasTime: false, calendar: calendar)
            XCTAssertEqual(interval.start, calendar.startOfDay(for: noon))
            let nextMidnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2025, month: month, day: day + 1)))
            XCTAssertTrue(calendar.isDate(interval.end, inSameDayAs: noon))
            XCTAssertEqual(interval.end, nextMidnight.addingTimeInterval(-1))
            XCTAssertEqual(interval.duration, Double(hours * 60 * 60 - 1))
        }
    }

    @MainActor
    private func fixture(authorization: EKAuthorizationStatus) -> (CalendarSync, CalendarAccessStub, UserDefaults) {
        let suite = "Nianshi.CalendarTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let access = CalendarAccessStub(authorization: authorization)
        return (CalendarSync(access: access, defaults: defaults), access, defaults)
    }

    @MainActor
    private func expect(
        _ expected: CalendarSyncError, file: StaticString = #filePath, line: UInt = #line,
        _ operation: @MainActor () async throws -> Void
    ) async {
        do {
            try await operation()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? CalendarSyncError, expected, file: file, line: line)
        }
    }
}

@MainActor
private final class CalendarAccessStub: CalendarEventAccess {
    var authorization: EKAuthorizationStatus
    var nextAuthorization: EKAuthorizationStatus?
    var hasDefaultCalendar = true
    var requests: [CalendarSync.Mode] = []
    var items: [String: EKEvent] = [:]
    private var externalIdentifiers: [ObjectIdentifier: String] = [:]
    private let store = EKEventStore()
    var reads = 0
    var saveCount = 0
    var removed: [EKEvent] = []

    init(authorization: EKAuthorizationStatus) {
        self.authorization = authorization
    }

    func requestAccess(for mode: CalendarSync.Mode) async throws {
        requests.append(mode)
        if let nextAuthorization { authorization = nextAuthorization }
    }

    func makeEvent() throws -> EKEvent {
        guard hasDefaultCalendar else { throw CalendarSyncError.noDefaultCalendar }
        return EKEvent(eventStore: store)
    }

    func event(identifier: String) -> EKEvent? {
        reads += 1
        return items[identifier]
    }

    func events(externalIdentifier: String) -> [EKEvent] {
        reads += 1
        return items.values.filter { externalIdentifiers[ObjectIdentifier($0)] == externalIdentifier }
    }

    func events(from: Date, to: Date) -> [EKEvent] {
        reads += 1
        return items.values.filter {
            guard let start = $0.startDate, let end = $0.endDate else { return false }
            return start < to && end > from
        }
    }

    func save(_ event: EKEvent, readIdentifiers: Bool) throws -> CalendarEventIdentifiers? {
        saveCount += 1
        let identifier = items.first(where: { $0.value === event })?.key ?? "local-\(saveCount)"
        items[identifier] = event
        let identity = ObjectIdentifier(event)
        let external = externalIdentifiers[identity] ?? "external-\(saveCount)"
        externalIdentifiers[identity] = external
        return readIdentifiers ? .init(event: identifier, external: external) : nil
    }

    func remove(_ event: EKEvent) throws {
        removed.append(event)
        items = items.filter { $0.value !== event }
    }
}
