import AppIntents
import Foundation

nonisolated enum WidgetVoiceRoute {
    static let url = URL(string: "nianshi://widget-voice")!

    // A delayed Stop from an old timeline entry must never start a new take
    // or stop a different one. The date round-trips through the shared JSON.
    static func token(_ date: Date) -> String {
        String(format: "%.0f", date.timeIntervalSinceReferenceDate * 1000)
    }
}

@available(iOS 26.0, *)
struct WidgetVoiceIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "桌面语音速记"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "录音标记", default: "start") var command: String
    init() {}
    init(snapshot: CaptureSnapshot) {
        command = snapshot.phase == .recording ? WidgetVoiceRoute.token(snapshot.date) : "start"
    }

    @MainActor func perform() async throws -> some IntentResult {
        #if NIANSHI_APP
        let recorder = try Notebook.current().widgetRecorder
        if command != "start" {
            recorder.finishIfCurrent(command)
        } else if !(await recorder.startFromWidget()) {
            // Never ask for microphone / Speech permissions from an extension.
            if systemContext.currentMode == .background {
                guard systemContext.currentMode.canContinueInForeground else { throw WidgetVoiceError.needsApp }
                try await continueInForeground("请打开念时，允许麦克风和语音识别或使用前台录音。", alwaysConfirm: false)
            }
            QuickCaptureInbox.shared.receive(WidgetVoiceRoute.url)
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
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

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
