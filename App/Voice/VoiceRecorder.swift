import AVFoundation
import Combine
import Foundation
import Speech
import UIKit

// Keep the permission, capture and timer boundaries injectable; the tests run the real recorder.
typealias VoiceAction = @MainActor @Sendable () -> Void
typealias VoiceReceiver = @MainActor @Sendable (VoiceEvent) -> Void

@MainActor
protocol VoiceCapture: AnyObject, Sendable {
    var onDevice: Bool { get }
    var inputIsValid: Bool { get }
    func start(receive: @escaping VoiceReceiver) throws
    func stopMicrophone(endAudio: Bool)
    func close(cancelRecognition: Bool)
}

nonisolated enum VoicePermission: Equatable, Sendable {
    case authorized, denied, restricted
}

nonisolated enum VoiceStartFailure: Error {
    case background, recognizerUnavailable, microphoneInUse, noAudioInput

    var message: String {
        switch self {
        case .background: return "请回到念时后再开始录音。"
        case .recognizerUnavailable: return "普通话语音识别暂不可用，请稍后重试。"
        case .microphoneInUse: return "已有一条语音速记正在录音，请先结束。"
        case .noAudioInput: return "当前没有可用的麦克风输入，请检查蓝牙或其他音频设备。"
        }
    }
}

@MainActor
final class VoiceRecorder: ObservableObject {
    @Published var transcript = ""
    var didStop: VoiceAction?
    var finishOnBackground = false
    @Published var isRecording = false {
        didSet { if oldValue && !isRecording { didStop?() } }
    }
    @Published var isStarting = false
    @Published var errorMessage: String?
    private(set) var failure: CaptureSnapshot.Failure?
    private(set) var retryAfterActivityStart = false
    @Published var level: Double = 0

    struct Environment {
        var requestMicrophone: @MainActor () async -> Bool
        var requestSpeech: @MainActor () async -> VoicePermission
        var makeCapture: @MainActor (UUID) throws -> any VoiceCapture
        // Returns a cancellation action. Scheduled actions never run inline.
        var schedule: @MainActor (Duration, @escaping VoiceAction) -> VoiceAction
    }

    @MainActor
    private final class Take {
        enum Phase: Equatable { case authorizing, capturing, draining }

        let id = UUID()
        var phase = Phase.authorizing
        var capture: (any VoiceCapture)?
        var words: VoiceWords?
        var hasFrames = false
        var timer: VoiceAction?
        var waiters: [CheckedContinuation<String, Never>] = []

        func cancelTimer() {
            let cancel = timer
            timer = nil
            cancel?()
        }

        func close(cancelRecognition: Bool, text: String) {
            cancelTimer()
            let capture = capture
            self.capture = nil
            let waiters = waiters
            self.waiters.removeAll()
            capture?.close(cancelRecognition: cancelRecognition)
            for waiter in waiters { waiter.resume(returning: text) }
        }
    }

    private let environment: Environment
    private var take: Take?

    convenience init(liveActivity: Bool = false) {
        self.init(environment: Self.systemEnvironment(liveActivity: liveActivity))
    }

    init(environment: Environment) { self.environment = environment }

    deinit {
        if let take { DispatchQueue.main.async { take.close(cancelRecognition: true, text: "") } }
    }

    func start() async {
        guard take == nil, !Task.isCancelled else { return }
        let active = Take()
        let id = active.id
        take = active
        transcript = ""
        errorMessage = nil
        failure = nil
        retryAfterActivityStart = false
        level = 0
        isStarting = true

        await withTaskCancellationHandler {
            await authorizeAndStart(active)
        } onCancel: { [weak self] in
            // A system permission prompt cannot be dismissed by task cancellation.
            DispatchQueue.main.async { [weak self] in
                guard let self, let pending = self.take, pending.id == id,
                      pending.phase == .authorizing else { return }
                self.complete(pending)
            }
        }
    }

