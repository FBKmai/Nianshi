import ActivityKit
import AppIntents
import Foundation
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    private let accent = Color(red: 0.34, green: 0.28, blue: 0.75)
    private let islandAccent = Color(red: 0.78, green: 0.72, blue: 1)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WidgetRecordingAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "mic.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(accent, in: Circle())
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("念时 · 录音中")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    elapsedTime(since: context.attributes.startedAt)
                        .font(.title2.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                finishButton(context)
            }
            .padding(16)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        islandMicrophone.accessibilityHidden(true)
                        Text("念时")
                    }
                    .font(.headline)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    elapsedTime(since: context.attributes.startedAt)
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 92, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(.red)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text("正在录音")
                            .font(.subheadline)
                        Spacer(minLength: 4)
                        finishButton(context)
                    }
                    .padding(.top, 6)
                }
            } compactLeading: {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 3) {
                        islandMicrophone
                        Text("念时")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    islandMicrophone
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("念时，正在录音")
            } compactTrailing: {
                elapsedTime(since: context.attributes.startedAt, showsHours: false)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.trailing)
                    .frame(width: 48)
            } minimal: {
                islandMicrophone
                    .accessibilityLabel("念时，正在录音")
            }
            .keylineTint(islandAccent)
        }
    }

    private var islandMicrophone: some View {
        Image(systemName: "mic.fill")
            .foregroundStyle(islandAccent)
    }

    private func elapsedTime(since start: Date, showsHours: Bool = true) -> some View {
        Text(timerInterval: start...Date.distantFuture, countsDown: false, showsHours: showsHours)
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.75)
    }

    private func finishButton(_ context: ActivityViewContext<WidgetRecordingAttributes>) -> some View {
        Button(intent: FinishWidgetRecordingIntent(sessionID: context.attributes.sessionID)) {
            HStack(spacing: 6) {
                Image(systemName: "stop.fill")
                    .font(.caption)
                Text("完成")
                    .font(.headline)
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("完成录音")
    }
}
