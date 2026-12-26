import EventKit
import XCTest
@testable import Nianshi

final class SystemCalendarTests: XCTestCase {
    // This test runs only in the CI simulator, with a clean, explicitly authorized
    // local calendar. Never put test events on a developer's physical device.
    @MainActor func testLocalCalendarLifecycle() async throws {
        #if targetEnvironment(simulator)
        guard ProcessInfo.processInfo.environment["SIMULATOR_DEVICE_NAME"]?.contains("Duo") == true,
              EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
            throw XCTSkip("No fully authorized Duo simulator calendar")
        }
        let system = EKEventStore()
        guard let calendar = system.defaultCalendarForNewEvents, calendar.allowsContentModifications,
              calendar.source.sourceType == .local else { throw XCTSkip("No writable local simulator calendar") }
        let sync = CalendarSync()
        let previous = sync.mode
        try await sync.setMode(.full)
        let id = UUID(), marker = "Nianshi QA \(id.uuidString)"
        let date = Date(timeIntervalSince1970: 1924992000)
        let day = Calendar.current.startOfDay(for: date)
        func matching() -> [EKEvent] {
            system.reset()
            let query = system.predicateForEvents(withStart: day.addingTimeInterval(-86400), end: day.addingTimeInterval(3 * 86400), calendars: nil)
            return system.events(matching: query).filter { $0.title == marker }
        }
        defer { for item in matching() { try? system.remove(item, span: .thisEvent) } }
        let receipt = try await sync.upsert(id: id, eventID: nil, title: marker, due: date, hasTime: true, reminderMinutes: 30)
        let event = try XCTUnwrap(matching().first)
        XCTAssertEqual(event.alarms?.first?.relativeOffset, -1800)
        let next = day.addingTimeInterval(36 * 3600)
        let updated = try await sync.upsert(id: id, eventID: receipt, title: marker, due: next, hasTime: false, reminderMinutes: nil)
        let results = matching(); XCTAssertEqual(results.count, 1)
        let updatedEvent = try XCTUnwrap(results.first)
        XCTAssertTrue(updatedEvent.isAllDay)
        XCTAssertTrue(Calendar.current.isDate(updatedEvent.startDate, inSameDayAs: next))
        XCTAssertTrue(Calendar.current.isDate(updatedEvent.endDate.addingTimeInterval(-1), inSameDayAs: next))
        try await sync.remove(id: id, eventID: updated)
        XCTAssertTrue(matching().isEmpty)
        try await sync.setMode(previous)
        #else
        throw XCTSkip("Simulator only")
        #endif
    }
}
