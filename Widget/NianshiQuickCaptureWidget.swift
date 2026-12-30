import AppIntents
import Foundation
import SwiftUI
import WidgetKit
import UIKit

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
        .description("点海报录音，再点或停顿 4 秒结束；大号卡片支持待办与灵感切换。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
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
        .description("点海报录音，长按换助手和风格；大号卡片支持待办与灵感切换。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
        .contentMarginsDisabled()
    }
}

nonisolated struct QuickCaptureEntry: TimelineEntry {
    let date: Date
    let snapshot: CaptureSnapshot
    var assistant: CaptureAssistant = .bridget
    var style: CaptureStyle = .street
    enum Connection { case shared, waiting, unavailable }
    var connection: Connection = .shared
    var feed: WidgetFeed = .empty
    var activeTab: WidgetFeedTab = .todo
}

private extension QuickCaptureEntry {
    static func load(_ appearance: CaptureAppearance, scope: CaptureSnapshotStore.TabScope, preview: Bool) -> Self {
        let snapshot = preview ? CaptureSnapshot.empty : CaptureSnapshotStore.storedSnapshot
        let now = Date.now
        let connection: Connection = snapshot != nil ? .shared :
            (CaptureSnapshotStore.isAvailable ? .waiting : .unavailable)
        let feed = preview ? WidgetFeed.previewSample : CaptureSnapshotStore.feed()
        let activeTab: WidgetFeedTab = preview ? .todo : CaptureSnapshotStore.widgetTab(for: scope)
        return Self(date: now, snapshot: snapshot?.resolved(at: now) ?? .empty,
                    assistant: appearance.assistant, style: appearance.style,
                    connection: connection, feed: feed, activeTab: activeTab)
    }

    func timeline(for signal: CaptureSnapshotStore.Signal, preview: Bool) -> Timeline<Self> {
        if !preview { CaptureSnapshotStore.report(signal, readSnapshot: connection == .shared) }
        if let expiry = snapshot.expiresAt, expiry > date {
            // A dead app process must not strand a stale Stop button on the Home Screen.
            let expired = Self(date: expiry, snapshot: snapshot.resolved(at: expiry),
                               assistant: assistant, style: style, connection: connection,
                               feed: feed, activeTab: activeTab)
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
        completion(.load(CaptureSnapshotStore.appearance(), scope: .direct, preview: context.isPreview))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        let current = QuickCaptureEntry.load(CaptureSnapshotStore.appearance(), scope: .direct, preview: context.isPreview)
        completion(current.timeline(for: .direct, preview: context.isPreview))
    }
}

private struct QuickCaptureProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now, snapshot: .empty)
    }

    func snapshot(for configuration: CaptureAppearanceIntent, in context: Context) async -> QuickCaptureEntry {
        .load(CaptureAppearance(assistant: configuration.assistant, style: configuration.style),
              scope: .configurable, preview: context.isPreview)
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

    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }

    var body: some View {
        Group {
            switch family {
            case .systemLarge:
                LargeCaptureWidgetView(entry: entry, direct: direct)
            case .systemExtraLarge:
                ExtraLargeCaptureWidgetView(entry: entry, direct: direct)
            default:
                GeometryReader { geo in
                    CaptureHeroButton(
                        entry: entry,
                        direct: direct,
                        medium: family == .systemMedium,
                        width: geo.size.width,
                        height: geo.size.height
                    )
                }
            }
        }
        .containerBackground(for: .widget) {
            if fullColor {
                if family == .systemLarge || family == .systemExtraLarge {
                    WidgetThemePalette(card: entry.assistant.card, contrast: entry.style == .paper, fullColor: true).panelBackground
                } else {
                    CapturePoster.ink
                }
            }
        }
    }
}

