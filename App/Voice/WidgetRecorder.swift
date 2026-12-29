import ActivityKit
import AVFoundation
import Combine
import Speech
import SwiftData
import UIKit

/// Only the time and the outcome of the last desktop tap live in the private
/// app container. Neither transcripts nor system errors are diagnostic data.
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
    private var started = Date.distantPast
    private var checkpoint: VoiceMemo?
    private var watch: Task<Void, Never>?
    private let tail = BackgroundLease()

    init(store: Notebook) { self.store = store }

    static func endAbandonedActivities() {
        // Called only when constructing the process-wide Notebook, before a
        // new take can exist. Do not leave a stale Stop control after a crash.
        for old in Recording.activities {
            Task { await old.end(nil, dismissalPolicy: .immediate) }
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
        case .finishing, .submitted: return "正在整理"
        case .failure(let message): return message
        case .idle: return "已收到点击"
        }
    }

    /// The same idle button can arrive twice before WidgetKit redraws, or
    /// indefinitely when a re-signed widget has no shared container. Treat it
    /// as a toggle. An explicit stop, however, may only stop its own session.
    func handleWidgetTap(command: String, assistant: CaptureAssistant) async {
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
        await start(VoiceRecorder(liveActivity: true), widgetAssistant: assistant)
    }

    func startInApp() async { await start(VoiceRecorder()) }

    func start(_ recorder: VoiceRecorder, widgetAssistant: CaptureAssistant? = nil) async {
        guard !occupied else { return }
        phase = .starting
        started = Date()
        store.widgetStatus = CaptureSnapshot(phase: .starting, date: started)
        store.publishVoiceSnapshot()
        if let widgetAssistant {
            let attributes = WidgetRecordingAttributes(sessionID: token, startedAt: started, assistant: widgetAssistant)
            do {
                activity = try Recording.request(attributes: attributes,
                    content: ActivityContent(state: .init(), staleDate: started.addingTimeInterval(65)), pushType: nil)
            } catch {
                failStart("无法启动实时活动，请检查系统设置后再试。")
                return
            }
        }
        input = recorder
        recorder.finishOnBackground = true
        await recorder.start()
        guard input === recorder, phase == .starting else { return }
        guard recorder.isRecording else {
            failStart(recorder.errorMessage ?? "没有听清，请再试一次。")
            return
        }
        store.widgetStatus = CaptureSnapshot(phase: .recording, date: started)
        phase = .listening
        recorder.didStop = { [weak self] in
            self?.endActivity()
            self?.finish()
        }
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
                    self.finish(); return
                }
                let words = recorder.transcript
                if !words.isEmpty && (self.checkpoint == nil || lastSaved.duration(to: clock.now) >= .seconds(2)) {
                    self.checkpoint = self.store.checkpointVoice(words, reference: self.started, previous: self.checkpoint)
                    lastSaved = clock.now
                }
                if timer.shouldFinish(elapsed: start.duration(to: clock.now), transcript: words, level: recorder.level) {
                    self.finish(); return
                }
            }
        }
    }

    private func failStart(_ message: String) {
        endActivity()
        phase = .failure(message)
        store.widgetStatus = CaptureSnapshot(phase: .failed, date: started)
        store.publishVoiceSnapshot()
    }

    func finishIfCurrent(_ command: String) {
        guard command == token else { return }
        // The activity is visible before audio authorization has returned.
        if phase == .starting { cancel() } else { finish() }
    }

    func finish() {
        guard phase == .listening else { return }
        phase = .finishing
        watch?.cancel(); watch = nil
        // Ask before shutting down audio. The final recognizer callback can
        // arrive several seconds after the user has gone back to the desktop.
        tail.begin("念时 · 完成转写") { [weak self] in
            guard let self, self.phase == .finishing else { return }
            let partial = self.input.transcript
            self.input.cancel()
            self.submit(partial, problem: "转写被中断，请核对已识别的文字。")
        }
        store.widgetStatus = CaptureSnapshot(phase: .processing)
        store.publishVoiceSnapshot()
        input.stopInput()
        Task { @MainActor [input] in
            let final = await input.finish()
            guard self.input === input, phase == .finishing else { return }
            submit(final, problem: input.errorMessage)
        }
    }

    private func submit(_ text: String, problem: String?) {
        defer { tail.end() }
        input.didStop = nil
        endActivity()
        let savedPartial = checkpoint
        checkpoint = nil
        let result = text.isEmpty ? (savedPartial?.text ?? "") : text
        if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            phase = .failure(problem ?? "没有听清，请再试一次。")
        } else if store.enqueueVoice(result, reference: started, problem: problem, checkpoint: savedPartial) != nil {
            phase = .submitted
        } else {
            phase = .failure("本机保存失败，请先复制转写文字。")
        }
        store.widgetStatus = phase == .submitted ? nil : CaptureSnapshot(phase: .failed, date: started)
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
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
