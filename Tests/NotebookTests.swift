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

    @MainActor func testTrashIdeasOnlyMovesSelectedLiveIdeasAndCanRestoreAfterReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("journal.store")
        let old = Date(timeIntervalSince1970: 1234)
        let open = Proposal(kind: .idea, title: "Open idea", subtasks: ["Keep this"])
        let done = Proposal(kind: .idea, title: "Completed idea")
        let task = Proposal(kind: .task, title: "Task")
        let archived = Proposal(kind: .idea, title: "Archived idea")
        let deleted = Proposal(kind: .idea, title: "Previously deleted idea")
        let other = Proposal(kind: .idea, title: "Unselected idea")
        do {
            let book = try Notebook(databaseURL: file)
            XCTAssertTrue(book.insert([open, done, task, archived, deleted, other], source: "Original", links: [], checks: [[0]]))
            try XCTUnwrap(book.records.first { $0.id == done.id }).completedAt = old
            try XCTUnwrap(book.records.first { $0.id == archived.id }).archivedAt = old
            try XCTUnwrap(book.records.first { $0.id == deleted.id }).deletedAt = old
            XCTAssertTrue(book.persist())

            let protected: Set<UUID> = [task.id, archived.id, deleted.id, UUID()]
            XCTAssertFalse(book.trashIdeas([]))
            XCTAssertFalse(book.trashIdeas(protected))
            XCTAssertTrue(book.trashIdeas(protected.union([open.id, done.id])))
        }
        let reopened = try Notebook(databaseURL: file)
        let byID = Dictionary(uniqueKeysWithValues: reopened.records.map { ($0.id, $0) })
        let item = try XCTUnwrap(byID[open.id])
        XCTAssertEqual(Set(reopened.visible.map(\.id)), [task.id, other.id])
        let deletedAt = try XCTUnwrap(item.deletedAt)
        XCTAssertEqual(byID[done.id]?.deletedAt, deletedAt)
        XCTAssertEqual(byID[done.id]?.completedAt, old)
        XCTAssertNil(byID[archived.id]?.deletedAt)
        XCTAssertEqual(byID[archived.id]?.archivedAt, old)
        XCTAssertEqual(byID[deleted.id]?.deletedAt, old)
        reopened.restore(item)
        XCTAssertTrue(reopened.visible.contains { $0.id == open.id })
        XCTAssertEqual(item.original, "Original")
        XCTAssertEqual(item.checked, [0])
    }

    @MainActor func testTrashIdeasRollsBackTogetherAndOnlyPublishesAfterSave() async throws {
        enum SaveError: Error { case unavailable }
        var shouldFail = false
        var saveCount = 0
        let book = try Notebook(preview: true, saveChanges: { context in
            saveCount += 1
            if shouldFail { throw SaveError.unavailable }
            try context.save()
        })
        let first = Proposal(kind: .idea, title: "First idea")
        let second = Proposal(kind: .idea, title: "Second idea")
        XCTAssertTrue(book.insert([first, second], source: "", links: []))
        let a = try XCTUnwrap(book.visible.first { $0.id == first.id })
        let b = try XCTUnwrap(book.visible.first { $0.id == second.id })
        let batch = UUID()
        a.widgetBatch = batch; b.widgetBatch = batch
        a.calendarID = "existing-calendar-link"
        b.syncError = "Old calendar error"
        XCTAssertTrue(book.persist())
        var snapshots: [CaptureSnapshot] = []
        book.snapshotSink = { snapshots.append($0); return true }
        book.publishVoiceSnapshot()
        XCTAssertEqual(snapshots.last?.count, 2)

        let ids: Set<UUID> = [first.id, second.id]
        shouldFail = true
        saveCount = 0
        XCTAssertFalse(book.trashIdeas(ids))
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(Set(book.visible.map(\.id)), ids)
        XCTAssertFalse(a.pendingSync)
        XCTAssertNil(a.deletedAt)
        XCTAssertNil(b.deletedAt)
        XCTAssertEqual(b.syncError, "Old calendar error")
        XCTAssertNotNil(book.error)
        XCTAssertEqual(snapshots.count, 1)

        shouldFail = false
        saveCount = 0
        XCTAssertTrue(book.trashIdeas(ids))
        XCTAssertEqual(saveCount, 1)
        XCTAssertTrue(book.visible.isEmpty)
        XCTAssertTrue(a.pendingSync)
        XCTAssertEqual(a.calendarID, "existing-calendar-link")
        XCTAssertFalse(b.pendingSync)
        XCTAssertNil(b.syncError)
        XCTAssertEqual(snapshots.count, 2)
        XCTAssertEqual(snapshots.last, CaptureSnapshot.empty)
    }

    @MainActor func testVoiceBatchTrashSkipsBusyAndUnsubmittedMemos() async throws {
        let book = try Notebook(preview: true)
        let now = Date()
        XCTAssertTrue(book.updateDraft("Unrelated draft", reference: now))
        let raw = try XCTUnwrap(book.enqueueVoice("Unclassified", reference: now, problem: "Interrupted"))
        let review = try XCTUnwrap(book.enqueueVoice("Needs review", reference: now.addingTimeInterval(1), problem: "Review"))
        let suggestions = [Proposal(kind: .idea, title: "A suggestion", needsReview: true)]
        review.suggestionData = try JSONEncoder().encode(suggestions)
        let busy = try XCTUnwrap(book.enqueueVoice("Busy", reference: now.addingTimeInterval(-1), problem: "Retry"))
        let other = try XCTUnwrap(book.enqueueVoice("Not selected", reference: now.addingTimeInterval(-2), problem: "Retry"))
        let checkpoint = try XCTUnwrap(book.checkpointVoice("Unsubmitted", reference: now, previous: nil))
        let job = VoiceJob(started: now)
        book.voiceJobs[busy.id] = job
        var snapshots: [CaptureSnapshot] = []
        book.snapshotSink = { snapshots.append($0); return true }
        book.lastSnapshot = nil
        book.publishVoiceSnapshot()
        XCTAssertEqual(snapshots.last?.phase, .review)
        XCTAssertFalse(book.trashVoice([busy.id, checkpoint.id, UUID()]))
        XCTAssertTrue(book.trashVoice([busy.id, checkpoint.id, raw.id, review.id]))
        XCTAssertEqual(Set(book.voiceMemos.map(\.id)), [busy.id, other.id])
        XCTAssertEqual(Set(book.trashedVoiceMemos.map(\.id)), [raw.id, review.id])
        let originalDeletion = try XCTUnwrap(raw.deletedAt)
        XCTAssertEqual(review.deletedAt, originalDeletion)
        XCTAssertFalse(book.trashVoice([raw.id]))
        XCTAssertEqual(raw.deletedAt, originalDeletion)
        XCTAssertFalse(book.discardVoice(raw))
        XCTAssertFalse(book.saveVoice(review, edits: book.voiceEdits(suggestions)))
        XCTAssertTrue(book.records.isEmpty)
        XCTAssertNil(busy.deletedAt)
        XCTAssertNil(checkpoint.deletedAt)
        XCTAssertTrue(book.voiceJobs[busy.id] === job)
        XCTAssertEqual(snapshots.last?.phase, .processing)
        XCTAssertEqual(book.draft.text, "Unrelated draft")
        XCTAssertEqual(book.draft.reference, now)
    }

    @MainActor func testLegacyVoiceInboxMigratesAndTrashSurvivesReopen() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("journal.store")
        let reference = Date(timeIntervalSince1970: 1234)
        let suggestions = [Proposal(kind: .idea, title: "Keep this suggestion", needsReview: true)]
        let reviewID: UUID, discardedID: UUID
        do {
            let legacy = try ModelContainer(for: Record.self, Scratchpad.self, LegacyInboxModel.VoiceMemo.self,
                                            configurations: ModelConfiguration(url: file))
            let review = LegacyInboxModel.VoiceMemo(text: "Original voice", reference: reference)
            review.suggestionData = try JSONEncoder().encode(suggestions)
            review.problem = "Please review"
            let discarded = LegacyInboxModel.VoiceMemo(text: "Discard forever", reference: reference)
            reviewID = review.id; discardedID = discarded.id
            let draft = Scratchpad(); draft.text = "Separate draft"; draft.reference = reference
            legacy.mainContext.insert(review); legacy.mainContext.insert(discarded); legacy.mainContext.insert(draft)
            try legacy.mainContext.save()
        }
        do {
            let book = try Notebook(databaseURL: file)
            XCTAssertTrue(book.trashedVoiceMemos.isEmpty)
            XCTAssertEqual(Set(book.voiceMemos.map(\.id)), [reviewID, discardedID])
            XCTAssertTrue(book.voiceMemos.allSatisfy { $0.deletedAt == nil })
            XCTAssertTrue(book.trashVoice([reviewID]))
            let discarded = try XCTUnwrap(book.voiceMemos.first)
            XCTAssertEqual(discarded.id, discardedID)
            XCTAssertTrue(book.discardVoice(discarded))
        }
        do {
            let book = try Notebook(databaseURL: file)
            XCTAssertTrue(book.voiceMemos.isEmpty)
            XCTAssertEqual(book.voiceSnapshot(), .empty)
            XCTAssertEqual(book.trashedVoiceMemos.map(\.id), [reviewID])
            XCTAssertFalse(book.restoreVoice(discardedID))
            XCTAssertTrue(book.restoreVoice(reviewID))
            XCTAssertTrue(book.trashedVoiceMemos.isEmpty)
            XCTAssertEqual(book.voiceSnapshot().phase, .review)
            XCTAssertTrue(book.voiceJobs.isEmpty)
        }
        let reopened = try Notebook(databaseURL: file)
        let restored = try XCTUnwrap(reopened.voiceMemos.first)
        XCTAssertEqual(restored.id, reviewID)
        XCTAssertNil(restored.deletedAt)
        XCTAssertEqual(restored.text, "Original voice")
        XCTAssertEqual(restored.reference, reference)
        XCTAssertEqual(restored.problem, "Please review")
        XCTAssertEqual(restored.suggestions, suggestions)
        XCTAssertEqual(reopened.draft.text, "Separate draft")
        XCTAssertEqual(reopened.draft.reference, reference)
    }

    @MainActor func testVoiceBatchTrashAndRestoreRollBackOnSaveFailure() async throws {
        enum SaveError: Error { case unavailable }
        var shouldFail = false
        var saveCount = 0
        let book = try Notebook(preview: true, saveChanges: { context in
            saveCount += 1
            if shouldFail { throw SaveError.unavailable }
            try context.save()
        })
        let first = try XCTUnwrap(book.enqueueVoice("First", reference: Date(), problem: "Retry"))
        let second = try XCTUnwrap(book.enqueueVoice("Second", reference: Date(), problem: "Retry"))
        let ids: Set<UUID> = [first.id, second.id]
        var snapshots: [CaptureSnapshot] = []
        book.snapshotSink = { snapshots.append($0); return true }
        shouldFail = true
        saveCount = 0
        XCTAssertFalse(book.trashVoice(ids))
        XCTAssertEqual(saveCount, 1)
        XCTAssertEqual(Set(book.voiceMemos.map(\.id)), ids)
        XCTAssertTrue(book.trashedVoiceMemos.isEmpty)
        XCTAssertNil(first.deletedAt)
        XCTAssertNil(second.deletedAt)
        XCTAssertNotNil(book.error)
        XCTAssertTrue(snapshots.isEmpty)

        shouldFail = false
        saveCount = 0
        XCTAssertTrue(book.trashVoice(ids))
        XCTAssertEqual(saveCount, 1)
        let deletion = try XCTUnwrap(first.deletedAt)
        shouldFail = true
        XCTAssertFalse(book.restoreVoice(first.id))
        XCTAssertEqual(first.deletedAt, deletion)
        XCTAssertEqual(Set(book.trashedVoiceMemos.map(\.id)), ids)
        XCTAssertTrue(book.voiceMemos.isEmpty)
        XCTAssertEqual(snapshots, [CaptureSnapshot.empty])

        let firstID = first.id
        XCTAssertFalse(book.purgeVoice(firstID))
        XCTAssertEqual(Set(book.trashedVoiceMemos.map(\.id)), ids)
        shouldFail = false
        XCTAssertTrue(book.purgeVoice(firstID))
        XCTAssertFalse(book.restoreVoice(firstID))
        XCTAssertEqual(book.trashedVoiceMemos.map(\.id), [second.id])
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

// Original persisted VoiceMemo shape, before the optional trash timestamp.
private enum LegacyInboxModel {
    @Model final class VoiceMemo {
        @Attribute(.unique) var id: UUID
        var reference: Date
        var text: String
        var problem: String?
        var suggestionData: Data?

        init(text: String, reference: Date) {
            id = UUID(); self.text = text; self.reference = reference
        }
    }
}
