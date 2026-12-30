#if os(watchOS)
import SwiftUI
import WatchConnectivity
import WatchKit
import WidgetKit

@main
struct SplitsWatchApp: App {
    @StateObject private var store = WatchStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(store)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        store.handleForeground()
                    }
                }
        }
    }
}

// MARK: - watchOS 26 Theme (Pure OLED Black + Splits GitHub Emerald)

enum WatchTheme {
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)       // #30D158
    static let emerald = Color(red: 0.224, green: 0.827, blue: 0.325)     // #39D353
    static let red = Color(red: 1.000, green: 0.271, blue: 0.227)         // #FF453A
    static let amber = Color(red: 1.000, green: 0.624, blue: 0.039)       // #FF9F0A
    static let dimText = Color.white.opacity(0.55)
    static let separator = Color.white.opacity(0.14)
    static let levels: [Color] = [
        Color(red: 0.155, green: 0.155, blue: 0.160), // 0: empty dark cell
        Color(red: 0.055, green: 0.267, blue: 0.161), // 1: < 1h
        Color(red: 0.000, green: 0.427, blue: 0.196), // 2: 1-2h
        Color(red: 0.149, green: 0.651, blue: 0.255), // 3: 2-4h
        Color(red: 0.224, green: 0.827, blue: 0.325)  // 4: 4h+
    ]
}

// MARK: - Watch Store & Real-Time iPhone/Mac Continuity Sync

@MainActor
final class WatchStore: NSObject, ObservableObject, WCSessionDelegate {
    static let shared = WatchStore()
    static let appGroupID = "group.com.aliercan.splits"

    @Published private(set) var log: WorkLog
    @Published var selectedPage: Int = 0
    @Published var confirmsReset: Bool = false

    private var syncMeta: SyncMeta
    private let file: URL
    private let runningFile: URL
    private let metaFile: URL

