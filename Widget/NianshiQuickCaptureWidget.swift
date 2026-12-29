import AppIntents
import Foundation
import SwiftUI
import WidgetKit

nonisolated enum CaptureStyle: String, AppEnum {
    case street, paper
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "卡片风格"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .street: "荧光街头", .paper: "红黑剪纸"
    ]
}

struct CaptureAppearanceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "速记卡片"
    @Parameter(title: "桌面助手", default: .bridget) var assistant: CaptureAssistant
    @Parameter(title: "卡片风格", default: .street) var style: CaptureStyle
    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$assistant) · \(\.$style)")
    }
}

struct NianshiQuickCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: CaptureSnapshotStore.widgetKind, intent: CaptureAppearanceIntent.self,
                               provider: QuickCaptureProvider()) { entry in
            QuickCaptureWidgetView(entry: entry)
        }
        .configurationDisplayName("念时速记")
        .description("点任意位置录音，再点或停顿 4 秒结束。长按编辑，换助手和风格。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private nonisolated struct QuickCaptureEntry: TimelineEntry {
    let date: Date
    let snapshot: CaptureSnapshot
    var assistant: CaptureAssistant = .bridget
    var style: CaptureStyle = .street
    enum Connection { case shared, waiting, unavailable }
    var connection: Connection = .shared
}

private struct QuickCaptureProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now, snapshot: .empty)
    }

    func snapshot(for configuration: CaptureAppearanceIntent, in context: Context) async -> QuickCaptureEntry {
        let snapshot = context.isPreview ? CaptureSnapshot.empty : CaptureSnapshotStore.storedSnapshot
        let now = Date.now
        let connection: QuickCaptureEntry.Connection = snapshot != nil ? .shared :
            (CaptureSnapshotStore.isAvailable ? .waiting : .unavailable)
        return QuickCaptureEntry(date: now, snapshot: snapshot?.resolved(at: now) ?? .empty,
                                 assistant: configuration.assistant, style: configuration.style, connection: connection)
    }

    func timeline(for configuration: CaptureAppearanceIntent, in context: Context) async -> Timeline<QuickCaptureEntry> {
        let current = await snapshot(for: configuration, in: context)
        if !context.isPreview && current.connection == .shared { CaptureSnapshotStore.acknowledgeRead() }
        var entries = [current]
        // If the host is terminated, never strand the user with a stale Stop button.
        if let expiry = current.snapshot.expiresAt, expiry > current.date {
            entries.append(QuickCaptureEntry(date: expiry, snapshot: current.snapshot.resolved(at: expiry),
                                             assistant: current.assistant, style: current.style, connection: current.connection))
            return Timeline(entries: entries, policy: .after(expiry))
        }
        return Timeline(entries: entries, policy: .never)
    }
}

