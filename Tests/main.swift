import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) {
    print((ok ? "  ok    " : "  FAIL  ") + name)
    if !ok { failures += 1 }
}
func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }

let zone = TimeZone(identifier: "Europe/Istanbul")!
func at(_ d: Int, _ h: Int, _ m: Int = 0, _ s: Int = 0) -> Date {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = zone
    return c.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m, second: s))!
}

func lengths(_ log: WorkLog) -> [String: [Double]] { log.days.mapValues { $0.map(\.seconds) } }

var log = WorkLog(timeZone: zone)
log.start(at: at(28, 10))
log.lap(at: at(28, 10, 30))
log.stop(at: at(28, 11))
check(lengths(log)["2026-12-28"] == [1800, 1800], "laps are recorded")
log.start(at: at(28, 15))
check(near(log.total(on: "2026-12-28", at: at(28, 15, 10)), 4200), "pause does not count, live time does")
log.fold(at: at(28, 15, 10))
check(near(log.total(on: "2026-12-28", at: at(28, 15, 20)), 4800), "autosave does not change the count")
log.stop(at: at(28, 15, 20))

// Stop -> Lap workflow: banking a paused lap starts a fresh lap on next Start
var stopThenLap = WorkLog(timeZone: zone)
stopThenLap.start(at: at(28, 9))
stopThenLap.stop(at: at(28, 9, 45))
check(stopThenLap.canLap(on: "2026-12-28") == true, "can press Lap after Stop to bank session")
stopThenLap.lap(at: at(28, 9, 45))
check(stopThenLap.canLap(on: "2026-12-28") == false, "Lap disables once paused lap is banked")
check(stopThenLap.visibleLaps(on: "2026-12-28", at: at(28, 9, 45)) == [2700], "placeholder lap hidden while stopped")
stopThenLap.start(at: at(28, 11))
stopThenLap.stop(at: at(28, 11, 30))
check(stopThenLap.visibleLaps(on: "2026-12-28", at: at(28, 11, 30)) == [2700, 1800], "next Start begins fresh Lap 2")

var night = WorkLog(timeZone: zone)
night.start(at: at(28, 23, 30))
// Live read across midnight BEFORE fold() is called (critical for iOS background wakeup)
check(near(night.total(on: "2026-12-28", at: at(29, 1)), 1800) &&
      near(night.total(on: "2026-12-29", at: at(29, 1)), 3600),
      "live query across midnight splits cleanly even before fold")
night.stop(at: at(29, 1))
check(lengths(night) == ["2026-12-28": [1800], "2026-12-29": [3600]], "midnight divides the work")

var long = WorkLog(timeZone: zone)
long.start(at: at(27, 23))
long.stop(at: at(29, 1))
check(lengths(long) == ["2026-12-27": [3600], "2026-12-28": [86400], "2026-12-29": [3600]], "two midnights")

// Persisted running state recovery (iOS background suspension / reboot)
var suspended = WorkLog(timeZone: zone)
suspended.start(at: at(28, 23, 50))
let persistedState = try! WorkLog.encodeRunning(suspended.runningState!)
var relaunched = WorkLog(days: suspended.days, timeZone: zone)
relaunched.restore(running: WorkLog.decodeRunning(persistedState)!, at: at(29, 0, 10))
check(relaunched.isRunning &&
      near(relaunched.total(on: "2026-12-28", at: at(29, 0, 10)), 600) &&
      near(relaunched.total(on: "2026-12-29", at: at(29, 0, 10)), 600),
      "restoring persisted running state folds background time across midnight")

