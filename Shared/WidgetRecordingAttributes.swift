import ActivityKit
import Foundation

nonisolated struct WidgetRecordingAttributes: ActivityAttributes {
    let sessionID: String
    let startedAt: Date
    // Optional so the extension can still decode an activity from an earlier build.
    let assistant: CaptureAssistant?

    struct ContentState: Codable, Hashable {
        // Retain the legacy payload for compatibility. Current activities use
        // one neutral timer from request to mic release, without a status update.
        let isRecording: Bool?

        init(isRecording: Bool? = nil) {
            self.isRecording = isRecording
        }
    }
}