    static func storageFolder() -> URL {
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
            if let existing = try? String(contentsOf: idFile, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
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
            syncMeta = SyncMeta(
                deviceID: deviceID,
                sequence: 0,
                actionTimestamp: days.isEmpty ? .distantPast : now,
                destructiveDayKey: nil
            )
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
    var hasTimeToday: Bool { log.hasRecordedWork(on: todayKey, at: Date()) }

    func toggleStartStop() {
        let now = Date()
        if log.isRunning {
            log.stop(at: now)
            WKInterfaceDevice.current().play(.stop)
        } else {
            log.start(at: now)
            WKInterfaceDevice.current().play(.start)
        }
        commitMutation(at: now, destructiveDayKey: nil)
    }

    func lap() {
        let now = Date()
        guard log.canLap(on: log.key(now)) else { return }
        log.lap(at: now)
        WKInterfaceDevice.current().play(.click)
        commitMutation(at: now, destructiveDayKey: nil)
    }

    func deleteLap(_ index: Int) {
        let now = Date()
        let day = log.key(now)
        if log.isRunning && index == (log.days[day] ?? []).count - 1 { return }
        log.deleteLap(index, on: day, isToday: true)
        WKInterfaceDevice.current().play(.directionDown)
        commitMutation(at: now, destructiveDayKey: day)
    }

    func resetToday() {
        guard !log.isRunning else { return }
        let now = Date()
        let day = log.key(now)
        log.reset(day)
        WKInterfaceDevice.current().play(.retry)
        commitMutation(at: now, destructiveDayKey: day)
    }

    func handleForeground() {
        let now = Date()
        if log.isRunning {
            log.fold(at: now)
            persistLocal()
        }
        pushEnvelope(at: now)
    }

    private func commitMutation(at now: Date, destructiveDayKey: String?) {
        let monotonic = max(now, syncMeta.actionTimestamp.addingTimeInterval(0.001))
        syncMeta = SyncMeta(
            deviceID: syncMeta.deviceID,
            sequence: syncMeta.sequence + 1,
            actionTimestamp: monotonic,
            destructiveDayKey: destructiveDayKey
        )
        persistLocal()
        WidgetCenter.shared.reloadAllTimelines()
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
        } else {
            WCSession.default.transferUserInfo(payload)
        }
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        if activationState == .activated {
            Task { @MainActor in
                self.pushEnvelope(at: Date())
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        applyRemotePayload(message)
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        applyRemotePayload(applicationContext)
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        applyRemotePayload(userInfo)
    }

    nonisolated private func applyRemotePayload(_ payload: [String: Any]) {
        guard let data = payload["envelope"] as? Data,
              let envelope = WorkLog.decodeEnvelope(data) else { return }
        Task { @MainActor in
            let now = Date()
            let wasRunning = self.log.isRunning
            let result = WorkLog.merge(local: self.log, localMeta: self.syncMeta, remote: envelope, localNow: now)
            guard result.changed else { return }
            self.log = result.log
            self.syncMeta = result.meta
            self.persistLocal()
            WidgetCenter.shared.reloadAllTimelines()
            if !wasRunning && self.log.isRunning {
                self.selectedPage = 0
                WKInterfaceDevice.current().play(.start)
            } else if wasRunning && !self.log.isRunning {
                WKInterfaceDevice.current().play(.stop)
            }
            if result.localHadExtraHistory {
                self.pushEnvelope(at: now)
            }
        }
    }
}

// MARK: - Root Vertical Digital Crown Navigation (Stopwatch -> Laps -> GitHub Activity)

struct WatchRootView: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        TabView(selection: $store.selectedPage) {
            WatchStopwatchScreen()
                .tag(0)

            WatchLapsScreen()
                .tag(1)

            WatchActivityScreen()
                .tag(2)
        }
        .tabViewStyle(.verticalPage)
        .background(Color.black.ignoresSafeArea())
        .confirmationDialog("Reset today?", isPresented: $store.confirmsReset) {
            Button("Reset Today", role: .destructive) { store.resetToday() }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Page 1: watchOS 26 Liquid Glass Stopwatch

struct WatchStopwatchScreen: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        VStack(spacing: 0) {
            // Top status row (sits cleanly beside the watchOS top-right clock)
            HStack(spacing: 5) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 6, height: 6)
                Text(statusLabel)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(statusColor)
                Spacer()
            }
            .padding(.horizontal, 8)
            .padding(.top, 2)

            Spacer(minLength: 2)

            // Center hero readout: Total + Active Lap Split
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !store.log.isRunning)) { context in
                let sep = Locale.current.decimalSeparator ?? "."
                let day = store.log.key(context.date)
                let liveLaps = store.log.laps(on: day, at: context.date)
                let visible = store.log.visibleLaps(on: day, at: context.date)
                let total = liveLaps.reduce(0, +)
                let split: Double = {
                    if store.log.isRunning { return liveLaps.last ?? 0 }
                    if store.canLap { return visible.last ?? 0 }
                    return 0
                }()

                VStack(spacing: 2) {
                    Text(WorkLog.clock(total, separator: sep))
                        .font(.system(size: total >= 3600 ? 31 : 38, weight: .light))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.55)

                    Text(WorkLog.clock(split, separator: sep))
                        .font(.system(size: 15, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(store.log.isRunning ? WatchTheme.emerald : WatchTheme.dimText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onLongPressGesture {
                    if !store.log.isRunning && store.hasTimeToday {
                        store.confirmsReset = true
                    }
                }
            }
            .padding(.horizontal, 4)

            Spacer(minLength: 6)

            // Bottom: Native watchOS 26 Liquid Glass Dual Capsules
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    // Left: Lap button (works while running AND while paused to bank open lap!)
                    Button {
                        store.lap()
                    } label: {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(store.canLap ? .white : .white.opacity(0.3))
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(store.canLap), in: Capsule())
                    .disabled(!store.canLap)

                    // Right: Start / Stop button (supports Series 9+/Ultra Double-Tap finger gesture!)
                    Button {
                        store.toggleStartStop()
                    } label: {
                        Image(systemName: store.log.isRunning ? "pause.fill" : "play.fill")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(store.log.isRunning ? WatchTheme.red : WatchTheme.green)
                            .frame(maxWidth: .infinity)
                            .frame(height: 42)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .glassEffect(
                        .regular
                            .tint((store.log.isRunning ? WatchTheme.red : WatchTheme.green).opacity(0.30))
                            .interactive(true),
                        in: Capsule()
                    )
                    .handGestureShortcut(.primaryAction)
                }
                .padding(.horizontal, 6)
            }
            .padding(.bottom, 2)
        }
    }

    private var statusColor: Color {
        if store.log.isRunning { return WatchTheme.emerald }
        if store.hasTimeToday { return WatchTheme.amber }
        return WatchTheme.dimText
    }

    private var statusLabel: String {
        let now = Date()
        let day = store.log.key(now)
        let visibleCount = store.log.visibleLaps(on: day, at: now).count
        if store.log.isRunning {
            return "LAP \(max(1, store.log.laps(on: day, at: now).count))"
        }
        if store.canLap {
            return "PAUSED · L\(max(1, visibleCount))"
        }
        if visibleCount > 0 {
            return "READY · L\(visibleCount + 1)"
        }
        return "SPLITS"
    }
}

// MARK: - Page 2: Apple Watch Clock-Style Lap Splits List

struct WatchLapsScreen: View {
    @EnvironmentObject private var store: WatchStore

