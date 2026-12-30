import Foundation

/// A stretch of uninterrupted work.
struct Span: Codable, Equatable {
    var start: Date
    var end: Date
}

/// `spans` says when the lap was worked. It is empty for laps recorded without times.
struct Lap: Codable, Equatable {
    var seconds: Double = 0
    var spans: [Span] = []

    var isEmptyPlaceholder: Bool { seconds == 0 && spans.isEmpty }

    /// Spans for reading: pauses shorter than a minute are closed.
    var readableSpans: [Span] {
        var result: [Span] = []
        for span in spans {
            if let last = result.last, span.start.timeIntervalSince(last.end) < 60 {
                result[result.count - 1].end = span.end
            } else {
                result.append(span)
            }
        }
        return result
    }

    fileprivate mutating func add(from: Date, to: Date) {
        guard to > from else { return }
        seconds += to.timeIntervalSince(from)
        if let last = spans.last, abs(from.timeIntervalSince(last.end)) < 0.001 {
            spans[spans.count - 1].end = to
        } else {
            spans.append(Span(start: from, end: to))
        }
    }
}

/// Persisted runtime state so iOS suspension, app relaunch, Live Activities and Watch stay in sync.
struct RunningState: Codable, Equatable {
    var runningSince: Date
    var uninterruptedSince: Date
}

/// Metadata tracking the latest user action for conflict-free multi-device sync (Mac + iPhone + Watch).
struct SyncMeta: Codable, Equatable {
    var deviceID: String
    /// Lamport logical clock incremented on every explicit user action — immune to device clock skew!
    var sequence: Int = 0
    var actionTimestamp: Date
    /// Set only when the latest action was a deletion/reset/trim on a specific day so deletions propagate cleanly.
    var destructiveDayKey: String?

    init(deviceID: String, sequence: Int = 0, actionTimestamp: Date, destructiveDayKey: String?) {
        self.deviceID = deviceID
        self.sequence = sequence
        self.actionTimestamp = actionTimestamp
        self.destructiveDayKey = destructiveDayKey
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        sequence = try c.decodeIfPresent(Int.self, forKey: .sequence) ?? 0
        actionTimestamp = try c.decode(Date.self, forKey: .actionTimestamp)
        destructiveDayKey = try c.decodeIfPresent(String.self, forKey: .destructiveDayKey)
    }
}

/// Wire payload exchanged over Bonjour (`_splits._tcp`) and `WatchConnectivity`.
struct SyncEnvelope: Codable, Equatable {
    var meta: SyncMeta
    var senderNow: Date
    var running: RunningState?
    var days: [String: [Lap]]
}

struct SyncMergeResult {
    var log: WorkLog
    var meta: SyncMeta
    var changed: Bool
    var localHadExtraHistory: Bool
}

/// Notices long absences while the stopwatch runs, asleep or simply untouched.
struct AwayTracker {
    static let limit: TimeInterval = 30 * 60
    private(set) var lastSeen: Date
    var absences: [Span] = []

    init(now: Date) { lastSeen = now }

    /// `idle` is the time since the last key press, click or pointer move.
    mutating func update(at now: Date, idle: TimeInterval) {
        guard idle < 10 else { return }
        let active = now.addingTimeInterval(-idle)
        guard active > lastSeen else { return }
        if active.timeIntervalSince(lastSeen) >= Self.limit {
            // A Mac that stirs in its sleep would otherwise ask twice about one absence.
            if let last = absences.last, lastSeen.timeIntervalSince(last.end) < 60 {
                absences[absences.count - 1].end = active
            } else {
                absences.append(Span(start: lastSeen, end: active))
            }
        }
        lastSeen = active
    }
}

/// All stopwatch rules, free of UI so they can be tested on their own.
/// `days` maps "yyyy-MM-dd" to that day's laps, oldest first.
/// The last lap of the current day is the open one.
struct WorkLog {
    var days: [String: [Lap]] = [:]
    private(set) var runningSince: Date?
    /// When the current uninterrupted stretch began (last Start or Lap).
    private(set) var uninterruptedSince: Date?
    let calendar: Calendar

    init(days: [String: [Lap]] = [:], timeZone: TimeZone = .current) {
        self.days = days
        var c = Calendar(identifier: .gregorian)
        c.timeZone = timeZone
        c.firstWeekday = 1
        calendar = c
    }

    var isRunning: Bool { runningSince != nil }

    var runningState: RunningState? {
        guard let runningSince = runningSince else { return nil }
        return RunningState(runningSince: runningSince, uninterruptedSince: uninterruptedSince ?? runningSince)
    }

    func key(_ date: Date) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func day(_ offset: Int, from date: Date) -> Date {
        let start = calendar.startOfDay(for: date)
        return calendar.date(byAdding: .day, value: offset, to: start) ?? start
    }

