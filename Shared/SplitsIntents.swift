#if os(iOS)
import Foundation
import AppIntents
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Awaits BOTH the Live Activity update (Lock Screen + Apple Watch Smart Stack) AND the LAN Bonjour flush
/// before any LiveActivityIntent exits, so iOS never suspends the process mid-update!
@MainActor
private func flushIntentEffects() async {
    #if !WIDGET_EXTENSION
    SplitsIOSBridge.bootstrap()
    #endif
    let store = Store.shared
    await LiveActivityUpdater.syncAsync(log: store.log, todayKey: store.todayKey)
    WidgetCenter.shared.reloadAllTimelines()
    await PeerSyncEngine.shared.flushBroadcastAsync(store.makeEnvelope(at: Date()))
}

enum LiveActivityUpdater {
    @MainActor
    static func syncAsync(log: WorkLog, todayKey: String) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date()
        let state = makeState(log: log, todayKey: todayKey, now: now)

        if log.isRunning {
            let content = ActivityContent(state: state, staleDate: nil)
            if let existing = Activity<SplitsActivityAttributes>.activities.first {
                await existing.update(content)
            } else {
                _ = try? Activity.request(
                    attributes: SplitsActivityAttributes(),
                    content: content,
                    pushType: nil
                )
            }
        } else {
            let activities = Activity<SplitsActivityAttributes>.activities
            guard !activities.isEmpty else { return }
            if log.hasRecordedWork(on: todayKey, at: now) {
                let pausedContent = ActivityContent(state: state, staleDate: now.addingTimeInterval(2 * 3600))
                for activity in activities {
                    await activity.update(pausedContent)
                }
            } else {
                for activity in activities {
                    await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
                }
            }
        }
    }

    @MainActor
    static func dismissAllAsync() async {
        let activities = Activity<SplitsActivityAttributes>.activities
        guard !activities.isEmpty else { return }
        let now = Date()
        let state = makeState(log: Store.shared.log, todayKey: Store.shared.todayKey, now: now)
        let content = ActivityContent(state: state, staleDate: nil)
        for activity in activities {
            await activity.end(content, dismissalPolicy: .immediate)
        }
    }

    static func makeState(log: WorkLog, todayKey: String, now: Date) -> SplitsActivityAttributes.ContentState {
        let allLaps = log.laps(on: todayKey, at: now)
        let visible = log.visibleLaps(on: todayKey, at: now)
        let todayTotal = allLaps.reduce(0, +)
        let canLapPaused = log.canLap(on: todayKey)

        let activeLapNumber: Int
        let currentLapSeconds: Double
        if log.isRunning {
            activeLapNumber = max(1, allLaps.count)
            currentLapSeconds = allLaps.last ?? 0
        } else if canLapPaused {
            activeLapNumber = max(1, visible.count)
            currentLapSeconds = visible.last ?? 0
        } else {
            activeLapNumber = visible.count + 1
            currentLapSeconds = 0
        }

        let finishedCount = (log.isRunning || canLapPaused) ? max(0, visible.count - 1) : visible.count
        let recent: [SplitsActivityAttributes.LapSummary] = (0..<finishedCount).reversed().prefix(2).map { idx in
            SplitsActivityAttributes.LapSummary(number: idx + 1, seconds: visible[idx])
        }

        let sunday = 1 - log.calendar.component(.weekday, from: now)
        let todayStart = log.day(0, from: now)
        let weekLevels: [Int] = (0..<7).map { offset in
            let d = log.day(sunday + offset, from: now)
            if d > todayStart { return 0 }
            return WorkLog.level(log.total(on: log.key(d), at: now))
        }

        return SplitsActivityAttributes.ContentState(
            isRunning: log.isRunning,
            totalStart: now.addingTimeInterval(-todayTotal),
            lapStart: now.addingTimeInterval(-currentLapSeconds),
            timerEnd: now.addingTimeInterval(86400 * 7),
            pausedTotalSeconds: todayTotal,
            pausedLapSeconds: currentLapSeconds,
            lapNumber: activeLapNumber,
            canLapWhenPaused: canLapPaused,
            weekStreak: log.weekStreak(at: now),
            recentLaps: recent,
            weekLevels: weekLevels
        )
    }
}

/// Starts or resumes the Splits stopwatch silently (from Apple Watch, Lock Screen, Widget, Shortcuts, or Focus).
struct StartSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start Splits Stopwatch"
    static var description = IntentDescription("Starts counting focus time in Splits and shows the Live Activity on Lock Screen and Apple Watch.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.start()
        await flushIntentEffects()
        return .result()
    }
}

/// Pauses the Splits stopwatch right from Apple Watch, Lock Screen, Dynamic Island, or Widget.
struct StopSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Splits Stopwatch"
    static var description = IntentDescription("Pauses the Splits stopwatch while keeping quick resume and lap controls ready.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.stop()
        await flushIntentEffects()
        return .result()
    }
}

/// Splits a new lap right from Apple Watch, Lock Screen, Dynamic Island, or Widget.
struct LapSplitsIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Lap Splits Stopwatch"
    static var description = IntentDescription("Banks the current lap and prepares the next lap.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.reloadFromDiskIfChanged()
        Store.shared.lap()
        await flushIntentEffects()
        return .result()
    }
}

/// Explicitly dismisses the paused Live Activity card from Apple Watch Smart Stack or iPhone Lock Screen.
struct DismissSplitsLiveActivityIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Dismiss Splits Live Activity"
    static var description = IntentDescription("Closes the paused stopwatch card on Lock Screen and Apple Watch.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        await LiveActivityUpdater.dismissAllAsync()
        return .result()
    }
}

#if !WIDGET_EXTENSION
struct SplitsFocusFilter: SetFocusFilterIntent {
    static var title: LocalizedStringResource = "Auto-Start Stopwatch in Focus"
    static var description: IntentDescription? = IntentDescription("Automatically starts the Splits stopwatch whenever this iOS Focus mode turns on.")

    @Parameter(title: "Start Stopwatch Automatically", default: true)
    var autoStart: Bool

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "Splits Stopwatch",
            subtitle: autoStart ? "Auto-starts when Focus turns on" : "Manual start"
        )
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        if autoStart {
            Store.shared.reloadFromDiskIfChanged()
            Store.shared.start()
            await flushIntentEffects()
        }
        return .result()
    }
}

struct SplitsShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSplitsIntent(),
            phrases: [
                "Start \(.applicationName)",
                "Start focus in \(.applicationName)"
            ],
            shortTitle: "Start Stopwatch",
            systemImageName: "stopwatch.fill"
        )
        AppShortcut(
            intent: StopSplitsIntent(),
            phrases: [
                "Stop \(.applicationName)",
                "Pause \(.applicationName)"
            ],
            shortTitle: "Stop Stopwatch",
            systemImageName: "pause.circle.fill"
        )
        AppShortcut(
            intent: LapSplitsIntent(),
            phrases: [
                "New lap in \(.applicationName)"
            ],
            shortTitle: "New Lap",
            systemImageName: "flag.checkered"
        )
    }
}
#endif
#endif
