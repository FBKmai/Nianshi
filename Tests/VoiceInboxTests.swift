import SwiftData
import XCTest
@testable import Nianshi

final class VoiceInboxTests: XCTestCase {
    @MainActor private func book() throws -> Notebook {
        let store = try Notebook(preview: true)
        store.reviewEveryVoice = { false }
        return store
    }

    @MainActor func testWidgetFallbackRouteDoesNotAcceptPayloads() async throws {
        let inbox = QuickCaptureInbox(center: NotificationCenter())
        inbox.receive(WidgetVoiceRoute.url)
        XCTAssertEqual(inbox.takePendingURL(), WidgetVoiceRoute.url)
        XCTAssertNil(inbox.takePendingURL())
        for suffix in ["?text=hello", "/data", "#anything", ":80"] {
            inbox.receive(try XCTUnwrap(URL(string: WidgetVoiceRoute.url.absoluteString + suffix)))
            XCTAssertNil(inbox.takePendingURL())
        }
    }

    @MainActor func testDraftIsolationSummaryAndBatchReclassification() async throws {
        let store = try book()
        let reference = Date(timeIntervalSinceReferenceDate: 123456)
        XCTAssertTrue(store.updateDraft("上次尚未发送的草稿"))
        var history: [CaptureSnapshot] = []
        store.snapshotSink = { history.append($0); return true }
        store.voiceParserOverride = { text, date in
            XCTAssertEqual(text, "只发这句")
            XCTAssertEqual(date, reference)
            return [Proposal(kind: .idea, title: "声音地图", note: "不公开的细节"),
                    Proposal(kind: .task, title: "寄出样品")]
        }
        let memo = try XCTUnwrap(store.enqueueVoice(" 只发这句 ", reference: reference))
        let task = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        XCTAssertEqual(history.map(\.phase), [.processing])
        XCTAssertFalse(store.discardVoice(memo))
        await task.value
        XCTAssertEqual(history.map(\.phase), [.processing, .result])
        XCTAssertEqual(history.last, CaptureSnapshot(phase: .result, category: .idea, title: "声音地图", count: 2, date: reference))
        XCTAssertEqual(store.draft.text, "上次尚未发送的草稿")
        XCTAssertTrue(store.voiceMemos.isEmpty)
        XCTAssertEqual(store.visible.map(\.original), ["只发这句", "只发这句"])
        let first = try XCTUnwrap(store.records.first)
        store.convert(first)
        XCTAssertEqual(history.last?.category, .task)
        first.title = "已修改"; store.commit(first)
        XCTAssertEqual(history.last?.title, "已修改")
        store.trash(first)
        XCTAssertEqual(history.last?.title, "寄出样品")
        store.undoBatch()
        XCTAssertEqual(history.last, .empty)
        XCTAssertEqual(store.draft.text, "上次尚未发送的草稿")
    }

    @MainActor func testHidingTitleRetriesFailedWriteWithoutReplayingPrivateData() async throws {
        let store = try book()
        store.voiceParserOverride = { _, _ in [Proposal(kind: .idea, title: "只属于我")] }
        let memo = try XCTUnwrap(store.enqueueVoice("原文", reference: .now))
        let task = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        await task.value
        XCTAssertEqual(store.lastSnapshot?.title, "只属于我")
        var attempts: [CaptureSnapshot] = []
        store.snapshotSink = { snapshot in
            attempts.append(snapshot)
            return attempts.count > 1
        }
        store.hideWidgetTitle = true
        store.publishVoiceSnapshot(retry: false)
        XCTAssertNil(store.lastSnapshot)
        store.publishVoiceSnapshot()
        XCTAssertEqual(attempts.map(\.title), ["", ""])
        XCTAssertEqual(store.lastSnapshot?.category, .idea)
        XCTAssertEqual(store.visible.first?.title, "只属于我")
    }

    @MainActor func testReviewKeepsAllProposalsAndDoesNotInsertTwice() async throws {
        let store = try book()
        let reference = Date(timeIntervalSinceReferenceDate: 123456)
        let items = [Proposal(kind: .task, title: "提醒我取快递", needsReview: true), Proposal(kind: .idea, title: "夜灯")]
        store.voiceParserOverride = { _, _ in items }
        let memo = try XCTUnwrap(store.enqueueVoice("提醒我取快递", reference: reference))
        let task = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        await task.value
        XCTAssertEqual(store.voiceSnapshot(), CaptureSnapshot(phase: .review, category: .reminder,
                                                              title: "提醒我取快递", count: 2, date: reference))
        XCTAssertEqual(memo.suggestions, items)
        XCTAssertTrue(store.records.isEmpty)
        var edits = store.voiceEdits(memo.suggestions)
        edits[0].value.kind = .idea
        XCTAssertTrue(store.saveVoice(memo, edits: edits))
        XCTAssertFalse(store.saveVoice(memo, edits: edits))
        XCTAssertEqual(store.records.count, 2)
        XCTAssertEqual(store.voiceSnapshot().category, .idea)
        XCTAssertEqual(store.voiceSnapshot().phase, .result)
    }