    /// Lap lengths of a day, with the open lap brought up to `now` (even across midnight before `fold`).
    func laps(on dayKey: String, at now: Date) -> [Double] {
        guard let start = runningSince else {
            return (days[dayKey] ?? []).map(\.seconds)
        }
        if now >= day(1, from: start) {
            var copy = self
            copy.fold(at: now)
            return (copy.days[dayKey] ?? []).map(\.seconds)
        }
        var laps = (days[dayKey] ?? []).map(\.seconds)
        if key(start) == dayKey {
            if let last = laps.indices.last {
                laps[last] = max(0, laps[last] + now.timeIntervalSince(start))
            } else {
                laps = [max(0, now.timeIntervalSince(start))]
            }
        }
        return laps
    }

    /// Laps shown in the Stopwatch table: hides a trailing 0-second placeholder while stopped.
    func visibleLaps(on dayKey: String, at now: Date) -> [Double] {
        var values = laps(on: dayKey, at: now)
        if !isRunning, let rawLast = days[dayKey]?.last, rawLast.isEmptyPlaceholder, !values.isEmpty {
            values.removeLast()
        }
        return values
    }

    /// True while running, or while stopped with an unbanked open lap on `dayKey`.
    func canLap(on dayKey: String) -> Bool {
        if isRunning { return true }
        guard let last = days[dayKey]?.last else { return false }
        return last.seconds > 0
    }

    func hasRecordedWork(on dayKey: String, at now: Date) -> Bool {
        total(on: dayKey, at: now) > 0 || (days[dayKey] ?? []).contains { $0.seconds > 0 }
    }

    func total(on dayKey: String, at now: Date) -> Double {
        laps(on: dayKey, at: now).reduce(0, +)
    }

    mutating func start(at now: Date) {
        guard runningSince == nil else { return }
        openLap(on: key(now))
        runningSince = now
        uninterruptedSince = now
    }

    /// Restores an in-flight stopwatch run from disk (for iOS background / reboot recovery) and folds up to `now`.
    mutating func restore(running state: RunningState, at now: Date) {
        openLap(on: key(state.runningSince))
        runningSince = state.runningSince
        uninterruptedSince = state.uninterruptedSince
        if now > state.runningSince {
            fold(at: now)
        }
    }

    mutating func stop(at now: Date) {
        fold(at: now)
        runningSince = nil
        uninterruptedSince = nil
    }

    /// Closes the current lap. Works while running (starts the next lap right away)
    /// and while stopped (banks the paused lap so the next Start begins a fresh one).
    mutating func lap(at now: Date) {
        if isRunning {
            fold(at: now)
            days[key(now), default: []].append(Lap())
            uninterruptedSince = now
        } else {
            let today = key(now)
            guard let last = days[today]?.last, last.seconds > 0 else { return }
            days[today]?.append(Lap())
        }
    }

    /// Writes the elapsed time into `days`. Work that crosses midnight is
    /// divided, so each day gets exactly the time that belongs to it.
    mutating func fold(at now: Date) {
        guard var start = runningSince else { return }
        guard now >= start else { return }
        var midnight = day(1, from: start)
        while now >= midnight {
            add(from: start, to: midnight)
            start = midnight
            openLap(on: key(start))
            midnight = day(1, from: start)
        }
        add(from: start, to: now)
        runningSince = now
    }

    mutating func reset(_ dayKey: String) {
        guard !isRunning else { return }
        days[dayKey] = nil
    }

    mutating func deleteLap(_ index: Int, on dayKey: String, isToday: Bool) {
        guard var laps = days[dayKey], laps.indices.contains(index) else { return }
        let wasOpen = index == laps.count - 1
        laps.remove(at: index)
        // Remove any trailing empty placeholders if all real laps were deleted.
        if !laps.contains(where: { !$0.isEmptyPlaceholder }) {
            days[dayKey] = nil
            return
        }
        // Keep an open lap for today, so the next Start doesn't extend a finished one.
        if wasOpen && isToday && !(laps.last?.isEmptyPlaceholder ?? false) {
            laps.append(Lap())
        }
        days[dayKey] = laps.isEmpty ? nil : laps
    }

    /// Takes a stretch away from the device out of the log. The lap ends where the
    /// absence began, and work after the return goes on in a new lap.
    mutating func removeAway(_ away: Span, at now: Date) {
        fold(at: now)
        var date = calendar.startOfDay(for: away.start)
        while date <= away.end {
            let dayKey = key(date)
            if let laps = days[dayKey] {
                var kept: [Lap] = []
                for lap in laps { kept += Self.cut(lap, away) }
                days[dayKey] = kept.isEmpty ? nil : kept
            }
            date = day(1, from: date)
        }
        guard isRunning else { return }
        let today = key(now)
        // The running lap must be one that began after the return.
        let open = days[today]?.last
        if open == nil || (open?.spans.last?.end ?? now) <= away.start {
            days[today, default: []].append(Lap())
        }
    }

