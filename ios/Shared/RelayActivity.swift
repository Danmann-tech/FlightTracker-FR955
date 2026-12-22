import ActivityKit
import Foundation

/// Live Activity for the GPS relay (Lock Screen and Dynamic Island).
/// Shared by the app and the widget extension.
struct RelayActivityAttributes: ActivityAttributes {
    enum Mode: String, Codable, Hashable {
        case starting, searching, relaying, paused, lost
    }

    struct ContentState: Codable, Hashable {
        var mode: Mode
        var accuracyM: Int
        var lastSent: Date?
        var kmToGo: Int?
        var detail: String
    }

    var route: String   // "YSCB → YMML"
}
