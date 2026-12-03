import SwiftUI
import Charts
import LiftingCore

/// The Muscles view's ranges, in whole weeks so averages cover whole weeks.
enum MuscleWindow: Int, CaseIterable, Identifiable {
    case week = 7, month = 28, quarter = 84, year = 364, all = 0
    var id: Int { rawValue }
    var title: String {
        switch self { case .week: return "7D"; case .month: return "4W"; case .quarter: return "12W"; case .year: return "1Y"; case .all: return "All" }
    }
    /// From the start of today, so cached results hold for the day.
    var since: Date {
        self == .all ? .distantPast : Calendar.current.date(byAdding: .day, value: -rawValue, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
    }
    /// Bars per month past three months.
    var monthly: Bool { self == .year || self == .all }
    /// Whole weeks averaged; 0 is every week since the first workout.
    var weeks: Int { rawValue / 7 }
}

/// How the week or month in progress is drawn: lighter, and marked as partial.
enum PartialBar {
    static let opacity = 0.35
    static func label(monthly: Bool) -> String { monthly ? "This month so far" : "This week so far" }
}

/// Training by muscle: weekly sets against a target and the period before, or volume over time.
struct MuscleAnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.colorScheme) var scheme
    let programID: UUID?
    @AppStorage("muscles.range") private var window = MuscleWindow.month
    @AppStorage("muscles.volume") private var volume = false
    /// The muscle the volume chart shows, kept across launches; empty means all muscles.
    @AppStorage("muscles.muscle") private var savedMuscle = ""
    private var muscle: String? {
        get { savedMuscle.isEmpty ? nil : savedMuscle }
        nonmutating set { savedMuscle = newValue ?? "" }
    }
    @State private var selectedDate: Date?

    private var unit: WeightUnit { store.data.settings.unit }
    private var secondary: Bool { store.data.settings.countsSecondaryMuscles }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        VStack(alignment: .leading, spacing: 16) {
            // Before any strength set is logged, one line in place of the controls.
            if history.credits.isEmpty {
                EmptyState(symbol: "figure.strengthtraining.traditional", text: programID == nil ? "No strength sets logged." : "No strength sets logged in this program.", compact: true)
            } else {
                Picker("Range", selection: $window) { ForEach(MuscleWindow.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("muscles.range")
                Picker("Measure", selection: $volume) { Text("Sets").tag(false); Text("Volume").tag(true) }
                    .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("muscles.measure")
                if volume { volumeView(history) } else { setsView(history) }
            }
        }
        .onChange(of: window) { _, _ in selectedDate = nil }
        .onChange(of: muscle) { _, _ in selectedDate = nil }
    }

    // MARK: Sets

    @ViewBuilder private func setsView(_ history: ProgressHistory) -> some View {
        // 7D is the last seven days' total; the other ranges average the whole weeks before this one.
        let weekly: (current: [String: Double], previous: [String: Double]?, span: MuscleSpan?) = window == .week
            ? { let sets = history.weeklySets(days: 7, secondary: secondary); return (sets.current, sets.previous, nil) }()
            : history.fullWeekSets(weeks: window.weeks, secondary: secondary)
        Toggle("Count secondary muscles as ½ set", isOn: Binding(get: { secondary }, set: { value in store.perform { $0.settings.countsSecondaryMuscles = value } }))
            .font(.subheadline).accessibilityIdentifier("muscles.secondary")
        if weekly.current.isEmpty && (weekly.previous ?? [:]).isEmpty {
            EmptyState(symbol: "figure.strengthtraining.traditional", text: "No strength sets logged in this range.", compact: true)
        } else {
            let rows = MuscleRows.make(current: weekly.current, previous: weekly.previous, settings: store.data.settings, history: history)
            Text(setsCaption(weekly.span)).font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 4) {
                ForEach(rows.rows) { row in
                    NavigationLink { MuscleScreen(muscle: row.name, programID: programID) } label: {
                        MuscleBarRow(row: row, scale: rows.scale, spokenUnit: window == .week ? "sets in the last 7 days" : "sets a week", spokenPrevious: "in the period before")
                    }.buttonStyle(.plain).accessibilityIdentifier("muscles.row.\(row.name)")
                }
            }.accessibilityIdentifier("muscles.chart")
            MuscleLegend(previous: weekly.previous != nil ? "Period before" : nil, target: rows.rows.contains { $0.target != nil })
            Divider()
            NavigationLink { MuscleTargetsView() } label: {
                HStack {
                    Text("Targets").foregroundStyle(.primary)
                    Spacer()
                    Text(targetText(store.data.settings.defaultMuscleTarget, suffix: " a week")).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }.font(.subheadline).padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("muscles.targets")
        }
    }

    /// "Average sets a week, last 4 full weeks".
    private func setsCaption(_ span: MuscleSpan?) -> String {
        guard let span else { return "Sets, last 7 days" }
        return span.inProgress ? "Sets this week so far" : "Average sets a week, last \(counted(span.weeks, "full week"))"
    }

    // MARK: Volume

    @ViewBuilder private func volumeView(_ history: ProgressHistory) -> some View {
        let monthly = window.monthly
        // Rates read the same whole weeks as Sets; the chart adds the week in progress, drawn as partial.
        let span: MuscleSpan? = window == .week ? nil : history.credits.fullWeeks(window.weeks, now: .now, calendar: .current)
        let since = span?.start ?? window.since
        let muscles = history.credits.summary(since: since, until: .now.addingTimeInterval(1)).filter { $0.volume > 0 }.sorted { $0.volume > $1.volume }
        let shares = span.map { span in history.credits.summary(since: span.start, until: span.end).filter { $0.volume > 0 }.sorted { $0.volume > $1.volume } } ?? muscles
        // A muscle chosen in another range that has nothing here would leave the card empty with no way back.
        let muscle = muscles.contains { $0.name == self.muscle } ? self.muscle : nil
        let buckets = history.muscleBuckets(muscle: muscle, since: since, monthly: monthly)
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
            let width = (buckets.last?.start ?? .now).timeIntervalSince(buckets.first?.start ?? .now)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(grouped(values[selected])) \(unit.rawValue)").font(.title2.weight(.semibold)).monospacedDigit().foregroundStyle(.primary)
                Text(bucketCaption(buckets.map(\.start), values: values, index: selected, monthly: monthly)).font(.caption).foregroundStyle(.secondary)
                Text("Average \(grouped(average)) \(unit.rawValue) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary)
            }
            Chart {
                ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
                    let partial = buckets.count > 1 && index == buckets.count - 1
                    BarMark(x: .value(monthly ? "Month" : "Week", bucket.start, unit: monthly ? .month : .weekOfYear), y: .value("Volume", values[index]))
                        .foregroundStyle(progressColor(0, scheme: scheme).opacity(partial ? PartialBar.opacity : 1)).opacity(selectedDate == nil || index == selected ? 1 : 0.45).cornerRadius(3)
                }
                if complete.count > 1 { RuleMark(y: .value("Average", average)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1)) }
            }
            .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                    AxisValueLabel { if let amount = value.as(Double.self) { Text(grouped(amount)) } }
                }
            }
            .chartYAxisLabel(unit.rawValue, position: .topLeading)
            .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: monthly && width <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: width)) } }
            .frame(height: 200)
            .accessibilityLabel("\(monthly ? "Monthly" : "Weekly") volume\(muscle.map { " for \($0)" } ?? "")")
            .accessibilityValue("Average \(grouped(average)) \(unit == .lb ? "pounds" : "kilograms") a \(monthly ? "month" : "week")")
            if buckets.count > 1 { PartialBarLegend(monthly: monthly) }
            // Each muscle's share of the volume, the only by-muscle view of volume.
            let total = shares.reduce(0) { $0 + $1.volume }
            let weeks = span.map { Double($0.weeks) } ?? trainedWeeks(history.credits.first?.date, since: since)
            VStack(spacing: 0) {
                ForEach(shares) { row in
                    let rate = unit.display(row.volume) / (monthly ? weeks * 7 / 30.44 : weeks)
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.name).font(.headline)
                            Text("\(grouped(rate)) \(unit.rawValue) a \(monthly ? "month" : "week")").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }
                        Spacer()
                        Text("\(number(total > 0 ? row.volume / total * 100 : 0, decimals: 0))%").monospacedDigit()
                    }.padding(.vertical, 8).accessibilityElement(children: .combine)
                    if row.id != shares.last?.id { Divider() }
                }
            }
        }
    }

    /// Weeks of history in a window, never fewer than one, so a window reaching back past the first workout is
    /// not diluted.
    private func trainedWeeks(_ first: Date?, since: Date) -> Double {
        guard let first else { return 1 }
        return max(1, Date.now.timeIntervalSince(max(first, since)) / (7 * 86_400))
    }

    private func bucketCaption(_ starts: [Date], values: [Double], index: Int, monthly: Bool) -> String {
        if index == starts.count - 1, starts.count > 1 { return monthly ? "This month so far" : "This week so far" }
        let label = monthly ? starts[index].formatted(.dateTime.month(.wide).year()) : "Week of \(shortDate(starts[index]))"
        guard index > 0, values[index - 1] > 0 else { return label }
        let change = (values[index] - values[index - 1]) / values[index - 1] * 100
        return "\(label) · \(change >= 0 ? "up" : "down") \(number(abs(change), decimals: 0))% on the \(monthly ? "month" : "week") before"
    }
}

