import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WidgetRecordingAttributes.self) { context in
            RecordingLockScreen(attributes: context.attributes)
        } dynamicIsland: { context in
            // Keep even the system-expanded presentation to a single row.
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    sessionTimer(start: context.attributes.startedAt, width: 54, size: 16)
                        .frame(height: 44)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    FinishRecordingButton(sessionID: context.attributes.sessionID)
                }
            } compactLeading: {
                microphone
            } compactTrailing: {
                sessionTimer(start: context.attributes.startedAt, width: 36, size: 12)
            } minimal: {
                microphone
            }
        }
    }

    private func sessionTimer(start: Date, width: CGFloat, size: CGFloat) -> some View {
        RecordingElapsedTime(start: start)
            .font(.system(size: size, weight: .medium, design: .rounded))
            .multilineTextAlignment(.center)
            .frame(width: width)
    }

    private var microphone: some View {
        Image(systemName: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.secondary)
            .accessibilityLabel("念时语音速记")
    }
}

private struct RecordingLockScreen: View {
    let attributes: WidgetRecordingAttributes
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image(systemName: "mic.fill").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text("语音速记")
                .font(.subheadline.weight(.medium))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            RecordingElapsedTime(start: attributes.startedAt)
                .font(.system(.headline, design: .rounded, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            FinishRecordingButton(sessionID: attributes.sessionID)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

private struct RecordingElapsedTime: View {
    let start: Date

    var body: some View {
        // This Text keeps ticking in the system host without activity updates.
        let timer = Text(timerInterval: start...Date.distantFuture, countsDown: false, showsHours: false)
        timer
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityLabel("速记时长")
            .accessibilityValue(timer)
    }
}

private struct FinishRecordingButton: View {
    let sessionID: String

    var body: some View {
        Button(intent: FinishWidgetRecordingIntent(sessionID: sessionID)) {
            Image(systemName: "stop.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.red)
                .frame(width: 32, height: 32)
                .background(Color.red.opacity(0.16), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("完成录音")
    }
}
