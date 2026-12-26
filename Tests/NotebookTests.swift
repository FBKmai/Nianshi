import XCTest
import SwiftData
@testable import Nianshi

final class NotebookTests: XCTestCase {
    // A sanitized reply captured during a real provider call. No endpoint,
    // headers, credentials or account metadata are part of the fixture.
    private struct Fixture: Decodable {
        let input: String
        let timestamp: String
        let zone: String
        let response: [Item]
        struct Item: Codable {
            var kind: String; var title: String; var note: String
            var dueDate: String?; var dueTime: String?; var reminderMinutes: Int?
            var needsReview: Bool
        }
    }

    @MainActor func testUserScenarioRoundTripAndIdempotentCommit() async throws {
        let bundle = Bundle(for: NotebookTests.self)
        let url = try XCTUnwrap(bundle.url(forResource: "Scenario", withExtension: "json"))
        let raw = try Data(contentsOf: url)
        let fixture = try JSONDecoder().decode(Fixture.self, from: raw)
        let zone = try XCTUnwrap(TimeZone(identifier: fixture.zone))
        let reference = try XCTUnwrap(ISO8601DateFormatter().date(from: fixture.timestamp))
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
        let reply = try JSONSerialization.data(withJSONObject: ["proposals": try XCTUnwrap(object["response"])])
        let parsed = try AIProposalDecoder.decode(String(decoding: reply, as: UTF8.self), timeZone: zone)
        XCTAssertEqual(parsed.map(\.kind), [.task, .idea, .task])
        XCTAssertTrue(parsed.allSatisfy { !$0.needsReview })
        let due = try XCTUnwrap(parsed[0].due)
        XCTAssertTrue(parsed[0].hasTime)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: reference))
        XCTAssertTrue(calendar.isDate(due, inSameDayAs: tomorrow))
        XCTAssertEqual(calendar.component(.hour, from: due), 16)
        XCTAssertEqual(calendar.component(.minute, from: due), 0)
        XCTAssertEqual(parsed[0].reminderMinutes, 30)
        let alarm = due.addingTimeInterval(-Double(try XCTUnwrap(parsed[0].reminderMinutes)) * 60)
        XCTAssertEqual(calendar.component(.hour, from: alarm), 15)
        XCTAssertEqual(calendar.component(.minute, from: alarm), 30)
        XCTAssertNil(parsed[1].due); XCTAssertTrue(parsed[1].title.contains("猫"))
        let friday = try XCTUnwrap(parsed[2].due)
        XCTAssertFalse(parsed[2].hasTime); XCTAssertEqual(CivilDay.key(friday, zone: zone), 20270101)
        XCTAssertEqual(calendar.component(.weekday, from: friday), 6)
        // Replay as if the phone had received the response in the test device's local zone.
        let local = try AIProposalDecoder.decode(String(decoding: reply, as: UTF8.self), timeZone: .current)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("journal.store")
        do {
            let first = try Notebook(databaseURL: file)
            first.updateDraft(fixture.input, reference: reference)
            XCTAssertTrue(first.insert(local, source: fixture.input, links: [], clearDraft: true, allowUndo: true))
            XCTAssertFalse(first.insert(local, source: fixture.input, links: [], clearDraft: true))
            XCTAssertEqual(first.visible.count, 3); XCTAssertTrue(first.draft.text.isEmpty)
            first.toggle(try XCTUnwrap(first.records.first { $0.id == local[0].id }))
            first.updateDraft("断网时还没发出的原文", reference: reference)
        }
        let reopened = try Notebook(databaseURL: file)
        XCTAssertEqual(reopened.draft.text, "断网时还没发出的原文")
        XCTAssertEqual(reopened.draft.reference, reference)
        XCTAssertEqual(reopened.visible.count, 3)
        XCTAssertTrue(reopened.visible.first { $0.id == local[0].id }?.isDone == true)
        XCTAssertTrue(reopened.visible.allSatisfy { $0.original == fixture.input })
        let civil = try XCTUnwrap(reopened.visible.first { $0.id == local[2].id }?.due)
        XCTAssertEqual(CivilDay.key(civil), 20270101)
    }

    @MainActor func testBatchUndoRestoresSourceAndDoesNotOverwriteNewDraft() async throws {
        let book = try Notebook(preview: true)
        let p = Proposal(kind: .task, title: "寄快递")
        book.updateDraft("原话")
        XCTAssertFalse(book.insert([p], source: "另一段话", links: [], clearDraft: true))
        XCTAssertTrue(book.insert([p], source: "原话", links: [], clearDraft: true, allowUndo: true))
        book.undoBatch(); XCTAssertEqual(book.visible.count, 0); XCTAssertEqual(book.draft.text, "原话")
        let next = Proposal(kind: .idea, title: "做个收纳盒")
        XCTAssertTrue(book.insert([next], source: "原话", links: [], clearDraft: true, allowUndo: true))
        book.updateDraft("第二份草稿"); book.undoBatch(); XCTAssertEqual(book.draft.text, "第二份草稿")
        XCTAssertTrue(book.visible.isEmpty)
    }

    @MainActor func testOverdueNeverDisappearsAndChecklistSurvivesLifecycle() async throws {
        let book = try Notebook(preview: true)
        let proposal = Proposal(kind: .idea, title: "归集资料", due: Date().addingTimeInterval(-86400), subtasks: ["", "收集", "校对"])
        let edit = EditBuffer(value: proposal, checked: [1], link: false)
        XCTAssertEqual(edit.savedChecks, [0])
        XCTAssertTrue(book.insert([edit.prepared], source: "", links: [], checks: [edit.savedChecks]))
        let item = try XCTUnwrap(book.visible.first)
        XCTAssertLessThan(try XCTUnwrap(item.deadline), Date()); XCTAssertFalse(item.isDone)
        book.convert(item); XCTAssertEqual(item.kind, .task)
        book.postpone(item, days: 1); XCTAssertTrue(Calendar.current.isDateInTomorrow(try XCTUnwrap(item.due)))
        book.archive(item); XCTAssertTrue(book.visible.isEmpty)
        book.archive(item); book.trash(item); XCTAssertTrue(book.visible.isEmpty)
        book.restore(item); XCTAssertEqual(book.visible.first?.checked, [0])
        XCTAssertEqual(item.subtasks, ["收集", "校对"])
    }

    func testCivilDayDoesNotChangeAcrossPacific() throws {
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let la = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let label = 20270101
        let date = try XCTUnwrap(CivilDay.date(label, zone: shanghai))
        let relocated = try XCTUnwrap(CivilDay.date(CivilDay.key(date, zone: shanghai), zone: la))
        XCTAssertEqual(CivilDay.key(relocated, zone: la), label)
        XCTAssertNotEqual(relocated, date)
    }
}
