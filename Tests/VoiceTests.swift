import Combine
import Foundation
import XCTest
@testable import Nianshi

final class VoiceTests: XCTestCase {
    @MainActor
    func testFinishStopsInputOnceAndAllWaitersGetTheLatestFinalText() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.emit(.meter(0.8))
        input.words("明天上午开", at: 1)
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertFalse(rig.recorder.isStarting)
        XCTAssertEqual(rig.recorder.transcript, "明天上午开")
        XCTAssertGreaterThan(rig.recorder.level, 0)

        let first = await stopAndWait(rig, input)
        let second = VoiceFinish(rig.recorder)
        await waitFor([second.entered])
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertEqual(rig.recorder.level, 0)
        XCTAssertNil(first.value)
        XCTAssertNil(second.value)
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertEqual(rig.clock.pendingDelays, [.seconds(6)])

        input.words("明天上午开会。", at: 2, final: true)
        await waitFor([first.done, second.done])
        XCTAssertEqual(first.value, "明天上午开会。")
        XCTAssertEqual(second.value, first.value)
        XCTAssertEqual(input.closeCalls, [false])
        XCTAssertTrue(rig.clock.pendingDelays.isEmpty)
        XCTAssertNil(rig.recorder.errorMessage)
    }

    @MainActor
    func testSilentBuffersAreNotMissingInputAndBlankFinalKeepsTheLastPartial() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let silent = try XCTUnwrap(rig.inputs.last)
        silent.emit(.meter(0))
        rig.clock.fire(0, evenIfCancelled: true)
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertEqual(rig.recorder.level, 0)
        XCTAssertNil(rig.recorder.errorMessage)

        let noWords = await stopAndWait(rig, silent)
        silent.words(" \n ", at: 2, final: true)
        await waitFor([noWords.done])
        XCTAssertEqual(noWords.value, "")
        XCTAssertNil(rig.recorder.errorMessage)

        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("记得归档", at: 1)
        let someWords = await stopAndWait(rig, input)
        input.words(" \n ", at: 2, final: true)
        await waitFor([someWords.done])
        XCTAssertEqual(someWords.value, "记得归档")
        XCTAssertNil(rig.recorder.errorMessage)
    }

    @MainActor
    func testLocalResetKeepsEarlierUtteranceAndCumulativeFinalDoesNotDuplicateIt() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("今天下午去一趟图书馆", at: 1)
        input.words("还书", at: 2)
        XCTAssertEqual(rig.recorder.transcript, "今天下午去一趟图书馆\n还书")
        input.words("今天下午去一趟图书馆，还书。", at: 3, final: true)
        let text = await rig.recorder.finish()
        XCTAssertEqual(text, "今天下午去一趟图书馆，还书。")
        XCTAssertEqual(input.closeCalls, [false])
    }

    @MainActor
    func testOrdinaryUntimedRevisionAndOnlineResultAreNotAppended() async throws {
        for local in [true, false] {
            let rig = VoiceRig()
            rig.onDevice = local
            await rig.recorder.start()
            let input = try XCTUnwrap(rig.inputs.last)
            input.words("今天下午去一趟图书馆", at: 1)
            // Short unrelated edits are not inferred to be new chunks without a local pause.
            input.words("还书", at: local ? 1.2 : 3, final: true)
            let text = await rig.recorder.finish()
            XCTAssertEqual(text, "还书")
        }
    }

    @MainActor
    func testTimedRepeatsAreNotDeduplicatedAndEarlierOnlyFinalDoesNotEraseTail() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("记下来", at: 1, range: 0...1)
        input.words("记下来", at: 3, range: 2...3)
        input.words("记下来了", at: 3.5, range: 2...3.5)
        XCTAssertEqual(rig.recorder.transcript, "记下来\n记下来了")
        input.words("记下来。", at: 4, final: true, range: 0...1)
        let text = await rig.recorder.finish()
        XCTAssertEqual(text, "记下来\n记下来了")
    }

    @MainActor
    func testInterruptionStopsOnlyOnceAndAcceptsLateFinalWithoutPollutingNextTake() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let first = try XCTUnwrap(rig.inputs.last)
        first.words("去接", at: 1)
        first.emit(.interrupted)
        first.emit(.backgrounded)
        first.emit(.mediaServicesChanged)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertEqual(rig.recorder.transcript, "去接")
        XCTAssertEqual(first.endAudioCalls, 1)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("中断") == true)
        let pending = VoiceFinish(rig.recorder)
        await waitFor([pending.entered])
        // Starting while a take is draining must not open a second microphone.
        await rig.recorder.start()
        XCTAssertEqual(rig.inputs.count, 1)
        first.words("去接孩子。", at: 2, final: true)
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "去接孩子。")

        await rig.recorder.start()
        let second = try XCTUnwrap(rig.inputs.last)
        XCTAssertFalse(first === second)
        XCTAssertEqual(rig.recorder.transcript, "")
        XCTAssertNil(rig.recorder.errorMessage)
        first.words("旧回调", at: 20, final: true, failed: true)
        first.emit(.interrupted)
        rig.clock.fire(1, evenIfCancelled: true) // First take's stale finalization timer.
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertNil(rig.recorder.errorMessage)
        second.words("新一条。", at: 1, final: true)
        let text = await rig.recorder.finish()
        XCTAssertEqual(text, "新一条。")
    }

    @MainActor
    func testRouteLossAndTimeoutPreserveTextAndTheOriginalReason() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.emit(.routeChanged)
        input.emit(.configurationChanged)
        XCTAssertTrue(rig.recorder.isRecording)
        input.words("保留这句话", at: 1)
        input.inputIsValid = false
        input.emit(.configurationChanged)
        input.emit(.formatChanged)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertEqual(input.endAudioCalls, 1)
        let pending = VoiceFinish(rig.recorder)
        await waitFor([pending.entered])
        rig.clock.fire(1)
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "保留这句话")
        XCTAssertEqual(input.closeCalls, [true])
        XCTAssertTrue(rig.recorder.errorMessage?.contains("输入已变化") == true)
    }

    @MainActor
    func testNoAudioWatchdogAndFinalTimeoutDoNotLeaveTheRecorderStuck() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let noFrames = try XCTUnwrap(rig.inputs.last)
        XCTAssertEqual(rig.clock.pendingDelays, [.seconds(3)])
        rig.clock.fire(0)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertEqual(noFrames.endAudioCalls, 1)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("没有收到麦克风音频") == true)
        rig.clock.fire(1)
        XCTAssertEqual(noFrames.closeCalls, [true])
        let empty = await rig.recorder.finish()
        XCTAssertEqual(empty, "")

        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("保留部分结果", at: 1)
        let pending = await stopAndWait(rig, input)
        rig.clock.fire(2, evenIfCancelled: true) // Old watchdog for this take must not replace the drain timer.
        XCTAssertNil(rig.recorder.errorMessage)
        rig.clock.fire(3)
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "保留部分结果")
        XCTAssertTrue(rig.recorder.errorMessage?.contains("超时") == true)
        input.words("迟到的最终结果", at: 3, final: true)
        XCTAssertEqual(rig.recorder.transcript, "保留部分结果")
    }

    @MainActor
    func testPermissionDenialsDoNotAllocateACaptureAndRetryClearsTheError() async throws {
        let rig = VoiceRig()
        rig.microphone = { false }
        await rig.recorder.start()
        XCTAssertEqual(rig.speechRequests, 0)
        XCTAssertTrue(rig.inputs.isEmpty)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("麦克风权限") == true)
        XCTAssertFalse(rig.recorder.isStarting)

        rig.microphone = { true }
        rig.speech = { .denied }
        await rig.recorder.start()
        XCTAssertTrue(rig.inputs.isEmpty)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("语音识别权限") == true)
        rig.speech = { .restricted }
        await rig.recorder.start()
        XCTAssertTrue(rig.inputs.isEmpty)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("限制") == true)

        rig.speech = { .authorized }
        await rig.recorder.start()
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertNil(rig.recorder.errorMessage)
        rig.recorder.cancel()
    }

    @MainActor
    func testFinishDuringPermissionPromptIgnoresTheObsoleteReply() async throws {
        let rig = VoiceRig()
        let gate = VoicePermissionGate()
        rig.microphone = { await gate.wait() }
        let startReturned = XCTestExpectation(description: "old start returned")
        Task { @MainActor in
            await rig.recorder.start()
            startReturned.fulfill()
        }
        await waitFor([gate.waiting])
        XCTAssertTrue(rig.recorder.isStarting)
        let text = await rig.recorder.finish()
        XCTAssertEqual(text, "")
        XCTAssertFalse(rig.recorder.isStarting)

        rig.microphone = { true }
        await rig.recorder.start()
        gate.reply(false)
        await waitFor([startReturned])
        XCTAssertEqual(rig.inputs.count, 1)
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertNil(rig.recorder.errorMessage)
        rig.recorder.cancel()
    }

    @MainActor
    func testCancellingStartTaskClearsStartingBeforeThePermissionPromptReplies() async throws {
        let rig = VoiceRig()
        let gate = VoicePermissionGate()
        rig.microphone = { await gate.wait() }
        let startReturned = XCTestExpectation(description: "cancelled start returned")
        let start = Task { @MainActor in
            await rig.recorder.start()
            startReturned.fulfill()
        }
        await waitFor([gate.waiting])
        let idle = XCTestExpectation(description: "starting cleared")
        let observation = rig.recorder.$isStarting.dropFirst().filter { !$0 }.prefix(1).sink { _ in
            idle.fulfill()
        }
        start.cancel()
        await waitFor([idle])
        XCTAssertFalse(rig.recorder.isStarting)
        XCTAssertTrue(rig.inputs.isEmpty)
        gate.reply(true)
        await waitFor([startReturned])
        observation.cancel()
        XCTAssertEqual(rig.speechRequests, 0)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertNil(rig.recorder.errorMessage)
    }

    @MainActor
    func testStartupAndRecognitionErrorsCloseCaptureAndAllowRetry() async throws {
        let rig = VoiceRig()
        rig.startError = VoiceStartFailure.noAudioInput
        await rig.recorder.start()
        let failedStart = try XCTUnwrap(rig.inputs.last)
        XCTAssertEqual(failedStart.closeCalls, [true])
        XCTAssertTrue(rig.clock.pendingDelays.isEmpty)
        XCTAssertFalse(rig.recorder.isStarting)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertTrue(rig.recorder.errorMessage?.contains("没有可用的麦克风") == true)

        rig.startError = nil
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("部分", at: 1)
        let pending = await stopAndWait(rig, input)
        input.words("保留最后一次更新", at: 2, failed: true)
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "保留最后一次更新")
        XCTAssertEqual(input.closeCalls, [true])
        XCTAssertTrue(rig.recorder.errorMessage?.contains("提前结束") == true)
        XCTAssertTrue(rig.clock.pendingDelays.isEmpty)

        await rig.recorder.start()
        let silent = try XCTUnwrap(rig.inputs.last)
        silent.emit(.recognition(nil, failed: true))
        XCTAssertEqual(silent.closeCalls, [true])
        XCTAssertTrue(rig.recorder.errorMessage?.contains("没能识别到语音") == true)
    }

    @MainActor
    func testCancelSettlesWaitersAndIgnoresCallbacksDuringBackendClose() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("不保存", at: 1)
        let pending = await stopAndWait(rig, input)
        input.onClose = { [weak input] in input?.words("关闭时的旧回调", at: 2, final: true) }
        rig.recorder.cancel()
        rig.recorder.cancel()
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "")
        XCTAssertEqual(rig.recorder.transcript, "")
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertEqual(input.closeCalls, [true])
        XCTAssertTrue(rig.clock.pendingDelays.isEmpty)
        XCTAssertNil(rig.recorder.errorMessage)
    }

    @MainActor
    func testFinalDeliveredWhileEndingAudioDoesNotInstallAStaleTimer() async throws {
        let rig = VoiceRig()
        await rig.recorder.start()
        let input = try XCTUnwrap(rig.inputs.last)
        input.onEndAudio = { [weak input] in input?.words("同步最终结果。", at: 1, final: true) }
        let pending = VoiceFinish(rig.recorder)
        await waitFor([pending.done])
        XCTAssertEqual(pending.value, "同步最终结果。")
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertEqual(input.closeCalls, [false])
        XCTAssertTrue(rig.clock.pendingDelays.isEmpty)
        XCTAssertFalse(rig.recorder.isRecording)
    }

    @MainActor
    func testWidgetStartingPublishesBusyStateAndRejectsAnotherStart() async throws {
        let rig = VoiceRig()
        let duplicate = VoiceRig()
        let gate = VoicePermissionGate()
        rig.microphone = { await gate.wait() }
        let store = try widgetStoreWithoutParsing()
        let widget = store.widgetRecorder
        let start = Task { await widget.start(rig.recorder) }
        defer {
            gate.reply(false)
            widget.cancel()
        }
        await waitFor([gate.waiting])

        let starting = try XCTUnwrap(store.lastSnapshot)
        XCTAssertEqual(starting.phase, .starting)
        XCTAssertEqual(store.widgetStatus, starting)
        XCTAssertTrue(rig.inputs.isEmpty)
        await widget.handleWidgetTap(command: WidgetVoiceIntent(snapshot: starting).command, assistant: .alf)
        await widget.handleWidgetTap(command: "start", assistant: .alf)
        await widget.start(duplicate.recorder)
        XCTAssertEqual(widget.phase, .starting)
        XCTAssertEqual(store.lastSnapshot, starting)
        XCTAssertTrue(duplicate.inputs.isEmpty)

        gate.reply(true)
        await start.value
        XCTAssertEqual(rig.inputs.count, 1)
        XCTAssertEqual(store.lastSnapshot, CaptureSnapshot(phase: .recording, date: starting.date))
    }

    @MainActor
    func testSessionStopDuringPreparationPreventsLateMicrophoneActivation() async throws {
        let rig = VoiceRig()
        let gate = VoicePermissionGate()
        rig.microphone = { await gate.wait() }
        let store = try widgetStoreWithoutParsing()
        let widget = store.widgetRecorder
        let start = Task { await widget.start(rig.recorder) }
        defer { gate.reply(false); widget.cancel() }
        await waitFor([gate.waiting])
        let starting = try XCTUnwrap(store.widgetStatus)
        let stop = FinishWidgetRecordingIntent(sessionID: WidgetVoiceRoute.token(starting.date))
        widget.finishIfCurrent(stop.sessionID)
        XCTAssertEqual(widget.phase, .idle)
        XCTAssertNil(store.widgetStatus)
        gate.reply(true)
        await start.value
        XCTAssertTrue(rig.inputs.isEmpty)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertTrue(store.voiceMemos.isEmpty)
    }

    @MainActor
    func testStopActiveRecordingCancelsStartingStopsListeningAndIgnoresStaleTaps() async throws {
        let store = try Notebook(preview: true)
        let widget = store.widgetRecorder
        store.reviewEveryVoice = { false }
        store.voiceParserOverride = { text, _ in [Proposal(kind: .idea, title: text)] }

        // Stale stop tap while idle must never start a recording.
        widget.stopActiveRecording()
        XCTAssertEqual(widget.phase, .idle)
        XCTAssertNil(store.widgetStatus)

        // Stop tap during .starting cancels preparation and prevents late mic activation.
        let startingRig = VoiceRig()
        let gate = VoicePermissionGate()
        startingRig.microphone = { await gate.wait() }
        let pendingStart = Task { await widget.start(startingRig.recorder) }
        defer { gate.reply(false) }
        await waitFor([gate.waiting])
        XCTAssertEqual(widget.phase, .starting)
        widget.stopActiveRecording()
        XCTAssertEqual(widget.phase, .idle)
        XCTAssertNil(store.widgetStatus)
        gate.reply(true)
        await pendingStart.value
        XCTAssertTrue(startingRig.inputs.isEmpty)
        XCTAssertFalse(startingRig.recorder.isRecording)

        // Stop tap during .listening stops audio synchronously and ignores repeated/stale taps.
        let rig = VoiceRig()
        await widget.start(rig.recorder)
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("桌面轻点立即停止", at: 1)
        XCTAssertEqual(widget.phase, .listening)
        widget.stopActiveRecording()
        XCTAssertEqual(widget.phase, .finishing)
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertFalse(rig.recorder.isRecording)
        XCTAssertEqual(store.widgetStatus?.phase, .processing)

        // Repeated stop while finishing is a no-op.
        widget.stopActiveRecording()
        XCTAssertEqual(input.endAudioCalls, 1)

        input.words("桌面轻点立即停止。", at: 2, final: true)
        await waitForWidgetSubmission(widget)
        XCTAssertEqual(widget.phase, .submitted)

        // Late stop after submission never starts a new recording.
        widget.stopActiveRecording()
        XCTAssertEqual(widget.phase, .submitted)
        XCTAssertEqual(rig.inputs.count, 1)
    }

    func testWidgetStopsAfterFourQuietSecondsOrAfterTheLastWordsEvenWithSteadyNoise() {
        var timer = WidgetPauseTimer(automatic: true)
        XCTAssertFalse(timer.shouldFinish(elapsed: .milliseconds(3999), transcript: "", level: 0))
        XCTAssertTrue(timer.shouldFinish(elapsed: .seconds(4), transcript: "", level: 0))
        timer = WidgetPauseTimer(automatic: true)
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(3), transcript: "", level: 0.7))
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(4), transcript: "灵感", level: 0.7))
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(7), transcript: "灵感，声音地图", level: 0.7))
        XCTAssertFalse(timer.shouldFinish(elapsed: .milliseconds(10999), transcript: "灵感，声音地图", level: 0.7))
        XCTAssertTrue(timer.shouldFinish(elapsed: .seconds(11), transcript: "灵感，声音地图", level: 0.7))
        timer = WidgetPauseTimer(automatic: true)
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(1), transcript: "记得", level: 0.1))
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(5), transcript: "记得", level: 0.8))
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(6), transcript: "记得买花", level: 0.2))
        XCTAssertTrue(timer.shouldFinish(elapsed: .seconds(10), transcript: "记得买花", level: 0))
        timer = WidgetPauseTimer(automatic: false)
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(1), transcript: "待办", level: 0))
        XCTAssertFalse(timer.shouldFinish(elapsed: .seconds(5), transcript: "待办", level: 0))
        XCTAssertTrue(timer.shouldFinish(elapsed: .seconds(60), transcript: "待办", level: 1))
    }

    @MainActor
    func testStaleIdleTapStopsBeforeReturningAndPublishesLatestClassification() async throws {
        let store = try Notebook(preview: true)
        let widget = store.widgetRecorder
        store.reviewEveryVoice = { false }
        store.voiceParserOverride = { text, _ in [try XCTUnwrap(LocalVoiceClassifier.classify(text))] }
        var history: [CaptureSnapshot] = []
        store.snapshotSink = { history.append($0); return true }
        let oldCard = WidgetVoiceIntent(snapshot: .empty, assistant: .alf)
        let samples: [(String, CaptureSnapshot.Category, String)] = [
            ("灵感，做一张能听的地图", .idea, "做一张能听的地图"), ("记得寄出样品", .task, "寄出样品")
        ]
        for (text, category, title) in samples {
            let rig = VoiceRig()
            await widget.start(rig.recorder)
            let input = try XCTUnwrap(rig.inputs.last)
            input.words(text, at: 1)
            await widget.handleWidgetTap(command: "busy", assistant: .alf)
            XCTAssertEqual(widget.phase, .listening)
            await widget.handleWidgetTap(command: oldCard.command, assistant: oldCard.assistant)
            XCTAssertEqual(input.endAudioCalls, 1)
            XCTAssertFalse(rig.recorder.isRecording)
            XCTAssertEqual(history.last?.phase, .processing)
            await widget.handleWidgetTap(command: oldCard.command, assistant: oldCard.assistant)
            let result = XCTestExpectation(description: "分类完成")
            store.snapshotSink = { snapshot in
                history.append(snapshot)
                if snapshot.phase == .result { result.fulfill() }
                return true
            }
            input.words(text, at: 2, final: true)
            await waitFor([result])
            XCTAssertEqual(history.suffix(4).map(\.phase), [.starting, .recording, .processing, .result])
            XCTAssertEqual(history.last?.category, category)
            XCTAssertEqual(history.last?.title, title)
        }
        XCTAssertEqual(store.visible.count, 2)
        XCTAssertTrue(store.voiceMemos.isEmpty)
    }

    @MainActor
    func testWidgetStartFailureHidesOldSuccessWithoutDeletingIt() async throws {
        let rig = VoiceRig()
        rig.startError = VoiceStartFailure.noAudioInput
        let store = try Notebook(preview: true)
        store.reviewEveryVoice = { false }
        store.voiceParserOverride = { _, _ in [Proposal(kind: .idea, title: "上次成功")] }
        let reference = Date(timeIntervalSinceReferenceDate: 123456)
        let old = try XCTUnwrap(store.enqueueVoice("上次成功", reference: reference))
        let job = try XCTUnwrap(store.voiceJobs[old.id]?.task)
        await job.value
        XCTAssertEqual(store.lastSnapshot?.phase, .result)
        XCTAssertEqual(store.lastSnapshot?.title, "上次成功")

        var snapshots: [CaptureSnapshot] = []
        store.snapshotSink = { snapshots.append($0); return true }
        await store.widgetRecorder.start(rig.recorder)

        XCTAssertEqual(snapshots.map(\.phase), [.starting, .failed])
        let starting = try XCTUnwrap(snapshots.first)
        let failure = CaptureSnapshot(phase: .failed, date: starting.date, failure: .input)
        XCTAssertEqual(snapshots.last, failure)
        XCTAssertEqual(store.widgetStatus, failure)
        XCTAssertEqual(store.voiceSnapshot(), failure)
        XCTAssertEqual(store.records.map(\.title), ["上次成功"])
    }

    @MainActor
    func testWidgetCanStartNewRecordingAfterRepeatedStartupFailures() async throws {
        let rig = VoiceRig()
        let store = try Notebook(preview: true)
        let widget = store.widgetRecorder
        store.reviewEveryVoice = { false }
        store.voiceParserOverride = { text, _ in [Proposal(kind: .idea, title: text)] }
        let old = try XCTUnwrap(store.enqueueVoice("上次成功", reference: .now))
        let job = try XCTUnwrap(store.voiceJobs[old.id]?.task)
        await job.value
        XCTAssertEqual(store.lastSnapshot?.phase, .result)
        XCTAssertEqual(store.lastSnapshot?.title, "上次成功")

        var snapshots: [CaptureSnapshot] = []
        store.snapshotSink = { snapshots.append($0); return true }
        defer { widget.cancel() }
        rig.startError = VoiceStartFailure.noAudioInput
        for attempt in 1...3 {
            let previousCount = snapshots.count
            await widget.start(rig.recorder)

            let published = snapshots.dropFirst(previousCount)
            let started = try XCTUnwrap(published.first)
            let failure = CaptureSnapshot(phase: .failed, date: started.date, failure: .input)
            XCTAssertEqual(Array(published), [CaptureSnapshot(phase: .starting, date: started.date), failure])
            XCTAssertEqual(store.voiceSnapshot(), failure)
            XCTAssertEqual(store.records.map(\.title), ["上次成功"])
            XCTAssertTrue(store.voiceMemos.isEmpty)
            XCTAssertEqual(rig.inputs.count, attempt)
            XCTAssertEqual(rig.inputs.last?.closeCalls, [true])
            XCTAssertTrue(rig.clock.pendingDelays.isEmpty)
        }

        rig.startError = nil
        let previousCount = snapshots.count
        await widget.start(rig.recorder)

        let published = snapshots.dropFirst(previousCount)
        let started = try XCTUnwrap(published.first)
        let recording = CaptureSnapshot(phase: .recording, date: started.date)
        XCTAssertEqual(Array(published), [CaptureSnapshot(phase: .starting, date: started.date), recording])
        XCTAssertEqual(store.voiceSnapshot(), recording)
        XCTAssertEqual(widget.phase, .listening)
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertNil(rig.recorder.errorMessage)
        XCTAssertEqual(rig.inputs.count, 4)
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("新录音", at: 1)
        XCTAssertEqual(rig.recorder.transcript, "新录音")
    }

    @MainActor
    func testWidgetStopTokenFinishesOnceAndExpiredReplyCannotReplaceTranscript() async throws {
        let rig = VoiceRig()
        let store = try Notebook(preview: true)
        let widget = store.widgetRecorder
        var snapshots: [CaptureSnapshot] = []
        store.snapshotSink = { snapshots.append($0); return true }
        let gate = VoicePermissionGate()
        var requests: [String] = []
        store.voiceParserOverride = { text, _ in
            requests.append(text)
            guard requests.count == 1 else { XCTFail("Duplicate submission"); return [] }
            // Simulate a provider that delivers a result even after cancellation.
            _ = await gate.wait()
            return [Proposal(kind: .task, title: "过期回调", needsReview: true)]
        }

        await widget.start(rig.recorder)
        let input = try XCTUnwrap(rig.inputs.last)
        let recording = try XCTUnwrap(snapshots.last)
        XCTAssertEqual(recording.phase, .recording)
        XCTAssertEqual(store.widgetStatus, recording)
        input.words("明天交", at: 1)
        widget.finishIfCurrent(WidgetVoiceRoute.token(recording.date.addingTimeInterval(-1)))
        XCTAssertEqual(widget.phase, .listening)
        XCTAssertTrue(rig.recorder.isRecording)
        XCTAssertEqual(input.endAudioCalls, 0)

        // The processing snapshot may do file I/O. Even before that, the mic
        // must already be off, with the recognizer waiting for the last words.
        store.snapshotSink = { snapshot in
            if snapshot.phase == .processing {
                XCTAssertEqual(input.endAudioCalls, 1)
                XCTAssertFalse(rig.recorder.isRecording)
                XCTAssertTrue(input.closeCalls.isEmpty)
            }
            snapshots.append(snapshot)
            return true
        }
        let token = FinishWidgetRecordingIntent(sessionID: WidgetVoiceRoute.token(recording.date)).sessionID
        XCTAssertEqual(token, WidgetVoiceIntent(snapshot: recording).command)
        XCTAssertEqual(token, WidgetVoiceRoute.token(recording.date))
        widget.finishIfCurrent(token)
        XCTAssertEqual(widget.phase, .finishing)
        XCTAssertEqual(store.widgetStatus?.phase, .processing)
        // No clock advance or actor yield: manual stop is synchronous.
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertTrue(requests.isEmpty)
        widget.finishIfCurrent(token)
        widget.finish()
        XCTAssertFalse(rig.recorder.isRecording)
        input.words("明天交报告。", at: 2, final: true)
        input.words("重复的最终结果", at: 3, final: true)
        await waitFor([gate.waiting])
        defer { gate.reply(false) }
        widget.finishIfCurrent(token)
        XCTAssertEqual(widget.phase, .submitted)
        XCTAssertNil(store.widgetStatus)
        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertEqual(input.closeCalls, [false])
        XCTAssertEqual(requests, ["明天交报告。"])
        XCTAssertEqual(store.voiceMemos.count, 1)
        let memo = try XCTUnwrap(store.voiceMemos.first)
        XCTAssertEqual(memo.reference, recording.date)
        let id = memo.id
        let job = try XCTUnwrap(store.voiceJobs[id]?.task)
        store.expireVoice(id)
        gate.reply(true)
        await job.value

        XCTAssertEqual(snapshots.map(\.phase), [.starting, .recording, .processing, .review])
        XCTAssertEqual(snapshots.last?.title, "明天交报告")
        XCTAssertTrue(store.processingVoiceIDs.isEmpty)
        XCTAssertEqual(store.voiceMemos.map(\.text), ["明天交报告。"])
        XCTAssertNotNil(store.voiceMemos.first?.problem)
        XCTAssertTrue(store.voiceMemos.first?.suggestions.first?.needsReview == true)
        XCTAssertTrue(store.records.isEmpty)
    }

    @MainActor
    func testWidgetCancelIgnoresOldCallbacksDuringTheNextTake() async throws {
        let rig = VoiceRig()
        let store = try widgetStoreWithoutParsing()
        let widget = store.widgetRecorder
        await widget.start(rig.recorder)
        let first = try XCTUnwrap(rig.inputs.last)
        first.words("取消这条", at: 1)
        widget.cancel()
        XCTAssertEqual(widget.phase, .idle)
        XCTAssertNil(store.widgetStatus)
        XCTAssertEqual(store.lastSnapshot?.phase, .idle)
        XCTAssertEqual(first.closeCalls, [true])
        XCTAssertTrue(rig.recorder.transcript.isEmpty)

        await widget.start(rig.recorder)
        let second = try XCTUnwrap(rig.inputs.last)
        second.words("第二条", at: 1)
        first.words("迟到的原文", at: 2, final: true)
        first.emit(.interrupted)
        rig.clock.fire(0, evenIfCancelled: true)
        XCTAssertEqual(widget.phase, .listening)
        XCTAssertEqual(rig.recorder.transcript, "第二条")
        XCTAssertEqual(second.endAudioCalls, 0)
        widget.cancel()
        XCTAssertTrue(store.voiceMemos.isEmpty)
        XCTAssertTrue(store.records.isEmpty)
    }

    @MainActor
    func testWidgetInterruptionSubmitsFinalWordsForManualReview() async throws {
        let rig = VoiceRig()
        let store = try widgetStoreWithoutParsing()
        let widget = store.widgetRecorder
        await widget.start(rig.recorder)
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("晚上去", at: 1)
        input.emit(.interrupted)
        XCTAssertEqual(widget.phase, .finishing)
        input.words("晚上去取快递。", at: 2, final: true)
        await waitForWidgetSubmission(widget)

        XCTAssertEqual(input.endAudioCalls, 1)
        XCTAssertEqual(input.closeCalls, [false])
        XCTAssertEqual(store.voiceMemos.map(\.text), ["晚上去取快递。"])
        XCTAssertTrue(store.voiceMemos.first?.problem?.contains("中断") == true)
        XCTAssertEqual(store.lastSnapshot?.phase, .failed)
        XCTAssertNil(store.widgetStatus)
    }

    @MainActor
    func testWidgetFinalTimeoutKeepsPartialDespiteLateRecognition() async throws {
        let rig = VoiceRig()
        let store = try widgetStoreWithoutParsing()
        let widget = store.widgetRecorder
        await widget.start(rig.recorder)
        let input = try XCTUnwrap(rig.inputs.last)
        input.words("保留部分原文", at: 1)
        let ended = XCTestExpectation(description: "widget waiting for final words")
        input.onEndAudio = { ended.fulfill() }
        widget.finish()
        await waitFor([ended])
        XCTAssertEqual(rig.clock.pendingDelays, [.seconds(6)])
        rig.clock.fire(1)
        input.words("超时后才返回的结果", at: 2, final: true)
        await waitForWidgetSubmission(widget)

        XCTAssertEqual(input.closeCalls, [true])
        XCTAssertEqual(store.voiceMemos.map(\.text), ["保留部分原文"])
        XCTAssertTrue(store.voiceMemos.first?.problem?.contains("超时") == true)
        XCTAssertEqual(store.lastSnapshot?.phase, .failed)
        XCTAssertNil(store.widgetStatus)
    }

    @MainActor
    private func widgetStoreWithoutParsing() throws -> Notebook {
        let store = try Notebook(preview: true)
        store.voiceParserOverride = { _, _ in
            XCTFail("Cancelled or interrupted recordings must not be sent for classification")
            return []
        }
        return store
    }

    @MainActor
    private func waitForWidgetSubmission(_ widget: WidgetRecorder) async {
        let submitted = XCTestExpectation(description: "widget submitted transcript")
        let observation = widget.$phase.filter { $0 == .submitted }.prefix(1).sink { _ in submitted.fulfill() }
        await waitFor([submitted])
        observation.cancel()
    }

    @MainActor
    private func waitFor(_ expectations: [XCTestExpectation], file: StaticString = #filePath, line: UInt = #line) async {
        let result = await XCTWaiter.fulfillment(of: expectations, timeout: 5)
        XCTAssertEqual(result, .completed, "Unmet expectations: \(expectations.map(\.expectationDescription))",
                       file: file, line: line)
    }

    @MainActor
    private func stopAndWait(_ rig: VoiceRig, _ input: VoiceInputStub) async -> VoiceFinish {
        let ended = XCTestExpectation(description: "microphone stopped and EOF sent")
        input.onEndAudio = { ended.fulfill() }
        let pending = VoiceFinish(rig.recorder)
        await waitFor([ended])
        input.onEndAudio = nil
        return pending
    }
}