struct CaptureHeroButton: View {
    let entry: QuickCaptureEntry
    let direct: Bool
    let medium: Bool
    let width: CGFloat
    let height: CGFloat

    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.redactionReasons) private var redaction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }
    private var hidden: Bool { redaction.contains(.privacy) || redaction.contains(.placeholder) }
    private var state: CaptureSnapshot { entry.snapshot }
    private var recording: Bool { state.phase == .recording }
    private var busy: Bool { state.phase == .processing || state.phase == .starting }
    private var hasSummary: Bool { state.phase == .result || state.phase == .review }
    private var card: AssistantCard { entry.assistant.card }
    private var city: Bool { card.theme == .city }
    private var paper: Bool { card.theme == .paper }
    private var gilt: Bool { card.theme == .gilt }
    private var contrast: Bool { entry.style == .paper }
    private var light: Bool { card.theme == .pop && !contrast && Self.hasArt }
    private static let hasArt = Bundle.main.url(forResource: "NSCard-01-m", withExtension: "png") != nil
    private var accent: Color { Color(cardRGB: card.accent) }
    private var ink: Color { Color(cardRGB: card.ink) }
    private var foreground: Color { fullColor ? (light ? ink : .white) : .primary }
    private var frameName: String { card.imageName(medium: medium, recording: recording) }

    private var actionLabel: String {
        if recording { return "立即停止录音" }
        if state.phase == .starting { return "取消本次录音" }
        if state.phase == .setup { return "重新尝试录音" }
        if state.phase == .failed { return "重试语音速记" }
        return busy ? headline : "开始语音速记"
    }

    var body: some View {
        // The artwork IS the button label. No overlay toggle or opaque optimistic
        // state: only a snapshot published by the recorder can show recording.
        let label = face(width: width, height: height)
            .contentShape(Rectangle())
        Group {
            if recording || state.phase == .starting {
                // Parameter-free stop matching DirectWidgetVoiceIntent so WidgetKit
                // keeps the control background-only without parameter resolution,
                // while a stale stop card still cannot start a new recording.
                Button(intent: StopWidgetRecordingIntent()) { label }
            } else if direct && !busy {
                Button(intent: DirectWidgetVoiceIntent()) { label }
            } else {
                // A stale Busy never starts a take.
                Button(intent: WidgetVoiceIntent(snapshot: state, assistant: entry.assistant)) { label }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: actionLabel))
        .accessibilityValue(Text(verbatim: busy ? detail : headline + "，" + detail))
    }

    private func face(width w: CGFloat, height h: CGFloat) -> some View {
        let inset: CGFloat = (gilt ? 0.135 : 0.098) * h
        return ZStack(alignment: .topLeading) {
            artwork(width: w, height: h)
            if fullColor && contrast {
                LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.65), .clear],
                               startPoint: medium ? .leading : .bottom,
                               endPoint: medium ? UnitPoint(x: 0.6, y: 0.5) : UnitPoint(x: 0.5, y: 0.55))
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    actionBadge(size: h * (medium ? 0.245 : 0.19))
                    if medium { signature }
                }
                Spacer(minLength: 3)
                Group {
                    if redaction.contains(.placeholder) {
                        // This is static help, never a redacted user title or recording state.
                        Text("等待桌面加载").font(.subheadline.bold()).unredacted()
                    } else {
                        caption
                            .rotationEffect(.degrees(paper && medium ? -5 : 0))
                    }
                }
                    .frame(maxHeight: h * (medium ? 0.45 : 0.35), alignment: .bottomLeading)
                    .id(state.phase)
                    .transition(reduceMotion ? .identity : .push(from: .bottom))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.leading, inset)
            .padding(.trailing, medium ? w * 0.56 : inset)
            .padding(.top, inset)
            .padding(.bottom, medium ? inset + 3 : 13)
        }
        .foregroundStyle(foreground)
        .frame(width: w, height: h)
        .clipped()
    }

    // Do not retain all previously selected full-size posters in UIImage's named cache.
    private func frameImage(recording: Bool) -> UIImage? {
        let name = card.imageName(medium: medium, recording: recording)
        guard let path = Bundle.main.path(forResource: name, ofType: "png") else { return nil }
        return UIImage(contentsOfFile: path)
    }

    @ViewBuilder private func artwork(width: CGFloat, height: CGFloat) -> some View {
        // Only the selected size/frame is decoded. Recording art is transient:
        // processing, review, errors and results all return to the idle frame.
        if let image = frameImage(recording: recording) ?? frameImage(recording: false) {
            Image(uiImage: image).resizable()
                .widgetAccentedRenderingMode(fullColor ? .fullColor : .accentedDesaturated)
                .frame(width: width, height: height)
                .opacity(fullColor ? 1 : 0.34)
                .id(frameName)
                .transition(reduceMotion ? .identity : .opacity)
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.32), value: frameName)
                .accessibilityHidden(true)
        } else {
            // Source builds without the personal artwork still allow capture.
            CapturePoster(assistant: fallbackAssistant, style: entry.style, medium: medium,
                          fullColor: fullColor, artWidth: min(height * 0.9, width * 0.48))
        }
    }

    private var fallbackAssistant: CaptureAssistant {
        switch entry.assistant {
        case .alf, .card02B: return .alf
        case .wanzhou, .card01B: return .wanzhou
        default: return .bridget
        }
    }

    private var signature: some View {
        let heights: [CGFloat] = [4, 7, 12, 8, 4, 9, 14, 10, 6, 8, 4, 6, 3]
        let tag = recording ? "REC" : busy ? "…" : hasSummary ? "SAVED" : card.signature
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: tag)
                .font(.system(size: 11, weight: .black, design: gilt ? .serif : .default).italic())
                .foregroundStyle(gilt && fullColor ? accent : foreground)
                .lineLimit(1).minimumScaleFactor(0.68)
            if !city {
                HStack(spacing: 2) {
                    ForEach(heights.indices, id: \.self) { index in
                        Capsule().frame(width: 2.5, height: heights[index])
                    }
                }.foregroundStyle(fullColor && !light ? accent : foreground).widgetAccentable()
            }
        }
        .padding(city ? 2 : 0)
        .background(city && fullColor ? ink : Color.clear)
        .rotationEffect(.degrees(city || paper ? -7 : 0))
        .offset(y: city ? -10 : 0)
        .accessibilityHidden(true)
    }

    private func actionBadge(size: CGFloat) -> some View {
        let symbol = recording ? "stop.fill" : (state.phase == .setup ? "lock.fill" : "mic.fill")
        let dark = city || gilt || card.theme == .pop
        let badge: Color = recording ? .red : dark ? ink : paper ? .white : accent
        let icon: Color = recording ? .white : dark ? accent : ink
        let shape = RoundedRectangle(cornerRadius: paper && !recording ? size * 0.14 : size / 2)
        return ZStack {
            shape.fill(fullColor ? badge : Color.primary.opacity(0.16))
                .overlay(shape.stroke(fullColor ? (recording ? Color.white : accent) : .clear, lineWidth: 1.2))
                .shadow(color: fullColor && paper ? accent : .clear, radius: 0, x: 3, y: 3)
                .rotationEffect(.degrees(paper ? -9 : 0))
            Image(systemName: symbol)
                .font(.system(size: size * 0.49, weight: .heavy))
                .opacity(busy ? 0 : 1)
                .contentTransition(.symbolEffect(.replace))
            // Keep the ring in the view tree so WidgetKit can interpolate the new angle.
            // Elapsed audio time only belongs to the recording state.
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
                    .font(.system(size: medium ? (hasSummary || busy ? 22 : 27) : 18,
                                  weight: gilt ? .bold : .black, design: gilt ? .serif : .default))
                    .lineLimit(1).minimumScaleFactor(0.68)
                    .contentTransition(.opacity)
            }
            .foregroundStyle(headlineColor)
            .layoutPriority(1)
            HStack(spacing: 6) {
                if recording {
                    let end = state.date.addingTimeInterval(60)
                    Text(timerInterval: state.date...end, countsDown: false, showsHours: false)
                        .monospacedDigit().fontWeight(.bold)
                        .foregroundStyle(detailColor)
                        .frame(width: medium ? 47 : 38, alignment: .leading)
                }
                Text(verbatim: detail)
                    .lineLimit(hasSummary && medium ? 2 : 1)
                    .privacySensitive(hasSummary && !hidden)
            }
            .font(.system(size: medium ? 12 : 11, weight: .semibold))
            .minimumScaleFactor(0.75)
            .foregroundStyle(detailColor)
            .padding(.horizontal, paper && medium ? 6 : 0)
            .padding(.vertical, paper && medium ? 1 : 0)
            .background(paper && medium && fullColor ? Color.white : .clear)
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var detailColor: Color {
        if !fullColor { return .primary }
        if paper && medium { return ink }
        return light || paper || contrast ? foreground : accent
    }
    private var headlineColor: Color {
        guard fullColor, !light else { return foreground }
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
        case .processing: return "录音已停止"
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
            case .shared: return "灵感 · 待办 · 提醒"
            case .waiting: return "请到念时检查共享"
            case .unavailable: return medium ? "签名缺少共享，无法回显" : "签名不支持回显"
            }
        case .setup: return medium ? "念时设置 → 语音与快捷入口" : "请到念时设置中授权"
        case .starting: return "轻点取消录音"
        case .recording: return medium ? "轻点立即停止" : "点按停止"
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
    QuickCaptureEntry(date: .now, snapshot: .empty, assistant: .card14B)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording), assistant: .card14B)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .processing))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .review, category: .reminder, title: "明早九点带伞"), assistant: .alf)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .failed, failure: .timeout))
}

