import ActivityKit
import AVFoundation
import Combine
import Speech
import SwiftData
import UIKit

/// Keep only the last outcome, including a sanitized operation and numeric code,
/// in the private app container. No transcript, audio, route ID or NSError payload.
enum WidgetTapReport {
    static let key = "lastWidgetTap"

    static func save(_ status: String) {
        let time = Date.now.formatted(date: .abbreviated, time: .standard)
        UserDefaults.standard.set("\(time) · \(status)", forKey: key)
    }
}

/// Measure pauses on a monotonic clock. Once recognition is producing text,
/// a constant fan or background music must not keep the take alive for a minute.
struct WidgetPauseTimer {
    let automatic: Bool
    private var words = ""
    private var previousLevel = 0.0
    private var lastVoice: Duration = .zero

    init(automatic: Bool) { self.automatic = automatic }

    mutating func shouldFinish(elapsed: Duration, transcript: String, level: Double) -> Bool {
        // A new burst just before the deadline may not have a transcript yet.
        let speechOnset = level >= 0.37 && (previousLevel < 0.30 || level - previousLevel >= 0.12)
        previousLevel = level
        if transcript != words || speechOnset || (words.isEmpty && level >= 0.37) {
            words = transcript
            lastVoice = elapsed
        }
        return elapsed >= .seconds(60) || (words.isEmpty && elapsed >= .seconds(12)) ||
            (automatic && elapsed - lastVoice >= .seconds(4))
    }
}

/// One microphone owner for the app-side AppIntent, Live Activity and legacy
/// sheet. Neither a widget timeline nor a disappearing view owns this work.
@MainActor final class WidgetRecorder: ObservableObject {
    enum Phase: Equatable {
        case idle, starting, listening, finishing, submitted, failure(String)
    }
    private typealias Recording = Activity<WidgetRecordingAttributes>
    private unowned let store: Notebook
    @Published private(set) var phase = Phase.idle
    @Published private(set) var input = VoiceRecorder()
    private var activity: Recording?
    private static var endingActivities = Set<String>()
    private var started = Date.distantPast
    private var checkpoint: VoiceMemo?
    private var watch: Task<Void, Never>?
    private let tail = BackgroundLease()

    init(store: Notebook) { self.store = store }

    static func endAbandonedActivities() {
        // Called only when constructing the process-wide Notebook, before a
        // new take can exist. Do not leave a stale Stop control after a crash.
        for old in Recording.activities { retire(old) }
    }

    private static func retire(_ old: Recording) {
        guard endingActivities.insert(old.id).inserted else { return }
        Task { @MainActor in
            await old.end(nil, dismissalPolicy: .immediate)
            endingActivities.remove(old.id)
        }
    }

    private var occupied: Bool { phase == .starting || phase == .listening || phase == .finishing }
    private var token: String { WidgetVoiceRoute.token(started) }

    static var hasWidgetAccess: Bool {
        AVAudioApplication.shared.recordPermission == .granted &&
        SFSpeechRecognizer.authorizationStatus() == .authorized &&
        ActivityAuthorizationInfo().areActivitiesEnabled
    }

    var tapDescription: String {
        if store.widgetStatus?.phase == .setup { return "需要授权" }
        switch phase {
        case .starting: return "准备录音"
        case .listening: return "已开始录音"
        case .finishing, .submitted: return "录音已停止，正在整理"
        case .failure(let message): return message
        case .idle: return "已收到点击"
        }
    }

    /// The same idle button can arrive twice before WidgetKit redraws, or
    /// indefinitely when a re-signed widget has no shared container. Treat it
    /// as a toggle. An explicit stop, however, may only stop its own session.
    func handleWidgetTap(command: String, assistant: CaptureAssistant?) async {
        guard command != "busy", phase != .starting, phase != .finishing else { return }
        if command != "start" {
            finishIfCurrent(command)
            return
        }
        if phase == .listening {
            finish()
            return
        }
        guard store.voiceSnapshot().resolved(at: .now).phase != .processing else { return }
        guard Self.hasWidgetAccess else { store.refreshWidgetAccess(); return }
        // Read the shared appearance only when actually starting a direct take.
        let selected = assistant ?? CaptureSnapshotStore.appearance().assistant
        await start(VoiceRecorder(liveActivity: true), widgetAssistant: selected)
    }

    func startInApp() async { await start(VoiceRecorder()) }

