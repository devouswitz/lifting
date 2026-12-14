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
    /// Fades the number of a day with nothing to open, leaving today's ring at full strength.
    var dimmed = false
    /// Grows with the text, up to what seven days across a phone allow; the digits shrink past that.
    @ScaledMetric(relativeTo: .subheadline) private var size = 34.0
    var body: some View {
        let today = Calendar.current.isDateInToday(date)
        let side = min(size, 42)
        Text("\(Calendar.current.component(.day, from: date))")
            .font(.subheadline.weight(trained || today ? .semibold : .regular)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5).padding(2)
            .foregroundStyle(trained ? palette.on(.completed) : .primary)
            .opacity(dimmed ? 0.5 : 1)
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
    /// The comparison period, kept on the device.
    @AppStorage("history.period") private var period = ComparisonPeriod.month
    /// Keeps the change column lined up as text grows.
    @ScaledMetric(relativeTo: .caption) private var changeWidth = 44.0
    private var calendar: Calendar { index.calendar }

    private var monthStart: Date { calendar.dateInterval(of: .month, for: month)?.start ?? month }
    var body: some View {
        let comparison = index.comparison(period, month: monthStart)
        let ranges = comparison.ranges, stats = comparison.current, previousStats = comparison.previous
        return VStack(spacing: 20) {
            MonthPager(month: $month, selectedDay: $selectedDay, index: index)
            VStack(alignment: .leading, spacing: 12) {
                Divider()
                Menu {
                    Picker("Period", selection: $period.animatedSet()) { ForEach(ComparisonPeriod.allCases) { Text($0.title).tag($0) } }
                } label: {
                    Label(period.title, systemImage: "chevron.up.chevron.down")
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
                            statistic("Reps", value: repsText(stats.reps), delta: repsDelta(stats.reps - previousStats.reps))
                        }
                        GridRow {
                            statistic("Duration", value: clockText(stats.duration), delta: timeDelta(stats.duration - previousStats.duration))
                            statistic("Average duration", value: clockText(stats.averageDuration), delta: timeDelta(stats.averageDuration - previousStats.averageDuration))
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
                        let volume = current[name] ?? 0
                        GridRow {
                            Text(name).font(.subheadline).lineLimit(1)
                            // Share of the busiest muscle, for scanning the split at a glance. A muscle with none this
                            // period, listed against the last one, has no bar.
                            GeometryReader { proxy in
                                Capsule().fill(palette.action.opacity(0.35)).frame(width: volume > 0 ? max(2, proxy.size.width * volume / top) : 0, height: 6)
                                    .frame(maxHeight: .infinity, alignment: .center)
                            }.frame(height: 18).accessibilityHidden(true)
                            Text(grouped(unit.display(volume))).font(.figure(15)).contentTransition(.numericText()).gridColumnAlignment(.trailing)
                            Text(delta(unit.display(volume - (previous[name] ?? 0)))).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary).contentTransition(.numericText())
                                .frame(minWidth: changeWidth, alignment: .leading)
                        }.accessibilityElement(children: .combine)
                    }
                }
            }.accessibilityIdentifier("history.muscles")
        }
    }

    private func statistic(_ title: String, value: String, delta: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.figure(19)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText())
                Text(delta).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).contentTransition(.numericText())
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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

