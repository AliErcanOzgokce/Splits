#if os(iOS)
import Foundation
import ActivityKit

struct SplitsActivityAttributes: ActivityAttributes {
    public struct LapSummary: Codable, Hashable {
        var number: Int
        var seconds: Double
    }

    public struct ContentState: Codable, Hashable {
        var isRunning: Bool
        /// Synthetic start date (`now - todayTotalSeconds`) when running.
        var totalStart: Date
        /// Synthetic start date (`now - currentLapSeconds`) when running.
        var lapStart: Date
        /// Safe upper bound (7 days out; avoids `Date.distantFuture` WidgetKit overflow).
        var timerEnd: Date
        /// Exact frozen values displayed while paused (`!isRunning`).
        var pausedTotalSeconds: Double
        var pausedLapSeconds: Double
        var lapNumber: Int
        var canLapWhenPaused: Bool
        var weekStreak: Int
        /// Up to 2 most recent completed laps (newest first) for Clock-style split readout.
        var recentLaps: [LapSummary]
        /// Current week's 7 day levels (0...4, Sun...Sat) for mini GitHub squares on Watch & Lock Screen.
        var weekLevels: [Int]
    }

    var title: String = "Splits"
}
#endif