    private func authorizeAndStart(_ active: Take) async {
        guard canContinueStarting(active) else { return }
        let microphoneOK = await environment.requestMicrophone()
        guard canContinueStarting(active) else { return }
        guard microphoneOK else {
            failure = .input
            complete(active, error: "没有麦克风权限。请在「设置」中允许念时使用麦克风。")
            return
        }

        let speech = await environment.requestSpeech()
        guard canContinueStarting(active) else { return }
        guard speech == .authorized else {
            failure = .speech
            complete(active, error: speech == .restricted
                ? "这台设备限制了语音识别。"
                : "没有语音识别权限。请在「设置」中允许念时使用语音识别。")
            return
        }

        do {
            let capture = try environment.makeCapture(active.id)
            active.capture = capture
            active.words = VoiceWords(onDevice: capture.onDevice)
            active.phase = .capturing
            let id = active.id
            try capture.start { [weak self] event in self?.receive(event, id: id) }
            guard take === active, active.phase == .capturing else { return }
            guard !Task.isCancelled else { complete(active); return }
            isStarting = false
            isRecording = true
            if !active.hasFrames {
                active.timer = environment.schedule(.seconds(3)) { [weak self] in
                    guard let self, let active = self.take, active.id == id,
                          active.phase == .capturing, !active.hasFrames else { return }
                    self.failure = .input
                    self.beginDrain(active, reason: "没有收到麦克风音频，请检查音频输入设备。")
                }
            }
        } catch let audio as VoiceAudioError {
            failure = audio.stage == .engine ? .engine : .session
            retryAfterActivityStart = audio.retryAfterActivityStart
            complete(active, error: audio.message)
        } catch let problem as VoiceStartFailure {
            failure = problem == .recognizerUnavailable ? .speech : .input
            complete(active, error: problem.message)
        } catch {
            failure = .engine
            complete(active, error: VoiceAudioError(.engine, error).message)
        }
    }

    /// An intent must release the input before it returns, even when draining
    /// the recognizer continues in a separate task. beginDrain is idempotent.
    func stopInput() {
        if let take { beginDrain(take) }
    }

    /// Stops microphone capture immediately, then waits for the final recognition result or a bounded fallback.
    func finish() async -> String {
        guard let active = take else { return transcript }
        guard active.phase != .authorizing else {
            // Invalidate, but don't wait for a pending permission request.
            let text = transcript
            complete(active)
            return text
        }
        return await withCheckedContinuation { continuation in
            active.waiters.append(continuation)
            beginDrain(active)
        }
    }

    /// Discards this take, including the result of any concurrent finish().
    func cancel() {
        if let active = take {
            complete(active, discard: true)
        } else {
            if !transcript.isEmpty { transcript = "" }
            if errorMessage != nil { errorMessage = nil }
        }
    }

    private func canContinueStarting(_ active: Take) -> Bool {
        guard take === active else { return false }
        if Task.isCancelled {
            complete(active)
            return false
        }
        return true
    }

    private func receive(_ event: VoiceEvent, id: UUID) {
        guard let active = take, active.id == id else { return }
        switch event {
        case let .recognition(update, failed):
            if let update, let merged = active.words?.accept(update), transcript != merged {
                transcript = merged
            }
            if failed {
                if failure == nil { failure = .speech }
                complete(active, error: transcript.isEmpty
                    ? "没能识别到语音，请检查麦克风或网络后重试。"
                    : "语音识别提前结束，已保留识别出的文字。")
            } else if update?.isFinal == true {
                complete(active, cancelRecognition: false)
            }
        case let .meter(value):
            guard active.phase == .capturing else { return }
            if !active.hasFrames {
                active.hasFrames = true // A zero-level buffer is silence, not a missing input.
                active.cancelTimer()
            }
            if value.isFinite {
                let target = max(0, min(1, value))
                let previous = level.isFinite ? max(0, min(1, level)) : 0
                level = previous + (target - previous) * (target > previous ? 0.6 : 0.3)
            }
        case .interrupted:
            beginDrain(active, reason: "录音被系统中断。")
        case .routeChanged, .configurationChanged:
            // Ignore notifications from our own activation if the input is still valid.
            if active.phase == .capturing, active.capture?.inputIsValid == false {
                beginDrain(active, reason: "麦克风输入已变化，录音已停止。")
            }
        case .formatChanged:
            beginDrain(active, reason: "麦克风音频格式已变化，录音已停止。")
        case .mediaServicesChanged:
            beginDrain(active, reason: "系统音频服务已中断。")
        case .backgrounded:
            beginDrain(active, reason: finishOnBackground ? nil : "念时进入后台，录音已停止。")
        }
    }

    private func beginDrain(_ active: Take, reason: String? = nil) {
        guard take === active, active.phase == .capturing else { return }
        active.phase = .draining
        active.cancelTimer()
        if let reason { errorMessage = reason }
        active.capture?.stopMicrophone(endAudio: true)
        // The backend may have delivered a terminal event while signaling EOF.
        guard take === active else { return }
        if isStarting { isStarting = false }
        if isRecording { isRecording = false }
        if level != 0 { level = 0 }
        let id = active.id
        active.timer = environment.schedule(.seconds(6)) { [weak self] in
            guard let self, let active = self.take, active.id == id, active.phase == .draining else { return }
            self.complete(active, error: self.transcript.isEmpty
                ? "等待语音识别超时，请重试。"
                : "等待最终识别结果超时，已保留已有文字。")
        }
    }