    @MainActor func testTimeBeforeReminderCueIsAReviewNotAnAlarm() async throws {
        let store = try book()
        store.voiceParserOverride = { text, _ in [LocalVoiceClassifier.classify(text)].compactMap { $0 } }
        let memo = try XCTUnwrap(store.enqueueVoice("明早九点提醒我带伞", reference: .now))
        let task = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        await task.value
        XCTAssertEqual(store.voiceSnapshot().phase, .review)
        XCTAssertEqual(store.voiceSnapshot().category, .reminder)
        XCTAssertNil(memo.suggestions.first?.reminderMinutes)
        XCTAssertTrue(store.records.isEmpty)
    }

    @MainActor func testOlderJobCannotReplaceLatestRecording() async throws {
        let store = try book()
        let now = Date()
        store.voiceParserOverride = { text, _ in [Proposal(kind: .task, title: text)] }
        let newer = try XCTUnwrap(store.enqueueVoice("较新", reference: now))
        let recentTask = try XCTUnwrap(store.voiceJobs[newer.id]?.task)
        await recentTask.value
        let older = try XCTUnwrap(store.enqueueVoice("较早", reference: now.addingTimeInterval(-100)))
        let earlierTask = try XCTUnwrap(store.voiceJobs[older.id]?.task)
        XCTAssertEqual(store.voiceSnapshot().title, "较新")
        await earlierTask.value
        XCTAssertEqual(store.voiceSnapshot().title, "较新")
        XCTAssertEqual(store.visible.count, 2)
    }

    @MainActor func testFailureRetryUsesOriginalReferenceAndDeduplicates() async throws {
        let store = try book()
        let now = Date()
        var calls = 0
        store.voiceParserOverride = { text, reference in
            calls += 1
            XCTAssertEqual(reference, now)
            XCTAssertEqual(text, "记得寄快递")
            if calls == 1 { throw URLError(.notConnectedToInternet) }
            return [Proposal(kind: .task, title: "寄快递")]
        }
        let memo = try XCTUnwrap(store.enqueueVoice("记得寄快递", reference: now))
        let first = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        await first.value
        XCTAssertEqual(store.voiceSnapshot().phase, .review)
        XCTAssertEqual(store.voiceSnapshot().category, .task)
        XCTAssertEqual(store.voiceSnapshot().title, "寄快递")
        XCTAssertTrue(store.visible.isEmpty)
        XCTAssertTrue(memo.suggestions.first?.needsReview == true)
        XCTAssertNotNil(memo.problem)
        store.retryVoice(memo); store.retryVoice(memo)
        let second = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
        await second.value
        XCTAssertEqual(calls, 2)
        XCTAssertEqual(store.voiceSnapshot().title, "寄快递")
        XCTAssertEqual(store.visible.count, 1)
    }

    @MainActor func testRecoveryAcrossLaunchAndCommitAreAtomic() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "journal.store")
        let now = Date(timeIntervalSinceReferenceDate: 1234)
        do {
            let store = try Notebook(databaseURL: url)
            let partial = try XCTUnwrap(store.checkpointVoice("一句", reference: now, previous: nil))
            _ = store.checkpointVoice("一句没说完", reference: now, previous: partial)
            XCTAssertTrue(store.voiceMemos.isEmpty)
        }
        do {
            let store = try Notebook(databaseURL: url)
            let partial = try XCTUnwrap(store.voiceMemos.first)
            XCTAssertEqual(partial.text, "一句没说完")
            XCTAssertTrue(store.voiceJobs.isEmpty)
            XCTAssertEqual(store.voiceSnapshot().phase, .failed)
            XCTAssertTrue(store.discardVoice(partial))
            store.reviewEveryVoice = { true }
            store.voiceParserOverride = { _, _ in [Proposal(kind: .idea, title: "一张地图")] }
            let checkpoint = store.checkpointVoice("我想到", reference: now, previous: nil)
            let memo = try XCTUnwrap(store.enqueueVoice("我想到一张地图", reference: now, checkpoint: checkpoint))
            let task = try XCTUnwrap(store.voiceJobs[memo.id]?.task)
            await task.value
        }
        do {
            let store = try Notebook(databaseURL: url)
            XCTAssertEqual(store.voiceMemos.count, 1)
            let memo = try XCTUnwrap(store.voiceMemos.first)
            XCTAssertEqual(memo.text, "我想到一张地图")
            XCTAssertEqual(store.voiceSnapshot().phase, .review)
            XCTAssertTrue(store.saveVoice(memo, edits: store.voiceEdits(memo.suggestions)))
        }
        let last = try Notebook(databaseURL: url)
        XCTAssertTrue(last.voiceMemos.isEmpty)
        XCTAssertEqual(last.visible.count, 1)
        XCTAssertEqual(last.voiceSnapshot(), CaptureSnapshot(phase: .result, category: .idea, title: "一张地图", count: 1, date: now))
    }
}
