import SwiftUI
import Charts
import LiftingCore

/// Weigh-ins over time, with a 7-day average so one heavy morning doesn't swing the trend.
/// The latest weigh-in before a workout sets the load of its bodyweight exercises.
struct BodyWeightView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.colorScheme) var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let since: Date
    @State private var editing: BodyWeightEntry?
    /// The goal sheet, from a hold on the weight or the chart.
    @State private var settingGoal = false
    var body: some View {
        let unit = store.data.settings.unit
        let history = BodyWeightHistory.current(store.data.bodyWeights)
        let entries = history.entries.filter { $0.date >= since }
        let trend = history.trend.filter { $0.date >= since }
        let goal = store.data.settings.bodyWeightGoal
        VStack(alignment: .leading, spacing: 14) {
            if let latest = history.entries.last { latestWeight(latest, history: history, shown: trend, goal: goal, unit: unit) }
            if entries.isEmpty {
                EmptyState(symbol: "scalemass", text: history.entries.isEmpty ? "No weigh-ins yet." : "No weigh-ins in this range.", compact: true)
                    .frame(height: 200).accessibilityIdentifier("bodyweight.chart")
            } else {
                chart(entries, trend: trend, goal: goal, unit: unit)
            }
            logButton(history.entries)
            weighIns(entries, unit: unit)
        }
        // The goal holds are on the latest weight and the chart, both there once a weigh-in is logged.
        .preference(key: GestureHintsKey.self, value: history.entries.isEmpty ? [] : [.bodyGoal])
        .sheet(item: $editing) { BodyWeightEditor(entry: $0).environmentObject(store) }
        .sheet(isPresented: $settingGoal) { BodyWeightGoalSheet().environmentObject(store) }
    }

    /// The latest weigh-in, which opens today's, over the 7-day average of the range shown and the goal.
    private func latestWeight(_ latest: BodyWeightEntry, history: (entries: [BodyWeightEntry], trend: [BodyWeightTrend]), shown trend: [BodyWeightTrend], goal: BodyWeightGoal?, unit: WeightUnit) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // At accessibility text sizes the date goes under the weight, so the weight has the card's width.
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
            layout {
                // The weight is the way in to today's weigh-in: the one logged today, or a new one.
                let today = history.entries.last { Calendar.current.isDateInToday($0.date) }
                Button { editing = today ?? BodyWeightEntry(date: .now, kilograms: latest.kilograms) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(number(unit.display(latest.kilograms))) \(unit.rawValue)").font(.figure(28)).foregroundStyle(Color.primary).contentTransition(.numericText())
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Image(systemName: today == nil ? "plus.circle.fill" : "pencil.circle.fill").font(.title3).foregroundStyle(palette.action)
                    }
                    // At least 44 points to tap, taking no extra room.
                    .padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(today == nil ? "Log Body Weight" : "Edit Today's Weigh-in")
                .accessibilityValue("\(number(unit.display(latest.kilograms))) \(unit.rawValue)")
                .accessibilityIdentifier("bodyweight.latest")
                .longPress(goalAction, teaches: .bodyGoal) { settingGoal = true }
                if !typeSize.isAccessibilitySize { Spacer() }
                Text(latest.date, format: .dateTime.month(.abbreviated).day().year()).font(.subheadline).foregroundStyle(.secondary)
            }
            if let summary = trendSummary(trend, unit: unit) { Text(summary).font(.subheadline).foregroundStyle(.secondary).contentTransition(.numericText()) }
            if let goal { goalLine(goal, current: history.trend.last?.average, unit: unit) }
        }
    }

    /// The weigh-ins and their 7-day average, with the goal as a line across, and under them what each mark is.
    @ViewBuilder private func chart(_ entries: [BodyWeightEntry], trend: [BodyWeightTrend], goal: BodyWeightGoal?, unit: WeightUnit) -> some View {
        let color = progressColor(0, scheme: scheme)
        let days = xDomain(entries)
        let span = days.upperBound.timeIntervalSince(days.lowerBound)
        let shownGoal = goal.map { unit.display($0.kilograms) }
        let values = yDomain(entries, trend: trend, goal: shownGoal, unit: unit)
        Chart {
            if let shownGoal { goalRule(shownGoal, label: number(shownGoal), color: palette.best, in: values) }
            ForEach(entries) { entry in
                // A lone weigh-in has no average line over it, so it is drawn solid.
                PointMark(x: .value("Date", entry.date), y: .value("Weigh-in", unit.display(entry.kilograms)))
                    .foregroundStyle(entries.count == 1 ? color : color.opacity(0.45)).symbolSize(entries.count == 1 ? 60 : 22)
            }
            ForEach(trend, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("7-day average", unit.display(point.average)))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
            }
        }
        .chartXScale(domain: days)
        .chartYScale(domain: values)
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(.primary.opacity(0.1)); AxisValueLabel() } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(.primary.opacity(0.06)); AxisValueLabel(format: axisDateFormat(span: span)) } }
        .chartYAxisLabel(unit.rawValue, position: .topLeading)
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 200)
        .accessibilityLabel("Body weight: weigh-ins and 7-day average").accessibilityIdentifier("bodyweight.chart")
        .longPress(goalAction, teaches: .bodyGoal) { settingGoal = true }
        if entries.count > 1 {
            HStack(spacing: 16) {
                HStack(spacing: 6) { Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7); Text("Weigh-in") }
                HStack(spacing: 6) { Capsule().fill(color).frame(width: 14, height: 2); Text("7-day average") }
            }.font(.caption).foregroundStyle(.secondary)
        }
    }

    /// The weight above opens today's weigh-in, logged or new, and a new one can take any date. Until the
    /// first weigh-in this is the way to log one; once today's is logged, it logs one for an earlier day.
    @ViewBuilder private func logButton(_ all: [BodyWeightEntry]) -> some View {
        if all.isEmpty {
            Button { editing = BodyWeightEntry(date: .now, kilograms: 0) } label: {
                Label("Log Body Weight", systemImage: "plus")
            }.buttonStyle(FieldButtonStyle()).accessibilityIdentifier("bodyweight.log")
        } else if let latest = all.last, all.contains(where: { Calendar.current.isDateInToday($0.date) }) {
            Button { editing = BodyWeightEntry(date: Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now, kilograms: latest.kilograms) } label: {
                Label("Log Earlier Weigh-in", systemImage: "plus")
            }.buttonStyle(FieldButtonStyle()).accessibilityIdentifier("bodyweight.earlier")
        }
    }

    /// Every weigh-in in the range, the newest first. A tap edits one.
    private func weighIns(_ entries: [BodyWeightEntry], unit: WeightUnit) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(entries.reversed().enumerated()), id: \.element.id) { index, entry in
                if index > 0 { Divider() }
                Button { editing = entry } label: {
                    HStack {
                        Text(entry.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year()).foregroundStyle(Color.primary)
                        Spacer()
                        Text("\(number(unit.display(entry.kilograms))) \(unit.rawValue)").monospacedDigit().foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.removeBodyWeight(entry.id) } } } }
            }
        }
    }

    private var goalAction: String { store.data.settings.bodyWeightGoal == nil ? "Set Goal" : "Edit Goal" }

    /// "Goal 180 lb · 3.2 lb to go" from the 7-day average.
    private func goalLine(_ goal: BodyWeightGoal, current: Double?, unit: WeightUnit) -> some View {
        GoalLine(title: "Goal \(number(unit.display(goal.kilograms))) \(unit.rawValue)", progress: current.map(goal.progress),
                 left: { number(unit.display($0)) == "0" ? nil : "\(number(unit.display($0))) \(unit.rawValue)" })
            .font(.subheadline).accessibilityIdentifier("body.goal")
    }

    /// The weigh-ins' dates; a lone weigh-in is drawn inside the range (or the two weeks before it) rather than alone.
    private func xDomain(_ entries: [BodyWeightEntry]) -> ClosedRange<Date> {
        let first = entries.first?.date ?? .now, last = entries.last?.date ?? .now
        guard entries.count == 1 else { return first...max(last, first.addingTimeInterval(86_400)) }
        let start = since == .distantPast ? first.addingTimeInterval(-14 * 86_400) : min(since, first)
        return start...max(Date.now, first.addingTimeInterval(86_400))
    }

    /// The weights shown, and the goal so its line shows, with room above and below, at least a pound or kilogram
    /// either side.
    private func yDomain(_ entries: [BodyWeightEntry], trend: [BodyWeightTrend], goal: Double?, unit: WeightUnit) -> ClosedRange<Double> {
        let values = entries.map { unit.display($0.kilograms) } + trend.map { unit.display($0.average) } + [goal].compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 0
        let room = max(1, (high - low) * 0.1)
        return (low - room)...(high + room)
    }

    /// The latest 7-day average, and its weekly rate of change once there are two weeks to measure.
    private func trendSummary(_ trend: [BodyWeightTrend], unit: WeightUnit) -> String? {
        guard let last = trend.last else { return nil }
        let average = "7-day average \(number(unit.display(last.average), decimals: 1)) \(unit.rawValue)"
        guard let first = trend.first, trend.count >= 3 else { return average }
        let weeks = last.date.timeIntervalSince(first.date) / (7 * 86_400)
        guard weeks >= 2 else { return average }
        let rate = unit.display(last.average - first.average) / weeks
        if abs(rate) < 0.05 { return "\(average) · steady" }
        return "\(average) · \(rate < 0 ? "down" : "up") \(number(abs(rate), decimals: 1)) \(unit.rawValue) a week"
    }
}

