import SwiftUI
import LiftingCore

/// A day of the month as the calendar draws it: filled when trained, a dashed ring when skipped,
/// outlined for today or the selected day.
struct CalendarDay: View {
    @Environment(\.palette) private var palette
    let date: Date
    var trained = false
    var skipped = false
    var selected = false
    /// Grows with the text, up to what seven days across a phone allow; the digits shrink past that.
    @ScaledMetric(relativeTo: .subheadline) private var size = 34.0
    var body: some View {
        let today = Calendar.current.isDateInToday(date)
        let side = min(size, 42)
        Text("\(Calendar.current.component(.day, from: date))")
            .font(.subheadline.weight(trained || today ? .semibold : .regular)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5).padding(2)
            .foregroundStyle(trained ? palette.on(.completed) : .primary)
            .frame(width: side, height: side)
            .background(trained ? palette.completed : .clear, in: Circle())
            .overlay(Circle().strokeBorder(skipped ? Color.secondary.opacity(0.6) : .clear, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])))
            .overlay(Circle().strokeBorder(selected ? Color.primary : today ? palette.action : .clear, lineWidth: selected ? 2 : 1).padding(-3))
    }
}

struct HistoryCalendar: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    @Binding var month: Date
    @Binding var selectedDay: Date?
    let index: HistoryIndex
    let unit: WeightUnit
    /// Keeps the change column lined up as text grows.
    @ScaledMetric(relativeTo: .caption) private var changeWidth = 44.0
    private var calendar: Calendar { index.calendar }

    private var monthStart: Date { calendar.dateInterval(of: .month, for: month)?.start ?? month }
    private var days: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }
        let offset = (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
        let dates = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: monthStart) }
        return Array(repeating: nil, count: offset) + dates.map(Optional.some)
    }
    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }
    @State private var period = ComparisonPeriod.month

    var body: some View {
        let comparison = index.comparison(period, month: monthStart)
        let ranges = comparison.ranges, stats = comparison.current, previousStats = comparison.previous
        let workoutDays = index.workoutDays, skippedDays = index.skippedDays
        return VStack(spacing: 20) {
            HStack {
                Button { moveMonth(-1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .accessibilityLabel("Previous month").accessibilityIdentifier("history.previousMonth")
                Spacer()
                Text(monthStart, format: .dateTime.month(.wide).year()).font(.headline)
                    .accessibilityIdentifier("history.month")
                Spacer()
                Button { moveMonth(1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .accessibilityLabel("Next month").accessibilityIdentifier("history.nextMonth")
            }.buttonStyle(.plain)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 8) {
                ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, day in
                    Text(day).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.bottom, 2)
                }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date { dayButton(date, workoutDays: workoutDays, skippedDays: skippedDays) }
                    else { Color.clear.frame(height: 36).accessibilityHidden(true) }
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                Menu {
                    Picker("Period", selection: $period) { ForEach(ComparisonPeriod.allCases) { Text($0.title).tag($0) } }
                } label: {
                    // The chevron follows the text, as on Train's This week menu.
                    HStack(spacing: 5) {
                        Text(period.title)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                }.compactMenu().font(.subheadline.weight(.semibold)).accessibilityIdentifier("history.period")
                Text("\(rangeLabel(ranges.current)) compared with \(rangeLabel(ranges.previous))")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if stats.workouts == 0 && previousStats.workouts == 0 {
                    Text("No workouts in either period.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 8)
                } else {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
                        GridRow {
                            statistic("Workouts", value: "\(stats.workouts)", delta: delta(Double(stats.workouts - previousStats.workouts)))
                            statistic("Rest days", value: stats.restDays.map(String.init) ?? "No data", delta: restDelta(stats, previousStats))
                        }
                        GridRow {
                            statistic("Sets", value: "\(stats.sets)", delta: delta(Double(stats.sets - previousStats.sets)))
                            statistic("Reps", value: "\(stats.reps)", delta: delta(Double(stats.reps - previousStats.reps)))
                        }
                        GridRow {
                            statistic("Duration", value: hoursText(stats.duration), delta: hoursDelta(stats.duration - previousStats.duration))
                            statistic("Average duration", value: hoursText(stats.averageDuration), delta: hoursDelta(stats.averageDuration - previousStats.averageDuration))
                        }
                        GridRow {
                            statistic("Volume (\(unit.rawValue))", value: grouped(unit.display(stats.volume)), delta: delta(unit.display(stats.volume - previousStats.volume)))
                            statistic("Average volume", value: grouped(unit.display(stats.averageVolume)), delta: delta(unit.display(stats.averageVolume - previousStats.averageVolume)))
                        }
                    }
                    muscleAverages(current: comparison.muscles, previous: comparison.previousMuscles)
                }
            }
        }
        .card(padding: 16)
    }

    /// Volume per workout for each primary muscle, so the rows add up to Average volume.
    @ViewBuilder private func muscleAverages(current: [String: Double], previous: [String: Double]) -> some View {
        let names = Set(current.keys).union(previous.keys).sorted { a, b in
            let left = (current[a] ?? 0, previous[a] ?? 0), right = (current[b] ?? 0, previous[b] ?? 0)
            return left == right ? a < b : left > right
        }
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Average volume by muscle (\(unit.rawValue))").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
                let top = max(current.values.max() ?? 0, 1)
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    ForEach(names, id: \.self) { name in
                        GridRow {
                            Text(name).font(.subheadline).lineLimit(1)
                            // Share of the busiest muscle, for scanning the split at a glance.
                            GeometryReader { proxy in
                                Capsule().fill(palette.action.opacity(0.35)).frame(width: max(2, proxy.size.width * (current[name] ?? 0) / top), height: 6)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }.frame(height: 18).accessibilityHidden(true)
                            Text(grouped(unit.display(current[name] ?? 0))).font(.figure(15)).gridColumnAlignment(.trailing)
                            Text(delta(unit.display((current[name] ?? 0) - (previous[name] ?? 0)))).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary)
                                .frame(minWidth: changeWidth, alignment: .leading)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }.accessibilityIdentifier("history.muscles")
        }
    }

    private func moveMonth(_ amount: Int) {
        guard let next = calendar.date(byAdding: .month, value: amount, to: monthStart) else { return }
        month = next
        selectedDay = nil
    }

    private func dayButton(_ date: Date, workoutDays: [Date: Int], skippedDays: Set<Date>) -> some View {
        let hasWorkout = workoutDays[date] != nil
        let skipped = !hasWorkout && skippedDays.contains(date)
        let selected = selectedDay.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        return Button { selectedDay = selected ? nil : date } label: {
            CalendarDay(date: date, trained: hasWorkout, skipped: skipped, selected: selected)
                .frame(maxWidth: .infinity, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!hasWorkout && !skipped)
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())), \(skipped ? "skipped" : counted(workoutDays[date] ?? 0, "workout"))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("history.day.\(calendar.component(.year, from: date))-\(calendar.component(.month, from: date))-\(calendar.component(.day, from: date))")
    }

    private func statistic(_ title: String, value: String, delta: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.figure(19)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                Text(delta).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// "38 h 13 min" or "52 min": totals over days read better in hours than as a clock.
    private func hoursText(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }
    private func hoursDelta(_ seconds: Double) -> String {
        Int((abs(seconds) / 60).rounded()) == 0 ? "same" : "\(seconds > 0 ? "+" : "−")\(hoursText(abs(seconds)))"
    }
    private func restDelta(_ stats: HistoryPeriodStats, _ previousStats: HistoryPeriodStats) -> String {
        guard let current = stats.restDays, let previous = previousStats.restDays else { return "" }
        return delta(Double(current - previous))
    }
    private func rangeLabel(_ interval: DateInterval) -> String {
        guard interval.duration > 0 else { return "No data" }
        // "Nov 1 – 9", with the year only when it isn't this one.
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let style = Date.IntervalFormatStyle().month(.abbreviated).day()
        return (interval.start..<last).formatted(calendar.isDate(last, equalTo: .now, toGranularity: .year) ? style : style.year())
    }
}
