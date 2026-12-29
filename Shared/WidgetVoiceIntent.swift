import AppIntents
import Foundation

// Appearance belongs to each widget, but the device has only one microphone.
nonisolated enum CaptureAssistant: String, AppEnum, Codable {
    case bridget = "Bridget", alf = "Alf", wanzhou = "Wanzhou"
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "桌面助手"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .bridget: "Bridget", .alf: "阿芙", .wanzhou: "挽昼"
    ]
}

nonisolated enum WidgetVoiceRoute {
    static let url = URL(string: "nianshi://widget-voice")!

    // A delayed Stop from an old timeline entry must never start a new take
    // or stop a different one. The date round-trips through the shared JSON.
    static func token(_ date: Date) -> String {
        String(format: "%.0f", date.timeIntervalSinceReferenceDate * 1000)
    }
}

struct WidgetVoiceIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "桌面语音速记"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    #if !NIANSHI_SDK26
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    #endif

    @Parameter(title: "录音标记", default: "start") var command: String
    @Parameter(title: "桌面助手", default: .bridget) var assistant: CaptureAssistant
    init() {}
    init(snapshot: CaptureSnapshot, assistant: CaptureAssistant = .bridget) {
        self.assistant = assistant
        switch snapshot.phase {
        case .starting, .recording: command = WidgetVoiceRoute.token(snapshot.date)
        case .processing: command = "busy"
        case .setup, .idle, .result, .review, .failed: command = "start"
        }
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if NIANSHI_APP
        // The card may be one or more timeline updates behind the microphone.
        // Only the recorder in the app process can decide what this tap means.
        do {
            let recorder = try Notebook.current().widgetRecorder
            await recorder.handleWidgetTap(command: command, assistant: assistant)
            WidgetTapReport.save(recorder.tapDescription)
        } catch {
            WidgetTapReport.save("无法打开本地记录")
            _ = Notebook.writeVoiceSnapshot(CaptureSnapshot(phase: .failed))
        }
        #else
        try requireMainApp()
        #endif
        return .result()
    }
}

struct FinishWidgetRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "完成念时录音"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    #if !NIANSHI_SDK26
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    #endif

    @Parameter(title: "本次录音") var sessionID: String
    init() {}
    init(sessionID: String) { self.sessionID = sessionID }

    @MainActor func perform() async throws -> some IntentResult {
        #if NIANSHI_APP
        try Notebook.current().widgetRecorder.finishIfCurrent(sessionID)
        #else
        try requireMainApp()
        #endif
        return .result()
    }
}

private enum WidgetVoiceError: LocalizedError {
    case needsApp
    var errorDescription: String? { "请先打开念时，允许麦克风、语音识别和实时活动。" }
}

#if !NIANSHI_APP
private func requireMainApp() throws { throw WidgetVoiceError.needsApp }
#endif
