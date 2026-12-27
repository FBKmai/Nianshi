import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct NianshiQuickCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: CaptureSnapshotStore.widgetKind, provider: QuickCaptureProvider()) { entry in
            QuickCaptureWidgetView(snapshot: entry.snapshot)
        }
        .configurationDisplayName("念时速记")
        .description("轻点说话，记下灵感和待办。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

private nonisolated struct QuickCaptureEntry: TimelineEntry {
    let date: Date
    let snapshot: CaptureSnapshot

    static var sample: Self {
        Self(date: .now, snapshot: .init(phase: .result, category: .idea, title: "收集雨天的声音"))
    }
}

private nonisolated struct QuickCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry { .sample }

    private func current(in context: Context) -> QuickCaptureEntry {
        if context.isPreview { return .sample }
        let snapshot = CaptureSnapshotStore.read()
        let now = Date.now
        return QuickCaptureEntry(date: now, snapshot: snapshot.resolved(at: now))
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (QuickCaptureEntry) -> Void) {
        completion(current(in: context))
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<QuickCaptureEntry>) -> Void) {
        let entry = current(in: context)
        var entries = [entry]
        // Schedule the transition even if the recording process never publishes another update.
        if let expiry = entry.snapshot.expiresAt, expiry > entry.date {
            entries.append(QuickCaptureEntry(date: expiry, snapshot: entry.snapshot.resolved(at: expiry)))
        }
        completion(Timeline(entries: entries, policy: .never))
    }
}

private struct QuickCaptureWidgetView: View {
    let snapshot: CaptureSnapshot
    @Environment(\.widgetFamily) private var family
    @Environment(\.widgetRenderingMode) private var renderingMode
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.redactionReasons) private var redaction

    private var medium: Bool { family == .systemMedium }
    private var fullColor: Bool { renderingMode == .fullColor && showsBackground }
    private var recording: Bool { snapshot.phase == .recording }
    private var action: String { recording ? "轻点结束" : "轻点说话" }
    private var hasSummary: Bool { snapshot.phase == .result || snapshot.phase == .review }
    private var concealed: Bool { redaction.contains(.privacy) || redaction.contains(.placeholder) }
    private var category: CaptureSnapshot.Category? {
        guard !concealed, hasSummary else { return nil }
        return snapshot.category
    }

    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                // The snapshot's original date identifies this recording, not the timeline entry date.
                Button(intent: WidgetVoiceIntent(snapshot: snapshot)) { card }
                    .buttonStyle(.plain)
            } else {
                card
                    .widgetURL(WidgetVoiceRoute.url)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isButton)
            }
        }
        .accessibilityLabel(Text(recording ? "结束录音" : "开始语音速记"))
        .accessibilityValue(Text(verbatim: copy.spoken))
        .containerBackground(for: .widget) {
            if fullColor {
                CaptureSky(category: category, dark: colorScheme == .dark, medium: medium)
            }
        }
    }

    // Keep all insets inside the button so the edges are part of the same action.
    private var card: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: typeSize.isAccessibilitySize ? 5 : 8) {
                    if medium {
                        Image(systemName: recording ? "record.circle.fill" : "waveform")
                            .widgetAccentable()
                    } else {
                        microphone(size: typeSize.isAccessibilitySize ? 28 : 36)
                    }
                    Text(action)
                }
                .font(.headline.bold())
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .layoutPriority(1)

                Spacer(minLength: 4)
                summary
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if medium {
                microphone(size: typeSize.isAccessibilitySize ? 52 : 68)
                    .padding(.horizontal, 8)
            }
        }
        .foregroundStyle(fullColor ? Color.white : Color.primary)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, medium ? 20 : 14)
        .padding(.vertical, typeSize.isAccessibilitySize ? 10 : 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func microphone(size: CGFloat) -> some View {
        let ink = recording ? Color.red : CaptureSky.ink(for: category)
        return Image(systemName: recording ? "stop.fill" : "mic.fill")
            .font(.system(size: size * 0.48, weight: .semibold))
            .foregroundStyle(fullColor ? ink : Color.primary)
            .widgetAccentable()
            .frame(width: size, height: size)
            .background {
                if fullColor {
                    Circle().fill(.white)
                    Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1).padding(-5)
                    if medium {
                        Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1).padding(-14)
                    }
                } else {
                    Circle().strokeBorder(lineWidth: 2)
                }
            }
            .accessibilityHidden(true)
    }

    private var summary: some View {
        let content = copy
        let titleFont: Font = medium ? .title3.bold() : .headline.bold()
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: content.symbol).widgetAccentable()
                Text(verbatim: content.label)
            }
            .font(hasSummary ? .caption.weight(.semibold) : titleFont)
            .lineLimit(1)
            .layoutPriority(1)

            Text(verbatim: content.detail)
                .font(hasSummary ? titleFont : .subheadline)
                .lineLimit(hasSummary && typeSize <= .large ? 2 : 1)
                .truncationMode(.tail)
                .privacySensitive(hasSummary && !concealed)

            if let hint = content.hint {
                Text(verbatim: hint)
                    .font(.caption)
                    .lineLimit(1)
                    .layoutPriority(1)
            }
        }
        .minimumScaleFactor(0.75)
    }

    private var copy: CaptureCopy {
        let home = "在 App 首页查看"
        switch snapshot.phase {
        case .idle:
            if !CaptureSnapshotStore.isAvailable {
                return CaptureCopy(symbol: "mic.fill", label: "语音速记", detail: "在念时查看结果")
            }
            return CaptureCopy(symbol: "sparkles", label: "语音速记", detail: "暂无近期记录")
        case .recording:
            return CaptureCopy(symbol: "waveform", label: "录音中", detail: "请继续说话")
        case .processing:
            return CaptureCopy(symbol: "hourglass", label: "正在整理", detail: "无需停留等待")
        case .failed:
            return CaptureCopy(symbol: "exclamationmark.triangle.fill", label: "速记失败", detail: home)
        case .result, .review:
            let review = snapshot.phase == .review
            var label = review ? "待核对" : "上次"
            let symbol: String
            switch category {
            case .idea:
                label += " · 灵感"
                symbol = "lightbulb.fill"
            case .task:
                label += " · 待办"
                symbol = "checklist"
            case nil:
                if !review { label += "速记" }
                symbol = concealed ? "lock.fill" : "doc.text.fill"
            }
            if medium && !concealed && !typeSize.isAccessibilitySize && snapshot.count > 1 { label += " · \(snapshot.count) 条" }
            let fallback = review ? "请确认这条记录" : "已记录"
            let detail = snapshot.title.isEmpty ? fallback : snapshot.title
            return CaptureCopy(symbol: review ? "questionmark.circle.fill" : symbol,
                               label: label, detail: concealed ? "内容已隐藏" : detail,
                               hint: review ? home : nil)
        }
    }
}