#Preview("加长版 · 方案A", as: .systemLarge) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now, snapshot: .empty, assistant: .wanzhou, feed: .previewSample, activeTab: .todo)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording), assistant: .card14B, feed: .previewSample, activeTab: .idea)
    QuickCaptureEntry(date: .now, snapshot: .empty, assistant: .card17, feed: .previewSample, activeTab: .todo)
}

#Preview("超级加长版 · 双栏", as: .systemExtraLarge) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .result, category: .idea, title: "做一张城市深夜声音地图专题页"), assistant: .bridget, feed: .previewSample, activeTab: .todo)
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording), assistant: .card08, feed: .previewSample, activeTab: .idea)
}
#endif

extension Color {
    init(cardRGB value: UInt32) {
        self.init(red: Double(value >> 16) / 255, green: Double((value >> 8) & 255) / 255,
                  blue: Double(value & 255) / 255)
    }

    static func mixed(cardRGB a: UInt32, withRGB b: UInt32, ratio: Double) -> Color {
        let clamped = min(1, max(0, ratio))
        let r1 = Double(a >> 16) / 255, g1 = Double((a >> 8) & 255) / 255, b1 = Double(a & 255) / 255
        let r2 = Double(b >> 16) / 255, g2 = Double((b >> 8) & 255) / 255, b2 = Double(b & 255) / 255
        return Color(
            red: r1 * (1 - clamped) + r2 * clamped,
            green: g1 * (1 - clamped) + g2 * clamped,
            blue: b1 * (1 - clamped) + b2 * clamped
        )
    }
}
