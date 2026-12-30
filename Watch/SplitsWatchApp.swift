#if os(watchOS)
import SwiftUI
import WatchConnectivity
import WatchKit

@main
struct SplitsWatchApp: App {
    @StateObject private var watchStore = WatchStore.shared

    var body: some Scene {
        WindowGroup {
            WatchStopwatchView()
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
        syncMeta = SyncMeta(deviceID: syncMeta.deviceID, actionTimestamp: monotonic, destructiveDayKey: nil)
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

struct WatchStopwatchView: View {
    @EnvironmentObject private var store: WatchStore

    private let levels: [Color] = [
        Color(red: 0.165, green: 0.165, blue: 0.165),
        Color(red: 0.055, green: 0.267, blue: 0.161),
        Color(red: 0.000, green: 0.427, blue: 0.196),
        Color(red: 0.149, green: 0.651, blue: 0.255),
        Color(red: 0.224, green: 0.827, blue: 0.325)
    ]

    var body: some View {
        let now = Date()
        let streak = store.log.weekStreak(at: now)

        VStack(spacing: 10) {
            HStack(spacing: 6) {
                HStack(spacing: 3) {
                    ForEach(0..<7, id: \.self) { dayOffset in
                        let secs = weekDaySeconds(offset: dayOffset, now: now)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(levels[WorkLog.level(secs)])
                            .frame(width: 10, height: 10)
                    }
                }
                Spacer()
                if streak > 0 {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill")
                        Text("\(streak)w")
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(levels[4])
                }
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 0)

            TimelineView(.animation(minimumInterval: 1.0 / 15.0, paused: !store.log.isRunning)) { context in
                let laps = store.log.laps(on: store.log.key(context.date), at: context.date)
                let total = laps.reduce(0, +)
                let currentLap = laps.last ?? 0
                VStack(spacing: 2) {
                    Text(WorkLog.clock(total, separator: Locale.current.decimalSeparator ?? "."))
                        .font(.system(size: 32, weight: .thin))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if !laps.isEmpty {
                        Text("Lap \(laps.count)  ·  \(WorkLog.clock(currentLap, separator: Locale.current.decimalSeparator ?? "."))")
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button("Lap") { store.lap() }
                    .disabled(!store.canLap)
                    .tint(.gray.opacity(0.35))

                Button(store.log.isRunning ? "Stop" : "Start") { store.startStop() }
                    .tint(store.log.isRunning ? .red : levels[3])
            }
            .font(.system(size: 14, weight: .medium))
        }
        .padding(.vertical, 4)
    }

    private func weekDaySeconds(offset: Int, now: Date) -> Double {
        let sunday = 1 - store.log.calendar.component(.weekday, from: now)
        let targetDate = store.log.day(sunday + offset, from: now)
        if targetDate > store.log.day(0, from: now) { return 0 }
        return store.log.total(on: store.log.key(targetDate), at: now)
    }
}
#endif