    func start(_ recorder: VoiceRecorder, widgetAssistant: CaptureAssistant? = nil) async {
        guard !occupied else { return }
        phase = .starting
        started = Date()
        input = recorder
        store.widgetStatus = CaptureSnapshot(phase: .starting, date: started)
        store.publishVoiceSnapshot()
        if let widgetAssistant {
            // A second tap can arrive before ActivityKit has dismissed the failed take.
            // Don't race that dismissal or wait indefinitely inside perform().
            for _ in 0..<20 where !Self.endingActivities.isEmpty {
                try? await Task.sleep(for: .milliseconds(50))
                guard input === recorder, phase == .starting, !Task.isCancelled else { break }
            }
            guard input === recorder, phase == .starting else { return }
            guard !Task.isCancelled, Self.endingActivities.isEmpty else {
                failStart("上一条实时活动还在结束，请稍后再点。", reason: .activity)
                return
            }
            let attributes = WidgetRecordingAttributes(sessionID: token, startedAt: started, assistant: widgetAssistant)
            do {
                // One neutral session timer, no second Island presentation for a
                // preparing → recording update. The card shows actual mic state.
                activity = try Recording.request(attributes: attributes,
                    content: ActivityContent(state: .init(), staleDate: started.addingTimeInterval(65)), pushType: nil)
            } catch {
                failStart("无法启动实时活动（代码 \((error as NSError).code)），请检查系统设置。", reason: .activity)
                return
            }
            await Task.yield()
            guard input === recorder, phase == .starting else { return }
            guard activity?.activityState == .active else {
                failStart("实时活动未激活，请再点一次。", reason: .activity)
                return
            }
        }
        recorder.finishOnBackground = true
        await recorder.start()
        guard input === recorder, phase == .starting else { return }
        // A single bounded retry within this same user action, only when iOS
        // rejected activation before opening the mic. Never resume an interrupted take.
        if widgetAssistant != nil, recorder.retryAfterActivityStart, !recorder.isRecording {
            try? await Task.sleep(for: .milliseconds(250))
            guard input === recorder, phase == .starting else { return }
            if !Task.isCancelled, activity?.activityState == .active, Self.hasWidgetAccess {
                await recorder.start()
                guard input === recorder, phase == .starting else { return }
            }
        }
        guard recorder.isRecording else {
            failStart(recorder.errorMessage ?? "录音启动已中止，请再试一次。", reason: recorder.failure)
            return
        }
        if let activity, activity.activityState != .active {
            recorder.cancel()
            failStart("实时活动已结束，录音已停止。", reason: .activity)
            return
        }
        store.widgetStatus = CaptureSnapshot(phase: .recording, date: started)
        phase = .listening
        recorder.didStop = { [weak self] in self?.finish(reason: .system) }
        store.publishVoiceSnapshot()
        let autoStop = widgetAssistant != nil || (UserDefaults.standard.object(forKey: "endOnPause") as? Bool ?? true)
        watch = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            var timer = WidgetPauseTimer(automatic: autoStop)
            var lastSaved = start
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, self.input === recorder, self.phase == .listening else { return }
                if let activity = self.activity, activity.activityState != .active {
                    self.finish(reason: .system); return
                }
                let words = recorder.transcript
                if !words.isEmpty && (self.checkpoint == nil || lastSaved.duration(to: clock.now) >= .seconds(2)) {
                    self.checkpoint = self.store.checkpointVoice(words, reference: self.started, previous: self.checkpoint)
                    lastSaved = clock.now
                }
                if timer.shouldFinish(elapsed: start.duration(to: clock.now), transcript: words, level: recorder.level) {
                    self.finish(reason: .automatic); return
                }
            }
        }
    }

    private func failStart(_ message: String, reason: CaptureSnapshot.Failure?) {
        endActivity()
        phase = .failure(message)
        store.widgetStatus = CaptureSnapshot(phase: .failed, date: started, failure: reason)
        store.publishVoiceSnapshot()
    }

    func stopActiveRecording() {
        // The activity is visible before audio authorization has returned.
        if phase == .starting {
            cancel()
            WidgetTapReport.save("已取消准备录音")
        } else if phase == .listening {
            finish()
        }
    }

    func finishIfCurrent(_ command: String) {
        guard command == token else { return }
        stopActiveRecording()
    }

    private enum StopReason: String {
        case manual = "手动停止", automatic = "自动停止", system = "系统结束"
    }

    func finish() { finish(reason: .manual) }

    private func finish(reason: StopReason) {
        guard phase == .listening else { return }
        phase = .finishing
        watch?.cancel(); watch = nil
        input.didStop = nil
        // Ask before shutting down audio. The final recognizer callback can
        // arrive several seconds after the user has gone back to the desktop.
        tail.begin("念时 · 完成转写") { [weak self] in
            guard let self, self.phase == .finishing else { return }
            let partial = self.input.transcript
            self.input.cancel()
            self.submit(partial, problem: "转写被中断，请核对已识别的文字。")
        }
        // Stop synchronously before any group I/O, timeline reload, or final
        // transcription. The activity is only needed while the mic is live.
        input.stopInput()
        if activity != nil {
            endActivity()
            WidgetTapReport.save(reason.rawValue + "，麦克风已关闭")
        }
        store.widgetStatus = CaptureSnapshot(phase: .processing)
        store.publishVoiceSnapshot()
        Task { @MainActor [input] in
            let final = await input.finish()
            guard self.input === input, phase == .finishing else { return }
            submit(final, problem: input.errorMessage)
        }
    }

    private func submit(_ text: String, problem: String?) {
        defer { tail.end() }
        let savedPartial = checkpoint
        checkpoint = nil
        let result = text.isEmpty ? (savedPartial?.text ?? "") : text
        let empty = result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty {
            phase = .failure(problem ?? "没有听清，请再试一次。")
        } else if store.enqueueVoice(result, reference: started, problem: problem, checkpoint: savedPartial) != nil {
            phase = .submitted
        } else {
            phase = .failure("本机保存失败，请先复制转写文字。")
        }
        let reason: CaptureSnapshot.Failure = empty ? (input.failure ?? (problem == nil ? .silence : .speech)) : .storage
        store.widgetStatus = phase == .submitted ? nil : CaptureSnapshot(phase: .failed, date: started, failure: reason)
        store.publishVoiceSnapshot()
    }

    func cancel() {
        guard phase == .listening || phase == .starting else { return }
        input.didStop = nil
        watch?.cancel(); watch = nil
        input.cancel()
        if let checkpoint {
            store.container.mainContext.delete(checkpoint)
            if !store.persist() { store.voiceMemos.insert(checkpoint, at: 0) }
            self.checkpoint = nil
        }
        endActivity()
        store.widgetStatus = nil
        phase = .idle
        store.publishVoiceSnapshot()
    }

    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Self.retire(activity)
    }
}