/// "10–20", or "None".
func targetText(_ target: MuscleTarget?, suffix: String = "") -> String {
    guard let target, !target.isNone else { return "None" }
    return "\(number(target.low))–\(number(target.high))\(suffix)"
}

// MARK: Rows

struct MuscleRow: Identifiable {
    let name: String
    let value: Double
    let previous: Double?
    let target: MuscleTarget?
    var id: String { name }
}

@MainActor enum MuscleRows {
    /// Every muscle with a target, even at zero, and any muscle with sets now or before, in body order. The
    /// scale reaches the largest value, earlier value, or target, plus a tenth, rounded up to a multiple of 5.
    static func make(current: [String: Double], previous: [String: Double]?, settings: LiftingCore.Settings, history: ProgressHistory) -> (rows: [MuscleRow], scale: Double) {
        var names = Set(current.keys)
        if let previous { names.formUnion(previous.keys) }
        names.formUnion(history.muscleNames.filter { settings.muscleTarget(for: $0) != nil })
        let rows = MuscleGroups.sorted(Array(names)).map { name in
            MuscleRow(name: name, value: current[name] ?? 0, previous: previous.map { $0[name] ?? 0 }, target: settings.muscleTarget(for: name))
        }
        let largest = rows.flatMap { [$0.value, $0.previous ?? 0, $0.target?.high ?? 0] }.max() ?? 0
        return (rows, max(5, (largest * 1.1 / 5).rounded(.up) * 5))
    }
}

