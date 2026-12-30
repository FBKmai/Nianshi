import AppIntents
import Foundation
import XCTest
@testable import Nianshi

final class CaptureSnapshotTests: XCTestCase {
    private typealias Store = CaptureSnapshotStore
    private let start = Date(timeIntervalSinceReferenceDate: 1234)

    func testResultRoundTripOnlyIncludesDisplayFields() throws {
        let snapshot = CaptureSnapshot(phase: .result, category: .task,
                                       title: " \n  周五\t\t交方案\r\n　再确认  ", count: 2, date: start)
        XCTAssertEqual(snapshot.title, "周五 交方案 再确认")
        let data = try JSONEncoder().encode(snapshot)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["phase", "category", "title", "count", "date"])
        XCTAssertEqual(try JSONDecoder().decode(CaptureSnapshot.self, from: data), snapshot)
    }

    func testHeadlineAndCountAreBounded() {
        let title = String(repeating: "念", count: 31) + "👩‍💻后面的内容"
        let snapshot = CaptureSnapshot(phase: .result, title: title, count: .max)
        XCTAssertEqual(snapshot.title, String(repeating: "念", count: 31) + "👩‍💻")
        XCTAssertEqual(snapshot.count, 99)
        XCTAssertEqual(CaptureSnapshot(phase: .review, count: -1).count, 0)
        let oversizedCharacter = "a" + String(repeating: "\u{0301}", count: 400)
        XCTAssertTrue(CaptureSnapshot(phase: .result, title: oversizedCharacter).title.isEmpty)
    }

    func testStatusesNeverIncludeSourceOrErrorText() throws {
        for phase in [CaptureSnapshot.Phase.idle, .setup, .starting, .recording, .processing, .failed] {
            let snapshot = CaptureSnapshot(phase: phase, category: .idea, title: "private-draft", count: 3)
            XCTAssertNil(snapshot.category)
            XCTAssertTrue(snapshot.title.isEmpty)
            XCTAssertEqual(snapshot.count, 0)
            let bytes = try JSONEncoder().encode(snapshot)
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains("private-draft"))
        }
    }

    func testFailedSnapshotsRoundTripOnlyAllowlistedReasonsAndNoSummary() throws {
        let reasons: [CaptureSnapshot.Failure] = [.activity, .session, .input, .engine,
                                                  .speech, .silence, .storage, .timeout]
        for reason in reasons {
            let snapshot = CaptureSnapshot(phase: .failed, category: .idea, title: "private-error",
                                           count: 3, date: start, failure: reason)
            XCTAssertEqual(snapshot.failure, reason)
            let data = try JSONEncoder().encode(snapshot)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(json.keys), ["phase", "title", "count", "date", "failure"])
            XCTAssertEqual(json["failure"] as? String, reason.rawValue)
            XCTAssertEqual(json["title"] as? String, "")
            XCTAssertEqual(json["count"] as? Int, 0)
            XCTAssertEqual(try JSONDecoder().decode(CaptureSnapshot.self, from: data), snapshot)
        }
    }

    func testNonFailurePhasesDiscardFailureReasons() throws {
        for phase in [CaptureSnapshot.Phase.idle, .setup, .starting, .recording, .processing, .result, .review] {
            let snapshot = CaptureSnapshot(phase: phase, category: .task, title: "summary",
                                           count: 2, date: start, failure: .storage)
            XCTAssertNil(snapshot.failure)
            let json = #"{"phase":"\#(phase.rawValue)","category":"task","title":"summary","count":2,"date":1234,"failure":"storage"}"#
            XCTAssertEqual(try JSONDecoder().decode(CaptureSnapshot.self, from: Data(json.utf8)), snapshot)
        }
    }

    func testLegacyAndUnrecognizedFailureReasonsDecodeAsGenericFailure() throws {
        let invalidReasons: [Any?] = [nil, NSNull(), "private-error", ["message": "private-error"]]
        for field in invalidReasons {
            var json: [String: Any] = ["phase": "failed", "category": "idea", "title": "private-draft", "count": 7, "date": 1234]
            json["failure"] = field
            let payload = try JSONSerialization.data(withJSONObject: json)
            let snapshot = try JSONDecoder().decode(CaptureSnapshot.self, from: payload)
            XCTAssertEqual(snapshot, CaptureSnapshot(phase: .failed, date: start))
            let data = try JSONEncoder().encode(snapshot)
            let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(encoded.keys), ["phase", "title", "count", "date"])
            XCTAssertEqual(encoded["title"] as? String, "")
        }
    }

    func testCredentialHintsRejectTheWholeHeadlineBeforeTruncation() {
        for text in ["整理 sk-example", "Authorization: Bearer\nexample", "API_KEY=example",
                     "密钥：示例", String(repeating: "字", count: 31) + "sk-example"] {
            XCTAssertTrue(CaptureSnapshot(phase: .result, title: text).title.isEmpty)
            XCTAssertTrue(CaptureSnapshot(phase: .review, title: text).title.isEmpty)
        }
    }

    func testDecoderReappliesPrivacyRules() throws {
        let json = #"{"phase":"processing","category":"idea","title":"private","count":7,"date":1234,"raw":"draft"}"#
        let decoded = try JSONDecoder().decode(CaptureSnapshot.self, from: Data(json.utf8))
        XCTAssertEqual(decoded, CaptureSnapshot(phase: .processing, date: start))
        let encoded = try JSONEncoder().encode(decoded)
        XCTAssertFalse(String(decoding: encoded, as: UTF8.self).contains("draft"))
    }

    func testSetupAndOutcomesStayUntilReplaced() {
        for phase in [CaptureSnapshot.Phase.setup, .result, .review, .failed] {
            let snapshot = CaptureSnapshot(phase: phase, category: .idea, title: "  整理\n 资料  ", count: 3, date: start)
            XCTAssertNil(snapshot.expiresAt)
            XCTAssertEqual(snapshot.resolved(at: start.addingTimeInterval(-1)), snapshot)
            XCTAssertEqual(snapshot.resolved(at: .distantFuture), snapshot)
            if phase == .result || phase == .review {
                XCTAssertEqual(snapshot.category, .idea)
                XCTAssertEqual(snapshot.title, "整理 资料")
                XCTAssertEqual(snapshot.count, 3)
            }
        }
    }

    func testOnlyInFlightWorkTimesOutToStableFailure() {
        let timeouts: [(CaptureSnapshot.Phase, TimeInterval)] = [(.starting, 12), (.recording, 120), (.processing, 120)]
        for (phase, seconds) in timeouts {
            let snapshot = CaptureSnapshot(phase: phase, date: start)
            let deadline = start.addingTimeInterval(seconds)
            let failed = CaptureSnapshot(phase: .failed, date: deadline, failure: .timeout)
            XCTAssertEqual(snapshot.expiresAt, deadline)
            XCTAssertEqual(snapshot.resolved(at: start), snapshot)
            XCTAssertEqual(snapshot.resolved(at: deadline.addingTimeInterval(-1)), snapshot)
            XCTAssertEqual(snapshot.resolved(at: deadline), failed)
            XCTAssertEqual(snapshot.resolved(at: .distantFuture), failed)
            XCTAssertEqual(snapshot.resolved(at: start.addingTimeInterval(-1)), .empty)
        }
        XCTAssertNil(CaptureSnapshot.empty.expiresAt)
        XCTAssertEqual(CaptureSnapshot(phase: .idle, date: start).resolved(at: start), .empty)
    }

    @MainActor
    func testWidgetCommandsForSetupAndBusySnapshots() async {
        let setup = CaptureSnapshot(phase: .setup, date: start)
        let command = WidgetVoiceIntent(snapshot: setup, assistant: .alf)
        XCTAssertEqual(command.command, "start")
        XCTAssertEqual(command.assistant, .alf)
        XCTAssertFalse(DirectWidgetVoiceIntent.openAppWhenRun)
        XCTAssertFalse(StopWidgetRecordingIntent.openAppWhenRun)
        XCTAssertFalse(StopWidgetRecordingIntent.isDiscoverable)
        XCTAssertFalse(WidgetVoiceIntent.openAppWhenRun)
        XCTAssertFalse(FinishWidgetRecordingIntent.openAppWhenRun)
        XCTAssertEqual(DirectWidgetVoiceIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(StopWidgetRecordingIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(WidgetVoiceIntent.authenticationPolicy, .requiresAuthentication)
        XCTAssertEqual(FinishWidgetRecordingIntent.authenticationPolicy, .alwaysAllowed)
        XCTAssertEqual(FinishWidgetRecordingIntent().sessionID, "")
        XCTAssertEqual(FinishWidgetRecordingIntent(sessionID: WidgetVoiceRoute.token(start)).sessionID,
                       WidgetVoiceRoute.token(start))
        for phase in [CaptureSnapshot.Phase.starting, .recording] {
            let take = CaptureSnapshot(phase: phase, date: start)
            XCTAssertEqual(WidgetVoiceIntent(snapshot: take).command, WidgetVoiceRoute.token(start))
        }
        XCTAssertEqual(WidgetVoiceIntent(snapshot: .init(phase: .processing)).command, "busy")
        XCTAssertEqual(WidgetVoiceIntent(snapshot: .init(phase: .failed, failure: .timeout)).command, "start")
    }

    func testUnavailableContainerDoesNotRequireSigningOrFallbackStorage() {
        XCTAssertEqual(Store.widgetKind, "Nianshi.QuickCapture")
        XCTAssertNotEqual(Store.widgetKind, Store.directKind)
        XCTAssertEqual(Store.read(from: nil, at: start), .empty)
        XCTAssertFalse(Store.write(CaptureSnapshot(phase: .recording, date: start), to: nil, at: start))
        XCTAssertFalse(Store.saveAppearance(CaptureAppearance(style: .paper), in: nil))
        XCTAssertEqual(Store.appearance(in: nil), CaptureAppearance())
        XCTAssertNil(Store.receipt(.direct, in: nil))
    }

    func testCardCatalogAndRecordingFrames() {
        let cards = CaptureAssistant.allCases.map(\.card)
        XCTAssertEqual(Set(cards.map(\.id)).count, 24)
        XCTAssertEqual(cards.filter { $0.theme == .city }.count, 6)
        XCTAssertEqual(Set(cards.filter(\.hasRecordingFrame).map(\.id)), ["08", "14", "17", "14B"])
        for medium in [false, true] {
            let names = cards.flatMap { card in
                [false, true].map { card.imageName(medium: medium, recording: $0) }
            }
            XCTAssertEqual(Set(names).count, 28)
        }
    }

    func testDirectCardHasIndependentStyleWithoutOverwritingVoiceResult() throws {
        let container = temporaryContainer()
        let snapshot = CaptureSnapshot(phase: .result, category: .idea, title: "桌面标题", date: start)
        XCTAssertTrue(Store.write(snapshot, to: container, at: start))
        XCTAssertFalse(DirectWidgetVoiceIntent.openAppWhenRun)
        XCTAssertEqual(Store.appearance(in: container), CaptureAppearance())
        for assistant in CaptureAssistant.allCases {
            for style in [CaptureStyle.paper, .street] {
                let value = CaptureAppearance(assistant: assistant, style: style)
                XCTAssertTrue(Store.saveAppearance(value, in: container))
                XCTAssertEqual(Store.appearance(in: container), value)
            }
        }
        let url = Store.fileURL(in: container).deletingLastPathComponent().appending(path: "direct-style.json")
        try Data(repeating: 0x20, count: 4097).write(to: url)
        XCTAssertEqual(Store.appearance(in: container), CaptureAppearance())
        XCTAssertEqual(Store.storedSnapshot(in: container), snapshot)
    }

    func testTimelineReceiptsDistinguishMissingDataAndMisroutedTaps() throws {
        let container = temporaryContainer()
        Store.report(.direct, readSnapshot: false, in: container)
        XCTAssertEqual(Store.receipt(.direct, in: container)?.readSnapshot, false)
        XCTAssertNil(Store.receipt(.configurable, in: container))
        XCTAssertNil(Store.storedSnapshot(in: container))
        XCTAssertTrue(Store.write(.empty, to: container, at: start))
        Store.report(.direct, readSnapshot: true, in: container)
        let read = try XCTUnwrap(Store.receipt(.direct, in: container))
        XCTAssertTrue(read.readSnapshot)
        Store.report(.configurable, readSnapshot: false, in: container)
        Store.report(.extensionTap, readSnapshot: false, in: container)
        XCTAssertEqual(Store.receipt(.direct, in: container), read)
        XCTAssertNotNil(Store.receipt(.extensionTap, in: container))
        XCTAssertEqual(Store.receipt(.configurable, in: container)?.readSnapshot, false)
        XCTAssertEqual(Store.storedSnapshot(in: container), .empty)
    }

    private func temporaryContainer() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }

    func testNewContainerIsNotMistakenForAnIdleConnectedCard() {
        let container = temporaryContainer()
        XCTAssertNil(Store.storedSnapshot(in: container))
        XCTAssertTrue(Store.write(.empty, to: container, at: start))
        XCTAssertEqual(Store.storedSnapshot(in: container), CaptureSnapshot.empty)
    }

    func testDurableStorageExcludesOnlySnapshotDirectoryFromBackup() throws {
        let container = temporaryContainer()
        let file = Store.fileURL(in: container)
        XCTAssertTrue(file.path.hasSuffix("/Library/Application Support/QuickCapture/snapshot-v1.json"))
        let result = CaptureSnapshot(phase: .result, category: .idea, title: "旧标题", count: 1, date: start)
        let review = CaptureSnapshot(phase: .review, category: .task, title: "待确认", count: 2, date: start)
        for snapshot in [result, review] {
            XCTAssertTrue(Store.write(snapshot, to: container, at: .distantFuture))
            XCTAssertEqual(Store.read(from: container, at: .distantFuture), snapshot)
        }
        let flags = try file.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(flags.isExcludedFromBackup, true)
        XCTAssertTrue(Store.write(.empty, to: container, at: start))
        XCTAssertEqual(Store.read(from: container, at: start), .empty)
    }

    func testStalledRecordingFailsUntilNewWorkReplacesIt() {
        let container = temporaryContainer()
        let recording = CaptureSnapshot(phase: .recording, date: start)
        let failed = CaptureSnapshot(phase: .failed, date: start.addingTimeInterval(120), failure: .timeout)
        let processing = CaptureSnapshot(phase: .processing, date: failed.date)
        XCTAssertTrue(Store.write(recording, to: container, at: start))
        XCTAssertEqual(Store.read(from: container, at: start), recording)
        XCTAssertEqual(Store.read(from: container, at: .distantFuture), failed)
        XCTAssertTrue(Store.write(failed, to: container, at: failed.date))
        XCTAssertEqual(Store.read(from: container, at: .distantFuture), failed)
        XCTAssertTrue(Store.write(processing, to: container, at: processing.date))
        XCTAssertEqual(Store.read(from: container, at: processing.date), processing)
    }

    func testMissingCorruptAndOversizedFilesRecoverOnNextWrite() throws {
        let container = temporaryContainer()
        let file = Store.fileURL(in: container)
        let result = CaptureSnapshot(phase: .result, title: "恢复", date: start)
        XCTAssertEqual(Store.read(from: container, at: start), .empty)
        XCTAssertTrue(Store.write(result, to: container, at: start))
        XCTAssertFalse(Store.write(result, to: file, at: start)) // A file is not a container.
        let oversized = try JSONEncoder().encode(result) + Data(repeating: 0x20, count: 4096)
        for corrupt in [Data(), Data("{".utf8), oversized] {
            try corrupt.write(to: file)
            XCTAssertEqual(Store.read(from: container, at: start), .empty)
        }
        XCTAssertTrue(Store.write(result, to: container, at: start))
        XCTAssertEqual(Store.read(from: container, at: start), result)
    }

    func testWidgetFeedSanitizationPrivacyAndRoundTrip() throws {
        let taskID = UUID()
        let ideaID = UUID()
        let task = WidgetFeedItem(
            id: taskID,
            kind: .todo,
            title: "  \n 周五\t\t交方案  ",
            notePreview: "待办正文不应写入桌面共享",
            due: start,
            hasTime: true,
            pinned: true,
            favorite: false,
            priority: 9,
            subtaskDone: 7,
            subtaskTotal: 3,
            hasCalendar: true,
            tags: [" 工作 ", "sk-secret123", "  ", "第二标签", "第三标签超限"]
        )
        XCTAssertEqual(task.title, "周五 交方案")
        XCTAssertEqual(task.notePreview, "")
        XCTAssertEqual(task.priority, 2)
        XCTAssertEqual(task.subtaskTotal, 3)
        XCTAssertEqual(task.subtaskDone, 3)
        XCTAssertEqual(task.tags, ["工作", "第二标签"])

        let untimed = WidgetFeedItem(id: UUID(), kind: .todo, title: "无期限任务", due: nil, hasTime: true, priority: -5, subtaskDone: -1, subtaskTotal: 200)
        XCTAssertFalse(untimed.hasTime)
        XCTAssertEqual(untimed.priority, 0)
        XCTAssertEqual(untimed.subtaskDone, 0)
        XCTAssertEqual(untimed.subtaskTotal, 99)

        let secretIdea = WidgetFeedItem(
            id: UUID(),
            kind: .idea,
            title: String(repeating: "灵", count: 48) + "sk-example",
            notePreview: String(repeating: "摘", count: 40) + "Bearer example",
            tags: ["API_KEY=example", "正常标签"]
        )
        XCTAssertTrue(secretIdea.title.isEmpty)
        XCTAssertTrue(secretIdea.notePreview.isEmpty)
        XCTAssertEqual(secretIdea.tags, ["正常标签"])

        let idea = WidgetFeedItem(
            id: ideaID,
            kind: .idea,
            title: "做一张声音地图",
            notePreview: "  收录\n深夜\t白噪音  ",
            favorite: true,
            tags: ["声音"]
        )
        XCTAssertEqual(idea.notePreview, "收录 深夜 白噪音")

        let manyTasks = (0..<8).map { WidgetFeedItem(id: UUID(), kind: .todo, title: "待办 \($0)") }
        let feed = WidgetFeed(
            tasks: [secretIdea] + manyTasks,
            ideas: [idea],
            openTaskCount: 1500,
            overdueTaskCount: -2,
            openIdeaCount: 1,
            doneTodayCount: 3,
            totalTodayCount: 8,
            hidden: false,
            updatedAt: start
        )
        XCTAssertEqual(feed.tasks.count, 6)
        XCTAssertEqual(feed.openTaskCount, 999)
        XCTAssertEqual(feed.overdueTaskCount, 0)

        let data = try JSONEncoder().encode(feed)
        XCTAssertEqual(try JSONDecoder().decode(WidgetFeed.self, from: data), feed)

        // Hidden mode must strip all titles/items on both init AND decode.
        let hiddenFeed = WidgetFeed(
            tasks: [task],
            ideas: [idea],
            openTaskCount: 4,
            overdueTaskCount: 1,
            openIdeaCount: 2,
            doneTodayCount: 1,
            totalTodayCount: 5,
            hidden: true,
            updatedAt: start
        )
        XCTAssertTrue(hiddenFeed.tasks.isEmpty)
        XCTAssertTrue(hiddenFeed.ideas.isEmpty)
        XCTAssertEqual(hiddenFeed.openTaskCount, 4)
        XCTAssertEqual(hiddenFeed.openIdeaCount, 2)
        let hiddenBytes = try JSONEncoder().encode(hiddenFeed)
        XCTAssertFalse(String(decoding: hiddenBytes, as: UTF8.self).contains("交方案"))

        var rawJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        rawJSON["hidden"] = true
        let forcedHidden = try JSONDecoder().decode(WidgetFeed.self, from: JSONSerialization.data(withJSONObject: rawJSON))
        XCTAssertTrue(forcedHidden.hidden)
        XCTAssertTrue(forcedHidden.tasks.isEmpty)
        XCTAssertTrue(forcedHidden.ideas.isEmpty)
    }

    func testWidgetFeedAndTabPersistenceWithOversizedAndScopeIsolation() throws {
        let container = temporaryContainer()
        XCTAssertEqual(Store.feed(in: nil), .empty)
        XCTAssertFalse(Store.saveFeed(.empty, in: nil))
        XCTAssertEqual(Store.widgetTab(for: .direct, in: nil), .todo)
        XCTAssertFalse(Store.saveWidgetTab(.idea, for: .direct, in: nil))

        let item = WidgetFeedItem(id: UUID(), kind: .todo, title: "检查桌面待办同步", due: start, hasTime: true, tags: ["念时"])
        let feed = WidgetFeed(
            tasks: [item],
            ideas: [],
            openTaskCount: 1,
            overdueTaskCount: 0,
            openIdeaCount: 0,
            doneTodayCount: 0,
            totalTodayCount: 1,
            hidden: false,
            updatedAt: start
        )
        XCTAssertTrue(Store.saveFeed(feed, in: container))
        XCTAssertEqual(Store.feed(in: container), feed)

        let feedURL = Store.fileURL(in: container).deletingLastPathComponent().appending(path: "widget-feed-v1.json")
        try Data(repeating: 0x20, count: 16385).write(to: feedURL)
        XCTAssertEqual(Store.feed(in: container), .empty)
        try Data("{".utf8).write(to: feedURL)
        XCTAssertEqual(Store.feed(in: container), .empty)
        XCTAssertTrue(Store.saveFeed(feed, in: container))
        XCTAssertEqual(Store.feed(in: container), feed)

        // Direct and configurable widgets keep independent tab selections.
        XCTAssertEqual(Store.widgetTab(for: .direct, in: container), .todo)
        XCTAssertEqual(Store.widgetTab(for: .configurable, in: container), .todo)
        XCTAssertTrue(Store.saveWidgetTab(.idea, for: .direct, in: container))
        XCTAssertEqual(Store.widgetTab(for: .direct, in: container), .idea)
        XCTAssertEqual(Store.widgetTab(for: .configurable, in: container), .todo)
        XCTAssertTrue(Store.saveWidgetTab(.idea, for: .configurable, in: container))
        XCTAssertTrue(Store.saveWidgetTab(.todo, for: .direct, in: container))
        XCTAssertEqual(Store.widgetTab(for: .direct, in: container), .todo)
        XCTAssertEqual(Store.widgetTab(for: .configurable, in: container), .idea)

        // Tab-switch intent defaults and background metadata.
        XCTAssertFalse(SwitchWidgetFeedTabIntent.openAppWhenRun)
        XCTAssertFalse(SwitchWidgetFeedTabIntent.isDiscoverable)
        let defaultSwitch = SwitchWidgetFeedTabIntent()
        XCTAssertEqual(defaultSwitch.tab, .todo)
        XCTAssertEqual(defaultSwitch.scope, "direct")
        let directIdea = SwitchWidgetFeedTabIntent(tab: .idea, direct: true)
        XCTAssertEqual(directIdea.tab, .idea)
        XCTAssertEqual(directIdea.scope, "direct")
        let configurableTodo = SwitchWidgetFeedTabIntent(tab: .todo, direct: false)
        XCTAssertEqual(configurableTodo.tab, .todo)
        XCTAssertEqual(configurableTodo.scope, "configurable")
    }
}
