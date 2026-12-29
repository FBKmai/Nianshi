import ActivityKit
import Foundation

nonisolated struct WidgetRecordingAttributes: ActivityAttributes {
    let sessionID: String
    let startedAt: Date
    // Optional so the extension can still decode an activity from an earlier build.
    let assistant: CaptureAssistant?

    struct ContentState: Codable, Hashable {
        // A missing flag from an older activity still means recording.
        let isRecording: Bool?

        init(isRecording: Bool? = nil) {
            self.isRecording = isRecording
        }
    }
}
