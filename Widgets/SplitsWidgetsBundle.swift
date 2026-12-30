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

// MARK: - Shared Widget Theme

private enum WidgetTheme {
    static let bg = Color(red: 0.118, green: 0.118, blue: 0.118)          // #1E1E1E
    static let cardBorder = Color(red: 0.204, green: 0.204, blue: 0.204)  // #343434
    static let pillBg = Color(red: 0.184, green: 0.184, blue: 0.184)      // #2F2F2F
    static let pillDisabled = Color(red: 0.145, green: 0.145, blue: 0.145)
    static let startBg = Color(red: 0.055, green: 0.227, blue: 0.125)     // #0E3A20
    static let startFg = Color(red: 0.224, green: 0.827, blue: 0.325)     // #39D353
    static let stopBg = Color(red: 0.255, green: 0.090, blue: 0.100)      // #411719
    static let stopFg = Color(red: 1.000, green: 0.380, blue: 0.350)      // #FF6159
    static let amber = Color(red: 1.000, green: 0.720, blue: 0.250)
    static let caption = Color(red: 0.52, green: 0.52, blue: 0.54)
    static let levels: [Color] = [
        Color(red: 0.165, green: 0.165, blue: 0.165), // 0: #2A2A2A
        Color(red: 0.055, green: 0.267, blue: 0.161), // 1: #0E4429
        Color(red: 0.000, green: 0.427, blue: 0.196), // 2: #006D32
        Color(red: 0.149, green: 0.651, blue: 0.255), // 3: #26A641
        Color(red: 0.224, green: 0.827, blue: 0.325)  // 4: #39D353
    ]

    static func shortClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0
            ? String(format: "%d:%02d:%02d", h, m, s)
            : String(format: "%02d:%02d", m, s)
    }
}

// MARK: - Lock Screen, Dynamic Island & watchOS 11 Smart Stack Live Activity

struct SplitsLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SplitsActivityAttributes.self) { context in
            SplitsLiveActivityAdaptiveView(state: context.state)
                .activityBackgroundTint(WidgetTheme.bg)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(s.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
                            .frame(width: 7, height: 7)
                        Text(s.isRunning ? "Lap \(s.lapNumber)" : "Paused · L\(s.lapNumber)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    HStack(spacing: 8) {
                        if s.weekStreak > 0 {
                            HStack(spacing: 2.5) {
                                Image(systemName: "flame.fill")
                                Text("\(s.weekStreak)w")
                            }
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(WidgetTheme.startFg)
                        }
                        if !s.isRunning {
                            Button(intent: DismissSplitsLiveActivityIntent()) {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 16))
                                    .foregroundStyle(WidgetTheme.caption)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        if s.isRunning {
                            Text(timerInterval: s.totalStart...s.timerEnd, countsDown: false)
                                .font(.system(size: 34, weight: .thin))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                            HStack(spacing: 4) {
                                Text("Split")
                                    .foregroundStyle(WidgetTheme.caption)
                                Text(timerInterval: s.lapStart...s.timerEnd, countsDown: false)
                                    .foregroundStyle(WidgetTheme.startFg)
                            }
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                        } else {
                            Text(WidgetTheme.shortClock(s.pausedTotalSeconds))
                                .font(.system(size: 34, weight: .thin))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.9))
                            Text("Split \(WidgetTheme.shortClock(s.pausedLapSeconds))")
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(WidgetTheme.caption)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    LiveActivityButtonsRow(state: s, height: 34, fontSize: 14)
                        .padding(.top, 4)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(s.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
                        .frame(width: 6, height: 6)
                    Text("L\(s.lapNumber)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
            } compactTrailing: {
                if s.isRunning {
                    Text(timerInterval: s.totalStart...s.timerEnd, countsDown: false)
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.startFg)
                        .frame(width: 54)
                } else {
                    Text(WidgetTheme.shortClock(s.pausedTotalSeconds))
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(WidgetTheme.amber)
                }
            } minimal: {
                Circle()
                    .fill(s.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
                    .frame(width: 8, height: 8)
            }
            .widgetURL(URL(string: "splits://stopwatch"))
            .keylineTint(s.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
        }
        .supplementalActivityFamilies([.small])
    }
}

/// Switches automatically between dedicated Apple Watch Smart Stack UI (`.small`) and iPhone Lock Screen UI (`.medium`).
private struct SplitsLiveActivityAdaptiveView: View {
    @Environment(\.activityFamily) private var activityFamily
    let state: SplitsActivityAttributes.ContentState

