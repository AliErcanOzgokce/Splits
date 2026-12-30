import SwiftUI

/// Work listed like a commit history: one block per day, newest first.
struct HistoryList: View {
    @EnvironmentObject private var store: Store

    var body: some View {
        let keys = shownKeys
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let key = store.selectedKey {
                    HStack {
                        if keys.isEmpty { Text("No work on \(title(key))") }
                        Spacer()
                        Button("Show all days") { store.select(nil) }
                            .buttonStyle(.plain)
                            .foregroundStyle(Color.primary)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.caption)
                    .padding(.bottom, 12)
                } else if keys.isEmpty {
                    Text("Your work will be listed here.")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.caption)
                }
                ForEach(keys, id: \.self) { key in
                    DayBlock(dayKey: key, title: title(key), laps: store.log.days[key] ?? [])
                }
            }
            #if os(macOS)
            .frame(width: 686)
            #else
            .padding(.horizontal, 20)
            #endif
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private var shownKeys: [String] {
        let worked = store.log.days.filter { $0.value.contains { $0.seconds >= 1 } }.keys
        if let key = store.selectedKey { return worked.contains(key) ? [key] : [] }
        return worked.sorted(by: >)
    }

    private func title(_ key: String) -> String {
        guard let date = dayStart(key, store.log.calendar) else { return key }
        return englishDate(date, "EEEE, MMM d, yyyy")
    }
}

struct DayBlock: View {
    @EnvironmentObject private var store: Store
    let dayKey: String
    let title: String
    let laps: [Lap]

    #if os(macOS)
    private let rail: CGFloat = 28
    #else
    private let rail: CGFloat = 22
    #endif

    var body: some View {
        let shown = laps.indices.reversed().filter { laps[$0].seconds >= 1 }
        let hasTimes = laps.contains { !$0.spans.isEmpty }

        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Circle()
                    .strokeBorder(Palette.caption, lineWidth: 1.5)
                    .frame(width: 11, height: 11)
                    .frame(width: rail, alignment: .leading)
                Text(title)
                    .lineLimit(1)
                Spacer(minLength: 8)
                Text(WorkLog.words(laps.reduce(0) { $0 + $1.seconds }))
                    .monospacedDigit()
            }
            .font(.system(size: 13))
            .foregroundStyle(Palette.caption)
            .frame(height: 24)

            VStack(alignment: .leading, spacing: 12) {
                if hasTimes, let start = dayStart(dayKey, store.log.calendar) {
                    HourStrip(dayStart: start, laps: laps)
                }
                VStack(spacing: 0) {
                    ForEach(shown, id: \.self) { index in
                        row(index)
                        if index != shown.last { Palette.line.frame(height: 1) }
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Palette.line, lineWidth: 1)
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
            .padding(.leading, rail)
            .background(alignment: .topLeading) {
                Palette.line.frame(width: 1).padding(.leading, 5)
            }
        }
    }

    private func row(_ index: Int) -> some View {
        let lap = laps[index]
        let isOpen = store.log.isRunning && dayKey == store.todayKey && index == laps.count - 1
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Lap \(index + 1)")
                    .font(.system(size: 13, weight: .semibold))
                Text(times(lap, isOpen: isOpen))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(WorkLog.words(lap.seconds))
                .font(.system(size: 12))
        }
        .monospacedDigit()
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .contentShape(Rectangle())
        .contextMenu {
            if !isOpen {
                Button("Delete Lap", role: .destructive) { store.deleteLap(index, on: dayKey) }
            }
        }
    }

    private func times(_ lap: Lap, isOpen: Bool) -> String {
        let spans = lap.readableSpans
        if spans.isEmpty { return "Time of day not recorded" }
        return spans.indices.map { i in
            let end = isOpen && i == spans.count - 1 ? "now" : hour(spans[i].end)
            return "\(hour(spans[i].start)) – \(end)"
        }
        .joined(separator: ",  ")
    }
}

/// The day from midnight to midnight, green where there was work.
struct HourStrip: View {
    let dayStart: Date
    let laps: [Lap]

    var body: some View {
        let spans = laps.flatMap(\.readableSpans)
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 2).fill(Palette.levels[0])
                    ForEach(spans.indices, id: \.self) { i in
                        let x = position(spans[i].start, width: width)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Palette.levels[3])
                            .frame(width: max(2, position(spans[i].end, width: width) - x))
                            #if os(macOS)
                            .help("\(hour(spans[i].start)) – \(hour(spans[i].end))")
                            #endif
                            .offset(x: x)
                    }
                }
            }
            .frame(height: 14)

            HStack(spacing: 0) {
                Text("00")
                Spacer()
                Text("06")
                Spacer()
                Text("12")
                Spacer()
                Text("18")
                Spacer()
                Text("24")
            }
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Palette.caption)
        }
        .frame(maxWidth: .infinity)
    }

    private func position(_ date: Date, width: CGFloat) -> CGFloat {
        let fraction = date.timeIntervalSince(dayStart) / 86400
        return width * CGFloat(min(max(fraction, 0), 1))
    }
}

/// Start and end times in the device's own 24- or 12-hour format.
func hour(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateStyle = .none
    f.timeStyle = .short
    return f.string(from: date)
}

func dayStart(_ key: String, _ calendar: Calendar) -> Date? {
    let parts = key.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
}