/// Weigh-ins in date order and their 7-day averages, kept until the weigh-ins change.
@MainActor enum BodyWeightHistory {
    private static var cache: (source: [BodyWeightEntry], entries: [BodyWeightEntry], trend: [BodyWeightTrend])?
    static func current(_ source: [BodyWeightEntry]) -> (entries: [BodyWeightEntry], trend: [BodyWeightTrend]) {
        if let cache, cache.source == source { return (cache.entries, cache.trend) }
        var data = TrainingData(); data.bodyWeights = source
        let result = (entries: source.sorted { $0.date < $1.date }, trend: data.bodyWeightTrend())
        cache = (source, result.entries, result.trend)
        return result
    }
}

/// The body weight goal on the keypad, in the lifter's unit, and Remove Goal.
private struct BodyWeightGoalSheet: View {
    @EnvironmentObject private var store: AppStore
    var body: some View {
        let unit = store.data.settings.unit
        let goal = store.data.settings.bodyWeightGoal
        GoalSheet(title: "Body Weight", hasGoal: goal != nil, remove: { _ = store.perform { try $0.setBodyWeightGoal(nil) } }) {
            GoalValueRow(value: goal.map { "\(number(unit.display($0.kilograms))) \(unit.rawValue)" }) {
                let store = self.store, step = unit == .kg ? 0.5 : 1
                // The step keys start from the 7-day average, on the step.
                let average = store.data.currentBodyWeight.map { (unit.display($0) / step).rounded() * step }
                return NumericEdit(title: "Goal", value: goal.map { unit.display($0.kilograms) }, base: average, step: step, maximum: unit.display(1000)) { value in
                    withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.setBodyWeightGoal(value.map(unit.kilograms)) } }
                }
            }
        }
    }
}

