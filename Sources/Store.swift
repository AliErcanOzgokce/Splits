import Foundation
import Combine
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

enum Mode: String { case stopwatch, activity }

/// Holds the log for the UI, keeps it on disk, and synchronizes live state across Mac, iPhone, and Apple Watch.
final class Store: ObservableObject {
    static let shared = Store()
    static let appGroupID = "group.com.aliercan.splits"
    /// On iOS, uninterrupted runs longer than 3.5 hours ask whether to keep all or trim on Stop.
    static let iosLongStretchLimit: TimeInterval = 3.5 * 3600

    @Published private(set) var log: WorkLog
    @Published private(set) var todayKey: String
    /// The day picked in Activity; nil lists every day.
    @Published private(set) var selectedKey: String?
    @Published var mode: Mode
    @Published var confirmsReset = false
    /// The absence (or 3.5h+ forgotten stretch on iOS) the user is being asked about.
    @Published private(set) var question: Span?

    /// Hook used by iOS extensions (Live Activity, Widgets, Watch sync).
    /// Second parameter is `true` when the change should also be pushed to Apple Watch.
    var onMutation: ((WorkLog, String) -> Void)?
    var onBroadcastToWatch: ((SyncEnvelope) -> Void)?

    private let folder: URL
    private let file: URL
    private let runningFile: URL
    private let metaFile: URL
    private(set) var syncMeta: SyncMeta
    private var timer: Timer?
    private var tracker = AwayTracker(now: Date())
    private var lastDiskModDate: Date?

