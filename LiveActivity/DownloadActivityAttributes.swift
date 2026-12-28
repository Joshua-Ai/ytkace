import ActivityKit
import Foundation

// Shared by the helper dylib (loaded into the app by the tweak) and the
// widget extension. Both are compiled with the same module name so
// ActivityKit sees the same attributes type in both processes.
struct DownloadActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var stage: String
        var progress: Double
        var finished: Bool
        var success: Bool
    }
}
