import SwiftUI
import Charts
import LiftingCore

/// Cardio over time: weekly (or monthly) time or distance as bars, then each cardio exercise's
/// latest session and totals, opening its own progress screen.
struct CardioProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) var scheme
    let programID: UUID?
    @Binding var range: ProgressRange
    @AppStorage("cardio.distance") private var distance = false
    /// The cardio exercise shown alone, kept across launches; empty means all cardio.
    @AppStorage("cardio.exercise") private var savedExercise = ""
    private var exerciseID: UUID? {
        get { UUID(uuidString: savedExercise) }
        nonmutating set { savedExercise = newValue?.uuidString ?? "" }
    }
    @State private var selectedDate: Date?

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

    /// Cardio exercises logged in the range, most recent first. Colors go to the cardio exercises logged in
    /// this program, A to Z, so an exercise added to the library never repaints the others.
    private func summaries(_ history: ProgressHistory, since: Date) -> [Summary] {
        let logged = history.exercises.filter { $0.mode == .cardio && !history.cardioEfforts($0.id).isEmpty }
        return logged.enumerated().compactMap { index, exercise in
            let efforts = history.cardioEfforts(exercise.id).filter { $0.date >= since }
            return efforts.isEmpty ? nil : Summary(exercise: exercise, efforts: efforts, colorIndex: index)
        }.sorted { $0.latest.date > $1.latest.date }
    }

    /// One bar segment: an exercise's time or distance in one week or month.
    private struct Segment: Identifiable {
        let index: Int
        let start: Date
        let name: String
        let value: Double
        var id: String { "\(index).\(name)" }
    }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let monthly = range == .all || range == .year
        let all = summaries(history, since: range.since)
        // An exercise chosen in another range that has nothing here would leave the card empty.
        let exerciseID = all.contains { $0.id == self.exerciseID } ? self.exerciseID : nil
        let shown = all.filter { exerciseID == nil || $0.id == exerciseID }
        // Every exercise's buckets start on the same week or month, so they stack.
        let first = range == .all ? all.map { $0.efforts[0].date }.min() ?? range.since : range.since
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
            // Before any cardio is logged, one line in place of the controls.
            if !history.exercises.contains(where: { $0.mode == .cardio && !history.cardioEfforts($0.id).isEmpty }) {
                EmptyState(symbol: "figure.run", text: programID == nil ? "No cardio logged." : "No cardio logged in this program.", compact: true)
            } else {
                ProgressRangePicker(range: $range)
                Picker("Measure", selection: $distance) { Text("Time").tag(false); Text("Distance").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("cardio.measure")
                if all.isEmpty {
                    EmptyState(symbol: "figure.run", text: "No cardio logged in this range.", compact: true)
                } else {
                    if all.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button("All cardio") { self.exerciseID = nil }.buttonStyle(ChipStyle(selected: exerciseID == nil, onCard: true))
                                ForEach(all) { row in Button(row.exercise.name) { self.exerciseID = row.id }.buttonStyle(ChipStyle(selected: exerciseID == row.id, onCard: true)) }
                            }.padding(.horizontal, 1)
                        }
                    }
                    if values.allSatisfy({ $0 == 0 }) {
                        EmptyState(symbol: "figure.run", text: distance ? "No distance logged in this range." : "No time logged in this range.", compact: true)
                    } else {
                        chart(buckets, values: values, segments: segments, rows: shown, monthly: monthly)
                    }
                    VStack(spacing: 0) {
                        ForEach(all) { row in
                            NavigationLink { ExerciseProgress(exerciseID: row.id, programID: programID) } label: { summaryRow(row, dot: all.count > 1) }.buttonStyle(.plain)
                            if row.id != all.last?.id { Divider() }
                        }
                    }
                }
            }
        }
        .onChange(of: range) { _, _ in selectedDate = nil }
        .onChange(of: distance) { _, _ in selectedDate = nil }
        .onChange(of: self.exerciseID) { _, _ in selectedDate = nil }
    }

    @ViewBuilder private func chart(_ buckets: [VolumeBucket], values: [Double], segments: [Segment], rows: [Summary], monthly: Bool) -> some View {
        // The period in progress is shown but left out of the average, and the headline starts on the last full one.
        let complete = buckets.count > 1 ? Array(values.dropLast()) : values
        let average = complete.reduce(0, +) / Double(max(complete.count, 1))
        let selected = selectedDate.flatMap { date in buckets.lastIndex { $0.start <= date } } ?? (buckets.count > 1 ? buckets.count - 2 : 0)
        let span = (buckets.last?.start ?? .now).timeIntervalSince(buckets.first?.start ?? .now)
        VStack(alignment: .leading, spacing: 2) {
            Text(amount(values[selected])).font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
            Text(caption(buckets, values: values, index: selected, monthly: monthly)).font(.caption).foregroundStyle(.secondary)
            Text("Average \(amount(average)) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
        Chart {
            ForEach(segments) { segment in
                BarMark(x: .value(monthly ? "Month" : "Week", segment.start, unit: monthly ? .month : .weekOfYear), y: .value(distance ? "Distance" : "Minutes", segment.value))
                    .foregroundStyle(by: .value("Exercise", segment.name))
                    .opacity(selectedDate == nil || segment.index == selected ? 1 : 0.45).cornerRadius(3)
            }
            if complete.count > 1 { RuleMark(y: .value("Average", average)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1)) }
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
        .frame(height: 200)
        .accessibilityLabel("\(monthly ? "Monthly" : "Weekly") cardio \(distance ? "distance" : "time")")
        .accessibilityValue("Average \(amount(average)) a \(monthly ? "month" : "week")")
    }

    private func summaryRow(_ row: Summary, dot: Bool) -> some View {
        let latest = row.latest
        let measured = [latest.meters > 0 ? distanceText(latest.meters) : nil, latest.seconds > 0 ? clockText(latest.seconds) : nil].compactMap { $0 }
        let date = shortDate(latest.date)
        let totals = [counted(row.efforts.count, "session"), row.meters > 0 ? distanceText(row.meters) : nil, row.seconds > 0 ? hours(row.seconds) : nil].compactMap { $0 }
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

    private func caption(_ buckets: [VolumeBucket], values: [Double], index: Int, monthly: Bool) -> String {
        if index == buckets.count - 1, buckets.count > 1 { return monthly ? "This month so far" : "This week so far" }
        let label = monthly ? buckets[index].start.formatted(.dateTime.month(.wide).year()) : "Week of \(shortDate(buckets[index].start))"
        guard index > 0, values[index - 1] > 0 else { return label }
        let change = (values[index] - values[index - 1]) / values[index - 1] * 100
        return "\(label) · \(change >= 0 ? "up" : "down") \(number(abs(change), decimals: 0))% on the \(monthly ? "month" : "week") before"
    }
}