@MainActor
private final class VoiceRig {
    let clock = VoiceManualClock()
    var microphone: @MainActor () async -> Bool = { true }
    var speech: @MainActor () async -> VoicePermission = { .authorized }
    var onDevice = true
    var startError: Error?
    private(set) var inputs: [VoiceInputStub] = []
    private(set) var speechRequests = 0

    lazy var recorder = VoiceRecorder(environment: .init(
        requestMicrophone: { [unowned self] in await self.microphone() },
        requestSpeech: { [unowned self] in
            self.speechRequests += 1
            return await self.speech()
        },
        makeCapture: { [unowned self] _ in
            let input = VoiceInputStub(onDevice: self.onDevice, startError: self.startError)
            self.inputs.append(input)
            return input
        },
        schedule: { [clock = self.clock] in clock.schedule($0, $1) }
    ))
}

@MainActor
private final class VoiceInputStub: VoiceCapture {
    let onDevice: Bool
    let startError: Error?
    var inputIsValid = true
    var onEndAudio: (() -> Void)?
    var onClose: (() -> Void)?
    private var receive: VoiceReceiver?
    private(set) var endAudioCalls = 0
    private(set) var closeCalls: [Bool] = []

    init(onDevice: Bool, startError: Error?) {
        self.onDevice = onDevice
        self.startError = startError
    }

