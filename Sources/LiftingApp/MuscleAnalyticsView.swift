import SwiftUI
import Charts
import LiftingCore

/// Training by muscle: average sets a week against the period before, or volume over time.
struct MuscleAnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.colorScheme) var scheme
    let programID: UUID?
    let since: Date
    /// The range in days; 0 is all of history.
    let days: Int
    // The measure, the secondary-muscle switch, and the muscle charted are kept on the device until changed.
    @AppStorage("muscles.volume") private var volume = false
    @AppStorage("muscles.secondary") private var secondary = false
    /// The muscle the volume chart shows; empty means all muscles.
    @AppStorage("muscles.muscle") private var savedMuscle = ""
    private var muscle: String? {
        get { savedMuscle.isEmpty ? nil : savedMuscle }
        nonmutating set { savedMuscle = newValue ?? "" }
    }
    @State private var selectedDate: Date?

    private var unit: WeightUnit { store.data.settings.unit }
    private var history: ProgressHistory { ProgressHistory.current(store.data, programID: programID) }
    private var firstSession: Date { history.credits.first?.date ?? .now }
    /// Weeks of history inside a window, so a window that starts before the first workout isn't diluted.
    private func weeks(from start: Date, to end: Date) -> Double { end.timeIntervalSince(max(start, firstSession)) / (7 * 86_400) }
    private var weeks: Double { max(1, weeks(from: since, to: .now)) }
    private var current: [MuscleSummary] { history.credits.summary(since: since, until: .distantFuture) }
    private var previousStart: Date { since.addingTimeInterval(-Double(days) * 86_400) }
    /// The same length of time just before the range, when at least two weeks of it were trained.
    /// All of history has nothing before it.
    private var previous: (summary: [MuscleSummary], weeks: Double)? {
        guard days > 0 else { return nil }
        let span = weeks(from: previousStart, to: since)
        guard span >= 2 else { return nil }
        return (history.credits.summary(since: previousStart, until: since), span)
    }
    private var color: Color { progressColor(0, scheme: scheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Picker("Measure", selection: $volume) { Text("Sets").tag(false); Text("Volume").tag(true) }
                .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("muscles.measure")
            if volume { volumeView } else { setsView }
        }
        .onChange(of: since) { _, _ in selectedDate = nil }
        .onChange(of: savedMuscle) { _, _ in selectedDate = nil }
    }

    // MARK: Sets

    private struct SetRow: Identifiable { let name: String; let value: Double; let previous: Double?; var id: String { name } }

    @ViewBuilder private var setsView: some View {
        let before = previous, now = current, weeks = self.weeks
        // A muscle trained in the period before but not in this one stays listed, at zero, against its earlier figure.
        let names = Set(now.map(\.name)).union(before?.summary.map(\.name) ?? [])
        let rows = setRows(names, now: now, before: before, weeks: weeks)
        Toggle("Include secondary muscles (½ set)", isOn: $secondary).font(.subheadline)
        if rows.isEmpty {
            EmptyState(symbol: "figure.strengthtraining.traditional", text: "No strength sets logged in this range.", compact: true)
        } else {
            let scale = max(1, rows.map(\.value).max() ?? 1)
            let areas = areaRows(rows, hasBefore: before != nil)
            let total = areas.reduce(0) { $0 + $1.value }
            // Broad to specific: each area's share first, then every muscle.
            Text("By area").font(.caption).foregroundStyle(.secondary)
            if total > 0 { areaDonut(areas, total: total) }
            VStack(spacing: 0) {
                ForEach(areas) { area in
                    listRow(area.name, detail: "\(number(area.value, decimals: 1)) sets a week" + (area.previous.map { " · \(number($0, decimals: 1)) before" } ?? ""),
                            share: total > 0 ? area.value / total : 0, color: areaColor(area.name))
                    if area.id != areas.last?.id { Divider() }
                }
            }.accessibilityIdentifier("muscles.areas")
            Text("By muscle").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 14) {
                ForEach(rows) { row in setRow(row, scale: scale) }
            }.accessibilityIdentifier("muscles.chart")
        }
    }

    /// Muscles added up into their area (Chest, Back, Shoulders, Arms, Legs, Core, Other), ordered as `setRows`.
    private func areaRows(_ rows: [SetRow], hasBefore: Bool) -> [SetRow] {
        Dictionary(grouping: rows) { MuscleGroups.area(of: $0.name) }.map { name, members in
            SetRow(name: name, value: members.reduce(0) { $0 + $1.value }, previous: hasBefore ? members.reduce(0) { $0 + ($1.previous ?? 0) } : nil)
        }.sorted(by: rowOrder)
    }

    /// Each area's share of the sets as a ring, the total sets a week in the middle. The rows under it carry the
    /// figures, each with its slice's color.
    private func areaDonut(_ areas: [SetRow], total: Double) -> some View {
        ZStack {
            Chart(areas.filter { $0.value > 0 }) { area in
                SectorMark(angle: .value("Sets", area.value), innerRadius: .ratio(0.64), angularInset: 1.5)
                    .cornerRadius(3).foregroundStyle(areaColor(area.name))
            }
            VStack(spacing: 0) {
                Text(number(total, decimals: 1)).font(.figure(24)).monospacedDigit()
                Text("sets a week").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(height: 190).frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    /// One fixed color per area, so Arms is the same color in every range; Other is grey.
    private func areaColor(_ area: String) -> Color {
        MuscleGroups.areas.firstIndex(of: area).map { progressColor($0, scheme: scheme) } ?? Color.secondary.opacity(0.5)
    }

    /// The muscle and its figure, with the period before beside it, over a bar the width of the card, so every bar
    /// is drawn to one scale at any text size.
    private func setRow(_ row: SetRow, scale: Double) -> some View {
        let value = Text(number(row.value, decimals: 1)).fontWeight(.semibold)
        let figures = row.previous.map { Text("\(value)  \(Text("· \(number($0, decimals: 1)) before").foregroundStyle(.secondary))") } ?? value
        return VStack(alignment: .leading, spacing: 6) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { Text(row.name); Spacer(minLength: 8); figures.fixedSize() }
                VStack(alignment: .leading, spacing: 2) { Text(row.name); figures }
            }
            .font(.subheadline).monospacedDigit()
            GeometryReader { geometry in
                Capsule().fill(color).frame(width: row.value > 0 ? max(4, geometry.size.width * row.value / scale) : 0)
            }.frame(height: 8)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(row.name)
        .accessibilityValue("\(number(row.value, decimals: 1)) sets a week\(row.previous.map { ", \(number($0, decimals: 1)) before" } ?? "")")
    }

    /// Sets a week per muscle, the most first; a muscle at zero sorts by its earlier figure.
    private func setRows(_ names: Set<String>, now: [MuscleSummary], before: (summary: [MuscleSummary], weeks: Double)?, weeks: Double) -> [SetRow] {
        let rows: [SetRow] = names.map { name in
            let value = (now.first { $0.name == name }?.setCount(includeSecondary: secondary) ?? 0) / weeks
            let previous: Double? = before.map { list in (list.summary.first { $0.name == name }?.setCount(includeSecondary: secondary) ?? 0) / list.weeks }
            return SetRow(name: name, value: value, previous: previous)
        }
        return rows.filter { $0.value > 0 || ($0.previous ?? 0) > 0 }.sorted(by: rowOrder)
    }

    private func rowOrder(_ a: SetRow, _ b: SetRow) -> Bool {
        if a.value != b.value { return a.value > b.value }
        let left = a.previous ?? 0, right = b.previous ?? 0
        return left != right ? left > right : a.name < b.name
    }

    // MARK: Volume

    @ViewBuilder private var volumeView: some View {
        let monthly = days == 0 || days > 120
        let muscles = current.filter { $0.volume > 0 }.sorted { $0.volume > $1.volume }
        // A muscle chosen in another range that has nothing here would leave the card empty with no way back.
        let muscle = muscles.contains { $0.name == self.muscle } ? self.muscle : nil
        let buckets = history.credits.buckets(muscle: muscle, since: since, until: .now, monthly: monthly, calendar: .current)
        let span = (buckets.last?.start ?? .now).timeIntervalSince(buckets.first?.start ?? .now)
        let values = buckets.map { unit.display($0.volume) }
        // The period in progress is shown but left out of the average, and the headline starts on the last full one.
        let complete = buckets.count > 1 ? Array(values.dropLast()) : values
        let selected = selectedDate.flatMap { date in buckets.lastIndex { $0.start <= date } } ?? (buckets.count > 1 ? buckets.count - 2 : 0)
        if values.allSatisfy({ $0 == 0 }) {
            EmptyState(symbol: "scalemass", text: "No weight and reps logged in this range.", compact: true)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button("All muscles") { self.muscle = nil }.buttonStyle(ChipStyle(selected: muscle == nil, onCard: true))
                    ForEach(muscles) { row in Button(row.name) { self.muscle = row.name }.buttonStyle(ChipStyle(selected: muscle == row.name, onCard: true)) }
                }.padding(.horizontal, 1)
            }
            let average = complete.reduce(0, +) / Double(max(complete.count, 1))
            VStack(alignment: .leading, spacing: 2) {
                Text("\(short(values[selected])) \(unit.rawValue)").font(.figure(28)).foregroundStyle(.primary)
                Text(bucketCaption(buckets, values: values, index: selected, monthly: monthly)).font(.caption).foregroundStyle(.secondary)
                Text("Average \(short(average)) \(unit.rawValue) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
                    BarMark(x: .value(monthly ? "Month" : "Week", bucket.start, unit: monthly ? .month : .weekOfYear), y: .value("Volume", values[index]))
                        .foregroundStyle(color).opacity(selectedDate == nil || index == selected ? 1 : 0.45).cornerRadius(3)
                }
                RuleMark(y: .value("Average", average)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1))
            }
            .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(short(amount)) } }
                }
            }
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: monthly && span <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span)) } }
            .frame(height: 200)
            .accessibilityLabel("\(monthly ? "Monthly" : "Weekly") volume\(muscle.map { " for \($0)" } ?? ""), average \(short(average)) \(unit.rawValue)")
            let total = muscles.reduce(0) { $0 + $1.volume }
            let areas = volumeAreas(muscles)
            Text("By area").font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 0) {
                ForEach(areas, id: \.name) { area in
                    listRow(area.name, detail: "\(short(unit.display(area.volume) / weeks)) \(unit.rawValue) a week", share: total > 0 ? area.volume / total : 0)
                    if area.name != areas.last?.name { Divider() }
                }
            }
            Text("By muscle").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
            VStack(spacing: 0) {
                ForEach(muscles) { row in
                    listRow(row.name, detail: "\(short(unit.display(row.volume) / weeks)) \(unit.rawValue) a week", share: total > 0 ? row.volume / total : 0)
                    if row.id != muscles.last?.id { Divider() }
                }
            }
        }
    }

    /// Each area's volume (Chest, Back, Shoulders, Arms, Legs, Core, Other), the most first.
    private func volumeAreas(_ muscles: [MuscleSummary]) -> [(name: String, volume: Double)] {
        var totals: [String: Double] = [:]
        for muscle in muscles { totals[MuscleGroups.area(of: muscle.name), default: 0] += muscle.volume }
        let areas: [(name: String, volume: Double)] = totals.map { (name: $0.key, volume: $0.value) }
        return areas.sorted { a, b in a.volume != b.volume ? a.volume > b.volume : a.name < b.name }
    }

    private func bucketCaption(_ buckets: [MuscleBucket], values: [Double], index: Int, monthly: Bool) -> String {
        if index == buckets.count - 1, buckets.count > 1 { return monthly ? "This month so far" : "This week so far" }
        let label = monthly ? buckets[index].start.formatted(.dateTime.month(.wide).year()) : "Week of \(buckets[index].start.formatted(.dateTime.month(.abbreviated).day()))"
        guard index > 0, values[index - 1] > 0 else { return label }
        let change = (values[index] - values[index - 1]) / values[index - 1] * 100
        guard abs(change) >= 0.5 else { return "\(label) · same as the \(monthly ? "month" : "week") before" }
        return "\(label) · \(change >= 0 ? "up" : "down") \(number(abs(change), decimals: 0))% on the \(monthly ? "month" : "week") before"
    }

    /// 48k, 4.8k, or 480: volume reads at a glance.
    private func short(_ value: Double) -> String {
        value >= 10_000 ? "\(number(value / 1000, decimals: 0))k" : value >= 1000 ? "\(number(value / 1000, decimals: 1))k" : number(value, decimals: 0)
    }

    private func listRow(_ name: String, detail: String, share: Double, color: Color? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    if let color { Circle().fill(color).frame(width: 9, height: 9) }
                    Text(name).font(.headline)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary).padding(.leading, color == nil ? 0 : 17)
            }
            Spacer()
            Text("\(number(share * 100, decimals: 0))%").monospacedDigit()
        }.padding(.vertical, 8).accessibilityElement(children: .combine)
    }
}

extension AppStore {
    /// Gives an older library's starter exercises their specific muscles, once. A lifter's own changes stay.
    func refineStarterMusclesOnce() {
        guard !storageBlocked, data.settings.muscleRevision == nil else { return }
        perform { $0.refineStarterMuscles() }
    }

    /// Gives lifts with a unit of their own the app's unit (`TrainingData.clearExerciseUnits`).
    func clearExerciseUnits() {
        guard !storageBlocked, data.exercises.contains(where: { $0.unit != nil }) else { return }
        perform { $0.clearExerciseUnits() }
    }
}
