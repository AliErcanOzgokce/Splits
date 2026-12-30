import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents

@main
struct SplitsWidgetsBundle: WidgetBundle {
    var body: some Widget {
        SplitsHeatmapWidget()
        SplitsLiveActivity()
    }
}

// MARK: - Lock Screen & Dynamic Island Live Activity

struct SplitsLiveActivity: Widget {
    private let bg = Color(red: 0.118, green: 0.118, blue: 0.118)       // #1E1E1E
    private let pillBg = Color(red: 0.184, green: 0.184, blue: 0.184)   // #2F2F2F
    private let stopBg = Color(red: 0.235, green: 0.086, blue: 0.094)   // #3C1618
    private let stopFg = Color(red: 1.0, green: 0.373, blue: 0.341)     // #FF5F57
    private let green = Color(red: 0.224, green: 0.827, blue: 0.325)    // #39D353
    private let caption = Color(red: 0.55, green: 0.55, blue: 0.55)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SplitsActivityAttributes.self) { context in
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(green)
                            .frame(width: 7, height: 7)
                        Text("Lap \(context.state.lapNumber)")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                        if context.state.weekStreak > 0 {
                            HStack(spacing: 2) {
                                Image(systemName: "flame.fill")
                                Text("\(context.state.weekStreak)w")
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(green)
                        }
                    }

                    Text(timerInterval: context.state.totalStart...context.state.timerEnd, countsDown: false)
                        .font(.system(size: 32, weight: .thin))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                }

                Spacer()

                HStack(spacing: 8) {
                    Button(intent: LapSplitsIntent()) {
                        Text("Lap")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(pillBg, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button(intent: StopSplitsIntent()) {
                        Text("Stop")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(stopFg)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(stopBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .activityBackgroundTint(bg)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Circle().fill(green).frame(width: 7, height: 7)
                        Text("Lap \(context.state.lapNumber)")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.weekStreak > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "flame.fill")
                            Text("\(context.state.weekStreak)w")
                        }
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(green)
                        .padding(.trailing, 4)
                    }
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(timerInterval: context.state.totalStart...context.state.timerEnd, countsDown: false)
                        .font(.system(size: 34, weight: .thin))
                        .monospacedDigit()
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack(spacing: 12) {
                        Button(intent: LapSplitsIntent()) {
                            Text("Lap")
                                .font(.system(size: 14, weight: .medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(pillBg, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Button(intent: StopSplitsIntent()) {
                            Text("Stop")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(stopFg)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(stopBg, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle().fill(green).frame(width: 6, height: 6)
                    Text("L\(context.state.lapNumber)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(caption)
                }
            } compactTrailing: {
                Text(timerInterval: context.state.totalStart...context.state.timerEnd, countsDown: false)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(green)
                    .frame(width: 52)
            } minimal: {
                Circle().fill(green).frame(width: 8, height: 8)
            }
            .widgetURL(URL(string: "splits://stopwatch"))
            .keylineTint(green)
        }
    }
}

// MARK: - Home Screen GitHub Heatmap Widget

struct HeatmapEntry: TimelineEntry {
    let date: Date
    let log: WorkLog
    let isRunning: Bool
    let runningStart: Date?
}

struct HeatmapProvider: TimelineProvider {
    func placeholder(in context: Context) -> HeatmapEntry {
        HeatmapEntry(date: Date(), log: WorkLog(), isRunning: false, runningStart: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (HeatmapEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<HeatmapEntry>) -> Void) {
        let entry = loadEntry()
        let nextMidnight = entry.log.day(1, from: entry.date)
        completion(Timeline(entries: [entry], policy: .after(nextMidnight)))
    }

    private func loadEntry() -> HeatmapEntry {
        let now = Date()
        let dir = Store.storageFolder()
        let daysFile = dir.appendingPathComponent("days.json")
        let runFile = dir.appendingPathComponent("running.json")

        var days: [String: [Lap]] = [:]
        if let data = try? Data(contentsOf: daysFile), let decoded = WorkLog.decode(data) {
            days = decoded.days
        }
        var log = WorkLog(days: days)
        if let runData = try? Data(contentsOf: runFile), let state = WorkLog.decodeRunning(runData) {
            log.restore(running: state, at: now)
        }
        let todayTotal = log.total(on: log.key(now), at: now)
        let syntheticStart = log.isRunning ? now.addingTimeInterval(-todayTotal) : nil
        return HeatmapEntry(date: now, log: log, isRunning: log.isRunning, runningStart: syntheticStart)
    }
}

struct SplitsHeatmapWidget: Widget {
    let kind = "SplitsHeatmapWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HeatmapProvider()) { entry in
            HeatmapWidgetView(entry: entry)
                .containerBackground(Color(red: 0.118, green: 0.118, blue: 0.118), for: .widget)
        }
        .configurationDisplayName("Splits Activity")
        .description("Your GitHub-style focus history and weekly streak.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct HeatmapWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HeatmapEntry

    private let levels: [Color] = [
        Color(red: 0.165, green: 0.165, blue: 0.165), // #2A2A2A
        Color(red: 0.055, green: 0.267, blue: 0.161), // #0E4429
        Color(red: 0.000, green: 0.427, blue: 0.196), // #006D32
        Color(red: 0.149, green: 0.651, blue: 0.255), // #26A641
        Color(red: 0.224, green: 0.827, blue: 0.325)  // #39D353
    ]

    private var weeksCount: Int { family == .systemSmall ? 7 : 17 }

    var body: some View {
        let now = entry.date
        let todayKey = entry.log.key(now)
        let todaySeconds = entry.log.total(on: todayKey, at: now)
        let streak = entry.log.weekStreak(at: now)
        let grid = makeGrid(weeks: weeksCount, now: now)

        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                if entry.isRunning, let start = entry.runningStart {
                    HStack(spacing: 5) {
                        Circle().fill(levels[4]).frame(width: 6, height: 6)
                        Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
                            .font(.system(size: 13, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                } else {
                    Text(todaySeconds >= 1 ? WorkLog.words(todaySeconds) : "Today")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Spacer()

                if streak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                        Text("\(streak)w")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(levels[4])
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(levels[1], in: Capsule())
                }
            }

            HStack(spacing: 3.5) {
                ForEach(0..<weeksCount, id: \.self) { week in
                    VStack(spacing: 3.5) {
                        ForEach(0..<7, id: \.self) { day in
                            if let secs = grid[week][day] {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(levels[WorkLog.level(secs)])
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .aspectRatio(1, contentMode: .fit)
                            } else {
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                }
            }
        }
        .widgetURL(URL(string: "splits://stopwatch"))
    }

    private func makeGrid(weeks: Int, now: Date) -> [[Double?]] {
        let log = entry.log
        let weekday = log.calendar.component(.weekday, from: now) - 1
        let first = -weekday - (weeks - 1) * 7
        return (0..<weeks).map { week in
            (0..<7).map { day in
                let offset = first + week * 7 + day
                guard offset <= 0 else { return nil }
                let date = log.day(offset, from: now)
                return log.total(on: log.key(date), at: now)
            }
        }
    }
}
