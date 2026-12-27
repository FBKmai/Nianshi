import ActivityKit
import AVFoundation
import Combine
import Speech
import SwiftData
import UIKit

/// One microphone owner for the app-side AppIntent, Live Activity and fallback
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

    /// Return false only when the same tap should continue in the foreground.
    func startFromWidget() async -> Bool {
        guard !occupied else { return true }
        guard AVAudioApplication.shared.recordPermission == .granted,
              SFSpeechRecognizer.authorizationStatus() == .authorized,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        started = Date()
        let attributes = WidgetRecordingAttributes(sessionID: token, startedAt: started)
        do {
            activity = try Recording.request(attributes: attributes,
                content: ActivityContent(state: .init(), staleDate: started.addingTimeInterval(65)), pushType: nil)
        } catch { return false }
        await start(VoiceRecorder(liveActivity: true))
        if case .failure = phase { return false }
        return true
    }

    func startInApp() async { await start(VoiceRecorder()) }

    func start(_ recorder: VoiceRecorder) async {
        guard !occupied else { return }
        phase = .starting
        if activity == nil { started = Date() }
        input = recorder
        recorder.finishOnBackground = true
        await recorder.start()
        guard input === recorder, phase == .starting else { return }
        guard recorder.isRecording else {
            endActivity()
            phase = .failure(recorder.errorMessage ?? "没有听清，请再试一次。")
            return
        }
        store.widgetSaveFailedAt = nil
        store.widgetRecordingSince = started
        phase = .listening
        recorder.didStop = { [weak self] in
            self?.endActivity()
            self?.finish()
        }
        store.publishVoiceSnapshot()
        let autoStop = UserDefaults.standard.object(forKey: "endOnPause") as? Bool ?? true
        watch = Task { @MainActor [weak self] in
            let clock = ContinuousClock()
            let start = clock.now
            var words = "", lastVoice = start, lastSaved = start
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                guard let self, self.input === recorder, self.phase == .listening else { return }
                if let activity = self.activity, activity.activityState != .active {
                    self.finish(); return
                }
                if recorder.transcript != words || recorder.level >= 0.37 {
                    words = recorder.transcript; lastVoice = clock.now
                }
                if !words.isEmpty && (self.checkpoint == nil || lastSaved.duration(to: clock.now) >= .seconds(2)) {
                    self.checkpoint = self.store.checkpointVoice(words, reference: self.started, previous: self.checkpoint)
                    lastSaved = clock.now
                }
                let elapsed = start.duration(to: clock.now)
                if elapsed >= .seconds(60) || (words.isEmpty && elapsed >= .seconds(12)) ||
                    (autoStop && !words.isEmpty && lastVoice.duration(to: clock.now) >= .seconds(4)) {
                    self.finish(); return
                }
            }
        }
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
        store.widgetFinishingSince = Date()
        store.publishVoiceSnapshot()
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
        store.widgetRecordingSince = nil
        let savedPartial = checkpoint
        checkpoint = nil
        let result = text.isEmpty ? (savedPartial?.text ?? "") : text
        if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            phase = .failure(problem ?? "没有听清，请再试一次。")
        } else if store.enqueueVoice(result, reference: started, problem: problem, checkpoint: savedPartial) != nil {
            phase = .submitted
        } else {
            store.widgetSaveFailedAt = started
            phase = .failure("本机保存失败，请先复制转写文字。")
        }
        store.widgetFinishingSince = nil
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
        store.widgetRecordingSince = nil
        phase = .idle
        store.publishVoiceSnapshot()
    }

    private func endActivity() {
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }
}
