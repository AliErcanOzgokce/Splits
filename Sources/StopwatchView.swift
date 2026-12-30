import SwiftUI

struct StopwatchView: View {
    @EnvironmentObject private var store: Store
    #if os(iOS)
    @State private var trimEndDate = Date()
    #endif

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            modeTabs
                .frame(width: 220)
                .padding(.top, 12)
                .padding(.bottom, 8)
            #endif

            if store.mode == .stopwatch {
                stopwatchContent
            } else {
                ActivityGraph()
                    .padding(.top, isIOS ? 18 : 28)
                    .padding(.bottom, isIOS ? 18 : 24)
                HistoryList()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .principal) { modeTabs }
        }
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .containerBackground(Palette.background, for: .window)
        .alert("Count the time you were away?", isPresented: asksAboutAway, presenting: store.question) { _ in
            Button("Count") { store.answer(count: true) }
            Button("Remove") { store.answer(count: false) }
        } message: { away in
            Text("You've been away since \(hour(away.start)) (\(WorkLog.words(away.end.timeIntervalSince(away.start)))). If you remove it, your lap ends at \(hour(away.start)).")
        }
        #else
        .sheet(isPresented: asksAboutAway) {
            if let stretch = store.question {
                LongStretchSheet(stretch: stretch, trimEndDate: $trimEndDate) { countAll, chosenEnd in
                    store.answer(count: countAll, trimEnd: chosenEnd)
                }
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
            }
        }
        .onChange(of: store.question) { _, stretch in
            if let stretch = stretch {
                let oneHourAfter = stretch.start.addingTimeInterval(3600)
                trimEndDate = min(oneHourAfter, stretch.end)
            }
        }
        #endif
        .confirmationDialog("Reset today?", isPresented: $store.confirmsReset) {
            Button("Reset", role: .destructive) { store.resetToday() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Today's laps will be removed from your activity. Other days stay as they are.")
        }
    }

    private var isIOS: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    @ViewBuilder
    private var stopwatchContent: some View {
        #if os(macOS)
        face
            .frame(height: 105)
            .padding(.top, 16.5)
            .padding(.bottom, 21.5)
        LapTable()
            .frame(width: 320)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.bottom, 24)
        buttons
            .padding(.bottom, 50)
        #else
        face
            .frame(height: 120)
            .padding(.horizontal, 20)
            .padding(.top, 24)
            .padding(.bottom, 12)
        buttons
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        LapTable()
            .padding(.horizontal, 24)
            .frame(maxHeight: .infinity, alignment: .top)
        #endif
    }

    private var face: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !store.log.isRunning)) { context in
            Text(clockText(store.log.total(on: store.todayKey, at: context.date)))
                .font(.system(size: isIOS ? 76 : 84, weight: .thin))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.55)
        }
        .contentShape(Rectangle())
        .contextMenu {
            if !store.log.isRunning && store.hasTimeToday {
                Button("Reset Today…", role: .destructive) { store.confirmsReset = true }
            }
        }
    }

    // Only the explicit buttons close the prompt.
    private var asksAboutAway: Binding<Bool> {
        Binding(get: { store.question != nil }, set: { _ in })
    }

    private var modeTabs: some View {
        Picker("View", selection: $store.mode) {
            Text("Stopwatch").tag(Mode.stopwatch)
            Text("Activity").tag(Mode.activity)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private var canLap: Bool { store.log.canLap(on: store.todayKey) }

    private var buttons: some View {
        #if os(macOS)
        HStack(spacing: 20) {
            Button("Lap") { store.lap() }
                .disabled(!canLap)
            Button(store.log.isRunning ? "Stop" : "Start") { store.startStop() }
                .keyboardShortcut(.space, modifiers: [])
        }
        .buttonStyle(CapsuleButton())
        #else
        HStack(spacing: 16) {
            Button("Lap") { store.lap() }
                .disabled(!canLap)
                .buttonStyle(MobileActionButton(role: .neutral))
            Button(store.log.isRunning ? "Stop" : "Start") { store.startStop() }
                .buttonStyle(MobileActionButton(role: store.log.isRunning ? .stop : .start))
        }
        #endif
    }
}

struct CapsuleButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(isEnabled ? Color.primary : Palette.caption)
            .frame(width: 150, height: 28)
            .background(configuration.isPressed ? Palette.buttonPressed : Palette.button, in: Capsule())
            .contentShape(Capsule())
    }
}

