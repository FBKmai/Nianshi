import AVFoundation
import Combine
import Foundation
import Speech
import UIKit

@MainActor
final class VoiceRecorder: ObservableObject {
    @Published var transcript = ""
    @Published var isRecording = false
    @Published var isStarting = false
    @Published var errorMessage: String?
    @Published var level: Double = 0

    private var runID: UUID?
    private var run: VoiceRun?
    private var finishWaiters: [CheckedContinuation<String, Never>] = []

    init() {}

    deinit {
        if let run {
            DispatchQueue.main.async { run.close() }
        }
    }

    func start() async {
        guard runID == nil, !Task.isCancelled else { return }
        let id = UUID()
        runID = id
        transcript = ""
        errorMessage = nil
        level = 0
        isStarting = true

        let microphoneOK = await AVAudioApplication.requestRecordPermission()
        guard canContinueStarting(id) else { return }
        guard microphoneOK else {
            complete(error: "没有麦克风权限。请在「设置」中允许念时使用麦克风。")
            return
        }

        let speechAuthorization = await Self.requestSpeechAuthorization()
        guard canContinueStarting(id) else { return }
        guard speechAuthorization == .authorized else {
            complete(error: speechAuthorization == .restricted
                ? "这台设备限制了语音识别。"
                : "没有语音识别权限。请在「设置」中允许念时使用语音识别。")
            return
        }
        guard UIApplication.shared.applicationState != .background else {
            complete(error: "请回到念时后再开始录音。")
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")),
              recognizer.isAvailable else {
            complete(error: "普通话语音识别暂不可用，请稍后重试。")
            return
        }
        guard VoiceRun.audioOwner == nil else {
            complete(error: "已有一条语音速记正在录音，请先结束。")
            return
        }

        let active = VoiceRun(id: id, recognizer: recognizer)
        run = active
        do {
            try active.start { [weak self] event in self?.receive(event, id: id) }
            isStarting = false
            isRecording = true
            active.watchdog = Task { @MainActor [weak self, weak active] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, let active, self.run === active, !active.hasSamples else { return }
                self.beginDrain(reason: "没有收到麦克风声音，请检查音频输入设备。")
            }
        } catch {
            complete(error: error is VoiceRun.NoAudioInput
                ? "当前没有可用的麦克风输入，请检查蓝牙或其他音频设备。"
                : "无法开始录音，请检查麦克风是否被占用后重试。")
        }
    }

    /// Stops microphone capture immediately, then waits for the final recognition result or a bounded fallback.
    func finish() async -> String {
        guard run != nil else {
            if runID != nil { complete() } // Invalidate an outstanding permission request.
            return transcript
        }
        return await withCheckedContinuation { continuation in
            finishWaiters.append(continuation)
            beginDrain()
        }
    }

    /// Discards this take. Use finish() to keep it, including after a system interruption.
    func cancel() {
        transcript = ""
        errorMessage = nil
        complete()
    }

    nonisolated private static func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        guard current == .notDetermined else { return current }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
    }

    private func canContinueStarting(_ id: UUID) -> Bool {
        guard runID == id else { return false }
        if Task.isCancelled {
            complete()
            return false
        }
        return true
    }

    private func receive(_ event: VoiceEvent, id: UUID) {
        guard let active = run, active.id == id else { return }
        switch event {
        case let .recognition(update, failed):
            if let update {
                let merged = active.words.accept(update)
                if transcript != merged { transcript = merged }
                if update.isFinal {
                    complete(cancelRecognition: false)
                    return
                }
            }
            if failed {
                complete(error: transcript.isEmpty
                    ? "没能识别到语音，请检查麦克风或网络后重试。"
                    : "语音识别提前结束，已保留识别出的文字。")
            }
        case let .meter(value):
            guard !active.isDraining else { return }
            if !active.hasSamples {
                active.hasSamples = true
                active.watchdog?.cancel()
                active.watchdog = nil
            }
            let smoothed = level + (value - level) * (value > level ? 0.6 : 0.3)
            level = smoothed.isFinite ? max(0, min(1, smoothed)) : 0
        case .interrupted:
            beginDrain(reason: "录音被系统中断。")
        case .routeChanged, .configurationChanged:
            // Ignore delayed notifications from configuring our own session.
            if !active.engine.isRunning || active.inputRoute != VoiceRun.InputRoute.current {
                beginDrain(reason: "麦克风输入已变化，录音已停止。")
            }
        case .formatChanged:
            beginDrain(reason: "麦克风音频格式已变化，录音已停止。")
        case .mediaServicesChanged:
            beginDrain(reason: "系统音频服务已中断。")
        case .backgrounded:
            beginDrain(reason: "念时进入后台，录音已停止。")
        }
    }

