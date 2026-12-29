import SwiftUI
import WidgetKit

@main
struct NianshiWidgetBundle: WidgetBundle {
    var body: some Widget {
        NianshiDirectCaptureWidget()
        NianshiQuickCaptureWidget()
        NianshiVoiceControl()
        RecordingLiveActivity()
    }
}

struct NianshiVoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Nianshi.VoiceControl") {
            ControlWidgetButton(action: QuickCaptureIntent(target: .voice)) {
                Label("语音速记", systemImage: "mic.fill")
            }
        }
        .displayName("念时 · 语音速记")
        .description("打开念时，开始一条语音速记。")
    }
}
