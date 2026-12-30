import AppIntents
import Foundation
import WidgetKit

// Appearance belongs to each widget, but the device has only one microphone.
nonisolated enum CaptureAssistant: String, AppEnum, Codable {
    // Keep the three existing raw identifiers for installed widgets and saved preferences.
    case wanzhou = "Wanzhou"
    case alf = "Alf"
    case card03 = "03"
    case card04 = "04"
    case card05 = "05"
    case bridget = "Bridget"
    case card07 = "07"
    case card08 = "08"
    case card09 = "09"
    case card10 = "10"
    case card11 = "11"
    case card12 = "12"
    case card13 = "13"
    case card14 = "14"
    case card15 = "15"
    case card16 = "16"
    case card17 = "17"
    case card18 = "18"
    case card01B = "01B"
    case card03B = "03B"
    case card14B = "14B"
    case card02B = "02B"
    case card06B = "06B"
    case card13B = "13B"
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "桌面助手"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .wanzhou: "01 · 紫电夜行",
        .alf: "02 · 阿芙 · 玫瑰来信",
        .card03: "03 · 闪电笑场",
        .card04: "04 · 兔耳信使",
        .card05: "05 · 星光飞扑",
        .bridget: "06 · Bridget · 蓝调",
        .card07: "07 · Bridget · 黑金",
        .card08: "08 · 镜头拉近",
        .card09: "09 · 午夜礼帽",
        .card10: "10 · 樱色猫耳",
        .card11: "11 · 虎斑巡逻",
        .card12: "12 · 灰猫电台",
        .card13: "13 · Bridget · 红幕",
        .card14: "14 · 红角出击",
        .card15: "15 · 深海双枪",
        .card16: "16 · 午休信号",
        .card17: "17 · 袖口暗号",
        .card18: "18 · 薯条来电",
        .card01B: "01B · 深夜录像带",
        .card03B: "03B · 六分街午后",
        .card14B: "14B · 日落街机厅",
        .card02B: "02B · 霞光车站",
        .card06B: "06B · 晴空放送",
        .card13B: "13B · 赤色末班车",
    ]

    var card: AssistantCard {
        switch self {
        case .wanzhou: AssistantCard("01", "紫电夜行", .street, 0xb29aff, 0x141226, "NIGHT FM")
        case .alf: AssistantCard("02", "阿芙 · 玫瑰来信", .gilt, 0xffdfa4, 0x421f36, "ALF")
        case .card03: AssistantCard("03", "闪电笑场", .street, 0xd4ff2a, 0x151718, "ZONE 03")
        case .card04: AssistantCard("04", "兔耳信使", .street, 0x68f0d2, 0x0c1e23, "VOICE MEMO")
        case .card05: AssistantCard("05", "星光飞扑", .paper, 0xff5377, 0x18111e, "VOICE MEMO")
        case .bridget: AssistantCard("06", "Bridget · 蓝调", .paper, 0x3ca7fe, 0x10162b, "BRIDGET")
        case .card07: AssistantCard("07", "Bridget · 黑金", .paper, 0xffd952, 0x17161a, "BRIDGET")
        case .card08: AssistantCard("08", "镜头拉近", .street, 0xddf980, 0x161d1c, "ZOOM IN")
        case .card09: AssistantCard("09", "午夜礼帽", .gilt, 0xf9db99, 0x0b1935, "NOCTURNE")
        case .card10: AssistantCard("10", "樱色猫耳", .gilt, 0xffe2bb, 0x52223f, "CHERRY")
        case .card11: AssistantCard("11", "虎斑巡逻", .street, 0xffcd34, 0x201815, "VOICE MEMO")
        case .card12: AssistantCard("12", "灰猫电台", .pop, 0xffe073, 0x302128, "MEOW FM")
        case .card13: AssistantCard("13", "Bridget · 红幕", .paper, 0xf8243c, 0x121115, "BRIDGET")
        case .card14: AssistantCard("14", "红角出击", .street, 0xff6439, 0x18171c, "BURST")
        case .card15: AssistantCard("15", "深海双枪", .paper, 0x519aff, 0x10162f, "SPLASH")
        case .card16: AssistantCard("16", "午休信号", .pop, 0xa9eed5, 0x27372f, "Z z z")
        case .card17: AssistantCard("17", "袖口暗号", .pop, 0xffb991, 0x351d2b, "HELLO!")
        case .card18: AssistantCard("18", "薯条来电", .pop, 0xffdb4d, 0x460f19, "FRIES")
        case .card01B: AssistantCard("01B", "深夜录像带", .city, 0x91edff, 0x111420, "NIANSHI")
        case .card03B: AssistantCard("03B", "六分街午后", .city, 0xffea2d, 0x111420, "NIANSHI")
        case .card14B: AssistantCard("14B", "日落街机厅", .city, 0xf1fc42, 0x111420, "NIANSHI")
        case .card02B: AssistantCard("02B", "霞光车站", .city, 0xfff1bc, 0x111420, "NIANSHI")
        case .card06B: AssistantCard("06B", "晴空放送", .city, 0xffdf44, 0x111420, "NIANSHI")
        case .card13B: AssistantCard("13B", "赤色末班车", .city, 0xff533d, 0x111420, "NIANSHI")
        }
    }
}