    private func beginDrain(reason: String? = nil) {
        guard let active = run, !active.isDraining else { return }
        active.isDraining = true
        active.stopMicrophone(endAudio: true)
        isRecording = false
        level = 0
        if let reason { errorMessage = reason }
        active.watchdog = Task { @MainActor [weak self, weak active] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard let self, let active, self.run === active else { return }
            self.complete(error: self.transcript.isEmpty
                ? "等待语音识别超时，请重试。"
                : "等待最终识别结果超时，已保留已有文字。")
        }
    }

    private func complete(error: String? = nil, cancelRecognition: Bool = true) {
        run?.close(cancelRecognition: cancelRecognition)
        run = nil
        runID = nil
        isStarting = false
        isRecording = false
        level = 0
        if errorMessage == nil, let error { errorMessage = error }
        let result = transcript
        let waiters = finishWaiters
        finishWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: result) }
    }
}

@MainActor
private final class VoiceRun {
    struct NoAudioInput: Error {}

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

    typealias Receiver = @MainActor @Sendable (VoiceEvent) -> Void
    static var audioOwner: UUID?

    let id: UUID
    let engine = AVAudioEngine()
    let request = SFSpeechAudioBufferRecognitionRequest()
    let recognizer: SFSpeechRecognizer
    var words: VoiceWords
    var isDraining = false
    var hasSamples = false
    var watchdog: Task<Void, Never>?
    private(set) var inputRoute: InputRoute?
    private var task: SFSpeechRecognitionTask?
    private var tap: VoiceTap?
    private var tappedNode: AVAudioInputNode?
    private var observers: [NSObjectProtocol] = []

    init(id: UUID, recognizer: SFSpeechRecognizer) {
        self.id = id
        self.recognizer = recognizer
        let local = recognizer.supportsOnDeviceRecognition
        request.requiresOnDeviceRecognition = local
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        words = VoiceWords(onDevice: local)
    }

    func start(receive: @escaping Receiver) throws {
        let audio = AVAudioSession.sharedInstance()
        let bluetooth: AVAudioSession.CategoryOptions
        if #available(iOS 26.0, *) { bluetooth = .allowBluetoothHFP }
        else { bluetooth = .allowBluetooth }
        try audio.setCategory(.record, mode: .default, options: bluetooth)
        try audio.setActive(true)
        Self.audioOwner = id

        let route = InputRoute.current
        guard !route.ports.isEmpty, route.sampleRate.isFinite, route.sampleRate > 0, route.channels > 0 else {
            throw NoAudioInput()
        }
        inputRoute = route
        let node = engine.inputNode
        let hardware = node.inputFormat(forBus: 0)
        let stream = node.outputFormat(forBus: 0)
        guard hardware.sampleRate.isFinite, hardware.sampleRate > 0, hardware.channelCount > 0,
              stream.sampleRate.isFinite, stream.sampleRate > 0, stream.channelCount > 0 else {
            throw NoAudioInput()
        }

        observers = [
            Self.observe(AVAudioSession.interruptionNotification, object: audio, receive: receive) { notification in
                let type = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue
                return type == AVAudioSession.InterruptionType.began.rawValue ? .interrupted : nil
            },
            Self.observe(AVAudioSession.routeChangeNotification, object: audio, receive: receive) { _ in .routeChanged },
            Self.observe(.AVAudioEngineConfigurationChange, object: engine, receive: receive) { _ in .configurationChanged },
            Self.observe(AVAudioSession.mediaServicesWereLostNotification, receive: receive) { _ in .mediaServicesChanged },
            Self.observe(AVAudioSession.mediaServicesWereResetNotification, receive: receive) { _ in .mediaServicesChanged },
            Self.observe(UIApplication.didEnterBackgroundNotification, receive: receive) { _ in .backgrounded }
        ]

        recognizer.queue = .main
        task = recognizer.recognitionTask(with: request, resultHandler: Self.recognitionHandler(receive))
        let tap = VoiceTap(request: request, format: stream, receive: receive)
        self.tap = tap
        // Do not impose a sample rate, mono layout, or stale hardware format on a Bluetooth input node.
        guard route == InputRoute.current else { throw NoAudioInput() }
        node.installTap(onBus: 0, bufferSize: 1024, format: nil, block: tap.callback())
        tappedNode = node
        try engine.start()
    }

