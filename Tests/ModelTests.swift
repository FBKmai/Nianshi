import XCTest
@testable import Nianshi

final class ModelTests: XCTestCase {
    func testTimeLabelsKeepLeadingZeros() throws {
        let day = Calendar.current.startOfDay(for: .now)
        for (h, m, label) in [(16, 0, "16:00"), (7, 5, "07:05"), (0, 0, "00:00")] {
            let date = try XCTUnwrap(Calendar.current.date(bySettingHour: h, minute: m, second: 0, of: day))
            XCTAssertTrue(Deadline.label(date, timed: true).hasSuffix(label))
        }
    }
    func testCountdownAndLate() {
        let now = Date(timeIntervalSince1970: 1700000000)
        XCTAssertEqual(Deadline.remaining(now.addingTimeInterval(3661), timed: true, now: now), "01:01:01")
        XCTAssertEqual(Deadline.remaining(now.addingTimeInterval(-180), timed: true, now: now), "已逾期 3 分钟")
        XCTAssertEqual(Deadline.remaining(now, timed: false, now: now), "今天截止")
        XCTAssertEqual(Deadline.remaining(now.addingTimeInterval(90000), timed: true, now: now), "还剩 1 天 1 小时")
    }
    func testDateOnlyEndsAtNextLocalMidnightOnDST() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let d = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        XCTAssertEqual(Deadline.at(d, timed: false, calendar: calendar).timeIntervalSince(d), 23 * 3600)
    }
    func testReview() {
        let now = Date()
        var p = Proposal(kind: .task, title: "归档", due: now.addingTimeInterval(-60), hasTime: true)
        XCTAssertTrue(p.requiresConfirmation(at: now))
        p.due = nil; p.hasTime = false
        XCTAssertFalse(p.requiresConfirmation(at: now))
        p.needsReview = true
        XCTAssertTrue(p.requiresConfirmation(at: now))
    }
    func testCompletionAndUndo() {
        let r = Record(Proposal(kind: .idea, title: "  做一本书  ", due: Date(), subtasks: ["排版"], tags: ["出版"]), link: true)
        XCTAssertTrue(r.matches("排版")); XCTAssertTrue(r.matches("出版"))
        XCTAssertEqual(r.title, "做一本书"); XCTAssertTrue(r.shouldLink)
        r.completedAt = Date(); XCTAssertFalse(r.shouldLink)
        r.completedAt = nil; XCTAssertTrue(r.shouldLink)
        r.deletedAt = Date(); XCTAssertFalse(r.shouldLink)
    }
}