    func start(receive: @escaping VoiceReceiver) throws {
        self.receive = receive
        if let startError { throw startError }
    }

    func stopMicrophone(endAudio: Bool) {
        if endAudio {
            endAudioCalls += 1
            onEndAudio?()
        }
    }

    func close(cancelRecognition: Bool) {
        closeCalls.append(cancelRecognition)
        onClose?()
        // Keep the receiver: tests can emulate a framework callback already queued before teardown.
    }

    func emit(_ event: VoiceEvent) { receive?(event) }

    func words(_ text: String, at time: TimeInterval, final: Bool = false,
               range: ClosedRange<TimeInterval>? = nil, failed: Bool = false) {
        emit(.recognition(.init(text: text, isFinal: final, time: time, range: range), failed: failed))
    }
}

@MainActor
private final class VoiceManualClock {
    private struct Entry {
        let delay: Duration
        let action: VoiceAction
        var cancelled = false
        var fired = false
    }

    private var entries: [Entry] = []
    var pendingDelays: [Duration] { entries.filter { !$0.cancelled && !$0.fired }.map(\.delay) }

    func schedule(_ delay: Duration, _ action: @escaping VoiceAction) -> VoiceAction {
        let index = entries.count
        entries.append(.init(delay: delay, action: action))
        return { [weak self] in self?.entries[index].cancelled = true }
    }

    func fire(_ index: Int, evenIfCancelled: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        guard entries.indices.contains(index) else {
            XCTFail("No scheduled timer at index \(index)", file: file, line: line)
            return
        }
        guard !entries[index].fired, evenIfCancelled || !entries[index].cancelled else { return }
        entries[index].fired = true
        let action = entries[index].action
        action()
    }
}

@MainActor
private final class VoiceFinish {
    let entered = XCTestExpectation(description: "finish task entered")
    let done = XCTestExpectation(description: "finish returned")
    private(set) var value: String?

    init(_ recorder: VoiceRecorder) {
        Task { @MainActor in
            entered.fulfill()
            value = await recorder.finish()
            done.fulfill()
        }
    }
}

@MainActor
private final class VoicePermissionGate {
    let waiting = XCTestExpectation(description: "permission request is pending")
    private var continuation: CheckedContinuation<Bool, Never>?

    func wait() async -> Bool {
        await withCheckedContinuation {
            continuation = $0
            waiting.fulfill()
        }
    }

    func reply(_ allowed: Bool) {
        let pending = continuation
        continuation = nil
        pending?.resume(returning: allowed)
    }
}