    private func complete(_ active: Take, error: String? = nil, cancelRecognition: Bool = true, discard: Bool = false) {
        guard take === active else { return }
        let result = discard ? "" : transcript
        take = nil // Ignore late callbacks, including callbacks triggered by closing the backend.
        active.close(cancelRecognition: cancelRecognition, text: result)
        if discard {
            if !transcript.isEmpty { transcript = "" }
            if errorMessage != nil { errorMessage = nil }
        } else if errorMessage == nil, let error {
            errorMessage = error
        }
        if isStarting { isStarting = false }
        if isRecording { isRecording = false }
        if level != 0 { level = 0 }
    }

    private static func systemEnvironment(liveActivity: Bool) -> Environment {
        Environment(
            requestMicrophone: {
                if liveActivity { return AVAudioApplication.shared.recordPermission == .granted }
                return await AVAudioApplication.requestRecordPermission()
            },
            requestSpeech: {
                if liveActivity { return SFSpeechRecognizer.authorizationStatus() == .authorized ? .authorized : .denied }
                return await requestSpeechAuthorization()
            },
            makeCapture: { id in
                guard liveActivity || UIApplication.shared.applicationState != .background else { throw VoiceStartFailure.background }
                guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
                      recognizer.isAvailable else { throw VoiceStartFailure.recognizerUnavailable }
                guard VoiceRun.audioOwner == nil else { throw VoiceStartFailure.microphoneInUse }
                return VoiceRun(id: id, recognizer: recognizer, liveActivity: liveActivity)
            },
            schedule: { delay, action in
                let task = Task { @MainActor in
                    do { try await Task.sleep(for: delay) } catch { return }
                    guard !Task.isCancelled else { return }
                    action()
                }
                return { task.cancel() }
            }
        )
    }

    nonisolated private static func requestSpeechAuthorization() async -> VoicePermission {
        let current = SFSpeechRecognizer.authorizationStatus()
        let status: SFSpeechRecognizerAuthorizationStatus
        if current == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        } else {
            status = current
        }
        switch status {
        case .authorized: return .authorized
        case .restricted: return .restricted
        default: return .denied
        }
    }
}

@MainActor
private final class VoiceRun: VoiceCapture {
    struct InputRoute: Equatable {
        let ports: [String]
        let sampleRate: Double
        let channels: Int

        static var current: Self {
            let session = AVAudioSession.sharedInstance()
            return Self(
                ports: session.currentRoute.inputs.map {
                    "\($0.uid):\($0.selectedDataSource?.dataSourceID.stringValue ?? "-")"
                },
                sampleRate: session.sampleRate,
                channels: session.inputNumberOfChannels
            )
        }
    }

    static var audioOwner: UUID?

    let id: UUID
    let engine = AVAudioEngine()
    let request = SFSpeechAudioBufferRecognitionRequest()
    let recognizer: SFSpeechRecognizer
    var onDevice: Bool { request.requiresOnDeviceRecognition }
    var inputIsValid: Bool { engine.isRunning && inputRoute == InputRoute.current }
    private var inputRoute: InputRoute?
    private var task: SFSpeechRecognitionTask?
    private var tap: VoiceTap?
    private var tappedNode: AVAudioInputNode?
    private var observers: [NSObjectProtocol] = []

    private let liveActivity: Bool
    init(id: UUID, recognizer: SFSpeechRecognizer, liveActivity: Bool) {
        self.liveActivity = liveActivity
        self.id = id
        self.recognizer = recognizer
        let local = recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = local
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
    }

