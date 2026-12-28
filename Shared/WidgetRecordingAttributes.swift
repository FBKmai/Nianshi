import ActivityKit
import Foundation

nonisolated struct WidgetRecordingAttributes: ActivityAttributes {
    let sessionID: String
    let startedAt: Date
    // Optional so the extension can still decode an activity from an earlier build.
    let assistant: CaptureAssistant?

    struct ContentState: Codable, Hashable { }
}