    static func storageFolder() -> URL {
        #if os(iOS) || os(watchOS)
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) {
            return groupURL.appendingPathComponent("Splits", isDirectory: true)
        }
        #endif
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("Splits", isDirectory: true)
    }

    private init() {
        let dir = Self.storageFolder()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        folder = dir
        file = dir.appendingPathComponent("days.json")
        runningFile = dir.appendingPathComponent("running.json")
        metaFile = dir.appendingPathComponent("sync-meta.json")
        let idFile = dir.appendingPathComponent("device-id.txt")

        let deviceID: String = {
            if let existing = try? String(contentsOf: idFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
               !existing.isEmpty {
                return existing
            }
            #if os(macOS)
            let prefix = "mac"
            #else
            let prefix = "ios"
            #endif
            let fresh = "\(prefix)-\(UUID().uuidString.prefix(8))"
            try? fresh.write(to: idFile, atomically: true, encoding: .utf8)
            return fresh
        }()

        var days: [String: [Lap]] = [:]
        if let data = try? Data(contentsOf: file) {
            if let decoded = WorkLog.decode(data) {
                days = decoded.days
                if decoded.isOldFormat {
                    try? FileManager.default.copyItem(
                        at: file, to: dir.appendingPathComponent("days-v1-backup.json"))
                }
            } else {
                let stamp = Int(Date().timeIntervalSince1970)
                try? FileManager.default.moveItem(
                    at: file, to: dir.appendingPathComponent("days-unreadable-\(stamp).json"))
            }
        }

        let now = Date()
        var initial = WorkLog(days: days)
        if let runData = try? Data(contentsOf: runningFile),
           let running = WorkLog.decodeRunning(runData) {
            initial.restore(running: running, at: now)
        }

        if let metaData = try? Data(contentsOf: metaFile),
           let loadedMeta = WorkLog.decodeSyncMeta(metaData) {
            syncMeta = loadedMeta
        } else {
            let seedDate = days.isEmpty ? Date.distantPast : now.addingTimeInterval(-60)
            syncMeta = SyncMeta(deviceID: deviceID, actionTimestamp: seedDate, destructiveDayKey: nil)
        }

        log = initial
        todayKey = initial.key(now)
        if initial.isRunning {
            mode = .stopwatch
        } else {
            mode = days.isEmpty ? .stopwatch : .activity
        }

        if initial.isRunning {
            save(notifyExtensions: false)
        }
        lastDiskModDate = modificationDate(of: file)

        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        #if !WIDGET_EXTENSION
        setupPeerSync(deviceID: deviceID)
        #endif
    }

    #if !WIDGET_EXTENSION
    private func setupPeerSync(deviceID: String) {
        PeerSyncEngine.shared.currentEnvelopeProvider = { [weak self] in
            self?.makeEnvelope(at: Date())
        }
        PeerSyncEngine.shared.onEnvelopeReceived = { [weak self] envelope, reply in
            guard let self = self else { return }
            let needsReply = self.applyRemoteEnvelope(envelope, source: .bonjour)
            if needsReply {
                reply(self.makeEnvelope(at: Date()))
            }
        }
        PeerSyncEngine.shared.start(deviceID: deviceID)
    }
    #endif

    var hasTimeToday: Bool { log.hasRecordedWork(on: todayKey, at: Date()) }

    func select(_ key: String?) { selectedKey = key == selectedKey ? nil : key }

    func startStop() {
        if log.isRunning {
            stop()
        } else {
            start()
        }
    }

    func start() {
        guard !log.isRunning else { return }
        let now = Date()
        log.start(at: now)
        tracker = AwayTracker(now: now)
        mode = .stopwatch
        refreshToday(now)
        recordLocalAction(at: now, destructiveDayKey: nil)
        haptic(.start)
        save()
        broadcastEverywhere(at: now)
        #if os(macOS) && !WIDGET_EXTENSION
        MacFocusBridge.syncFocus(isRunning: true)
        #endif
    }

    func stop() {
        guard log.isRunning else { return }
        let now = Date()
        #if os(macOS)
        checkAway(now)
        log.stop(at: now)
        #else
        let stretchStart = log.uninterruptedSince ?? log.runningSince
        log.stop(at: now)
        if let start = stretchStart, now.timeIntervalSince(start) >= Self.iosLongStretchLimit {
            question = Span(start: start, end: now)
        }
        #endif
        refreshToday(now)
        recordLocalAction(at: now, destructiveDayKey: nil)
        haptic(.stop)
        save()
        broadcastEverywhere(at: now)
        #if os(macOS) && !WIDGET_EXTENSION
        MacFocusBridge.syncFocus(isRunning: false)
        #endif
    }

    func lap() {
        let now = Date()
        guard log.canLap(on: log.key(now)) else { return }
        #if os(macOS)
        if log.isRunning { checkAway(now) }
        #endif
        log.lap(at: now)
        refreshToday(now)
        recordLocalAction(at: now, destructiveDayKey: nil)
        haptic(.lap)
        save()
        broadcastEverywhere(at: now)
    }

    func resetToday() {
        let now = Date()
        let day = todayKey
        log.reset(day)
        recordLocalAction(at: now, destructiveDayKey: day)
        haptic(.stop)
        save()
        broadcastEverywhere(at: now)
    }

    func deleteLap(_ index: Int, on dayKey: String) {
        let isToday = dayKey == todayKey
        if isToday && log.isRunning && index == (log.days[dayKey] ?? []).count - 1 { return }
        let now = Date()
        log.deleteLap(index, on: dayKey, isToday: isToday)
        recordLocalAction(at: now, destructiveDayKey: dayKey)
        save()
        broadcastEverywhere(at: now)
    }

    /// Local quit flush on macOS (`Cmd-Q`): saves elapsed work cleanly without sending a remote Stop
    /// that would kill an active session continuing on iPhone or Apple Watch.
    func stopForQuit() {
        log.stop(at: Date())
        save(notifyExtensions: false)
    }

    func handleForeground() {
        reloadFromDiskIfChanged()
        #if !WIDGET_EXTENSION
        PeerSyncEngine.shared.restart()
        #endif
        let now = Date()
        if log.isRunning {
            log.fold(at: now)
            save()
        } else {
            refreshToday(now)
        }
        broadcastEverywhere(at: now)
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme == "splits" else { return }
        switch url.host {
        case "start":
            mode = .stopwatch
            start()
        case "stop":
            mode = .stopwatch
            stop()
        case "lap":
            mode = .stopwatch
            lap()
        case "activity":
            mode = .activity
        default:
            mode = .stopwatch
        }
    }

    func reloadFromDiskIfChanged() {
        let diskMod = modificationDate(of: file)
        let runningExists = FileManager.default.fileExists(atPath: runningFile.path)
        let stateMismatch = runningExists != log.isRunning
        guard diskMod != lastDiskModDate || stateMismatch else { return }

        let now = Date()
        var days = log.days
        if let data = try? Data(contentsOf: file), let decoded = WorkLog.decode(data) {
            days = decoded.days
        }
        var updated = WorkLog(days: days)
        if let runData = try? Data(contentsOf: runningFile),
           let running = WorkLog.decodeRunning(runData) {
            updated.restore(running: running, at: now)
        }
        if let metaData = try? Data(contentsOf: metaFile),
           let diskMeta = WorkLog.decodeSyncMeta(metaData) {
            syncMeta = diskMeta
        }
        log = updated
        refreshToday(now)
        lastDiskModDate = diskMod
    }

    enum SyncSource { case bonjour, watch }

    func makeEnvelope(at now: Date) -> SyncEnvelope {
        var snapshot = log
        if snapshot.isRunning {
            snapshot.fold(at: now)
        }
        return SyncEnvelope(
            meta: syncMeta,
            senderNow: now,
            running: snapshot.runningState,
            days: snapshot.days
        )
    }

    /// Applies an incoming snapshot from Mac, iPhone, or Apple Watch and relays across transports.
    /// Returns `true` when the sender lacks our newer state or extra local history and should receive a reply.
    @discardableResult
    func applyRemoteEnvelope(_ envelope: SyncEnvelope, source: SyncSource) -> Bool {
        let now = Date()
        let wasRunning = log.isRunning
        let localWasNewer = (syncMeta.sequence > envelope.meta.sequence) ||
            (syncMeta.sequence == envelope.meta.sequence && syncMeta.actionTimestamp > envelope.meta.actionTimestamp.addingTimeInterval(0.05))
        let result = WorkLog.merge(local: log, localMeta: syncMeta, remote: envelope, localNow: now)
        guard result.changed else {
            return result.localHadExtraHistory || localWasNewer
        }

        log = result.log
        syncMeta = result.meta
        refreshToday(now)

        if !wasRunning && log.isRunning {
            mode = .stopwatch
            tracker = AwayTracker(now: now)
        }
        save()

        // Bridge between Watch (Bluetooth) and Mac (Bonjour Wi-Fi) via iPhone!
        let relayed = makeEnvelope(at: now)
        switch source {
        case .bonjour:
            onBroadcastToWatch?(relayed)
        case .watch:
            PeerSyncEngine.shared.broadcast(relayed)
        }

        #if os(macOS) && !WIDGET_EXTENSION
        if wasRunning != log.isRunning {
            MacFocusBridge.syncFocus(isRunning: log.isRunning)
        }
        #endif

        return result.localHadExtraHistory || localWasNewer
    }

    private func recordLocalAction(at now: Date, destructiveDayKey: String?) {
        let monotonic = max(now, syncMeta.actionTimestamp.addingTimeInterval(0.001))
        syncMeta = SyncMeta(
            deviceID: syncMeta.deviceID,
            sequence: syncMeta.sequence + 1,
            actionTimestamp: monotonic,
            destructiveDayKey: destructiveDayKey
        )
    }

    private func broadcastEverywhere(at now: Date) {
        let envelope = makeEnvelope(at: now)
        PeerSyncEngine.shared.broadcast(envelope)
        onBroadcastToWatch?(envelope)
    }

    private func tick() {
        let now = Date()
        if log.isRunning {
            #if os(macOS)
            checkAway(now)
            #endif
            log.fold(at: now)
            save(notifyExtensions: false)
        }
        refreshToday(now)
    }

    func answer(count: Bool, trimEnd: Date? = nil) {
        guard let away = question else { return }
        question = nil
        if !count {
            let cutStart = trimEnd ?? away.start
            if cutStart < away.end {
                let now = Date()
                let affectedDay = log.key(cutStart)
                log.removeAway(Span(start: cutStart, end: away.end), at: now)
                recordLocalAction(at: now, destructiveDayKey: affectedDay)
                save()
                broadcastEverywhere(at: now)
            }
        }
        #if os(macOS)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.askNext() }
        #endif
    }

    #if os(macOS)
    private func checkAway(_ now: Date) {
        guard let anyInput = CGEventType(rawValue: ~0) else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
        tracker.update(at: now, idle: idle)
        if let asked = question, let next = tracker.absences.first,
           next.start.timeIntervalSince(asked.end) < 60 {
            question?.end = next.end
            tracker.absences.removeFirst()
        }
        askNext()
    }

    private func askNext() {
        guard question == nil, !tracker.absences.isEmpty else { return }
        question = tracker.absences.removeFirst()
        NSApplication.shared.requestUserAttention(.informationalRequest)
    }
    #endif

    private func refreshToday(_ now: Date) {
        let key = log.key(now)
        if key != todayKey { todayKey = key }
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }

    private func save(notifyExtensions: Bool = true) {
        do {
            try WorkLog.encode(log.days).write(to: file, options: .atomic)
            try WorkLog.encodeSyncMeta(syncMeta).write(to: metaFile, options: .atomic)
            if let state = log.runningState {
                try WorkLog.encodeRunning(state).write(to: runningFile, options: .atomic)
            } else if FileManager.default.fileExists(atPath: runningFile.path) {
                try? FileManager.default.removeItem(at: runningFile)
            }
            lastDiskModDate = modificationDate(of: file)
        } catch {
            NSLog("Splits: could not save: \(error)")
        }
        if notifyExtensions {
            onMutation?(log, todayKey)
        }
    }

    private enum HapticKind { case start, stop, lap }

    private func haptic(_ kind: HapticKind) {
        #if os(iOS)
        switch kind {
        case .start:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .stop:
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
        case .lap:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        #endif
    }
}