    func start(receive: @escaping VoiceReceiver) throws {
        let audio = AVAudioSession.sharedInstance()
        try VoiceAudioSession.start(fromWidget: liveActivity, configure: { category, options in
            try audio.setCategory(category, mode: .default, options: options)
        }, activate: { try audio.setActive(true) })
        Self.audioOwner = id

        let route = InputRoute.current
        guard !route.ports.isEmpty, route.sampleRate.isFinite, route.sampleRate > 0, route.channels > 0 else {
            throw VoiceStartFailure.noAudioInput
        }
        inputRoute = route
        let node = engine.inputNode
        let hardware = node.inputFormat(forBus: 0)
        let stream = node.outputFormat(forBus: 0)
        guard hardware.sampleRate.isFinite, hardware.sampleRate > 0, hardware.channelCount > 0,
              stream.sampleRate.isFinite, stream.sampleRate > 0, stream.channelCount > 0 else {
            throw VoiceStartFailure.noAudioInput
        }

        observers = [
            Self.observe(AVAudioSession.interruptionNotification, object: audio, receive: receive) { notification in
                let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                return type == AVAudioSession.InterruptionType.began.rawValue ? .interrupted : nil
            },
            Self.observe(AVAudioSession.routeChangeNotification, object: audio, receive: receive) { _ in .routeChanged },
            Self.observe(.AVAudioEngineConfigurationChange, object: engine, receive: receive) { _ in .configurationChanged },
            Self.observe(AVAudioSession.mediaServicesWereLostNotification, receive: receive) { _ in .mediaServicesChanged },
            Self.observe(AVAudioSession.mediaServicesWereResetNotification, receive: receive) { _ in .mediaServicesChanged }
        ]
        if !liveActivity {
            observers.append(Self.observe(UIApplication.didEnterBackgroundNotification, receive: receive) { _ in .backgrounded })
        }

        recognizer.queue = .main
        task = recognizer.recognitionTask(with: request, resultHandler: Self.recognitionHandler(receive))
        let finalFormat = node.outputFormat(forBus: 0)
        guard route == InputRoute.current, finalFormat.isEqual(stream) else { throw VoiceStartFailure.noAudioInput }
        let tap = VoiceTap(request: request, format: finalFormat, receive: receive)
        self.tap = tap
        // Do not impose a sample rate, mono layout, or stale hardware format on a Bluetooth input node.
        node.installTap(onBus: 0, bufferSize: 1024, format: nil, block: tap.callback())
        tappedNode = node
        engine.prepare()
        do { try engine.start() }
        catch { throw VoiceAudioError(.engine, error) }
    }