var edit = WorkLog(days: ["2026-12-28": [Lap(seconds: 1), Lap(seconds: 2), Lap(seconds: 3)]], timeZone: zone)
edit.deleteLap(0, on: "2026-12-28", isToday: false)
check(lengths(edit)["2026-12-28"] == [2, 3], "deleting a lap")
edit.deleteLap(1, on: "2026-12-28", isToday: true)
check(lengths(edit)["2026-12-28"] == [2, 0], "deleting today's open lap opens a new one")
check(edit.visibleLaps(on: "2026-12-28", at: at(28, 12)) == [2], "deleted open lap leaves no 00:00 ghost row")
edit.deleteLap(0, on: "2026-12-28", isToday: true)
check(edit.days["2026-12-28"] == nil, "deleting last real lap clears day cleanly")
edit.reset("2026-12-28")
check(edit.days.isEmpty, "reset")

check(log.days["2026-12-28"]?.map(\.spans) == [
    [Span(start: at(28, 10), end: at(28, 10, 30))],
    [Span(start: at(28, 10, 30), end: at(28, 11)), Span(start: at(28, 15), end: at(28, 15, 20))]
], "start and end times, with the pause between them")
check(night.days["2026-12-29"]?[0].spans == [Span(start: at(29, 0), end: at(29, 1))], "times after midnight")

var brief = Lap()
brief.spans = [Span(start: at(28, 9), end: at(28, 9, 10)), Span(start: at(28, 9, 10, 30), end: at(28, 9, 20)),
               Span(start: at(28, 9, 40), end: at(28, 9, 50))]
check(brief.readableSpans == [Span(start: at(28, 9), end: at(28, 9, 20)), Span(start: at(28, 9, 40), end: at(28, 9, 50))],
      "short pauses are closed, long ones shown")

let old = WorkLog.decode(Data("{\"2026-12-28\":[787.17,1244.37]}".utf8))
check(old?.isOldFormat == true && old?.days["2026-12-28"]?.map(\.seconds) == [787.17, 1244.37], "old history is carried over")
let saved = (try? WorkLog.encode(log.days)).flatMap { WorkLog.decode($0) }
check(saved?.isOldFormat == false && saved?.days == log.days, "saving and loading keeps everything")
check(WorkLog.decode(Data("broken".utf8)) == nil, "broken file is recognised")

// Away
func span(_ a: Date, _ b: Date) -> Span { Span(start: a, end: b) }
var away = WorkLog(timeZone: zone)
away.start(at: at(28, 13))
away.removeAway(span(at(28, 14), at(28, 16)), at: at(28, 16, 10))
check(lengths(away)["2026-12-28"] == [3600, 600], "absence removed, work around it kept")
away.stop(at: at(28, 16, 20))
check(lengths(away)["2026-12-28"] == [3600, 1200], "stopwatch goes on in the new lap")

var justBack = WorkLog(timeZone: zone)
justBack.start(at: at(28, 13))
justBack.removeAway(span(at(28, 14), at(28, 16)), at: at(28, 16))
justBack.stop(at: at(28, 16, 5))
check(lengths(justBack)["2026-12-28"] == [3600, 300], "answering at once opens a new lap")

var overnight = WorkLog(timeZone: zone)
overnight.start(at: at(27, 22))
overnight.removeAway(span(at(27, 23), at(29, 9)), at: at(29, 9, 1))
overnight.stop(at: at(29, 9, 1))
check(lengths(overnight) == ["2026-12-27": [3600], "2026-12-29": [60]], "forgotten for two nights")

var stopped = WorkLog(timeZone: zone)
stopped.start(at: at(28, 13))
stopped.stop(at: at(28, 16))
stopped.removeAway(span(at(28, 14), at(28, 16)), at: at(28, 16, 1))
check(lengths(stopped)["2026-12-28"] == [3600], "absence removed after Stop")

var mixed = WorkLog(days: ["2026-12-28": [Lap(seconds: 500)]], timeZone: zone)
mixed.start(at: at(28, 13))
mixed.stop(at: at(28, 16))
mixed.removeAway(span(at(28, 14), at(28, 16)), at: at(28, 16))
check(lengths(mixed)["2026-12-28"] == [4100], "time without a time of day survives")