    func stopMicrophone(endAudio: Bool = false) {
        watchdog?.cancel()
        watchdog = nil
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
        if endAudio { request.endAudio() }
        if Self.audioOwner == id {
            Self.audioOwner = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    func close(cancelRecognition: Bool = true) {
        stopMicrophone()
        if cancelRecognition { task?.cancel() }
        task = nil
    }

    // Framework callbacks can arrive off the main actor. Snapshot their inputs before hopping to it.
    nonisolated private static func recognitionHandler(_ receive: @escaping Receiver)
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
        receive: @escaping Receiver,
        event: @escaping @Sendable (Notification) -> VoiceEvent?
    ) -> NSObjectProtocol {
        NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { notification in
            guard let value = event(notification) else { return }
            DispatchQueue.main.async { receive(value) }
        }
    }
}

nonisolated private enum VoiceEvent: Sendable {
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
    private let receive: VoiceRun.Receiver
    private let lock = NSLock()
    private var accepting = true
    private var lastMeter: TimeInterval = -.infinity

    init(request: SFSpeechAudioBufferRecognitionRequest, format: AVAudioFormat, receive: @escaping VoiceRun.Receiver) {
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

nonisolated private struct VoiceUpdate: Sendable {
    let text: String
    let isFinal: Bool
    let time: TimeInterval
    let range: ClosedRange<TimeInterval>?

    init(_ result: SFSpeechRecognitionResult) {
        let transcription = result.bestTranscription
        text = transcription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
        isFinal = result.isFinal
        time = ProcessInfo.processInfo.systemUptime
        if let first = transcription.segments.first, let last = transcription.segments.last,
           first.timestamp.isFinite, last.timestamp.isFinite, last.duration.isFinite,
           last.duration > 0, first.timestamp <= last.timestamp + last.duration {
            range = first.timestamp...(last.timestamp + last.duration)
        } else {
            range = nil
        }
    }
}

nonisolated private struct VoiceWords {
    let onDevice: Bool
    private var committed = ""
    private var last: VoiceUpdate?
    private var lastEdit: TimeInterval = 0

    init(onDevice: Bool) { self.onDevice = onDevice }

    mutating func accept(_ update: VoiceUpdate) -> String {
        guard !update.text.isEmpty else { return merged }
        let incoming = Self.key(update.text)
        let prefix = Self.key(committed)
        if !prefix.isEmpty, incoming.hasPrefix(prefix) {
            // A cumulative result supersedes the chunks we had preserved separately.
            committed = ""
        } else if let last, last.text != update.text {
            let previous = Self.key(last.text)
            let movedForward: Bool
            if let old = last.range, let new = update.range {
                movedForward = new.lowerBound >= old.upperBound - 0.1
                    && new.lowerBound > old.lowerBound + 0.25
            } else {
                movedForward = false
            }
            // Some on-device versions restart the partial text after a pause and report no segment times.
            // Only infer a reset on a large, unrelated shrink, not on normal partial revisions.
            let likelyUntimedReset = (last.range == nil || update.range == nil) && onDevice
                && update.time - lastEdit >= 0.7 && previous.count >= 7
                && incoming.count * 2 <= previous.count && previous.first != incoming.first
            if !incoming.isEmpty, !incoming.hasPrefix(previous), !previous.hasPrefix(incoming),
               movedForward || likelyUntimedReset {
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