    func stopMicrophone(endAudio: Bool) {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        tap?.seal()
        if let node = tappedNode {
            engine.stop()
            node.removeTap(onBus: 0)
            tappedNode = nil
        }
        tap = nil
        // Signal EOF only after in-flight appends finished, before deactivating the session.
        if endAudio {
            request.endAudio()
            // Flush accepted buffers now; do not cancel or discard the last words.
            if task?.state == .running { task?.finish() }
        }
        if Self.audioOwner == id {
            Self.audioOwner = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func close(cancelRecognition: Bool) {
        stopMicrophone(endAudio: false)
        if cancelRecognition { task?.cancel() }
        task = nil
    }

    // Framework callbacks can arrive off the main actor. Snapshot their inputs before hopping to it.
    nonisolated private static func recognitionHandler(_ receive: @escaping VoiceReceiver)
        -> (SFSpeechRecognitionResult?, Error?) -> Void {
        { result, error in
            let update = result.map(VoiceUpdate.init)
            let failed = error != nil
            DispatchQueue.main.async { receive(.recognition(update, failed: failed)) }
        }
    }

    nonisolated private static func observe(
        _ name: Notification.Name,
        object: AnyObject? = nil,
        receive: @escaping VoiceReceiver,
        event: @escaping @Sendable (Notification) -> VoiceEvent?
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { notification in
            guard let value = event(notification) else { return }
            DispatchQueue.main.async { receive(value) }
        }
    }
}

nonisolated enum VoiceEvent: Sendable {
    case recognition(VoiceUpdate?, failed: Bool)
    case meter(Double)
    case interrupted, routeChanged, configurationChanged, formatChanged, mediaServicesChanged, backgrounded
}

nonisolated private final class VoiceTap: @unchecked Sendable {
    private let request: SFSpeechAudioBufferRecognitionRequest
    private let sampleRate: Double
    private let channels: AVAudioChannelCount
    private let pcmFormat: AVAudioCommonFormat
    private let interleaved: Bool
    private let receive: VoiceReceiver
    private let lock = NSLock()
    private var accepting = true
    private var lastMeter: TimeInterval = -.infinity

    init(request: SFSpeechAudioBufferRecognitionRequest, format: AVAudioFormat, receive: @escaping VoiceReceiver) {
        self.request = request
        sampleRate = format.sampleRate
        channels = format.channelCount
        pcmFormat = format.commonFormat
        interleaved = format.isInterleaved
        self.receive = receive
    }

    func callback() -> AVAudioNodeTapBlock {
        { [self] buffer, _ in append(buffer) }
    }

    func seal() {
        lock.withLock { accepting = false }
    }

    private func append(_ buffer: AVAudioPCMBuffer) {
        guard buffer.frameLength > 0 else { return }
        lock.lock()
        guard accepting else { lock.unlock(); return }
        let format = buffer.format
        guard format.sampleRate == sampleRate, format.channelCount == channels,
              format.commonFormat == pcmFormat, format.isInterleaved == interleaved else {
            accepting = false
            lock.unlock()
            DispatchQueue.main.async { [receive] in receive(.formatChanged) }
            return
        }
        request.append(buffer)
        let now = ProcessInfo.processInfo.systemUptime
        let wantsMeter = now - lastMeter >= 0.045
        if wantsMeter { lastMeter = now }
        lock.unlock()
        if wantsMeter {
            let value = Self.meter(buffer)
            DispatchQueue.main.async { [receive] in receive(.meter(value)) }
        }
    }

    private static func meter(_ buffer: AVAudioPCMBuffer) -> Double {
        // AVAudioEngine's native input tap normally provides Float32 PCM.
        guard let samples = buffer.floatChannelData else { return 0 }
        let frames = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var peakPower = 0.0
        for channel in 0..<channels {
            var power = 0.0
            var count = 0
            for frame in stride(from: 0, to: frames, by: 4) {
                let sample = Double(samples[channel][frame * buffer.stride])
                power += sample * sample
                count += 1
            }
            if count > 0 { peakPower = max(peakPower, power / Double(count)) }
        }
        let db = 10 * log10(max(peakPower, 1e-8))
        return db.isFinite ? max(0, min(1, (db + 55) / 55)) : 0
    }
}

nonisolated struct VoiceUpdate: Sendable {
    let text: String
    let isFinal: Bool
    let time: TimeInterval
    let range: ClosedRange<TimeInterval>?

    init(text: String, isFinal: Bool, time: TimeInterval, range: ClosedRange<TimeInterval>? = nil) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isFinal = isFinal
        self.time = time
        self.range = range
    }

    init(_ result: SFSpeechRecognitionResult) {
        let transcription = result.bestTranscription
        var range: ClosedRange<TimeInterval>? = nil
        if let first = transcription.segments.first, let last = transcription.segments.last {
            let end = last.timestamp + last.duration
            if first.timestamp.isFinite, end.isFinite, last.duration > 0, first.timestamp <= end {
                range = first.timestamp...end
            }
        }
        self.init(text: transcription.formattedString, isFinal: result.isFinal,
                  time: ProcessInfo.processInfo.systemUptime, range: range)
    }
}

nonisolated private struct VoiceWords {
    let onDevice: Bool
    private var committed = ""
    private var last: VoiceUpdate?
    private var committedStart: TimeInterval?
    private var lastEdit: TimeInterval = 0

    init(onDevice: Bool) { self.onDevice = onDevice }

    mutating func accept(_ update: VoiceUpdate) -> String {
        guard !update.text.isEmpty else { return merged }
        if let last {
            let incoming = Self.key(update.text)
            let previous = Self.key(last.text)
            let prefix = Self.key(committed)
            let startsAfterPrevious: Bool
            if let old = last.range, let new = update.range {
                startsAfterPrevious = new.lowerBound >= old.upperBound - 0.1
                    && new.lowerBound > old.lowerBound + 0.25
            } else {
                startsAfterPrevious = false
            }
            // Some local recognizers reset after a pause without reporting segment times.
            let isUntimedReset = (last.range == nil || update.range == nil) && onDevice
                && update.time - lastEdit >= 0.7 && previous.count >= 7
                && !incoming.isEmpty && incoming.count <= previous.count / 2
                && previous.first != incoming.first

            let canCoverCommitted: Bool
            if let start = committedStart, let new = update.range {
                canCoverCommitted = new.lowerBound <= start + 0.25
            } else {
                canCoverCommitted = true // Without timing, rely on the normalized text prefix.
            }
            if startsAfterPrevious {
                lastEdit = update.time
                // Distinct timestamp ranges can legitimately contain exactly the same words.
                if committed.isEmpty { committedStart = last.range?.lowerBound }
                committed = merged
            } else if !prefix.isEmpty, incoming.count > prefix.count, incoming.hasPrefix(prefix), canCoverCommitted {
                committed = ""
                committedStart = nil
            } else if !prefix.isEmpty, incoming == prefix, let new = update.range, let current = last.range,
                      new.upperBound <= current.lowerBound + 0.1 {
                // A result covering only an earlier chunk must not erase the newer live chunk.
                return merged
            } else if isUntimedReset {
                if committed.isEmpty { committedStart = last.range?.lowerBound }
                committed = merged
            }
        }
        if last?.text != update.text { lastEdit = update.time }
        last = update
        return merged
    }

    private var merged: String {
        [committed, last?.text ?? ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func key(_ text: String) -> String {
        String(text.filter { $0.isLetter || $0.isNumber }).lowercased()
    }
}
