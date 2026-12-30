#if os(watchOS)
import SwiftUI
import WidgetKit

@main
struct SplitsWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SplitsWatchComplication()
    }
}

struct WatchComplicationEntry: TimelineEntry {
    let date: Date
    let log: WorkLog
    let isRunning: Bool
    let totalStart: Date?
}

struct WatchComplicationProvider: TimelineProvider {
    private static let appGroupID = "group.com.aliercan.splits"

    func placeholder(in context: Context) -> WatchComplicationEntry {
        WatchComplicationEntry(date: Date(), log: WorkLog(), isRunning: false, totalStart: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (WatchComplicationEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WatchComplicationEntry>) -> Void) {
        let entry = loadEntry()
        let nextMidnight = entry.log.day(1, from: entry.date)
        completion(Timeline(entries: [entry], policy: .after(nextMidnight)))
    }

    private func loadEntry() -> WatchComplicationEntry {
        let now = Date()
        let dir: URL = {
            if let g = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupID) {
                return g.appendingPathComponent("Splits", isDirectory: true)
            }
            return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Splits", isDirectory: true)
        }()

        var days: [String: [Lap]] = [:]
        if let data = try? Data(contentsOf: dir.appendingPathComponent("days.json")),
           let decoded = WorkLog.decode(data) {
            days = decoded.days
        }
        var log = WorkLog(days: days)
        if let runData = try? Data(contentsOf: dir.appendingPathComponent("running.json")),
           let state = WorkLog.decodeRunning(runData) {
            log.restore(running: state, at: now)
        }
        let todayTotal = log.total(on: log.key(now), at: now)
        let start = log.isRunning ? now.addingTimeInterval(-todayTotal) : nil
        return WatchComplicationEntry(date: now, log: log, isRunning: log.isRunning, totalStart: start)
    }
}

struct SplitsWatchComplication: Widget {
    let kind = "SplitsWatchComplication"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: WatchComplicationProvider()) { entry in
            WatchComplicationView(entry: entry)
                .containerBackground(.black, for: .widget)
        }
        .configurationDisplayName("Splits")
        .description("Focus timer, daily progress ring, and GitHub heatmap.")
        .supportedFamilies([
            .accessoryCircular,
            .accessoryCorner,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

private struct WatchComplicationView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WatchComplicationEntry

    private let emerald = Color(red: 0.224, green: 0.827, blue: 0.325)
    private let levels: [Color] = [
        Color(white: 0.22),
        Color(red: 0.055, green: 0.267, blue: 0.161),
        Color(red: 0.000, green: 0.427, blue: 0.196),
        Color(red: 0.149, green: 0.651, blue: 0.255),
        Color(red: 0.224, green: 0.827, blue: 0.325)
    ]

    var body: some View {
        let now = entry.date
        let todaySecs = entry.log.total(on: entry.log.key(now), at: now)
        let streak = entry.log.weekStreak(at: now)
        let progress = min(1.0, todaySecs / 14400.0)
        let mins = Int(todaySecs) / 60

        switch family {
        case .accessoryCircular:
            Gauge(value: progress) {
                Image(systemName: entry.isRunning ? "stopwatch.fill" : "square.grid.2x2.fill")
                    .foregroundStyle(emerald)
            } currentValueLabel: {
                Text(mins >= 60 ? "\(mins / 60)h" : "\(mins)m")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
            .gaugeStyle(.accessoryCircular)
            .tint(emerald)

        case .accessoryCorner:
            Text(mins >= 60 ? "\(mins / 60)h\(mins % 60)m" : "\(mins)m")
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(emerald)
                .widgetLabel {
                    Gauge(value: progress) {
                        Text("Splits")
                    }
                    .tint(emerald)
                }

        case .accessoryInline:
            if entry.isRunning, let start = entry.totalStart {
                Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
            } else if streak > 0 {
                Text("🔥 \(streak)w · \(WorkLog.words(todaySecs))")
            } else {
                Text("Splits · \(WorkLog.words(todaySecs))")
            }

        default:
            // .accessoryRectangular: 10-week wrist GitHub heatmap + live timer / streak
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(entry.isRunning ? emerald : .gray)
                        .frame(width: 5, height: 5)
                    if entry.isRunning, let start = entry.totalStart {
                        Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(emerald)
                    } else {
                        Text(todaySecs >= 1 ? WorkLog.words(todaySecs) : "Splits")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    Spacer()
                    if streak > 0 {
                        Text("🔥\(streak)w")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(emerald)
                    }
                }

                let grid = makeComplicationGrid(weeks: 10, now: now)
                HStack(spacing: 2.2) {
                    ForEach(0..<10, id: \.self) { w in
                        VStack(spacing: 2.2) {
                            ForEach(0..<7, id: \.self) { d in
                                if let secs = grid[w][d] {
                                    RoundedRectangle(cornerRadius: 1.3)
                                        .fill(levels[WorkLog.level(secs)])
                                        .frame(width: 5.2, height: 5.2)
                                } else {
                                    Color.clear.frame(width: 5.2, height: 5.2)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func makeComplicationGrid(weeks: Int, now: Date) -> [[Double?]] {
        let log = entry.log
        let weekday = log.calendar.component(.weekday, from: now) - 1
        let first = -weekday - (weeks - 1) * 7
        return (0..<weeks).map { w in
            (0..<7).map { d in
                let offset = first + w * 7 + d
                guard offset <= 0 else { return nil }
                let date = log.day(offset, from: now)
                return log.total(on: log.key(date), at: now)
            }
        }
    }
}
#endif