    var body: some View {
        switch activityFamily {
        case .small:
            WatchSmartStackLiveView(state: state)
        default:
            LockScreenLiveBannerView(state: state)
        }
    }
}

/// Dedicated Apple Watch Smart Stack Stopwatch UI (Clock-grade controls right on the wrist!).
private struct WatchSmartStackLiveView: View {
    let state: SplitsActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Top bar: status + 7-day mini GitHub week + streak / close
            HStack(spacing: 5) {
                Circle()
                    .fill(state.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
                    .frame(width: 6, height: 6)
                Text(state.isRunning ? "L\(state.lapNumber)" : "Paused")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)

                HStack(spacing: 2) {
                    ForEach(0..<min(7, state.weekLevels.count), id: \.self) { idx in
                        let lv = max(0, min(4, state.weekLevels[idx]))
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(WidgetTheme.levels[lv])
                            .frame(width: 6, height: 6)
                    }
                }
                .padding(.leading, 2)

                Spacer(minLength: 2)

                if !state.isRunning {
                    Button(intent: DismissSplitsLiveActivityIntent()) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(WidgetTheme.caption)
                    }
                    .buttonStyle(.plain)
                } else if state.weekStreak > 0 {
                    HStack(spacing: 1.5) {
                        Image(systemName: "flame.fill")
                        Text("\(state.weekStreak)w")
                    }
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.startFg)
                }
            }

            // Center: Apple Watch Clock-style Total + Active Lap Split
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if state.isRunning {
                    Text(timerInterval: state.totalStart...state.timerEnd, countsDown: false)
                        .font(.system(size: 26, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                } else {
                    Text(WidgetTheme.shortClock(state.pausedTotalSeconds))
                        .font(.system(size: 26, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                }

                Spacer(minLength: 2)

                // Active lap split right beside total
                VStack(alignment: .trailing, spacing: 1) {
                    if state.isRunning {
                        Text(timerInterval: state.lapStart...state.timerEnd, countsDown: false)
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.startFg)
                    } else {
                        Text(WidgetTheme.shortClock(state.pausedLapSeconds))
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.caption)
                    }
                    if let prev = state.recentLaps.first {
                        Text("L\(prev.number) \(WidgetTheme.shortClock(prev.seconds))")
                            .font(.system(size: 9.5))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.caption)
                    }
                }
            }

            // Bottom: Tactile Wrist Lap & Stop/Start capsules
            LiveActivityButtonsRow(state: state, height: 28, fontSize: 12.5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }
}