#if os(iOS)
struct MobileActionButton: ButtonStyle {
    enum RoleKind { case neutral, start, stop }
    let role: RoleKind
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            switch role {
            case .neutral: return configuration.isPressed ? Palette.buttonPressed : Palette.button
            case .start: return configuration.isPressed ? Palette.startPressed : Palette.startFill
            case .stop: return configuration.isPressed ? Palette.stopPressed : Palette.stopFill
            }
        }()
        let fg: Color = {
            guard isEnabled else { return Palette.caption.opacity(0.6) }
            switch role {
            case .neutral: return .primary
            case .start: return Palette.startText
            case .stop: return Palette.stopText
            }
        }()
        return configuration.label
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(fg)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background(fill, in: Capsule())
            .contentShape(Capsule())
    }
}

struct LongStretchSheet: View {
    let stretch: Span
    @Binding var trimEndDate: Date
    let onDecide: (Bool, Date) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Long continuous session")
                    .font(.system(size: 18, weight: .semibold))
                Text("Stopwatch ran for \(WorkLog.words(stretch.end.timeIntervalSince(stretch.start))) since \(hour(stretch.start)).")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.caption)
            }

            HStack {
                Text("Finished at")
                    .font(.system(size: 15))
                Spacer()
                DatePicker("", selection: $trimEndDate, in: stretch.start...stretch.end, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.button, in: RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 12) {
                Button("Trim to \(hour(trimEndDate))") {
                    onDecide(false, trimEndDate)
                }
                .buttonStyle(MobileActionButton(role: .neutral))

                Button("Count All") {
                    onDecide(true, stretch.end)
                }
                .buttonStyle(MobileActionButton(role: .start))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
    }
}
#endif

struct LapTable: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let now = Date()
        let rawLaps = (store.log.days[store.todayKey] ?? []).map(\.seconds)
        let visibleLaps = store.log.visibleLaps(on: store.todayKey, at: now)
        let totals = runningTotals(visibleLaps)
        let live = store.log.isRunning
        let marks = extremes(rawLaps, isRunning: live)

        VStack(spacing: 0) {
            LapRow(name: "Lap No.", split: "Split", total: "Total")
                .font(.system(size: isIOS ? 12 : 11))
                .foregroundStyle(Palette.caption)
                .frame(height: isIOS ? 34 : 30)
            Palette.line.frame(height: 1)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(Array(visibleLaps.indices.reversed()), id: \.self) { index in
                        row(index, laps: visibleLaps, totals: totals, live: live && index == visibleLaps.count - 1)
                            .font(.system(size: isIOS ? 15 : 13))
                            .foregroundStyle(color(index, marks))
                            .offset(y: -1)
                            .frame(height: isIOS ? 40 : 30)
                        if index > 0 { Palette.line.frame(height: 1) }
                    }
                }
            }
        }
    }

    private var isIOS: Bool {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }

    @ViewBuilder
    private func row(_ index: Int, laps: [Double], totals: [Double], live: Bool) -> some View {
        if live {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                let now = store.log.laps(on: store.todayKey, at: context.date)
                LapRow(name: "Lap \(index + 1)",
                       split: clockText(now.last ?? 0),
                       total: clockText(now.reduce(0, +)))
            }
        } else {
            LapRow(name: "Lap \(index + 1)", split: clockText(laps[index]), total: clockText(totals[index]))
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Delete Lap", role: .destructive) { store.deleteLap(index, on: store.todayKey) }
                }
        }
    }

    private func runningTotals(_ laps: [Double]) -> [Double] {
        var sum = 0.0
        return laps.map { sum += $0; return sum }
    }

    /// Shortest is green and longest red, as in Clock. An unbanked open lap doesn't compete yet.
    private func extremes(_ rawLaps: [Double], isRunning: Bool) -> (shortest: Int, longest: Int)? {
        let finished = Array(rawLaps.dropLast())
        guard finished.count >= 2,
              let low = finished.min(), let high = finished.max(), low < high,
              let shortest = finished.firstIndex(of: low),
              let longest = finished.firstIndex(of: high) else { return nil }
        return (shortest, longest)
    }

    private func color(_ index: Int, _ marks: (shortest: Int, longest: Int)?) -> Color {
        guard let marks = marks else { return .primary }
        if index == marks.shortest { return .green }
        if index == marks.longest { return .red }
        return .primary
    }
}

struct LapRow: View {
    let name: String
    let split: String
    let total: String

    var body: some View {
        ZStack {
            Text(split)
            HStack {
                Text(name)
                Spacer()
                Text(total)
            }
        }
        .monospacedDigit()
    }
}

func clockText(_ seconds: Double) -> String {
    WorkLog.clock(seconds, separator: Locale.current.decimalSeparator ?? ".")
}

func englishDate(_ date: Date, _ format: String) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US")
    f.dateFormat = format
    return f.string(from: date)
}