var tracker = AwayTracker(now: at(28, 13))
tracker.update(at: at(28, 13, 20), idle: 0)
tracker.update(at: at(28, 13, 45), idle: 1500)
check(tracker.absences.isEmpty, "a short break asks nothing")
tracker.update(at: at(28, 15), idle: 0)
check(tracker.absences == [span(at(28, 13, 20), at(28, 15))], "a long absence is noticed")
tracker.update(at: at(28, 17), idle: 0)
check(tracker.absences == [span(at(28, 13, 20), at(28, 17))], "waking in between is one absence")

// Weekly streak. 27 December 2026 is a Sunday, the first day of its week.
func worked(_ keys: [String]) -> WorkLog {
    var days: [String: [Lap]] = [:]
    for key in keys { days[key] = [Lap(seconds: 60)] }
    return WorkLog(days: days, timeZone: zone)
}
check(worked(["2026-12-27", "2026-12-28"]).weekStreak(at: at(29, 12)) == 1, "one week")
check(worked(["2026-12-27", "2026-12-28"]).workedThisWeek(at: at(29, 12)) == true, "worked this week")
check(worked(["2026-12-13", "2026-12-26", "2026-12-28"]).weekStreak(at: at(29, 12)) == 3, "one day a week is enough")
check(worked(["2026-12-15", "2026-12-22"]).weekStreak(at: at(29, 12)) == 2, "an empty current week breaks nothing")
check(worked(["2026-12-15", "2026-12-22"]).workedThisWeek(at: at(29, 12)) == false, "current week still pending")
check(worked(["2026-12-10"]).weekStreak(at: at(29, 12)) == 0, "streak ends after an empty week")

check(WorkLog.clock(11412.811, separator: ",") == "3:10:12,81", "3:10:12,81")
check(WorkLog.clock(787.17, separator: ",") == "13:07,17", "13:07,17")
check(WorkLog.clock(0, separator: ",") == "00:00,00", "00:00,00")
check([0, 780, 3600, 11412, 14400].map { WorkLog.level($0) } == [0, 1, 2, 3, 4], "green levels")

// Multi-device continuity sync (Mac <-> iPhone <-> Apple Watch)
var macLog = WorkLog(timeZone: zone)
macLog.start(at: at(30, 14, 0, 0))
let macMeta = SyncMeta(deviceID: "mac", actionTimestamp: at(30, 14, 0, 0), destructiveDayKey: nil)
let macEnv = SyncEnvelope(meta: macMeta, senderNow: at(30, 14, 0, 10), running: macLog.runningState, days: macLog.days)

// 1. iPhone adopts Mac's live stopwatch start (even with 1s clock skew)
let phoneInitial = WorkLog(timeZone: zone)
let phoneMeta0 = SyncMeta(deviceID: "iphone", actionTimestamp: at(29, 20), destructiveDayKey: nil)
let m1 = WorkLog.merge(local: phoneInitial, localMeta: phoneMeta0, remote: macEnv, localNow: at(30, 14, 0, 11))
check(m1.log.isRunning && near(m1.log.total(on: "2026-12-30", at: at(30, 14, 0, 11)), 10),
      "sync: starting on Mac starts iPhone at exact same elapsed time")

// 2. Pressing Lap on Watch splits lap on Mac & iPhone
var watchLog = m1.log
watchLog.lap(at: at(30, 14, 25, 0))
let watchMeta = SyncMeta(deviceID: "watch", actionTimestamp: at(30, 14, 25, 0), destructiveDayKey: nil)
let watchEnv = SyncEnvelope(meta: watchMeta, senderNow: at(30, 14, 25, 0), running: watchLog.runningState, days: watchLog.days)
let m2 = WorkLog.merge(local: macLog, localMeta: macMeta, remote: watchEnv, localNow: at(30, 14, 25, 2))
check(m2.log.isRunning && m2.log.laps(on: "2026-12-30", at: at(30, 14, 25, 2)).count == 2 &&
      near(m2.log.laps(on: "2026-12-30", at: at(30, 14, 25, 2))[0], 1499),
      "sync: pressing Lap on Watch splits lap on Mac")

