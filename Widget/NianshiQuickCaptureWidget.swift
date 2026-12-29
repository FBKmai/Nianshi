import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct CaptureAppearanceIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "速记卡片"
    @Parameter(title: "桌面助手", default: .bridget) var assistant: CaptureAssistant
    @Parameter(title: "卡片风格", default: .street) var style: CaptureStyle
    static var parameterSummary: some ParameterSummary {
        Summary("\(\.$assistant) · \(\.$style)")
    }
}

// A separate kind gives WidgetKit a fresh timeline. Unlike the per-instance card,
// the direct card has no configuration intent to resolve before the first render.
struct NianshiDirectCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CaptureSnapshotStore.directKind, provider: DirectCaptureProvider()) { entry in
            QuickCaptureWidgetView(entry: entry, direct: true)
        }
        .configurationDisplayName("念时直录")
        .description("点整张卡片录音，再点或停顿 4 秒结束。助手和风格在念时设置中选择。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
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

private extension QuickCaptureEntry {
    static func load(_ appearance: CaptureAppearance, preview: Bool) -> Self {
        let snapshot = preview ? CaptureSnapshot.empty : CaptureSnapshotStore.storedSnapshot
        let now = Date.now
        let connection: Connection = snapshot != nil ? .shared :
            (CaptureSnapshotStore.isAvailable ? .waiting : .unavailable)
        return Self(date: now, snapshot: snapshot?.resolved(at: now) ?? .empty,
                    assistant: appearance.assistant, style: appearance.style, connection: connection)
    }

    func timeline(for signal: CaptureSnapshotStore.Signal, preview: Bool) -> Timeline<Self> {
        if !preview { CaptureSnapshotStore.report(signal, readSnapshot: connection == .shared) }
        if let expiry = snapshot.expiresAt, expiry > date {
            // A dead app process must not strand a stale Stop button on the Home Screen.
            let expired = Self(date: expiry, snapshot: snapshot.resolved(at: expiry),
                               assistant: assistant, style: style, connection: connection)
            return Timeline(entries: [self, expired], policy: .after(expiry))
        }
        // A first timeline can precede first launch or the first successful group write.
        let policy: TimelineReloadPolicy = connection == .waiting ? .after(date.addingTimeInterval(300)) : .never
        return Timeline(entries: [self], policy: policy)
    }
}

private struct DirectCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now, snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickCaptureEntry) -> Void) {
        completion(.load(CaptureSnapshotStore.appearance(), preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        let current = QuickCaptureEntry.load(CaptureSnapshotStore.appearance(), preview: context.isPreview)
        completion(current.timeline(for: .direct, preview: context.isPreview))
    }
}

private struct QuickCaptureProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now, snapshot: .empty)
    }

    func snapshot(for configuration: CaptureAppearanceIntent, in context: Context) async -> QuickCaptureEntry {
        .load(CaptureAppearance(assistant: configuration.assistant, style: configuration.style), preview: context.isPreview)
    }

    func timeline(for configuration: CaptureAppearanceIntent, in context: Context) async -> Timeline<QuickCaptureEntry> {
        let current = await snapshot(for: configuration, in: context)
        return current.timeline(for: .configurable, preview: context.isPreview)
    }
}

private struct QuickCaptureWidgetView: View {
    let entry: QuickCaptureEntry
    var direct = false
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
        if state.phase == .failed { return "重试语音速记" }
        return busy ? headline : "开始语音速记"
    }

    var body: some View {
        GeometryReader { geo in
            // The artwork IS the button label. No overlay toggle or opaque optimistic
            // state: only a snapshot published by the recorder can show recording.
            let label = face(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
            Group {
                if direct && !recording && !busy {
                    Button(intent: DirectWidgetVoiceIntent()) { label }
                } else {
                    // A delayed Stop must carry the session token. A stale Busy never starts a take.
                    Button(intent: WidgetVoiceIntent(snapshot: state, assistant: entry.assistant)) { label }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: actionLabel))
            .accessibilityValue(Text(verbatim: busy ? detail : headline + "，" + detail))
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
                    if medium { signature }
                }
                Spacer(minLength: 3)
                Group {
                    if redaction.contains(.placeholder) {
                        // This is static help, never a redacted user title or recording state.
                        Text("等待桌面加载").font(.subheadline.bold()).unredacted()
                    } else {
                        caption
                    }
                }
                    .frame(maxHeight: h * (medium ? 0.45 : 0.35), alignment: .bottomLeading)
                    .id(state.phase)
                    .transition(reduceMotion ? .identity : .push(from: .bottom))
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
    private var failureCopy: (headline: String, hint: String) {
        switch state.failure {
        case .activity: ("实时活动启动失败", "检查实时活动设置后重试")
        case .session: ("音频会话启动失败", "轻点重试 · 详情见设置")
        case .input: ("麦克风不可用", "检查麦克风或蓝牙后重试")
        case .engine: ("录音启动失败", "轻点重新录音")
        case .speech: ("语音识别失败", "稍后轻点重试")
        case .silence: ("没听到声音", "靠近麦克风再录一次")
        case .storage: ("保存失败", "检查可用空间后重试")
        case .timeout: ("语音速记超时", "轻点重新录音")
        case nil: ("录音未完成", "轻点重新录音")
        }
    }

    private var headline: String {
        switch state.phase {
        case .idle: return "轻点说话"
        case .setup: return "需要授权"
        case .starting: return "正在准备"
        case .recording: return "正在录音"
        case .processing: return "正在整理"
        case .failed: return failureCopy.headline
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
        case .failed: return failureCopy.hint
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
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .failed, failure: .timeout))
}
#endif
