#if os(iOS)
import SwiftUI

/// iOS 26+ root: native floating Liquid Glass tab bar, exactly like the Clock app.
struct MobileRootView: View {
    @EnvironmentObject private var store: Store
    @State private var trimEndDate = Date()

    var body: some View {
        TabView(selection: $store.mode) {
            Tab("Stopwatch", systemImage: "stopwatch.fill", value: Mode.stopwatch) {
                MobileStopwatchScreen()
            }
            Tab("Activity", systemImage: "square.grid.3x3.fill", value: Mode.activity) {
                MobileActivityScreen()
            }
        }
        .tint(ClockStyle.orange)
        .sheet(isPresented: asksAboutLongStretch) {
            if let stretch = store.question {
                LongStretchSheet(stretch: stretch, trimEndDate: $trimEndDate) { countAll, chosenEnd in
                    store.answer(count: countAll, trimEnd: chosenEnd)
                }
                .presentationDetents([.height(300)])
                .presentationDragIndicator(.visible)
            }
        }
        .onChange(of: store.question) { _, stretch in
            if let stretch = stretch {
                trimEndDate = min(stretch.start.addingTimeInterval(3600), stretch.end)
            }
        }
        .confirmationDialog("Reset today?", isPresented: $store.confirmsReset) {
            Button("Reset", role: .destructive) { store.resetToday() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Today's laps will be removed from your activity. Other days stay as they are.")
        }
    }

    private var asksAboutLongStretch: Binding<Bool> {
        Binding(get: { store.question != nil }, set: { _ in })
    }
}

enum ClockStyle {
    static let orange = Color(red: 1.0, green: 0.584, blue: 0.0)         // #FF9500
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)      // #30D158
    static let red = Color(red: 1.0, green: 0.271, blue: 0.227)          // #FF453A
    static let separator = Color(white: 0.17)
}

// MARK: - Stopwatch tab

struct MobileStopwatchScreen: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)

            TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !store.log.isRunning)) { context in
                Text(clockText(store.log.total(on: store.todayKey, at: context.date)))
                    .font(.system(size: 92, weight: .thin))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .padding(.horizontal, 16)
            .frame(height: 200)
            .contentShape(Rectangle())
            .contextMenu {
                if !store.log.isRunning && store.hasTimeToday {
                    Button("Reset Today…", systemImage: "arrow.counterclockwise", role: .destructive) {
                        store.confirmsReset = true
                    }
                }
            }

            Spacer(minLength: 12)

            GlassEffectContainer(spacing: 20) {
                HStack {
                    ClockGlassCircleButton(
                        title: "Lap",
                        foreground: .white,
                        tint: Color.white.opacity(0.10),
                        isEnabled: store.log.canLap(on: store.todayKey)
                    ) { store.lap() }

                    Spacer()

                    if store.log.isRunning {
                        ClockGlassCircleButton(
                            title: "Stop",
                            foreground: ClockStyle.red,
                            tint: ClockStyle.red.opacity(0.28),
                            isEnabled: true
                        ) { store.stop() }
                    } else {
                        ClockGlassCircleButton(
                            title: "Start",
                            foreground: ClockStyle.green,
                            tint: ClockStyle.green.opacity(0.26),
                            isEnabled: true
                        ) { store.start() }
                    }
                }
                .padding(.horizontal, 16)
            }
            .padding(.bottom, 20)

            MobileLapList()
        }
        .background(Color.black.ignoresSafeArea())
    }
}

/// Clock-style round button with interactive Liquid Glass.
struct ClockGlassCircleButton: View {
    let title: String
    let foreground: Color
    let tint: Color
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .regular))
                .foregroundStyle(isEnabled ? foreground : foreground.opacity(0.35))
                .frame(width: 84, height: 84)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(tint).interactive(isEnabled), in: Circle())
        .disabled(!isEnabled)
        .sensoryFeedback(.impact(weight: .light), trigger: title)
    }
}

/// Lap list exactly like Clock: "Lap N" on the left, lap time on the right,
/// fastest green, slowest red, swipe to delete.
struct MobileLapList: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let now = Date()
        let raw = (store.log.days[store.todayKey] ?? []).map(\.seconds)
        let laps = store.log.visibleLaps(on: store.todayKey, at: now)
        let marks = extremes(raw)
        let live = store.log.isRunning

        VStack(spacing: 0) {
            ClockStyle.separator.frame(height: 0.5).padding(.horizontal, 16)
            List {
                ForEach(Array(laps.indices.reversed()), id: \.self) { index in
                    Group {
                        if live && index == laps.count - 1 {
                            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                                row(index, store.log.laps(on: store.todayKey, at: context.date).last ?? 0, .white)
                            }
                        } else {
                            row(index, laps[index], color(index, marks))
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button(role: .destructive) {
                                        store.deleteLap(index, on: store.todayKey)
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .listRowBackground(Color.black)
                    .listRowSeparatorTint(ClockStyle.separator)
                    .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.black)
        }
    }

    private func row(_ index: Int, _ seconds: Double, _ color: Color) -> some View {
        HStack {
            Text("Lap \(index + 1)")
            Spacer()
            Text(clockText(seconds))
        }
        .font(.system(size: 17))
        .monospacedDigit()
        .foregroundStyle(color)
        .frame(height: 44)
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
        if index == marks.shortest { return ClockStyle.green }
        if index == marks.longest { return ClockStyle.red }
        return .white
    }
}

// MARK: - Activity tab

struct MobileActivityScreen: View {
    var body: some View {
        VStack(spacing: 0) {
            ActivityGraph()
                .padding(.top, 12)
                .padding(.bottom, 16)
            HistoryList()
        }
        .background(Color.black.ignoresSafeArea())
    }
}
#endif
