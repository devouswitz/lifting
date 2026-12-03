import SwiftUI
import Charts
import LiftingCore

/// Weigh-ins over time, with a 7-day average so one heavy morning doesn't swing the trend.
/// The latest weigh-in before a workout sets the load of its bodyweight exercises.
struct BodyWeightView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.colorScheme) var scheme
    @Binding var range: ProgressRange
    @State private var editing: BodyWeightEntry?
    @State private var selectedDate: Date?

    var body: some View {
        let unit = store.data.settings.unit
        let history = BodyWeightHistory.current(store.data.bodyWeights)
        let since = range.since
        let entries = history.entries.filter { $0.date >= since }
        let trend = history.trend.filter { $0.date >= since }
        let color = progressColor(0, scheme: scheme)
        VStack(alignment: .leading, spacing: 14) {
            if !history.entries.isEmpty { ProgressRangePicker(range: $range) }
            if let latest = history.entries.last {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("\(number(unit.display(latest.kilograms))) \(unit.rawValue)").font(.title2.weight(.semibold)).monospacedDigit()
                        Spacer()
                        Text(latest.date, format: .dateTime.month(.abbreviated).day().year()).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let summary = trendSummary(trend, unit: unit) { Text(summary).font(.subheadline).foregroundStyle(.secondary) }
                }.accessibilityElement(children: .combine)
            } else {
                EmptyState(symbol: "scalemass", text: "No body weight logged.", compact: true)
            }
            if !history.entries.isEmpty && entries.isEmpty {
                Text("No weigh-ins in this range.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
            }
            if entries.count > 1 { chart(entries, trend: trend, color: color, unit: unit) }
            Button { editing = BodyWeightEntry(date: .now, kilograms: history.entries.last?.kilograms ?? 0) } label: {
                Label("Log Body Weight", systemImage: "plus")
            }.buttonStyle(FieldButtonStyle()).accessibilityIdentifier("bodyweight.log")
            LazyVStack(spacing: 0) {
                ForEach(Array(entries.reversed().enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    SwipeToDelete(deleteLabel: "Delete weigh-in", action: { store.perform { $0.removeBodyWeight(entry.id) } }) {
                        Button { editing = entry } label: {
                            HStack {
                                Text(entry.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year()).foregroundStyle(Color.primary)
                                Spacer()
                                Text("\(number(unit.display(entry.kilograms))) \(unit.rawValue)").monospacedDigit().foregroundStyle(.secondary)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).background(palette.card)
                    }
                    .contextMenu { Button("Delete", systemImage: "trash", role: .destructive) { store.perform { $0.removeBodyWeight(entry.id) } } }
                }
            }
        }
        .onChange(of: range) { _, _ in selectedDate = nil }
        .sheet(item: $editing) { BodyWeightEditor(entry: $0).environmentObject(store) }
    }

    @ViewBuilder private func chart(_ entries: [BodyWeightEntry], trend: [BodyWeightTrend], color: Color, unit: WeightUnit) -> some View {
        let selected = selectedDate.flatMap { date in entries.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) } }
        let span = (entries.last?.date ?? .now).timeIntervalSince(entries.first?.date ?? .now)
        Chart {
            ForEach(entries) { entry in
                PointMark(x: .value("Date", entry.date), y: .value("Weigh-in", unit.display(entry.kilograms)))
                    .foregroundStyle(color.opacity(selected == nil || selected?.id == entry.id ? 0.45 : 0.25)).symbolSize(selected?.id == entry.id ? 60 : 22)
            }
            ForEach(trend, id: \.date) { point in
                LineMark(x: .value("Date", point.date), y: .value("7-day average", unit.display(point.average)))
                    .foregroundStyle(color).lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
            }
            if let selected {
                RuleMark(x: .value("Selected date", selected.date)).foregroundStyle(Color.secondary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(.primary.opacity(0.1)); AxisValueLabel() } }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisGridLine().foregroundStyle(.primary.opacity(0.06)); AxisValueLabel(format: axisDateFormat(span: span)) } }
        .chartYAxisLabel(unit.rawValue, position: .topLeading)
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        .frame(height: 200)
        .accessibilityLabel("Body weight: weigh-ins and 7-day average")
        .accessibilityValue(spokenSummary(entries, trend: trend, unit: unit))
        HStack(spacing: 16) {
            HStack(spacing: 6) { Circle().fill(color.opacity(0.45)).frame(width: 7, height: 7); Text("Weigh-in") }
            HStack(spacing: 6) { Capsule().fill(color).frame(width: 14, height: 2); Text("7-day average") }
        }.font(.caption).foregroundStyle(.secondary)
        if let selected {
            VStack(alignment: .leading, spacing: 6) {
                Text(selected.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().year()).font(.caption).foregroundStyle(.secondary)
                Text("Weigh-in \(number(unit.display(selected.kilograms))) \(unit.rawValue)").font(.subheadline.weight(.semibold)).monospacedDigit()
                if let average = trend.last(where: { $0.date <= selected.date })?.average {
                    Text("7-day average \(number(unit.display(average), decimals: 1)) \(unit.rawValue)").font(.subheadline).monospacedDigit()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(palette.field, in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
    }

    private func spokenSummary(_ entries: [BodyWeightEntry], trend: [BodyWeightTrend], unit: WeightUnit) -> String {
        let word = unit == .lb ? "pounds" : "kilograms"
        guard let latest = entries.last else { return "" }
        var parts = ["Latest \(number(unit.display(latest.kilograms))) \(word)."]
        if let average = trend.last?.average {
            var line = "7-day average \(number(unit.display(average), decimals: 1))"
            if let rate = weeklyRate(trend, unit: unit) { line += abs(rate) < 0.05 ? ", steady" : ", \(rate < 0 ? "down" : "up") \(number(abs(rate), decimals: 1)) \(word) a week" }
            parts.append(line + ".")
        }
        return parts.joined(separator: " ")
    }

    /// Change in the 7-day average a week, once there are two weeks to measure.
    private func weeklyRate(_ trend: [BodyWeightTrend], unit: WeightUnit) -> Double? {
        guard let first = trend.first, let last = trend.last, trend.count >= 3 else { return nil }
        let weeks = last.date.timeIntervalSince(first.date) / (7 * 86_400)
        guard weeks >= 2 else { return nil }
        return unit.display(last.average - first.average) / weeks
    }

    /// The latest 7-day average, and its weekly rate of change once there are two weeks to measure.
    private func trendSummary(_ trend: [BodyWeightTrend], unit: WeightUnit) -> String? {
        guard let last = trend.last else { return nil }
        let average = "7-day average \(number(unit.display(last.average), decimals: 1)) \(unit.rawValue)"
        guard let rate = weeklyRate(trend, unit: unit) else { return average }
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

struct BodyWeightEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var entry: BodyWeightEntry
    @State private var deleted = false
    private var isNew: Bool { !store.data.bodyWeights.contains { $0.id == entry.id } }
    var body: some View {
        let unit = store.data.settings.unit
        DraftEditor(valid: entry.isValid && !deleted, changed: !deleted && (isNew || store.data.bodyWeights.first { $0.id == entry.id } != entry),
                    saveID: "bodyweight.save", confirmation: isNew ? "Add" : nil, save: { store.perform { try $0.saveBodyWeight(entry) } }) {
            ThemedForm {
                StoreErrorRow()
                Section {
                    NumberRow("Weight (\(unit.rawValue))", value: $entry.kilograms, factor: unit.kilograms(1))
                    DatePicker("Date", selection: $entry.date)
                }
                if !isNew {
                    Section { Button("Delete Weigh-in", role: .destructive) { if store.perform({ $0.removeBodyWeight(entry.id) }) { deleted = true; dismiss() } } }
                }
            }.formStyle(.grouped).navigationTitle(isNew ? "Log Body Weight" : "Weigh-in").inlineTitle()
        }.presentationDetents([.medium, .large])
    }
}

/// Body Weight on its own screen, reached from a bodyweight lift that has no load to chart.
struct BodyWeightScreen: View {
    @Environment(\.palette) private var palette
    @AppStorage("progress.range") private var range = ProgressRange.quarter
    var body: some View {
        ScrollView {
            BodyWeightView(range: $range).card().padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }
        .background(palette.background)
        .navigationTitle("Body Weight").inlineTitle()
    }
}