/// A muscle's sets as a bar against its target band, with a mark at the period before.
struct MuscleBarRow: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: MuscleRow
    let scale: Double
    /// What the value counts, aloud: "sets a week".
    let spokenUnit: String
    let spokenPrevious: String
    @ScaledMetric(relativeTo: .subheadline) private var nameWidth = 92.0
    @ScaledMetric(relativeTo: .subheadline) private var valueWidth = 38.0

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { name; Spacer(); value; chevron }
                    bars
                }
            } else {
                HStack(spacing: 10) {
                    name.frame(width: nameWidth, alignment: .leading)
                    bars
                    value.frame(width: valueWidth, alignment: .trailing)
                    chevron
                }
            }
        }
        .padding(.vertical, 6).contentShape(Rectangle())
        .accessibilityElement(children: .ignore).accessibilityLabel(row.name).accessibilityValue(spoken)
    }

    private var name: some View { Text(row.name).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8) }
    private var value: some View { Text(number(row.value, decimals: 1)).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
    private var chevron: some View { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary) }

    private func x(_ value: Double, _ width: CGFloat) -> CGFloat { width * min(1, max(0, value / scale)) }

    private var bars: some View {
        GeometryReader { geometry in
            let x = { (value: Double) in self.x(value, geometry.size.width) }
            ZStack(alignment: .leading) {
                if let target = row.target {
                    RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10))
                        .frame(width: max(2, x(target.high) - x(target.low))).offset(x: x(target.low))
                }
                if row.value > 0 {
                    UnevenRoundedRectangle(cornerRadii: .init(bottomTrailing: 4, topTrailing: 4)).fill(progressColor(0, scheme: scheme))
                        .frame(width: max(2, x(row.value)), height: 12)
                }
                if let previous = row.previous {
                    Capsule().fill(Color.secondary).frame(width: 2, height: 20).offset(x: x(previous) - 1)
                }
            }.frame(maxHeight: .infinity)
        }.frame(height: 20)
    }

    private var spoken: String {
        var parts = ["\(number(row.value, decimals: 1)) \(spokenUnit)."]
        if let target = row.target {
            let status: String
            switch target.status(row.value) { case .under: status = "under"; case .within: status = "in range"; case .over: status = "over" }
            parts.append("Target \(number(target.low)) to \(number(target.high)), \(status).")
        }
        if let previous = row.previous { parts.append("\(number(previous, decimals: 1)) \(spokenPrevious).") }
        return parts.joined(separator: " ")
    }
}

/// The legend entry for a lighter bar at the end of a chart: the week or month in progress.
struct PartialBarLegend: View {
    @Environment(\.colorScheme) private var scheme
    let monthly: Bool
    var body: some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(progressColor(0, scheme: scheme).opacity(PartialBar.opacity)).frame(width: 14, height: 8)
            Text(PartialBar.label(monthly: monthly))
        }.font(.caption).foregroundStyle(.secondary).accessibilityElement(children: .combine)
    }
}

/// Each item only when it is on screen.
struct MuscleLegend: View {
    @Environment(\.colorScheme) private var scheme
    var current = "This period"
    var previous: String?
    var target: Bool
    var body: some View {
        FlowLayout(spacing: 16) {
            item(current) { RoundedRectangle(cornerRadius: 2).fill(progressColor(0, scheme: scheme)).frame(width: 14, height: 8) }
            if let previous { item(previous) { Capsule().fill(Color.secondary).frame(width: 2, height: 14) } }
            if target { item("Target") { RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(scheme == .dark ? 0.16 : 0.10)).frame(width: 14, height: 10) } }
        }
        .accessibilityElement(children: .combine)
    }
    private func item<Mark: View>(_ title: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 6) { mark(); Text(title) }.font(.caption).foregroundStyle(.secondary)
    }
}

extension AppStore {
    /// Gives an older library's starter exercises their specific muscles, once. A lifter's own changes stay.
    func refineStarterMusclesOnce() {
        guard !storageBlocked, data.settings.muscleRevision == nil else { return }
        perform { $0.refineStarterMuscles() }
    }
}