// 3. Offline campus session on iPhone + afternoon start on Mac on the SAME day preserves both!
var campusPhone = WorkLog(timeZone: zone)
campusPhone.start(at: at(30, 10, 0))
campusPhone.stop(at: at(30, 11, 0))
let campusMeta = SyncMeta(deviceID: "iphone", actionTimestamp: at(30, 11, 0), destructiveDayKey: nil)

var homeMac = WorkLog(timeZone: zone)
homeMac.start(at: at(30, 14, 0))
homeMac.fold(at: at(30, 14, 5))
let homeMacMeta = SyncMeta(deviceID: "mac", actionTimestamp: at(30, 14, 0), destructiveDayKey: nil)
let homeMacEnv = SyncEnvelope(meta: homeMacMeta, senderNow: at(30, 14, 5), running: homeMac.runningState, days: homeMac.days)

let sameDayMerge = WorkLog.merge(local: campusPhone, localMeta: campusMeta, remote: homeMacEnv, localNow: at(30, 14, 5))
check(sameDayMerge.log.isRunning &&
      sameDayMerge.localHadExtraHistory == true &&
      near(sameDayMerge.log.total(on: "2026-12-30", at: at(30, 14, 5)), 3900) &&
      sameDayMerge.log.laps(on: "2026-12-30", at: at(30, 14, 5)).count == 2,
      "sync: offline morning session on iPhone merges cleanly with afternoon running session on Mac")

// 4. Intentional Delete Lap on one device propagates without resurrecting deleted lap
var afterStop = sameDayMerge.log
afterStop.stop(at: at(30, 14, 30))
var deletedOnMac = afterStop
deletedOnMac.deleteLap(0, on: "2026-12-30", isToday: true)
let deleteMeta = SyncMeta(deviceID: "mac", actionTimestamp: at(30, 14, 31), destructiveDayKey: "2026-12-30")
let deleteEnv = SyncEnvelope(meta: deleteMeta, senderNow: at(30, 14, 31), running: nil, days: deletedOnMac.days)
let deleteMerge = WorkLog.merge(local: afterStop, localMeta: homeMacMeta, remote: deleteEnv, localNow: at(30, 14, 31))
check(deleteMerge.log.visibleLaps(on: "2026-12-30", at: at(30, 14, 31)) == [1800],
      "sync: deleting a lap on Mac deletes it on iPhone without ghost resurrection")

// 5. Lamport sequence guarantees Stop on iPhone stops Mac even if Mac's clock is ahead and session was 1 second
var quickMac = WorkLog(timeZone: zone)
quickMac.start(at: at(30, 18, 0, 10))
quickMac.fold(at: at(30, 18, 0, 11))
let quickMacMeta = SyncMeta(deviceID: "mac", sequence: 1, actionTimestamp: at(30, 18, 0, 10), destructiveDayKey: nil)

var quickPhone = WorkLog(timeZone: zone)
quickPhone.start(at: at(30, 18, 0, 5))
quickPhone.stop(at: at(30, 18, 0, 6))
let quickPhoneMeta = SyncMeta(deviceID: "iphone", sequence: 2, actionTimestamp: at(30, 18, 0, 6), destructiveDayKey: nil)
let quickStopEnv = SyncEnvelope(meta: quickPhoneMeta, senderNow: at(30, 18, 0, 6), running: nil, days: quickPhone.days)
let stopMerge = WorkLog.merge(local: quickMac, localMeta: quickMacMeta, remote: quickStopEnv, localNow: at(30, 18, 0, 11))
check(!stopMerge.log.isRunning && stopMerge.meta.sequence == 2,
      "sync: Stop on iPhone stops Mac immediately even across clock skew and 1s run")

exit(failures == 0 ? 0 : 1)
