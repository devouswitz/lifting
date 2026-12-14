import SwiftUI
import Charts
import LiftingCore

/// Cardio over time: weekly (or monthly) time or distance as bars, then each cardio exercise's
/// latest session and totals, opening its own progress screen.
struct CardioProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) var scheme
    let programID: UUID?
    let since: Date
    /// The range in days; 0 is all of history.
    let days: Int
    // The measure and the exercise shown are kept on the device until changed.
    @AppStorage("cardio.distance") private var distance = false
    /// The cardio exercise shown alone; empty means all cardio.
    @AppStorage("cardio.exercise") private var savedExercise = ""
    private var exerciseID: UUID? {
        get { UUID(uuidString: savedExercise) }
        nonmutating set { savedExercise = newValue?.uuidString ?? "" }
    }
    @State private var selectedDate: Date?
    /// Settings > Cardio Track: distance's figures in a running track, or over the bars.
    @AppStorage(CardioTrackStyle.key) private var trackStyle = CardioTrackStyle.standard

    private struct Summary: Identifiable {
        let exercise: Exercise
        let efforts: [CardioEffort]
        /// The exercise's place among the cardio exercises logged, fixed so a run keeps its color across ranges.
        let colorIndex: Int
        var id: UUID { exercise.id }
        var latest: CardioEffort { efforts[efforts.count - 1] }
        var seconds: Double { efforts.reduce(0) { $0 + $1.seconds } }
        var meters: Double { efforts.reduce(0) { $0 + $1.meters } }
    }

    /// Cardio exercises logged in the range, most recent first. The range starts with the week or month holding
    /// `since`, as its chart's first bar does, so the rows and the bars count the same workouts and a new one never
    /// changes an older bar.
    private func summaries(_ history: ProgressHistory, monthly: Bool) -> [Summary] {
        let start = Calendar.current.period(holding: since, monthly: monthly)?.start ?? since
        return history.exercises.compactMap { exercise in
            guard let color = history.cardioColor(exercise.id) else { return nil }
            let efforts = history.cardioEfforts(exercise.id).filter { $0.date >= start }
            return efforts.isEmpty ? nil : Summary(exercise: exercise, efforts: efforts, colorIndex: color)
        }.sorted { $0.latest.date > $1.latest.date }
    }

    /// One bar segment: an exercise's time or distance in one week or month.
    private struct Segment: Identifiable {
        let index: Int
        let start: Date
        let name: String
        let value: Double
        var id: String { "\(start.timeIntervalSinceReferenceDate).\(name)" }
    }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let monthly = days == 0 || days > 120
        let all = summaries(history, monthly: monthly)
        // An exercise chosen in another range that has nothing here would leave the card empty.
        let exerciseID = all.contains { $0.id == self.exerciseID } ? self.exerciseID : nil
        let shown = all.filter { exerciseID == nil || $0.id == exerciseID }
        // Every exercise's buckets start on the same week or month, so they stack.
        let first = since == .distantPast ? all.map { $0.efforts[0].date }.min() ?? since : since
        let series = shown.map { row in
            (row, history.cardioBuckets(since: first, exerciseID: row.id, distance: distance, monthly: monthly)
                .map { distance ? DistanceDisplay.value($0.volume) : $0.volume / 60 })
        }
        let buckets = history.cardioBuckets(since: first, exerciseID: exerciseID, distance: distance, monthly: monthly)
        let values = buckets.indices.map { index in series.reduce(0) { $0 + ($1.1.indices.contains(index) ? $1.1[index] : 0) } }
        let segments = series.flatMap { row, amounts in
            amounts.enumerated().map { Segment(index: $0.offset, start: buckets.indices.contains($0.offset) ? buckets[$0.offset].start : .now, name: row.exercise.name, value: $0.element) }
        }
        VStack(alignment: .leading, spacing: 16) {
            Picker("Measure", selection: $distance.animatedSet()) { Text("Time").tag(false); Text("Distance").tag(true) }
                .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("cardio.measure")
            if all.isEmpty {
                EmptyState(symbol: "figure.run", text: "No cardio logged in this range.", compact: true)
            } else {
                if all.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button("All cardio") { withAnimation(.snappy(duration: 0.35)) { self.exerciseID = nil } }.buttonStyle(ChipStyle(selected: exerciseID == nil, onCard: true))
                            ForEach(all) { row in Button(row.exercise.name) { withAnimation(.snappy(duration: 0.35)) { self.exerciseID = row.id } }.buttonStyle(ChipStyle(selected: exerciseID == row.id, onCard: true)) }
                        }.padding(.horizontal, 1)
                    }
                }
                if values.allSatisfy({ $0 == 0 }) {
                    EmptyState(symbol: "figure.run", text: distance ? "No distance logged in this range." : "No time logged in this range.", compact: true)
                } else {
                    let tracked = distance && trackStyle != .off
                    if tracked { track(history, all: all, first: first, buckets: buckets, values: values, exerciseID: exerciseID, monthly: monthly) }
                    chart(buckets, values: values, segments: segments, rows: shown, monthly: monthly, figures: !tracked)
                }
                VStack(spacing: 0) {
                    ForEach(all) { row in
                        NavigationLink { ExerciseProgress(exerciseID: row.id, programID: programID) } label: { summaryRow(row, dot: all.count > 1) }.buttonStyle(.plain)
                        if row.id != all.last?.id { Divider() }
                    }
                }
            }
        }
        .onChange(of: since) { _, _ in selectedDate = nil }
        .onChange(of: distance) { _, _ in selectedDate = nil }
        .onChange(of: savedExercise) { _, _ in selectedDate = nil }
    }

    /// The average of the complete periods (`averagePerPeriod`), and the period the figure is of. The period in
    /// progress is shown but left out of the average. The figure starts on the latest period with any cardio, so a
    /// week off never reads as 0.
    private func figures(_ buckets: [VolumeBucket], values: [Double]) -> (average: Double, selected: Int) {
        let average = buckets.averagePerPeriod(values)
        let selected = selectedDate.flatMap { date in buckets.lastIndex { $0.start <= date } } ?? (values.lastIndex { $0 > 0 } ?? max(buckets.count - 1, 0))
        return (average, selected)
    }

    /// The bars, with the figures over them unless a track holds them.
    @ViewBuilder private func chart(_ buckets: [VolumeBucket], values: [Double], segments: [Segment], rows: [Summary], monthly: Bool, figures shown: Bool) -> some View {
        let figures = figures(buckets, values: values)
        let average = figures.average, selected = figures.selected
        let span = (buckets.last?.start ?? .now).timeIntervalSince(buckets.first?.start ?? .now)
        if shown {
            VStack(alignment: .leading, spacing: 2) {
                Text(amount(values[selected])).font(.figure(28)).foregroundStyle(.primary).contentTransition(.numericText())
                Text(caption(buckets, index: selected, monthly: monthly)).font(.caption).foregroundStyle(.secondary)
                Text("Average \(amount(average)) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
            }
        }
        Chart {
            ForEach(segments) { segment in
                BarMark(x: .value(monthly ? "Month" : "Week", segment.start, unit: monthly ? .month : .weekOfYear), y: .value(distance ? "Distance" : "Minutes", segment.value))
                    .foregroundStyle(by: .value("Exercise", segment.name))
                    .opacity(selectedDate == nil || segment.index == selected ? 1 : 0.45).cornerRadius(3)
            }
            RuleMark(y: .value("Average", average)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1))
        }
        .chartForegroundStyleScale(domain: rows.map(\.exercise.name), range: rows.map { progressColor($0.colorIndex, scheme: scheme) })
        .chartLegend(.hidden)
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let amount = value.as(Double.self) { Text(number(amount, decimals: distance ? 1 : 0)) } }
            }
        }
        .chartYAxisLabel(distance ? DistanceDisplay.unit.rawValue : "min", position: .topLeading)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: monthly && span <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span)) } }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 200)
        .accessibilityLabel("\(monthly ? "Monthly" : "Weekly") cardio \(distance ? "distance" : "time"), average \(amount(average))")
    }

    /// Distance in a running track, with the figures in its infield (Settings > Cardio Track). Each exercise's part
    /// of the track chooses it as its chip does, and the chosen one again shows all cardio.
    private func track(_ history: ProgressHistory, all: [Summary], first: Date, buckets: [VolumeBucket], values: [Double], exerciseID: UUID?, monthly: Bool) -> some View {
        let figures = figures(buckets, values: values)
        let average = figures.average, selected = figures.selected
        let parts = all.filter { $0.meters > 0 }.sorted { $0.meters > $1.meters }.map { row in
            let amounts = history.cardioBuckets(since: first, exerciseID: row.id, distance: true, monthly: monthly).map { DistanceDisplay.value($0.volume) }
            let value = amounts.indices.contains(selected) ? amounts[selected] : 0
            let own = buckets.averagePerPeriod(amounts)
            return CardioTrackPart(id: row.id, name: row.exercise.name, color: progressColor(row.colorIndex, scheme: scheme), value: value,
                                   average: own, figure: amount(value), averageFigure: "\(amount(own)) a \(monthly ? "month" : "week")")
        }
        return CardioTrack(style: trackStyle, parts: parts, chosen: exerciseID, average: average, picked: selectedDate.flatMap { date in buckets.lastIndex { $0.start <= date } } != nil, choosable: all.count > 1, choose: { id in
            withAnimation(.snappy(duration: 0.35)) { self.exerciseID = exerciseID == id ? nil : id }
        }, clear: { selectedDate = nil }) {
            VStack(spacing: 2) {
                Text(amount(values[selected])).font(.figure(28)).foregroundStyle(.primary).contentTransition(.numericText())
                Text(caption(buckets, index: selected, monthly: monthly)).font(.caption).foregroundStyle(.secondary)
                Text("Average \(amount(average)) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
            }
        }
        // A choice made from a chip or the track, or a new range, moves the track's colors rather than swapping them.
        .animation(.snappy(duration: 0.35), value: savedExercise)
        .animation(.snappy(duration: 0.35), value: since)
    }

    private func summaryRow(_ row: Summary, dot: Bool) -> some View {
        let latest = row.latest
        let measured = [latest.meters > 0 ? distanceText(latest.meters) : nil, latest.seconds > 0 ? clockText(latest.seconds) : nil].compactMap { $0 }
        let date = latest.date.formatted(.dateTime.month(.abbreviated).day())
        // Each total wraps whole, so "8 h 42 min" never breaks across lines.
        let totals = [counted(row.efforts.count, "session"), row.meters > 0 ? distanceText(row.meters) : nil, row.seconds > 0 ? hours(row.seconds) : nil].compactMap { $0?.replacingOccurrences(of: " ", with: "\u{00A0}") }
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    if dot { Circle().fill(progressColor(row.colorIndex, scheme: scheme)).frame(width: 8, height: 8) }
                    Text(row.exercise.name).font(.headline).foregroundStyle(.primary)
                }
                Text(totals.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(measured.joined(separator: " · ")).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text(latest.pace.map { "\(paceText($0)) · \(date)" } ?? date).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 8).contentShape(Rectangle()).accessibilityElement(children: .combine)
    }

    /// "18.4 km" or "2 h 15 min".
    private func amount(_ value: Double) -> String {
        distance ? "\(number(value, decimals: 1)) \(DistanceDisplay.unit.rawValue)" : hours(value * 60)
    }
    private func hours(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        return minutes >= 60 ? "\(minutes / 60) h \(minutes % 60) min" : "\(minutes) min"
    }

    /// "This week so far", "Week of Nov 22", or "November 2026".
    private func caption(_ buckets: [VolumeBucket], index: Int, monthly: Bool) -> String {
        if index == buckets.count - 1, buckets.count > 1 { return monthly ? "This month so far" : "This week so far" }
        return monthly ? buckets[index].start.formatted(.dateTime.month(.wide).year()) : "Week of \(buckets[index].start.formatted(.dateTime.month(.abbreviated).day()))"
    }
}