private struct CaptureCopy {
    let symbol: String
    let label: String
    let detail: String
    var hint: String? = nil

    var spoken: String { label + "，" + detail + (hint.map { "，" + $0 } ?? "") }
}

// Echo the app's layered twilight hills. The foreground stays independent of the removable scenery.
private struct CaptureSky: View {
    let category: CaptureSnapshot.Category?
    let dark: Bool
    let medium: Bool

    static func ink(for category: CaptureSnapshot.Category?) -> Color {
        switch category {
        case .idea: Color(red: 0.08, green: 0.24, blue: 0.65)
        case .task: Color(red: 0.68, green: 0.23, blue: 0.035)
        case nil: Color(red: 0.26, green: 0.20, blue: 0.58)
        }
    }

    private var sky: Color {
        switch category {
        case .idea: Color(red: 0.30, green: 0.68, blue: 1)
        case .task: Color(red: 1, green: 0.52, blue: 0.12)
        case nil: Color(red: 0.58, green: 0.55, blue: 1)
        }
    }

    var body: some View {
        let base = Self.ink(for: category)
        LinearGradient(colors: [base, sky], startPoint: .leading, endPoint: .trailing)
            .overlay {
                Canvas { context, size in
                    let w = size.width, h = size.height
                    for index in 0..<3 {
                        let dy = CGFloat(index) * h * 0.13
                        var ridge = Path()
                        ridge.move(to: CGPoint(x: 0, y: h * 0.67 + dy))
                        ridge.addCurve(to: CGPoint(x: w, y: h * 0.36 + dy),
                                       control1: CGPoint(x: w * 0.54, y: h * (index == 1 ? 0.43 : 1.02) + dy),
                                       control2: CGPoint(x: w * 0.66, y: h * 0.28 + dy))
                        ridge.addLine(to: CGPoint(x: w, y: h))
                        ridge.addLine(to: CGPoint(x: 0, y: h))
                        ridge.closeSubpath()
                        context.fill(ridge, with: .color(index == 0 ? .white.opacity(0.10) : base.opacity(0.45)))
                    }
                }
            }
            .overlay {
                // Preserve contrast under text; let the sunlit edge show behind the large mic.
                let scrim = Color.black.opacity(dark ? 0.48 : 0.26)
                LinearGradient(colors: [scrim, scrim, .black.opacity(dark ? 0.25 : 0)],
                               startPoint: .leading, endPoint: UnitPoint(x: medium ? 1.1 : 2, y: 0.5))
            }
    }
}

#if DEBUG
#Preview("灵感与录音", as: .systemSmall) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry.sample
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .review, category: .task, title: "明早九点给薄荷换盆"))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .recording))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .processing))
    QuickCaptureEntry(date: .now, snapshot: .empty)
}

#Preview("待办与核对", as: .systemMedium) {
    NianshiQuickCaptureWidget()
} timeline: {
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .result, category: .task, title: "周六去花市买薄荷", count: 2))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .review, category: .idea, title: "画一张城市声音地图"))
    QuickCaptureEntry(date: .now, snapshot: .init(phase: .failed))
}
#endif
