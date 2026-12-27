import ActivityKit
import Foundation

nonisolated struct WidgetRecordingAttributes: ActivityAttributes {
    let sessionID: String
    let startedAt: Date

    struct ContentState: Codable, Hashable { }
}