/// Rich iPhone Lock Screen Stopwatch Banner (Total + Live Split + Recent Laps + Week Squares + Controls).
private struct LockScreenLiveBannerView: View {
    let state: SplitsActivityAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header row: status + 7-day GitHub squares + streak + dismiss
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(state.isRunning ? WidgetTheme.startFg : WidgetTheme.amber)
                        .frame(width: 7, height: 7)
                    Text(state.isRunning ? "Lap \(state.lapNumber)" : "Paused · Lap \(state.lapNumber)")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                }

                HStack(spacing: 2.5) {
                    ForEach(0..<min(7, state.weekLevels.count), id: \.self) { idx in
                        let lv = max(0, min(4, state.weekLevels[idx]))
                        RoundedRectangle(cornerRadius: 2)
                            .fill(WidgetTheme.levels[lv])
                            .frame(width: 8, height: 8)
                    }
                }
                .padding(.leading, 4)

                Spacer()

                if state.weekStreak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                        Text("\(state.weekStreak)w")
                    }
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.startFg)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(WidgetTheme.levels[1], in: Capsule())
                }

                if !state.isRunning {
                    Button(intent: DismissSplitsLiveActivityIntent()) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(WidgetTheme.caption)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Main row: Big Clock digits + active split on left, Lap & Stop/Start buttons on right
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if state.isRunning {
                        Text(timerInterval: state.totalStart...state.timerEnd, countsDown: false)
                            .font(.system(size: 36, weight: .thin))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        HStack(spacing: 5) {
                            Text("Split")
                                .foregroundStyle(WidgetTheme.caption)
                            Text(timerInterval: state.lapStart...state.timerEnd, countsDown: false)
                                .foregroundStyle(WidgetTheme.startFg)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                    } else {
                        Text(WidgetTheme.shortClock(state.pausedTotalSeconds))
                            .font(.system(size: 36, weight: .thin))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)

                        Text(state.canLapWhenPaused
                             ? "Split \(WidgetTheme.shortClock(state.pausedLapSeconds)) · tap Lap to bank"
                             : "Lap banked · ready for Lap \(state.lapNumber)")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(WidgetTheme.caption)
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 8) {
                    LapIntentCapsule(enabled: state.isRunning || state.canLapWhenPaused, height: 38, fontSize: 14, fixedWidth: 66)
                    StartStopIntentCapsule(isRunning: state.isRunning, height: 38, fontSize: 14, fixedWidth: 72)
                }
            }

            // Footer: Previous lap splits strip (like Apple Clock) when available
            if !state.recentLaps.isEmpty {
                VStack(spacing: 6) {
                    WidgetTheme.cardBorder.frame(height: 1)
                    HStack(spacing: 14) {
                        ForEach(state.recentLaps, id: \.number) { item in
                            HStack(spacing: 5) {
                                Text("Lap \(item.number)")
                                    .foregroundStyle(WidgetTheme.caption)
                                Text(WidgetTheme.shortClock(item.seconds))
                                    .foregroundStyle(.white.opacity(0.88))
                            }
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                        }
                        Spacer()
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }
}

private struct LiveActivityButtonsRow: View {
    let state: SplitsActivityAttributes.ContentState
    let height: CGFloat
    let fontSize: CGFloat

    var body: some View {
        HStack(spacing: 8) {
            LapIntentCapsule(enabled: state.isRunning || state.canLapWhenPaused, height: height, fontSize: fontSize, fixedWidth: nil)
            StartStopIntentCapsule(isRunning: state.isRunning, height: height, fontSize: fontSize, fixedWidth: nil)
        }
    }
}

private struct LapIntentCapsule: View {
    let enabled: Bool
    let height: CGFloat
    let fontSize: CGFloat
    let fixedWidth: CGFloat?

    var body: some View {
        if enabled {
            Button(intent: LapSplitsIntent()) {
                label(fg: .white, bg: WidgetTheme.pillBg)
            }
            .buttonStyle(.plain)
        } else {
            label(fg: WidgetTheme.caption.opacity(0.55), bg: WidgetTheme.pillDisabled)
        }
    }

    private func label(fg: Color, bg: Color) -> some View {
        Text("Lap")
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(fg)
            .frame(maxWidth: fixedWidth == nil ? .infinity : nil)
            .frame(width: fixedWidth, height: height)
            .background(bg, in: Capsule())
    }
}

private struct StartStopIntentCapsule: View {
    let isRunning: Bool
    let height: CGFloat
    let fontSize: CGFloat
    let fixedWidth: CGFloat?

    var body: some View {
        if isRunning {
            Button(intent: StopSplitsIntent()) {
                pill(title: "Stop", fg: WidgetTheme.stopFg, bg: WidgetTheme.stopBg)
            }
            .buttonStyle(.plain)
        } else {
            Button(intent: StartSplitsIntent()) {
                pill(title: "Start", fg: WidgetTheme.startFg, bg: WidgetTheme.startBg)
            }
            .buttonStyle(.plain)
        }
    }

    private func pill(title: String, fg: Color, bg: Color) -> some View {
        Text(title)
            .font(.system(size: fontSize, weight: .semibold))
            .foregroundStyle(fg)
            .frame(maxWidth: fixedWidth == nil ? .infinity : nil)
            .frame(width: fixedWidth, height: height)
            .background(bg, in: Capsule())
    }
}

// MARK: - Interactive Home Screen & Lock Screen GitHub Heatmap Widgets

struct HeatmapEntry: TimelineEntry {
    let date: Date
    let log: WorkLog
    let isRunning: Bool
    let totalStart: Date?
    let lapNumber: Int
    let canLapPaused: Bool
}

struct HeatmapProvider: TimelineProvider {
    func placeholder(in context: Context) -> HeatmapEntry {
        HeatmapEntry(date: Date(), log: WorkLog(), isRunning: false, totalStart: nil, lapNumber: 1, canLapPaused: false)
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
        let todayKey = log.key(now)
        let laps = log.laps(on: todayKey, at: now)
        let todayTotal = laps.reduce(0, +)
        let syntheticStart = log.isRunning ? now.addingTimeInterval(-todayTotal) : nil
        return HeatmapEntry(
            date: now,
            log: log,
            isRunning: log.isRunning,
            totalStart: syntheticStart,
            lapNumber: max(1, log.visibleLaps(on: todayKey, at: now).count),
            canLapPaused: log.canLap(on: todayKey)
        )
    }
}

struct SplitsHeatmapWidget: Widget {
    let kind = "SplitsHeatmapWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HeatmapProvider()) { entry in
            HeatmapWidgetAdaptiveView(entry: entry)
                .containerBackground(WidgetTheme.bg, for: .widget)
        }
        .configurationDisplayName("Splits Stopwatch & Activity")
        .description("Interactive stopwatch controls, GitHub focus heatmap, and weekly streak.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

private struct HeatmapWidgetAdaptiveView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HeatmapEntry

    var body: some View {
        switch family {
        case .systemSmall:
            SmallConsoleWidgetView(entry: entry)
        case .systemMedium:
            MediumDashboardWidgetView(entry: entry)
        case .accessoryRectangular:
            LockScreenRectangularView(entry: entry)
        case .accessoryCircular:
            LockScreenCircularView(entry: entry)
        default:
            MediumDashboardWidgetView(entry: entry)
        }
    }
}

/// Small Home Screen Widget: Live timer + Streak + 8-week crisp GitHub grid + interactive Start/Lap/Stop buttons!
private struct SmallConsoleWidgetView: View {
    let entry: HeatmapEntry

    var body: some View {
        let now = entry.date
        let todayKey = entry.log.key(now)
        let todaySecs = entry.log.total(on: todayKey, at: now)
        let streak = entry.log.weekStreak(at: now)
        let grid = makeWidgetGrid(log: entry.log, weeks: 8, now: now)

        VStack(alignment: .leading, spacing: 7) {
            // Header: Live timer or Today's total + streak badge
            HStack(alignment: .center, spacing: 4) {
                if entry.isRunning, let start = entry.totalStart {
                    Circle().fill(WidgetTheme.startFg).frame(width: 6, height: 6)
                    Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
                        .font(.system(size: 14, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                } else {
                    Text(todaySecs >= 1 ? WorkLog.words(todaySecs) : "0 min")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if streak > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill")
                        Text("\(streak)w")
                    }
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetTheme.startFg)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WidgetTheme.levels[1], in: Capsule())
                }
            }

            // Center: Pixel-aligned 8-week x 7-day GitHub squares
            GeometryReader { geo in
                let cols: CGFloat = 8
                let rows: CGFloat = 7
                let gap: CGFloat = 2.5
                let cellW = (geo.size.width - gap * (cols - 1)) / cols
                let cellH = (geo.size.height - gap * (rows - 1)) / rows
                let side = max(4, min(cellW, cellH))

                HStack(spacing: gap) {
                    ForEach(0..<8, id: \.self) { w in
                        VStack(spacing: gap) {
                            ForEach(0..<7, id: \.self) { d in
                                if let cell = grid[w][d] {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(WidgetTheme.levels[WorkLog.level(cell.seconds)])
                                        .frame(width: side, height: side)
                                        .overlay {
                                            if cell.isToday {
                                                RoundedRectangle(cornerRadius: 2)
                                                    .strokeBorder(.white.opacity(0.6), lineWidth: 0.9)
                                            }
                                        }
                                } else {
                                    Color.clear.frame(width: side, height: side)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            // Bottom: Interactive buttons right on Home Screen!
            if entry.isRunning {
                HStack(spacing: 6) {
                    LapIntentCapsule(enabled: true, height: 26, fontSize: 12, fixedWidth: nil)
                    StartStopIntentCapsule(isRunning: true, height: 26, fontSize: 12, fixedWidth: nil)
                }
            } else if entry.canLapPaused {
                HStack(spacing: 6) {
                    LapIntentCapsule(enabled: true, height: 26, fontSize: 12, fixedWidth: 46)
                    StartStopIntentCapsule(isRunning: false, height: 26, fontSize: 12, fixedWidth: nil)
                }
            } else {
                StartStopIntentCapsule(isRunning: false, height: 26, fontSize: 12, fixedWidth: nil)
            }
        }
        .widgetURL(URL(string: "splits://stopwatch"))
    }
}

/// Medium Home Screen Widget: Interactive Stopwatch Header + 18-week GitHub Heatmap + 24-hour HourStrip!
private struct MediumDashboardWidgetView: View {
    let entry: HeatmapEntry

    var body: some View {
        let now = entry.date
        let todayKey = entry.log.key(now)
        let todaySecs = entry.log.total(on: todayKey, at: now)
        let streak = entry.log.weekStreak(at: now)
        let grid = makeWidgetGrid(log: entry.log, weeks: 18, now: now)
        let todaySpans = (entry.log.days[todayKey] ?? []).flatMap(\.readableSpans)
        let startOfToday = entry.log.day(0, from: now)

        VStack(alignment: .leading, spacing: 8) {
            // Top bar: Live Clock / Today stats + Streak + Interactive Lap & Start/Stop pills
            HStack(alignment: .center, spacing: 8) {
                if entry.isRunning, let start = entry.totalStart {
                    HStack(spacing: 6) {
                        Circle().fill(WidgetTheme.startFg).frame(width: 7, height: 7)
                        Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
                            .font(.system(size: 18, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("L\(entry.lapNumber)")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(WidgetTheme.caption)
                    }
                } else {
                    HStack(spacing: 6) {
                        Text(todaySecs >= 1 ? WorkLog.words(todaySecs) : "Today")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white)
                        if streak > 0 {
                            HStack(spacing: 2.5) {
                                Image(systemName: "flame.fill")
                                Text("\(streak)w")
                            }
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(WidgetTheme.startFg)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(WidgetTheme.levels[1], in: Capsule())
                        }
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    if entry.isRunning || entry.canLapPaused {
                        LapIntentCapsule(enabled: true, height: 26, fontSize: 12, fixedWidth: 52)
                    }
                    StartStopIntentCapsule(isRunning: entry.isRunning, height: 26, fontSize: 12, fixedWidth: 62)
                }
            }

            // Middle: 18-week x 7-day GitHub Heatmap with M/W/F micro-rail
            GeometryReader { geo in
                let railW: CGFloat = 14
                let cols: CGFloat = 18
                let rows: CGFloat = 7
                let gap: CGFloat = 2.5
                let availW = geo.size.width - railW
                let cellW = (availW - gap * (cols - 1)) / cols
                let cellH = (geo.size.height - gap * (rows - 1)) / rows
                let side = max(5, min(cellW, cellH))

                HStack(alignment: .center, spacing: 0) {
                    VStack(alignment: .leading, spacing: gap) {
                        ForEach(Array(["", "M", "", "W", "", "F", ""].enumerated()), id: \.offset) { _, lbl in
                            Text(lbl)
                                .font(.system(size: 8, weight: .medium))
                                .foregroundStyle(WidgetTheme.caption)
                                .frame(width: railW, height: side, alignment: .leading)
                        }
                    }
                    HStack(spacing: gap) {
                        ForEach(0..<18, id: \.self) { w in
                            VStack(spacing: gap) {
                                ForEach(0..<7, id: \.self) { d in
                                    if let cell = grid[w][d] {
                                        RoundedRectangle(cornerRadius: 2)
                                            .fill(WidgetTheme.levels[WorkLog.level(cell.seconds)])
                                            .frame(width: side, height: side)
                                            .overlay {
                                                if cell.isToday {
                                                    RoundedRectangle(cornerRadius: 2)
                                                        .strokeBorder(.white.opacity(0.65), lineWidth: 0.9)
                                                }
                                            }
                                    } else {
                                        Color.clear.frame(width: side, height: side)
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }

            // Bottom: Today's 24-hour green timeline micro-strip
            GeometryReader { geo in
                let w = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetTheme.levels[0])
                    ForEach(todaySpans.indices, id: \.self) { idx in
                        let x0 = w * CGFloat(min(max(todaySpans[idx].start.timeIntervalSince(startOfToday) / 86400, 0), 1))
                        let x1 = w * CGFloat(min(max(todaySpans[idx].end.timeIntervalSince(startOfToday) / 86400, 0), 1))
                        Capsule()
                            .fill(WidgetTheme.levels[3])
                            .frame(width: max(3, x1 - x0))
                            .offset(x: x0)
                    }
                }
            }
            .frame(height: 4)
        }
        .widgetURL(URL(string: "splits://stopwatch"))
    }
}

/// Lock Screen Rectangular Widget: Live timer + Streak + 10-week high-contrast contribution grid!
private struct LockScreenRectangularView: View {
    let entry: HeatmapEntry

    private let opacities: [Double] = [0.16, 0.38, 0.58, 0.80, 1.0]

    var body: some View {
        let now = entry.date
        let todaySecs = entry.log.total(on: entry.log.key(now), at: now)
        let streak = entry.log.weekStreak(at: now)
        let grid = makeWidgetGrid(log: entry.log, weeks: 11, now: now)

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: entry.isRunning ? "stopwatch.fill" : "square.grid.3x3.fill")
                    .font(.system(size: 10, weight: .semibold))
                if entry.isRunning, let start = entry.totalStart {
                    Text(timerInterval: start...now.addingTimeInterval(86400 * 7), countsDown: false)
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                } else {
                    Text(todaySecs >= 1 ? WorkLog.words(todaySecs) : "Splits")
                        .font(.system(size: 12, weight: .semibold))
                }
                Spacer()
                if streak > 0 {
                    Text("🔥 \(streak)w")
                        .font(.system(size: 11, weight: .semibold))
                }
            }

            HStack(spacing: 2) {
                ForEach(0..<11, id: \.self) { w in
                    VStack(spacing: 2) {
                        ForEach(0..<7, id: \.self) { d in
                            if let cell = grid[w][d] {
                                RoundedRectangle(cornerRadius: 1.2)
                                    .fill(.white.opacity(opacities[WorkLog.level(cell.seconds)]))
                                    .frame(width: 5, height: 5)
                            } else {
                                Color.clear.frame(width: 5, height: 5)
                            }
                        }
                    }
                }
            }
        }
        .widgetURL(URL(string: "splits://stopwatch"))
    }
}

/// Lock Screen Circular Widget: Ring toward daily green levels (4h = max green) + live state.
private struct LockScreenCircularView: View {
    let entry: HeatmapEntry

    var body: some View {
        let now = entry.date
        let secs = entry.log.total(on: entry.log.key(now), at: now)
        let progress = min(1.0, secs / 14400.0)
        let mins = Int(secs) / 60

        Gauge(value: progress) {
            Image(systemName: entry.isRunning ? "play.fill" : "flame.fill")
        } currentValueLabel: {
            if mins >= 60 {
                Text("\(mins / 60)h")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            } else {
                Text("\(mins)m")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
            }
        }
        .gaugeStyle(.accessoryCircular)
        .widgetURL(URL(string: "splits://stopwatch"))
    }
}

private struct WidgetCell {
    let seconds: Double
    let isToday: Bool
}

private func makeWidgetGrid(log: WorkLog, weeks: Int, now: Date) -> [[WidgetCell?]] {
    let weekday = log.calendar.component(.weekday, from: now) - 1
    let first = -weekday - (weeks - 1) * 7
    let todayKey = log.key(now)
    return (0..<weeks).map { week in
        (0..<7).map { day in
            let offset = first + week * 7 + day
            guard offset <= 0 else { return nil }
            let date = log.day(offset, from: now)
            let k = log.key(date)
            return WidgetCell(seconds: log.total(on: k, at: now), isToday: k == todayKey)
        }
    }
}
