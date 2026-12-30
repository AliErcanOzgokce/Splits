import SwiftUI

/// One square per day for the last year; greener means more work.
struct ActivityGraph: View {
    @EnvironmentObject private var store: Store

    private let weeks = 53
    #if os(iOS)
    private let cell: CGFloat = 12
    private let gap: CGFloat = 3
    private let labelWidth: CGFloat = 28
    #else
    private let cell: CGFloat = 10
    private let gap: CGFloat = 3
    private let labelWidth: CGFloat = 28
    #endif
    private var step: CGFloat { cell + gap }
    private var gridWidth: CGFloat { CGFloat(weeks) * step - gap }

    var body: some View {
        let now = Date()
        let grid = makeGrid(now)
        let sum = grid.joined().reduce(0.0) { $0 + ($1?.seconds ?? 0) }
        let streak = store.log.weekStreak(at: now)
        let securedThisWeek = store.log.workedThisWeek(at: now)

        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Text("\(WorkLog.words(sum)) in the last year")
                Spacer()
                if streak > 0 {
                    StreakBadge(weeks: streak, securedThisWeek: securedThisWeek)
                }
            }
            .padding(.leading, labelWidth)
            .padding(.bottom, 10)

            monthRow(grid, leadingOffset: labelWidth)
            HStack(alignment: .top, spacing: 0) {
                weekdayColumn
                squaresGrid(grid)
            }
            legend.padding(.top, 8)
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.caption)
        .frame(width: labelWidth + gridWidth)
        .padding(.trailing, labelWidth) // keeps the squares centred under the time
        #else
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(WorkLog.words(sum))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.primary)
                    Text("in the last year")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.caption)
                }
                Spacer()
                if streak > 0 {
                    StreakBadge(weeks: streak, securedThisWeek: securedThisWeek)
                }
            }

            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(width: labelWidth, height: 18)
                    weekdayColumn
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        monthRow(grid, leadingOffset: 0)
                            .frame(width: gridWidth, alignment: .leading)
                        squaresGrid(grid)
                    }
                    .padding(.trailing, 4)
                }
                .defaultScrollAnchor(.trailing)
            }

            legend
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.caption)
        .padding(.horizontal, 20)
        #endif
    }

    private func squaresGrid(_ grid: [[Day?]]) -> some View {
        HStack(alignment: .top, spacing: gap) {
            ForEach(grid.indices, id: \.self) { week in
                VStack(spacing: gap) {
                    ForEach(0..<7, id: \.self) { day in square(grid[week][day]) }
                }
            }
        }
    }

    private struct Day {
        let date: Date
        let key: String
        let seconds: Double
    }

    /// Columns are weeks starting on Sunday. Days still to come are nil.
    private func makeGrid(_ now: Date) -> [[Day?]] {
        let log = store.log
        let weekday = log.calendar.component(.weekday, from: now) - 1
        let first = -weekday - (weeks - 1) * 7
        return (0..<weeks).map { week -> [Day?] in
            (0..<7).map { day -> Day? in
                let offset = first + week * 7 + day
                guard offset <= 0 else { return nil }
                let date = log.day(offset, from: now)
                let key = log.key(date)
                return Day(date: date, key: key, seconds: log.total(on: key, at: now))
            }
        }
    }

    @ViewBuilder
    private func square(_ day: Day?) -> some View {
        if let day = day {
            let text = "\(WorkLog.words(day.seconds)) on \(englishDate(day.date, "EEEE, MMMM d"))"
            RoundedRectangle(cornerRadius: 2.5)
                .fill(Palette.levels[WorkLog.level(day.seconds)])
                .frame(width: cell, height: cell)
                .overlay {
                    if day.key == store.selectedKey {
                        RoundedRectangle(cornerRadius: 2.5).strokeBorder(Color.primary.opacity(0.85), lineWidth: 1.2)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { store.select(day.key) }
                #if os(macOS)
                .help(text)
                #endif
                .accessibilityLabel(text)
                .accessibilityAddTraits(.isButton)
        } else {
            Color.clear.frame(width: cell, height: cell)
        }
    }

    private func monthRow(_ grid: [[Day?]], leadingOffset: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: 18)
            ForEach(monthStarts(grid), id: \.week) { item in
                Text(item.name)
                    .fixedSize()
                    .offset(x: leadingOffset + CGFloat(item.week) * step)
            }
        }
    }

    private func monthStarts(_ grid: [[Day?]]) -> [(week: Int, name: String)] {
        var result: [(week: Int, name: String)] = []
        var previous = ""
        for week in grid.indices {
            guard let first = grid[week][0] else { continue }
            let name = englishDate(first.date, "MMM")
            if name != previous {
                // A month with only a sliver at the edge would collide with the next label.
                if let last = result.last, week - last.week < 3 { result.removeLast() }
                if week < weeks - 1 { result.append((week: week, name: name)) }
                previous = name
            }
        }
        return result
    }

    private var weekdayColumn: some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(Array(["", "Mon", "", "Wed", "", "Fri", ""].enumerated()), id: \.offset) { _, name in
                Text(name)
                    .fixedSize()
                    .frame(width: labelWidth, height: cell, alignment: .leading)
            }
        }
    }

    private var legend: some View {
        HStack(spacing: gap) {
            Spacer()
            Text("Less").padding(.trailing, 2)
            ForEach(Palette.levels.indices, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2)
                    .fill(Palette.levels[level])
                    .frame(width: 10, height: 10)
            }
            Text("More").padding(.leading, 2)
        }
    }
}

/// Prominent, warm GitHub-emerald weekly streak pill.
/// Shown only when `weeks > 0` so a broken streak is never shamed.
struct StreakBadge: View {
    let weeks: Int
    let securedThisWeek: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "flame.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Palette.streakAccent)
                .shadow(color: Palette.streakAccent.opacity(securedThisWeek ? 0.55 : 0.15), radius: 4, x: 0, y: 0)

            Text("\(weeks)-week streak")
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.primary)

            // Mini glowing GitHub squares (up to 4) celebrating consecutive weeks
            HStack(spacing: 2.5) {
                ForEach(0..<min(weeks, 4), id: \.self) { idx in
                    let isCurrentPending = !securedThisWeek && idx == min(weeks, 4) - 1
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(isCurrentPending ? Palette.streakAccent.opacity(0.35) : Palette.streakAccent)
                        .frame(width: 5.5, height: 5.5)
                }
            }
            .padding(.leading, 1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Palette.streakFill, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Palette.streakBorder.opacity(securedThisWeek ? 0.75 : 0.4), lineWidth: 1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(weeks)-week streak" + (securedThisWeek ? ", active this week" : ""))
    }
}
