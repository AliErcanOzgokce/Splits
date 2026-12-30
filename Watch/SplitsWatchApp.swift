#if os(watchOS)
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct SplitsWatchApp: App {
    @StateObject private var watchStore = WatchStore.shared

    var body: some Scene {
        WindowGroup {
            TabView {
                WatchStopwatchPage()
                WatchActivityPage()
            }
            .tabViewStyle(.verticalPage)
            .environmentObject(watchStore)
        }
    }
}

final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchStore()
    private static let appGroupID = "group.com.aliercan.splits"

    @Published private(set) var log: WorkLog
    private var syncMeta: SyncMeta
    private let file: URL
    private let runningFile: URL
    private let metaFile: URL

    private static func storageFolder() -> URL {
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return groupURL.appendingPathComponent("Splits", isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Splits", isDirectory: true)
    }

    private override init() {
        let dir = Self.storageFolder()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        file = dir.appendingPathComponent("days.json")
        runningFile = dir.appendingPathComponent("running.json")
        metaFile = dir.appendingPathComponent("sync-meta.json")
        let idFile = dir.appendingPathComponent("device-id.txt")

        let deviceID: String = {
            if let existing = try? String(contentsOf: idFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               !existing.isEmpty {
                return existing
            }
            let fresh = "watch-\(UUID().uuidString.prefix(8))"
            try? fresh.write(to: idFile, atomically: true, encoding: .utf8)
            return fresh
        }()

        var days: [String: [Lap]] = [:]
        if let data = try? Data(contentsOf: file), let decoded = WorkLog.decode(data) {
            days = decoded.days
        }
        let now = Date()
        var initial = WorkLog(days: days)
        if let runData = try? Data(contentsOf: runningFile), let state = WorkLog.decodeRunning(runData) {
            initial.restore(running: state, at: now)
        }
        if let metaData = try? Data(contentsOf: metaFile), let loadedMeta = WorkLog.decodeSyncMeta(metaData) {
            syncMeta = loadedMeta
        } else {
            syncMeta = SyncMeta(deviceID: deviceID, actionTimestamp: days.isEmpty ? .distantPast : now, destructiveDayKey: nil)
        }
        log = initial
        super.init()

        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    var todayKey: String { log.key(Date()) }
    var canLap: Bool { log.canLap(on: todayKey) }

    func startStop() {
        let now = Date()
        if log.isRunning {
            log.stop(at: now)
            WKInterfaceDevice.current().play(.stop)
        } else {
            log.start(at: now)
            WKInterfaceDevice.current().play(.start)
        }
        recordAndPush(at: now)
    }

    func lap() {
        let now = Date()
        guard log.canLap(on: log.key(now)) else { return }
        log.lap(at: now)
        WKInterfaceDevice.current().play(.click)
        recordAndPush(at: now)
    }

    private func recordAndPush(at now: Date) {
        let monotonic = max(now, syncMeta.actionTimestamp.addingTimeInterval(0.001))
        syncMeta = SyncMeta(
            deviceID: syncMeta.deviceID,
            sequence: syncMeta.sequence + 1,
            actionTimestamp: monotonic,
            destructiveDayKey: nil
        )
        persistLocal()
        pushEnvelope(at: now)
    }

    private func persistLocal() {
        try? WorkLog.encode(log.days).write(to: file, options: .atomic)
        try? WorkLog.encodeSyncMeta(syncMeta).write(to: metaFile, options: .atomic)
        if let run = log.runningState, let data = try? WorkLog.encodeRunning(run) {
            try? data.write(to: runningFile, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: runningFile)
        }
    }

    private func pushEnvelope(at now: Date) {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return }
        var snapshot = log
        if snapshot.isRunning { snapshot.fold(at: now) }
        let envelope = SyncEnvelope(meta: syncMeta, senderNow: now, running: snapshot.runningState, days: snapshot.days)
        guard let data = try? WorkLog.encodeEnvelope(envelope) else { return }
        let payload: [String: Any] = ["envelope": data]
        try? WCSession.default.updateApplicationContext(payload)
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            DispatchQueue.main.async { self.pushEnvelope(at: Date()) }
        }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        applyRemote(message)
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        applyRemote(applicationContext)
    }

    private func applyRemote(_ payload: [String: Any]) {
        guard let data = payload["envelope"] as? Data,
              let envelope = WorkLog.decodeEnvelope(data) else { return }
        DispatchQueue.main.async {
            let now = Date()
            let result = WorkLog.merge(local: self.log, localMeta: self.syncMeta, remote: envelope, localNow: now)
            guard result.changed else { return }
            self.log = result.log
            self.syncMeta = result.meta
            self.persistLocal()
            if result.localHadExtraHistory {
                self.pushEnvelope(at: now)
            }
        }
    }
}

private enum WatchPalette {
    static let pillBg = Color(red: 0.184, green: 0.184, blue: 0.184)
    static let startBg = Color(red: 0.055, green: 0.227, blue: 0.125)
    static let startFg = Color(red: 0.224, green: 0.827, blue: 0.325)
    static let stopBg = Color(red: 0.255, green: 0.090, blue: 0.100)
    static let stopFg = Color(red: 1.000, green: 0.380, blue: 0.350)
    static let levels: [Color] = [
        Color(red: 0.165, green: 0.165, blue: 0.165),
        Color(red: 0.055, green: 0.267, blue: 0.161),
        Color(red: 0.000, green: 0.427, blue: 0.196),
        Color(red: 0.149, green: 0.651, blue: 0.255),
        Color(red: 0.224, green: 0.827, blue: 0.325)
    ]
}