struct BodyWeightEditor: View {
    @EnvironmentObject var store: AppStore
    @Draft var entry: BodyWeightEntry
    private var saved: BodyWeightEntry? { store.data.bodyWeights.first { $0.id == entry.id } }
    private var isNew: Bool { saved == nil }
    /// The weigh-in to save: the user's changes applied to the weigh-in as it is now.
    private var edited: BodyWeightEntry { _entry.applied(to: saved ?? entry, \.kilograms, \.date) }
    var body: some View {
        let unit = store.data.settings.unit
        DraftEditor(valid: entry.isValid, changed: _entry.changed,
                    saveID: "bodyweight.save", confirmation: isNew ? "Add" : nil, save: { withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.saveBodyWeight(edited) } } }) { close in
            ThemedForm {
                Section {
                    NumberRow("Weight (\(unit.rawValue))", value: $entry.kilograms, factor: unit.kilograms(1))
                    DatePicker("Date", selection: $entry.date, in: ...Date.now)
                }
                if !isNew {
                    Section { Button("Delete Weigh-in", role: .destructive) { if withAnimation(.snappy(duration: 0.35), { store.perform { $0.removeBodyWeight(entry.id) } }) { close() } } }
                }
            }.formStyle(.grouped).navigationTitle(isNew ? "Log Body Weight" : "Weigh-in").inlineTitle()
        }.presentationDetents([.medium, .large])
    }
}
