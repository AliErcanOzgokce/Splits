#if os(iOS)
import Foundation
import WidgetKit
import ActivityKit
import WatchConnectivity

enum SplitsIOSBridge {
    private static var didBootstrap = false

    static func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true

        WatchSyncCoordinator.shared.activate()

        Store.shared.onMutation = { log, todayKey in
            LiveActivityCoordinator.shared.sync(log: log, todayKey: todayKey)
            WidgetCenter.shared.reloadAllTimelines()
        }

        Store.shared.onBroadcastToWatch = { envelope in
            WatchSyncCoordinator.shared.pushEnvelope(envelope)
        }

        LiveActivityCoordinator.shared.sync(log: Store.shared.log, todayKey: Store.shared.todayKey)
    }
}

final class LiveActivityCoordinator {
    static let shared = LiveActivityCoordinator()
    private init() {}

    func sync(log: WorkLog, todayKey: String) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let now = Date()
        let state = makeState(log: log, todayKey: todayKey, now: now)

        if log.isRunning {
            let content = ActivityContent(state: state, staleDate: nil)
            if let existing = Activity<SplitsActivityAttributes>.activities.first {
                Task { await existing.update(content) }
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
            // Keep paused stopwatch controls on Apple Watch & Lock Screen so the user can press
            // Lap or Start (Resume) right from their wrist! Only auto-end if today was reset to zero.
            if log.hasRecordedWork(on: todayKey, at: now) {
                let pausedContent = ActivityContent(state: state, staleDate: now.addingTimeInterval(2 * 3600))
                Task {
                    for activity in activities {
                        await activity.update(pausedContent)
                    }
                }
            } else {
                dismissAll()
            }
        }
    }

    func dismissAll() {
        let activities = Activity<SplitsActivityAttributes>.activities
        guard !activities.isEmpty else { return }
        let now = Date()
        let finalState = makeState(log: Store.shared.log, todayKey: Store.shared.todayKey, now: now)
        let content = ActivityContent(state: finalState, staleDate: nil)
        Task {
            for activity in activities {
                await activity.end(content, dismissalPolicy: .immediate)
            }
        }
    }

    private func makeState(log: WorkLog, todayKey: String, now: Date) -> SplitsActivityAttributes.ContentState {
        let allLaps = log.laps(on: todayKey, at: now)
        let visible = log.visibleLaps(on: todayKey, at: now)
        let todayTotal = allLaps.reduce(0, +)
        let canLapPaused = log.canLap(on: todayKey)

        // When paused AFTER banking a lap (`allLaps.last == 0`), show the newly ready lap at 00:00 or last split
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

        // Collect up to 2 most recent completed laps (excluding the currently open/unbanked lap)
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

final class WatchSyncCoordinator: NSObject, WCSessionDelegate {
    static let shared = WatchSyncCoordinator()
    private override init() { super.init() }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func pushEnvelope(_ envelope: SyncEnvelope) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        guard let data = try? WorkLog.encodeEnvelope(envelope) else { return }
        let payload: [String: Any] = ["envelope": data]
        try? WCSession.default.updateApplicationContext(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            DispatchQueue.main.async {
                self.pushEnvelope(Store.shared.makeEnvelope(at: Date()))
            }
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        handleIncoming(message)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        handleIncoming(applicationContext)
    }

    private func handleIncoming(_ payload: [String: Any]) {
        guard let data = payload["envelope"] as? Data,
              let envelope = WorkLog.decodeEnvelope(data) else { return }
        DispatchQueue.main.async {
            let hadExtraLocal = Store.shared.applyRemoteEnvelope(envelope, source: .watch)
            if hadExtraLocal {
                self.pushEnvelope(Store.shared.makeEnvelope(at: Date()))
            }
        }
    }
}
#endif