    private static func cut(_ lap: Lap, _ away: Span) -> [Lap] {
        guard lap.spans.contains(where: { $0.start < away.end && $0.end > away.start }) else { return [lap] }
        var before = Lap()
        var after = Lap()
        for span in lap.spans {
            before.add(from: span.start, to: min(span.end, away.start))
            after.add(from: max(span.start, away.end), to: span.end)
        }
        // Time recorded without a time of day can't have been the absence.
        let timed = lap.spans.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        before.seconds += max(0, lap.seconds - timed)
        return [before, after].filter { !$0.spans.isEmpty || $0.seconds >= 1 }
    }

    /// True if the current calendar week (Sunday–Saturday) has at least 1 second of work.
    func workedThisWeek(at now: Date) -> Bool {
        let sunday = 1 - calendar.component(.weekday, from: now)
        return (0..<7).contains { total(on: key(day(sunday + $0, from: now)), at: now) >= 1 }
    }

    /// Weeks in a row with work on at least one day. A week is one column of the
    /// graph. The current week can only add to the streak, never break it.
    func weekStreak(at now: Date) -> Int {
        let sunday = 1 - calendar.component(.weekday, from: now)
        func worked(_ week: Int) -> Bool {
            (0..<7).contains { total(on: key(day(sunday - week * 7 + $0, from: now)), at: now) >= 1 }
        }
        var streak = worked(0) ? 1 : 0
        var week = 1
        while worked(week) {
            streak += 1
            week += 1
        }
        return streak
    }

    private mutating func openLap(on dayKey: String) {
        if (days[dayKey] ?? []).isEmpty { days[dayKey] = [Lap()] }
    }

    private mutating func add(from: Date, to: Date) {
        let dayKey = key(from)
        openLap(on: dayKey)
        if let last = days[dayKey]?.indices.last { days[dayKey]?[last].add(from: from, to: to) }
    }

