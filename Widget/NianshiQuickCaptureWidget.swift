import Foundation
import SwiftUI
import WidgetKit

struct NianshiQuickCaptureWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Nianshi.QuickCapture", provider: QuickCaptureProvider()) { _ in
            QuickCaptureWidgetView()
        }
        .configurationDisplayName("念时速记")
        .description("把一闪而过的念头，变成一条速记。")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private nonisolated struct QuickCaptureEntry: TimelineEntry {
    let date: Date
}

private nonisolated struct QuickCaptureProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickCaptureEntry {
        QuickCaptureEntry(date: .now)
    }

    func getSnapshot(in context: Context, completion: @escaping (QuickCaptureEntry) -> Void) {
        completion(QuickCaptureEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickCaptureEntry>) -> Void) {
        completion(Timeline(entries: [QuickCaptureEntry(date: .now)], policy: .never))
    }
}

private struct QuickCaptureWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private let accent = Color(red: 0.34, green: 0.28, blue: 0.75)

    var body: some View {
        Group {
            if family == .systemMedium {
                HStack(spacing: 12) {
                    Link(destination: QuickCaptureRoute.voice.url) {
                        voicePanel
                    }
                    .accessibilityLabel("语音速记")

                    Link(destination: QuickCaptureRoute.text.url) {
                        VStack(alignment: .leading, spacing: 7) {
                            Image(systemName: "square.and.pencil")
                                .font(.system(size: 19, weight: .semibold))
                                .widgetAccentable()
                            Text("文字速记")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 15))
                        .contentShape(RoundedRectangle(cornerRadius: 15))
                    }
                    .frame(maxWidth: 108)
                    .accessibilityLabel("文字速记")
                }
            } else {
                voicePanel
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("语音速记")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .foregroundStyle(.primary)
        .widgetURL(QuickCaptureRoute.voice.url)
        .containerBackground(for: .widget) {
            LinearGradient(
                colors: colorScheme == .dark
                    ? [Color(red: 0.17, green: 0.13, blue: 0.32), Color(red: 0.09, green: 0.09, blue: 0.16)]
                    : [Color(red: 0.89, green: 0.87, blue: 1), Color(red: 0.97, green: 0.96, blue: 1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var voicePanel: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(accent, in: Circle())
                    .widgetAccentable()
                Spacer(minLength: 0)
                Image(systemName: "waveform")
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.secondary)
                    .widgetAccentable()
            }
            .accessibilityHidden(true)
            Spacer(minLength: 4)
            Text("语音速记")
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text("说下此刻的念头")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