/// The month's title and its days. A sideways swipe changes the month, the days following the finger; tapping
/// the title returns to this month. VoiceOver adjusts the title to change month.
private struct MonthPager: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var month: Date
    @Binding var selectedDay: Date?
    let index: HistoryIndex
    @State private var drag: CGFloat = 0
    @State private var axis: Axis?
    /// Which way the month last moved, so the new one comes in from the side it lies on.
    @State private var forward = true
    private var calendar: Calendar { index.calendar }
    private var monthStart: Date { calendar.dateInterval(of: .month, for: month)?.start ?? month }
    private var title: String { monthStart.formatted(.dateTime.month(.wide).year()) }
    private var days: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: monthStart) else { return [] }
        let offset = (calendar.component(.weekday, from: monthStart) - calendar.firstWeekday + 7) % 7
        // Each day's own start, the key History's days are kept by: a month whose first midnight was skipped for
        // daylight saving starts at 1:00, and adding days to that keeps 1:00.
        let dates = range.compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: monthStart).map(calendar.startOfDay(for:)) }
        return Array(repeating: nil, count: offset) + dates.map(Optional.some)
    }
    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 2), count: 7) }
    private var slide: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .move(edge: forward ? .trailing : .leading), removal: .move(edge: forward ? .leading : .trailing))
    }

    var body: some View {
        let workoutDays = index.workoutDays, skippedDays = index.skippedDays
        VStack(spacing: 20) {
            Button { show(calendar.dateInterval(of: .month, for: .now)?.start ?? .now) } label: {
                // 44 points to tap in the 36 the arrows' row took.
                Text(title).font(.headline).frame(minWidth: 200, minHeight: 44).contentShape(Rectangle()).padding(.vertical, -4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Month").accessibilityValue(title)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: move(1)
                case .decrement: move(-1)
                @unknown default: break
                }
            }
            .accessibilityAction(named: "This Month") { show(calendar.dateInterval(of: .month, for: .now)?.start ?? .now) }
            .accessibilityIdentifier("history.month")
            VStack(spacing: 8) {
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, day in
                        // Shrinks rather than wraps in its seventh of the width, as the day numbers under it do.
                        Text(day).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity).padding(.bottom, 2)
                    }
                }
                ZStack(alignment: .top) {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                            if let date { dayCell(date, workoutDays: workoutDays, skippedDays: skippedDays) }
                            else { Color.clear.frame(height: 36).accessibilityHidden(true) }
                        }
                    }
                    .id(monthStart).transition(slide)
                }
                .offset(x: drag)
                // Clipped at the card's edges, with room for the ring around a selected day in the last week.
                .padding(.horizontal, 16).padding(.vertical, 4).clipped().padding(.horizontal, -16).padding(.vertical, -4)
            }
        }
        .contentShape(Rectangle())
        .modifier(HorizontalSwipe(changed: { _, translation in changed(translation) }, ended: ended, cancelled: {
            axis = nil
            withAnimation(.snappy) { drag = 0 }
        }))
        .sensoryFeedback(.selection, trigger: monthStart) { _, _ in store.data.settings.haptics }
    }

    /// The first direction decides, so scrolling the page never nudges the month sideways.
    private func changed(_ translation: CGSize) {
        if axis == nil {
            let x = abs(translation.width), y = abs(translation.height)
            if x > y * 1.5 { axis = .horizontal }
            else if y > x * 1.5 { axis = .vertical }
        }
        guard axis == .horizontal else { return }
        drag = translation.width
        if drag != 0 { forward = drag < 0 }
    }
    private func ended() {
        defer { axis = nil }
        guard axis == .horizontal else { return }
        let next = abs(drag) > 40 ? calendar.date(byAdding: .month, value: drag < 0 ? 1 : -1, to: monthStart) : nil
        withAnimation(.snappy) {
            if let next { month = next; selectedDay = nil }
            drag = 0
        }
        if next != nil { store.learn(.month) }
    }

    private func move(_ amount: Int) {
        guard let next = calendar.date(byAdding: .month, value: amount, to: monthStart) else { return }
        store.learn(.month)
        show(next)
    }
    /// The side the month comes in from is set a turn before the month, so the one leaving goes the right way.
    private func show(_ next: Date) {
        guard next != monthStart else { return }
        forward = next > monthStart
        DispatchQueue.main.async {
            withAnimation(.snappy) { month = next; selectedDay = nil }
        }
    }

    /// A day with a workout or a skip is a button that shows it under the calendar. A day with nothing to open is
    /// drawn faded rather than as a disabled button, which would fade today's ring along with the number.
    private func dayCell(_ date: Date, workoutDays: [Date: Int], skippedDays: Set<Date>) -> some View {
        let hasWorkout = workoutDays[date] != nil
        let skipped = !hasWorkout && skippedDays.contains(date)
        let selected = selectedDay.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        let opens = hasWorkout || skipped
        let day = CalendarDay(date: date, trained: hasWorkout, skipped: skipped, selected: selected, dimmed: !opens)
            .frame(maxWidth: .infinity, minHeight: 36)
        return Group {
            if opens {
                // The day's workouts come in under the calendar rather than appearing at once.
                Button { withAnimation(.snappy(duration: 0.25)) { selectedDay = selected ? nil : date } } label: { day.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
            } else {
                day
            }
        }
        .accessibilityLabel("\(date.formatted(.dateTime.weekday(.wide).month(.wide).day().year())), \(skipped ? "skipped" : counted(workoutDays[date] ?? 0, "workout"))")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("history.day.\(calendar.component(.year, from: date))-\(calendar.component(.month, from: date))-\(calendar.component(.day, from: date))")
    }
}