    /// Reads the current file format, or version 1, which held only lap lengths.
    static func decode(_ data: Data) -> (days: [String: [Lap]], isOldFormat: Bool)? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let days = try? decoder.decode([String: [Lap]].self, from: data) { return (days, false) }
        if let old = try? decoder.decode([String: [Double]].self, from: data) {
            return (old.mapValues { laps in laps.map { Lap(seconds: $0) } }, true)
        }
        return nil
    }

    static func encode(_ days: [String: [Lap]]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(days)
    }

    static func decodeRunning(_ data: Data) -> RunningState? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RunningState.self, from: data)
    }

    static func encodeRunning(_ state: RunningState) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(state)
    }

    static func decodeSyncMeta(_ data: Data) -> SyncMeta? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SyncMeta.self, from: data)
    }

    static func encodeSyncMeta(_ meta: SyncMeta) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(meta)
    }

    static func decodeEnvelope(_ data: Data) -> SyncEnvelope? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(SyncEnvelope.self, from: data)
    }

    static func encodeEnvelope(_ envelope: SyncEnvelope) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    /// Merges a peer device's snapshot (Mac, iPhone, or Apple Watch) with local state:
    /// - Latest user action (`Start`, `Lap`, `Stop`) drives the live stopwatch across all devices in lockstep.
    /// - Clock skew on live LAN/Bluetooth packets (<15s) is compensated so digits match to the hundredth of a second.
    /// - Non-overlapping offline sessions (even on the same day) are preserved chronologically.
    /// - Explicit deletions (`Delete Lap`, `Reset Today`, `Trim`) propagate without ghost resurrection.
    static func merge(local: WorkLog, localMeta: SyncMeta, remote: SyncEnvelope, localNow: Date) -> SyncMergeResult {
        let rawSkew = localNow.timeIntervalSince(remote.senderNow)
        let skew = abs(rawSkew) < 15.0 ? rawSkew : 0
        let adjustedRemoteRunning: RunningState? = remote.running.map {
            RunningState(
                runningSince: $0.runningSince.addingTimeInterval(skew),
                uninterruptedSince: $0.uninterruptedSince.addingTimeInterval(skew)
            )
        }

        let remoteAdjustedAction = remote.meta.actionTimestamp.addingTimeInterval(skew)
        let remoteIsNewer: Bool = {
            if remote.meta.sequence != localMeta.sequence {
                return remote.meta.sequence > localMeta.sequence
            }
            if abs(remoteAdjustedAction.timeIntervalSince(localMeta.actionTimestamp)) > 0.001 {
                return remoteAdjustedAction > localMeta.actionTimestamp
            }
            return remote.meta.deviceID > localMeta.deviceID
        }()
        var winningMeta = remoteIsNewer ? remote.meta : localMeta
        winningMeta.sequence = max(localMeta.sequence, remote.meta.sequence)
        let winningRunning = remoteIsNewer ? adjustedRemoteRunning : local.runningState

        var mergedDays: [String: [Lap]] = [:]
        var localHadExtraHistory = false
        let allKeys = Set(local.days.keys).union(remote.days.keys)

        for dayKey in allKeys {
            let winnerLaps = (remoteIsNewer ? remote.days[dayKey] : local.days[dayKey]) ?? []
            let loserLaps = (remoteIsNewer ? local.days[dayKey] : remote.days[dayKey]) ?? []

            if winningMeta.destructiveDayKey == dayKey {
                mergedDays[dayKey] = winnerLaps.isEmpty ? nil : winnerLaps
                continue
            }
            if loserLaps.isEmpty {
                mergedDays[dayKey] = winnerLaps.isEmpty ? nil : winnerLaps
                continue
            }
            if winnerLaps.isEmpty {
                mergedDays[dayKey] = loserLaps
                if remoteIsNewer { localHadExtraHistory = true }
                continue
            }

            // Both devices have laps on `dayKey`: start from winner and weave in any non-overlapping finished laps from loser.
            var combined = winnerLaps
            let winnerSpans = winnerLaps.flatMap(\.spans)
            var extraFinished: [Lap] = []

            for candidate in loserLaps where candidate.seconds >= 1 {
                if !candidate.spans.isEmpty {
                    let overlaps = candidate.spans.contains { cSpan in
                        winnerSpans.contains { wSpan in
                            cSpan.start < wSpan.end.addingTimeInterval(-0.05) &&
                            cSpan.end > wSpan.start.addingTimeInterval(0.05)
                        }
                    }
                    if !overlaps {
                        extraFinished.append(candidate)
                    }
                } else if winnerSpans.isEmpty {
                    let winnerTotal = winnerLaps.reduce(0) { $0 + $1.seconds }
                    let loserTotal = loserLaps.reduce(0) { $0 + $1.seconds }
                    if loserTotal > winnerTotal {
                        combined = loserLaps
                        if remoteIsNewer { localHadExtraHistory = true }
                    }
                }
            }

            if !extraFinished.isEmpty {
                if remoteIsNewer { localHadExtraHistory = true }
                let hasTrailingOpen = (winningRunning != nil && dayKey == local.key(localNow)) ||
                    (combined.last?.isEmptyPlaceholder ?? false)
                let trailingOpen: Lap? = hasTrailingOpen ? combined.removeLast() : nil
                combined.append(contentsOf: extraFinished)
                combined.sort {
                    ($0.spans.first?.start ?? .distantPast) < ($1.spans.first?.start ?? .distantPast)
                }
                if let open = trailingOpen {
                    combined.append(open)
                }
            }

            mergedDays[dayKey] = combined.isEmpty ? nil : combined
        }

        var resultLog = WorkLog(days: mergedDays, timeZone: local.calendar.timeZone)
        if let run = winningRunning {
            resultLog.restore(running: run, at: localNow)
        }

        let daysChanged = resultLog.days != local.days
        let runningChanged = (resultLog.isRunning != local.isRunning) ||
            (abs((resultLog.runningSince ?? .distantPast).timeIntervalSince(local.runningSince ?? .distantPast)) > 0.05)
        let metaChanged = winningMeta != localMeta

        return SyncMergeResult(
            log: resultLog,
            meta: winningMeta,
            changed: daysChanged || runningChanged || metaChanged,
            localHadExtraHistory: localHadExtraHistory
        )
    }

    /// 0 = nothing, 4 = greenest. Any work at all, however short, is at least 1.
    static func level(_ seconds: Double) -> Int {
        switch seconds {
        case ..<1: return 0
        case ..<3600: return 1
        case ..<7200: return 2
        case ..<14400: return 3
        default: return 4
        }
    }

    /// 11412.81 -> "3:10:12,81" and 787.17 -> "13:07,17"
    static func clock(_ seconds: Double, separator: String) -> String {
        let hundredths = Int((max(0, seconds) * 100 + 0.0001).rounded(.down))
        let s = hundredths / 100
        let tail = String(format: "%02d", s % 60) + separator + String(format: "%02d", hundredths % 100)
        let minutes = String(format: "%02d", (s / 60) % 60)
        return s >= 3600 ? "\(s / 3600):\(minutes):\(tail)" : "\(minutes):\(tail)"
    }

    static func words(_ seconds: Double) -> String {
        if seconds < 1 { return "No work" }
        let minutes = Int(seconds) / 60
        if minutes == 0 { return "\(Int(seconds)) sec" }
        if minutes < 60 { return "\(minutes) min" }
        return minutes % 60 == 0 ? "\(minutes / 60) hr" : "\(minutes / 60) hr \(minutes % 60) min"
    }
}