/// Page 1: Apple Watch Clock-grade Stopwatch with dual Total + Lap display, tactile buttons, and fastest/slowest lap splits.
struct WatchStopwatchPage: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        let now = Date()
        let rawLaps = (store.log.days[store.todayKey] ?? []).map(\.seconds)
        let visibleLaps = store.log.visibleLaps(on: store.todayKey, at: now)
        let marks = extremes(rawLaps)

        ScrollView {
            VStack(spacing: 8) {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !store.log.isRunning)) { context in
                    let sep = Locale.current.decimalSeparator ?? "."
                    let liveLaps = store.log.laps(on: store.log.key(context.date), at: context.date)
                    let total = liveLaps.reduce(0, +)
                    let currentSplit = store.log.isRunning
                        ? (liveLaps.last ?? 0)
                        : (store.canLap ? (visibleLaps.last ?? 0) : 0)
                    let lapNum = store.log.isRunning
                        ? max(1, liveLaps.count)
                        : (store.canLap ? max(1, visibleLaps.count) : visibleLaps.count + 1)

                    VStack(spacing: 2) {
                        Text(WorkLog.clock(total, separator: sep))
                            .font(.system(size: 34, weight: .light))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)

                        HStack(spacing: 5) {
                            Text("Lap \(lapNum)")
                                .foregroundStyle(.secondary)
                            Text(WorkLog.clock(currentSplit, separator: sep))
                                .foregroundStyle(store.log.isRunning ? WatchPalette.startFg : .secondary)
                        }
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                    }
                }
                .padding(.top, 2)

                // Wrist Clock-style dual action pills
                HStack(spacing: 8) {
                    Button {
                        store.lap()
                    } label: {
                        Text("Lap")
                            .font(.system(size: 14, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(WatchPalette.pillBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!store.canLap)
                    .opacity(store.canLap ? 1 : 0.4)

                    Button {
                        store.startStop()
                    } label: {
                        Text(store.log.isRunning ? "Stop" : "Start")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(store.log.isRunning ? WatchPalette.stopFg : WatchPalette.startFg)
                            .frame(maxWidth: .infinity)
                            .frame(height: 36)
                            .background(store.log.isRunning ? WatchPalette.stopBg : WatchPalette.startBg, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Scrollable completed laps list (shortest green, longest red, just like Apple Watch Stopwatch)
                if !visibleLaps.isEmpty {
                    let sep = Locale.current.decimalSeparator ?? "."
                    VStack(spacing: 4) {
                        ForEach(Array(visibleLaps.indices.reversed()), id: \.self) { idx in
                            if !(store.log.isRunning && idx == visibleLaps.count - 1) {
                                HStack {
                                    Text("L\(idx + 1)")
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text(WorkLog.clock(visibleLaps[idx], separator: sep))
                                        .foregroundStyle(lapColor(idx, marks))
                                }
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func extremes(_ rawLaps: [Double]) -> (shortest: Int, longest: Int)? {
        let finished = Array(rawLaps.dropLast())
        guard finished.count >= 2,
              let low = finished.min(), let high = finished.max(), low < high,
              let s = finished.firstIndex(of: low),
              let l = finished.firstIndex(of: high) else { return nil }
        return (s, l)
    }

    private func lapColor(_ index: Int, _ marks: (shortest: Int, longest: Int)?) -> Color {
        guard let marks = marks else { return .primary }
        if index == marks.shortest { return WatchPalette.startFg }
        if index == marks.longest { return WatchPalette.stopFg }
        return .primary
    }
}

/// Page 2 (Digital Crown down): 10-Week Wrist GitHub Heatmap + Weekly Streak Badge + Today's Total.
struct WatchActivityPage: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        let now = Date()
        let streak = store.log.weekStreak(at: now)
        let todaySecs = store.log.total(on: store.todayKey, at: now)
        let grid = makeGrid(weeks: 10, now: now)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(WorkLog.words(todaySecs))
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                if streak > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill")
                        Text("\(streak)w")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WatchPalette.startFg)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(WatchPalette.levels[1], in: Capsule())
                }
            }

            HStack(spacing: 3) {
                ForEach(0..<10, id: \.self) { w in
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { d in
                            if let secs = grid[w][d] {
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(WatchPalette.levels[WorkLog.level(secs)])
                                    .frame(maxWidth: .infinity)
                                    .aspectRatio(1, contentMode: .fit)
                            } else {
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .aspectRatio(1, contentMode: .fit)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 6)
    }

    private func makeGrid(weeks: Int, now: Date) -> [[Double?]] {
        let weekday = store.log.calendar.component(.weekday, from: now) - 1
        let first = -weekday - (weeks - 1) * 7
        return (0..<weeks).map { w in
            (0..<7).map { d in
                let offset = first + w * 7 + d
                guard offset <= 0 else { return nil }
                let date = store.log.day(offset, from: now)
                return store.log.total(on: store.log.key(date), at: now)
            }
        }
    }
}
#endif
