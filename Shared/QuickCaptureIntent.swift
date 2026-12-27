import AppIntents
import Foundation

nonisolated enum QuickCaptureRoute: String, AppEnum {
    case voice
    case text

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "速记方式"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .voice: "语音速记",
        .text: "文字速记"
    ]

    var url: URL { URL(string: "nianshi://\(rawValue)")! }
}

/// The foreground App Intent and the app's scene share this in-process inbox.
/// The notification is only a wake-up signal; drain once to handle cold and warm launches alike.
@MainActor
final class QuickCaptureInbox {
    static let shared = QuickCaptureInbox()
    private let center: NotificationCenter
    init(center: NotificationCenter = .default) { self.center = center }
    nonisolated static let didReceive = Notification.Name("Nianshi.QuickCaptureInbox.didReceive")
    private var pendingURL: URL?

    func receive(_ url: URL) {
        if url.absoluteString == WidgetVoiceRoute.url.absoluteString {
            pendingURL = WidgetVoiceRoute.url
            center.post(name: Self.didReceive, object: nil)
            return
        }
        guard url.scheme?.lowercased() == "nianshi", url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/",
              let name = url.host?.lowercased(), let route = QuickCaptureRoute(rawValue: name) else { return }
        enqueue(route)
    }

    fileprivate func enqueue(_ route: QuickCaptureRoute) {
        pendingURL = route.url
        center.post(name: Self.didReceive, object: nil)
    }

    func takePendingURL() -> URL? {
        defer { pendingURL = nil }
        return pendingURL
    }
}

/// Include this file in both targets, so a control can run the intent in the app.
struct QuickCaptureIntent: OpenIntent {
    static let title: LocalizedStringResource = "打开念时速记"
    static let description = IntentDescription("打开念时的语音或文字速记入口。")
    static let openAppWhenRun = true // iOS 18

    @available(iOS 26.0, *)
    static let supportedModes: IntentModes = .foreground(.immediate)

    @Parameter(title: "速记方式", default: .voice)
    var target: QuickCaptureRoute

    init() {}

    init(target: QuickCaptureRoute) {
        self.target = target
    }

    static var parameterSummary: some ParameterSummary {
        Summary("打开\(\.$target)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        QuickCaptureInbox.shared.enqueue(target)
        return .result()
    }
}