    var body: some View {
        let now = Date()
        let sep = Locale.current.decimalSeparator ?? "."
        let raw = (store.log.days[store.todayKey] ?? []).map(\.seconds)
        let laps = store.log.visibleLaps(on: store.todayKey, at: now)
        let marks = extremes(raw)

        if laps.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "flag.slash")
                    .font(.system(size: 20))
                    .foregroundStyle(WatchTheme.dimText)
                Text("No laps today")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(WatchTheme.dimText)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                ForEach(Array(laps.indices.reversed()), id: \.self) { index in
                    let isLive = store.log.isRunning && index == laps.count - 1
                    Group {
                        if isLive {
                            TimelineView(.animation(minimumInterval: 1.0 / 15.0)) { context in
                                let liveSplit = store.log.laps(on: store.log.key(context.date), at: context.date).last ?? 0
                                lapRow(index: index, text: WorkLog.clock(liveSplit, separator: sep), color: WatchTheme.emerald)
                            }
                        } else {
                            lapRow(index: index, text: WorkLog.clock(laps[index], separator: sep), color: color(index, marks))
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        store.deleteLap(index)
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                }
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.07))
                }
            }
            .listStyle(.carousel)
        }
    }

    private func lapRow(index: Int, text: String, color: Color) -> some View {
        HStack {
            Text("Lap \(index + 1)")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(WatchTheme.dimText)
            Spacer()
            Text(text)
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(color)
        }
    }

    private func extremes(_ raw: [Double]) -> (shortest: Int, longest: Int)? {
        let finished = Array(raw.dropLast())
        guard finished.count >= 2,
              let low = finished.min(), let high = finished.max(), low < high,
              let s = finished.firstIndex(of: low),
              let l = finished.firstIndex(of: high) else { return nil }
        return (s, l)
    }

    private func color(_ index: Int, _ marks: (shortest: Int, longest: Int)?) -> Color {
        guard let marks = marks else { return .white }
        if index == marks.shortest { return WatchTheme.green }
        if index == marks.longest { return WatchTheme.red }
        return .white
    }
}

// MARK: - Page 3: Wrist GitHub Contribution Heatmap + Streak + 24h HourStrip

struct WatchActivityScreen: View {
    @EnvironmentObject private var store: WatchStore
    private let weeksCount = 11

    var body: some View {
        let now = Date()
        let todayKey = store.log.key(now)
        let todaySecs = store.log.total(on: todayKey, at: now)
        let streak = store.log.weekStreak(at: now)
        let secured = store.log.workedThisWeek(at: now)
        let grid = makeGrid(now: now)
        let spans = (store.log.days[todayKey] ?? []).flatMap(\.readableSpans)
        let dayStart = store.log.day(0, from: now)

        VStack(alignment: .leading, spacing: 7) {
            // Header: Today's total + Streak Pill
            HStack(alignment: .center, spacing: 4) {
                Text(todaySecs >= 1 ? WorkLog.words(todaySecs) : "Today")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Spacer(minLength: 2)

                if streak > 0 {
                    HStack(spacing: 3) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(WatchTheme.emerald)
                        Text("\(streak)w")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(WatchTheme.levels[1], in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(WatchTheme.emerald.opacity(secured ? 0.7 : 0.3), lineWidth: 0.8)
                    }
                }
            }

            // Center: 11-week x 7-day GitHub Emerald Matrix
            GeometryReader { geo in
                let cols = CGFloat(weeksCount)
                let rows: CGFloat = 7
                let gap: CGFloat = 2.2
                let cellW = (geo.size.width - gap * (cols - 1)) / cols
                let cellH = (geo.size.height - gap * (rows - 1)) / rows
                let side = max(4, min(cellW, cellH))

                HStack(spacing: gap) {
                    ForEach(0..<weeksCount, id: \.self) { w in
                        VStack(spacing: gap) {
                            ForEach(0..<7, id: \.self) { d in
                                if let cell = grid[w][d] {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(WatchTheme.levels[WorkLog.level(cell.seconds)])
                                        .frame(width: side, height: side)
                                        .overlay {
                                            if cell.isToday {
                                                RoundedRectangle(cornerRadius: 2)
                                                    .strokeBorder(.white.opacity(0.8), lineWidth: 0.9)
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

            // Bottom: Today's 24-hour green timeline strip
            VStack(spacing: 2) {
                GeometryReader { geo in
                    let w = max(1, geo.size.width)
                    ZStack(alignment: .leading) {
                        Capsule().fill(WatchTheme.levels[0])
                        ForEach(spans.indices, id: \.self) { i in
                            let x0 = w * CGFloat(min(max(spans[i].start.timeIntervalSince(dayStart) / 86400, 0), 1))
                            let x1 = w * CGFloat(min(max(spans[i].end.timeIntervalSince(dayStart) / 86400, 0), 1))
                            Capsule()
                                .fill(WatchTheme.levels[3])
                                .frame(width: max(2.5, x1 - x0))
                                .offset(x: x0)
                        }
                    }
                }
                .frame(height: 4)

                HStack {
                    Text("00")
                    Spacer()
                    Text("12")
                    Spacer()
                    Text("24")
                }
                .font(.system(size: 8.5))
                .monospacedDigit()
                .foregroundStyle(WatchTheme.dimText)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
    }

    private struct Cell {
        let seconds: Double
        let isToday: Bool
    }

    private func makeGrid(now: Date) -> [[Cell?]] {
        let weekday = store.log.calendar.component(.weekday, from: now) - 1
        let first = -weekday - (weeksCount - 1) * 7
        let todayKey = store.log.key(now)
        return (0..<weeksCount).map { w in
            (0..<7).map { d in
                let offset = first + w * 7 + d
                guard offset <= 0 else { return nil }
                let date = store.log.day(offset, from: now)
                let k = store.log.key(date)
                return Cell(seconds: store.log.total(on: k, at: now), isToday: k == todayKey)
            }
        }
    }
}
#endif
