#if os(iOS)
import Foundation
import ActivityKit

struct SplitsActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// Synthetic start date (`now - todayTotalSeconds`) so iOS renders an accurate count-up without background CPU.
        var totalStart: Date
        /// Synthetic start date (`now - currentLapSeconds`) for the active lap split.
        var lapStart: Date
        /// Safe upper bound (7 days out; avoids `Date.distantFuture` WidgetKit overflow).
        var timerEnd: Date
        var lapNumber: Int
        var weekStreak: Int
    }

    var title: String = "Splits"
}
#endif