/// WidgetKit pre-renders both toggle positions. A tap can acknowledge the
/// request before the main process has even launched, but only a real snapshot
/// is allowed to say the microphone is recording or a note was saved.
private struct RecordingCardStyle: ToggleStyle {
    let recording: Bool
    let connected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.button)
            .buttonStyle(.plain)
            .overlay {
                if configuration.isOn != recording {
                    Text(connected ? (configuration.isOn ? "正在准备…" : "正在收尾…") : "正在响应…")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .foregroundStyle(.white)
                        .background(Color.black.opacity(0.85), in: Capsule())
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct QuickCaptureWidgetView: View {
    let entry: QuickCaptureEntry
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var medium: Bool { family == .systemMedium }
    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }
    private var hidden: Bool { redaction.contains(.privacy) || redaction.contains(.placeholder) }
    private var state: CaptureSnapshot { entry.snapshot }
    private var recording: Bool { state.phase == .recording }
    private var busy: Bool { state.phase == .processing || state.phase == .starting }
    private var hasSummary: Bool { state.phase == .result || state.phase == .review }
    private var accent: Color { entry.style == .street ? CapturePoster.lime : .white }

    private var actionLabel: String {
        if recording { return "结束录音" }
        if state.phase == .setup { return "重新尝试录音" }
        return busy ? headline : "开始语音速记"
    }

    var body: some View {
        GeometryReader { geo in
            // WidgetKit archives the control's bounds separately from the artwork.
            // Give it one concrete rectangular label above *all* the artwork, including
            // accented images. A tap outside a control is a request to open the app.
            let intent = WidgetVoiceIntent(snapshot: state, assistant: entry.assistant)
            let surface = Rectangle().fill(Color.primary.opacity(0.02))
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
            Group {
                if busy {
                    // Keep the full hit area during processing; never disable it.
                    Button(intent: intent) { surface }.buttonStyle(.plain)
                } else {
                    Toggle(isOn: recording, intent: intent) { surface }
                        .toggleStyle(RecordingCardStyle(recording: recording, connected: entry.connection == .shared))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .accessibilityLabel(Text(verbatim: actionLabel))
            .accessibilityValue(Text(verbatim: busy ? detail : headline + "，" + detail))
            .background {
                face(width: geo.size.width, height: geo.size.height)
                    .id(entry.assistant.rawValue + ":" + entry.style.rawValue)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .containerBackground(for: .widget) {
            if fullColor { CapturePoster.ink }
        }
    }

    private func face(width w: CGFloat, height h: CGFloat) -> some View {
        let inset: CGFloat = medium ? 17 : 14
        let artWidth = min(h * (medium ? 0.94 : 0.68), w * (medium ? 0.47 : 0.68))
        return ZStack(alignment: .topTrailing) {
            CapturePoster(assistant: entry.assistant, style: entry.style, medium: medium,
                          fullColor: fullColor, artWidth: artWidth)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    actionBadge(size: min(h * 0.31, medium ? 48 : 43))
                        .invalidatableContent(!busy)
                    if medium { signature }
                }
                Spacer(minLength: 3)
                caption
                    .frame(maxHeight: h * (medium ? 0.45 : 0.35), alignment: .bottomLeading)
                    .id(state.phase)
                    .transition(reduceMotion ? .identity : .push(from: .bottom))
                    .invalidatableContent(!busy)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset)
            .padding(.trailing, medium ? artWidth + 3 : inset)
            .padding(.top, inset)
            .padding(.bottom, medium ? 16 : 13)
        }
        .foregroundStyle(fullColor ? Color.white : Color.primary)
        .frame(width: w, height: h)
        .clipped()
    }

    private var signature: some View {
        let heights: [CGFloat] = [4, 8, 13, 6, 10, 4, 8, 3]
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: entry.assistant.rawValue.uppercased())
                .font(.system(size: 15, weight: .black).italic())
                .lineLimit(1).minimumScaleFactor(0.68)
            Group {
                if entry.style == .paper {
                    Text("剪 纸").font(.caption2.bold()).tracking(2)
                } else {
                    HStack(spacing: 2) {
                        ForEach(heights.indices, id: \.self) { index in
                            Capsule().frame(width: 3, height: heights[index])
                        }
                    }
                }
            }
            .foregroundStyle(fullColor ? accent : Color.primary)
            .widgetAccentable()
        }
        .accessibilityHidden(true)
    }

    private func actionBadge(size: CGFloat) -> some View {
        let symbol = recording ? "stop.fill" : (state.phase == .setup ? "lock.fill" : "mic.fill")
        let badge = recording || entry.style == .paper ? CapturePoster.red : accent
        let icon = recording || entry.style == .paper ? Color.white : CapturePoster.ink
        return ZStack {
            // Shape, not just hue: iOS may replace *all* colors on tinted/clear Home Screens.
            RoundedRectangle(cornerRadius: entry.style == .street ? size / 2 : size * 0.14)
                .fill(fullColor ? badge : Color.primary.opacity(0.16))
                .rotationEffect(.degrees(entry.style == .paper ? -8 : 0))
            Image(systemName: symbol)
                .font(.system(size: size * 0.49, weight: .heavy))
                .opacity(busy ? 0 : 1)
                .contentTransition(.symbolEffect(.replace))
            // Keep the ring in the view tree so WidgetKit can interpolate the new angle.
            // The elapsed time below keeps advancing after the short transition ends.
            Circle().trim(from: 0, to: 0.72)
                .stroke(style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .padding(size * 0.23)
                .rotationEffect(.degrees(busy && !reduceMotion ? 630 : -90))
                .animation(reduceMotion || !busy ? nil : .linear(duration: 1.8), value: busy)
                .opacity(busy ? 1 : 0)
        }
        .frame(width: size, height: size)
        .foregroundStyle(fullColor ? icon : Color.primary)
        .widgetAccentable()
        .accessibilityHidden(true)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                if hasSummary && !hidden {
                    Image(systemName: categorySymbol).font(.system(size: medium ? 17 : 14, weight: .bold))
                }
                Text(verbatim: headline)
                    .font(medium ? .title2.weight(.black) : .headline.weight(.heavy))
                    .lineLimit(1).minimumScaleFactor(0.68)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(headlineColor)
            .layoutPriority(1)
            HStack(spacing: 6) {
                if recording || state.phase == .processing {
                    let end = state.date.addingTimeInterval(recording ? 60 : 120)
                    Text(timerInterval: state.date...end, countsDown: false, showsHours: false)
                        .monospacedDigit().fontWeight(.bold)
                        .foregroundStyle(fullColor ? accent : Color.primary)
                        .frame(width: medium ? 47 : 38, alignment: .leading)
                }
                Text(verbatim: detail)
                    .lineLimit(hasSummary && medium ? 2 : 1)
                    .privacySensitive(hasSummary && !hidden)
            }
            .font(medium ? .subheadline.weight(.medium) : .caption.weight(.medium))
            .minimumScaleFactor(0.75)
            .foregroundStyle(fullColor ? Color.white.opacity(0.86) : Color.secondary)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var headlineColor: Color {
        guard fullColor else { return .primary }
        guard !hidden, hasSummary, let category = state.category else { return .white }
        return category == .idea ? Color(red: 0.51, green: 0.84, blue: 1) : Color(red: 1, green: 0.72, blue: 0.36)
    }
    private var categorySymbol: String {
        switch state.category {
        case .idea: "lightbulb.fill"
        case .task: "checkmark.circle.fill"
        case .reminder: "bell.fill"
        case nil: "doc.text.fill"
        }
    }
    private var headline: String {
        switch state.phase {
        case .idle: return "轻点说话"
        case .setup: return "需要授权"
        case .starting: return "正在准备"
        case .recording: return "正在录音"
        case .processing: return "正在整理"
        case .failed: return "未完成"
        case .result, .review:
            let kind: String
            switch hidden ? nil : state.category {
            case .idea: kind = "灵感"
            case .task: kind = "待办"
            case .reminder: kind = "提醒"
            case nil: kind = "速记"
            }
            if state.phase == .review { return kind + " · 待核对" }
            return medium && !hidden && state.count > 1 ? "\(kind) · 共 \(state.count) 条" : kind + " · 已记录"
        }
    }
    private var detail: String {
        switch state.phase {
        case .idle:
            switch entry.connection {
            case .shared: return "灵感、待办或提醒"
            case .waiting: return "请到念时检查共享"
            case .unavailable: return medium ? "签名缺少共享，无法回显" : "签名不支持回显"
            }
        case .setup: return medium ? "念时设置 → 语音与快捷入口" : "请到念时设置中授权"
        case .starting: return "正在连接麦克风"
        case .recording: return medium ? "再点或停顿 4 秒" : "再点结束"
        case .processing: return "识别与分类中…"
        case .failed: return "轻点重新录音"
        case .result, .review:
            if hidden { return "内容已隐藏" }
            if !state.title.isEmpty { return state.title }
            return state.phase == .review ? "在念时中确认" : "轻点再记一条"
        }
    }
}

#if DEBUG
#Preview("桌面录音", as: .systemSmall) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now, snapshot: .empty)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .starting))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording), assistant: .alf, style: .paper)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .processing), assistant: .alf, style: .paper)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .result, category: .idea, title: "做一张城市声音地图"), assistant: .wanzhou)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .setup))
}

#Preview("助手与主题", as: .systemMedium) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now, snapshot: .empty, assistant: .wanzhou, style: .paper)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .processing))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .review, category: .reminder, title: "明早九点带伞"), assistant: .alf)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .failed))
}
#endif
