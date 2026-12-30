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

nonisolated enum WidgetDeepLink {
    enum Target: Equatable, Sendable {
        case record(UUID)
        case page(WidgetFeedTab)
    }

    static func record(_ id: UUID) -> URL {
        URL(string: "nianshi://record/\(id.uuidString)")!
    }

    static func page(_ tab: WidgetFeedTab) -> URL {
        URL(string: "nianshi://page/\(tab == .todo ? "tasks" : "ideas")")!
    }

    static func parse(_ url: URL) -> Target? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "nianshi",
              parts.user == nil, parts.password == nil,
              parts.port == nil, parts.percentEncodedQuery == nil, parts.percentEncodedFragment == nil,
              let host = parts.host?.lowercased() else { return nil }
        let path = parts.percentEncodedPath
        switch host {
        case "record":
            guard path.hasPrefix("/") else { return nil }
            let rawID = String(path.dropFirst())
            guard !rawID.contains("/"), let id = UUID(uuidString: rawID) else { return nil }
            return .record(id)
        case "page":
            switch path {
            case "/tasks": return .page(.todo)
            case "/ideas": return .page(.idea)
            default: return nil
            }
        default:
            return nil
        }
    }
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
        if let target = WidgetDeepLink.parse(url) {
            pendingURL = switch target {
            case .record(let id): WidgetDeepLink.record(id)
            case .page(let tab): WidgetDeepLink.page(tab)
            }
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
