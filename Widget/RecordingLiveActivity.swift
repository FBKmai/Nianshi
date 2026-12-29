import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WidgetRecordingAttributes.self) { context in
            RecordingLockScreen(
                attributes: context.attributes,
                isRecording: context.state.isRecording ?? true
            )
        } dynamicIsland: { context in
            let isRecording = context.state.isRecording ?? true
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    islandMicrophone(isRecording: isRecording)
                        .frame(width: 32, height: 32)
                        .background((isRecording ? RecordingPalette.signal : Color.secondary).opacity(0.16), in: Circle())
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if isRecording {
                        RecordingElapsedTime(start: context.attributes.startedAt)
                            .font(.system(.title3, design: .rounded, weight: .semibold))
                            .multilineTextAlignment(.trailing)
                            .frame(width: 88, alignment: .trailing)
                            .frame(minHeight: 32)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(isRecording ? RecordingPalette.signal : Color.secondary)
                            .frame(width: 7, height: 7)
                            .accessibilityHidden(true)
                        Text(isRecording ? "录音中" : "准备中")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        FinishRecordingButton(sessionID: context.attributes.sessionID)
                    }
                    .padding(.top, 4)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                }
            } compactLeading: {
                islandMicrophone(isRecording: isRecording)
            } compactTrailing: {
                if isRecording {
                    ViewThatFits(in: .horizontal) {
                        compactTimer(start: context.attributes.startedAt, width: 40, size: 13)
                        compactTimer(start: context.attributes.startedAt, width: 26, size: 11)
                    }
                } else {
                    Text("准备")
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                }
            } minimal: {
                islandMicrophone(isRecording: isRecording)
            }
            .keylineTint(isRecording ? RecordingPalette.signal : nil)
        }
    }

    private func compactTimer(start: Date, width: CGFloat, size: CGFloat) -> some View {
        RecordingElapsedTime(start: start, showsHours: false)
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .multilineTextAlignment(.trailing)
            .frame(width: width, alignment: .trailing)
    }

    private func islandMicrophone(isRecording: Bool) -> some View {
        Image(systemName: isRecording ? "mic.fill" : "mic")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(isRecording ? RecordingPalette.signal : Color.secondary)
            .accessibilityLabel(Text(isRecording ? "念时，正在录音" : "念时，正在准备录音"))
    }
}

private struct RecordingLockScreen: View {
    let attributes: WidgetRecordingAttributes
    let isRecording: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            if !typeSize.isAccessibilitySize {
                Image((attributes.assistant ?? .bridget).rawValue)
                    .resizable().scaledToFit()
                    .frame(width: 50, height: 55)
                    .accessibilityHidden(true)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(isRecording ? "录音中" : "准备中")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if isRecording {
                    RecordingElapsedTime(start: attributes.startedAt)
                        .font(.system(.title, design: .rounded, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            FinishRecordingButton(sessionID: attributes.sessionID)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

private struct RecordingElapsedTime: View {
    let start: Date
    var showsHours = true

    var body: some View {
        // This Text keeps ticking in the system host without activity updates.
        let timer = Text(timerInterval: start...Date.distantFuture, countsDown: false, showsHours: showsHours)
        timer
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .accessibilityLabel("已录时长")
            .accessibilityValue(timer)
    }
}

private struct FinishRecordingButton: View {
    let sessionID: String

    var body: some View {
        Button(intent: FinishWidgetRecordingIntent(sessionID: sessionID)) {
            Label {
                Text("完成").font(.headline)
            } icon: {
                Image(systemName: "stop.fill").font(.caption.weight(.semibold))
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .frame(minWidth: 44, minHeight: 44)
            .background(RecordingPalette.action, in: Capsule())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("完成录音")
    }
}

private enum RecordingPalette {
    static let signal = Color(red: 1.00, green: 0.49, blue: 0.45)
    // A deeper coral keeps the white action label legible on both surfaces.
    static let action = Color(red: 0.74, green: 0.23, blue: 0.20)
}