nonisolated struct AssistantCard {
    enum Theme { case street, paper, gilt, pop, city }
    let id: String
    let name: String
    let theme: Theme
    let accent: UInt32
    let ink: UInt32
    let signature: String

    init(_ id: String, _ name: String, _ theme: Theme, _ accent: UInt32, _ ink: UInt32, _ signature: String) {
        self.id = id; self.name = name; self.theme = theme
        self.accent = accent; self.ink = ink; self.signature = signature
    }

    var hasRecordingFrame: Bool { ["08", "14", "17", "14B"].contains(id) }
    var thumbnail: String { "NSCard-\(id)-thumb" }
    func imageName(medium: Bool, recording: Bool) -> String {
        let size = medium ? "m" : "s"
        let suffix = recording && hasRecordingFrame ? "-rec" : ""
        return "NSCard-\(id)-\(size)\(suffix)"
    }
}

nonisolated enum CaptureStyle: String, AppEnum, Codable {
    case street, paper
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "卡片风格"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .street: "原画配色", .paper: "高对比文字"
    ]
}

nonisolated struct CaptureAppearance: Codable, Equatable {
    var assistant: CaptureAssistant = .bridget
    var style: CaptureStyle = .street
}

nonisolated enum WidgetVoiceRoute {
    static let url = URL(string: "nianshi://widget-voice")!

    // A delayed Stop from an old timeline entry must never start a new take
    // or stop a different one. The date round-trips through the shared JSON.
    static func token(_ date: Date) -> String {
        String(format: "%.0f", date.timeIntervalSinceReferenceDate * 1000)
    }
}

// No configuration or parameter resolution is needed for the direct card's first tap.
// The app owns the microphone, including when a second tap arrives on a stale entry.
struct DirectWidgetVoiceIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "念时直录"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor func perform() async throws -> some IntentResult {
        try await performWidgetTap(command: "start", assistant: nil)
        return .result()
    }
}

// Parameter-free stop action matching DirectWidgetVoiceIntent's compiled metadata.
// Keeps Home Screen stop/cancel taps off LNAction parameter resolution while ensuring
// a stale recording/starting card can never start a new take.
struct StopWidgetRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "停止念时录音"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @MainActor func perform() async throws -> some IntentResult {
        #if NIANSHI_APP
        do {
            try Notebook.current().widgetRecorder.stopActiveRecording()
        } catch {
            WidgetTapReport.save("无法打开本地记录")
            _ = Notebook.writeVoiceSnapshot(CaptureSnapshot(phase: .failed, failure: .storage))
        }
        #else
        try requireMainApp()
        #endif
        return .result()
    }
}

struct WidgetVoiceIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "桌面语音速记"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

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
        try await performWidgetTap(command: command, assistant: assistant)
        return .result()
    }
}

@MainActor private func performWidgetTap(command: String, assistant: CaptureAssistant?) async throws {
    #if NIANSHI_APP
    // A late busy tap is a no-op. Don't overwrite the last actual stop report.
    guard command != "busy" else { return }
    WidgetTapReport.save("已收到，正在准备")
    do {
        let recorder = try Notebook.current().widgetRecorder
        await recorder.handleWidgetTap(command: command, assistant: assistant)
        if recorder.phase != .finishing { WidgetTapReport.save(recorder.tapDescription) }
    } catch {
        WidgetTapReport.save("无法打开本地记录")
        _ = Notebook.writeVoiceSnapshot(CaptureSnapshot(phase: .failed, failure: .storage))
    }
    #else
    try requireMainApp()
    #endif
}

struct FinishWidgetRecordingIntent: AudioRecordingIntent, LiveActivityIntent {
    static let title: LocalizedStringResource = "完成念时录音"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed
    @available(iOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .main }

    @Parameter(title: "本次录音", default: "") var sessionID: String
    init() {}
    init(sessionID: String) { self.sessionID = sessionID }

    @MainActor func perform() async throws -> some IntentResult {
        #if NIANSHI_APP
        do {
            let recorder = try Notebook.current().widgetRecorder
            if sessionID.isEmpty {
                recorder.stopActiveRecording()
            } else {
                recorder.finishIfCurrent(sessionID)
            }
        } catch {
            WidgetTapReport.save("无法打开本地记录")
            _ = Notebook.writeVoiceSnapshot(CaptureSnapshot(phase: .failed, failure: .storage))
        }
        #else
        try requireMainApp()
        #endif
        return .result()
    }
}

// Pure widget UI intent: toggles the Large / ExtraLarge feed tab in the shared
// container and reloads that widget kind without touching audio or opening the app.
struct SwitchWidgetFeedTabIntent: AppIntent {
    static let title: LocalizedStringResource = "切换桌面列表分类"
    static let isDiscoverable = false
    static let openAppWhenRun = false
    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .background

    @Parameter(title: "列表分类", default: .todo) var tab: WidgetFeedTab
    @Parameter(title: "卡片类型", default: "direct") var scope: String

    init() {}
    init(tab: WidgetFeedTab, direct: Bool) {
        self.tab = tab
        self.scope = direct ? "direct" : "configurable"
    }

    func perform() async throws -> some IntentResult {
        let target: CaptureSnapshotStore.TabScope = scope == "configurable" ? .configurable : .direct
        _ = CaptureSnapshotStore.saveWidgetTab(tab, for: target)
        WidgetCenter.shared.reloadTimelines(
            ofKind: target == .direct ? CaptureSnapshotStore.directKind : CaptureSnapshotStore.widgetKind
        )
        return .result()
    }
}

private enum WidgetVoiceError: LocalizedError {
    case needsApp
    var errorDescription: String? { "请先打开念时，允许麦克风、语音识别和实时活动。" }
}

#if !NIANSHI_APP
private func requireMainApp() throws {
    CaptureSnapshotStore.report(.extensionTap, readSnapshot: false)
    throw WidgetVoiceError.needsApp
}
#endif
