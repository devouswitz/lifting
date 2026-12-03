import SwiftUI
import LiftingCore

// MARK: Text

/// "190 lb × 7"; bodyweight sets as entered: "BW × 12", "+25 lb × 8".
func liftSetText(_ set: LiftSet, mode: ExerciseMode, unit: WeightUnit) -> String {
    "\(recordWeightText(set.weight, mode: mode, unit: unit)) × \(set.reps)"
}

/// A set's weight as a record names it: "190 lb", "BW", "+25 lb".
func recordWeightText(_ weight: Double?, mode: ExerciseMode, unit: WeightUnit) -> String {
    if mode == .bodyweight {
        let load = loadText(weight, mode: .bodyweight, unit: unit) ?? "BW"
        return load == "BW" ? load : "\(load) \(unit.rawValue)"
    }
    return "\(number(unit.display(weight ?? 0))) \(unit.rawValue)"
}

/// A weight read aloud: "190 pounds".
func spokenWeight(_ kilograms: Double, unit: WeightUnit, decimals: Int = 1) -> String {
    "\(number(unit.display(kilograms), decimals: decimals)) \(unit == .lb ? "pounds" : "kilograms")"
}

/// An estimate, whole: estimates are not exact.
func estimateText(_ kilograms: Double, unit: WeightUnit) -> String { "\(number(unit.display(kilograms), decimals: 0)) \(unit.rawValue)" }

/// The size of a rise: whole from 1 up, one decimal below.
private func riseText(_ value: Double) -> String { number(value, decimals: abs(value) < 1 ? 1 : 0) }

/// What a record beat, by kind: "Heaviest, up 5 lb", "Est. 1RM 234 lb, up 4", "Most reps at 190 lb, up 1".
func recordKindText(_ kind: RecordKind, value: Double, previous: Double, weight: Double?, mode: ExerciseMode, unit: WeightUnit) -> String {
    switch kind {
    case .weight: return "Heaviest, up \(riseText(unit.display(value) - unit.display(previous))) \(unit.rawValue)"
    case .estimatedMax: return "Est. 1RM \(estimateText(value, unit: unit)), up \(riseText(unit.display(value) - unit.display(previous)))"
    case .reps: return "Most reps at \(recordWeightText(weight, mode: mode, unit: unit)), up \(Int(value - previous))"
    }
}

private func spokenKind(_ kind: RecordKind, value: Double, previous: Double, weight: Double?, mode: ExerciseMode, unit: WeightUnit) -> String {
    switch kind {
    case .weight: return "Heaviest, up \(spokenWeight(value - previous, unit: unit))"
    case .estimatedMax: return "Estimated one rep max \(spokenWeight(value, unit: unit, decimals: 0)), up \(riseText(unit.display(value) - unit.display(previous)))"
    case .reps:
        let at = mode == .bodyweight && abs(weight ?? 0) < 0.00001 ? "body weight" : spokenWeight(weight ?? 0, unit: unit)
        return "Most reps at \(at), up \(Int(value - previous))"
    }
}

private func spokenSet(_ set: LiftSet, mode: ExerciseMode, unit: WeightUnit) -> String {
    if mode == .bodyweight, abs(set.weight ?? 0) < 0.00001 { return "body weight for \(set.reps)" }
    if mode == .bodyweight, let weight = set.weight { return "\(weight > 0 ? "plus" : "minus") \(spokenWeight(abs(weight), unit: unit)) for \(set.reps)" }
    return "\(spokenWeight(set.weight ?? 0, unit: unit)) for \(set.reps)"
}

// MARK: Trend line

/// A lift's trend on its own scale: small enough for forty rows, drawn as shapes rather than a chart.
struct TrendLine: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let points: [LiftPoint]
    /// The lift's best regular point in all history.
    let best: LiftPoint?
    /// The last point is the best ever.
    let atBest: Bool

    var body: some View {
        GeometryReader { geometry in
            let plotted = Self.thinned(points)
            let color = progressColor(0, scheme: scheme)
            let size = geometry.size
            if plotted.count == 1 {
                dot(atBest ? palette.best : color, size: atBest ? 6 : 5).position(x: size.width - 3, y: size.height / 2)
            } else if let first = plotted.first, let last = plotted.last {
                let scale = Scale(points: plotted, size: size, first: first.date, last: last.date)
                Path { path in
                    for (index, point) in plotted.enumerated() {
                        if index == 0 { path.move(to: scale.position(point)) } else { path.addLine(to: scale.position(point)) }
                    }
                }.stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                if !atBest, let best, best.date >= first.date, best.date <= last.date {
                    dot(palette.best, size: 4).position(scale.position(best))
                }
                dot(atBest ? palette.best : color, size: atBest ? 6 : 5).position(scale.position(last))
            }
        }
        .accessibilityHidden(true)
    }

    private func dot(_ color: Color, size: CGFloat) -> some View { Circle().fill(color).frame(width: size, height: size) }

    private struct Scale {
        let low: Double, high: Double, start: Date, span: TimeInterval, size: CGSize
        init(points: [LiftPoint], size: CGSize, first: Date, last: Date) {
            let values = points.map(\.value)
            let minimum = values.min() ?? 0, maximum = values.max() ?? 0
            let padding = (maximum - minimum) * 0.12
            low = minimum - padding; high = maximum + padding
            start = first; span = last.timeIntervalSince(first); self.size = size
        }
        func position(_ point: LiftPoint) -> CGPoint {
            // Inset by the largest dot's radius so dots at the edges are not clipped.
            let inset: CGFloat = 3
            let x = span > 0 ? inset + (size.width - 2 * inset) * point.date.timeIntervalSince(start) / span : size.width - inset
            let y = high > low ? inset + (size.height - 2 * inset) * (1 - (point.value - low) / (high - low)) : size.height / 2
            return CGPoint(x: x, y: y)
        }
    }

    /// Past 48 points, each of 48 equal slices of time keeps its highest value.
    static func thinned(_ points: [LiftPoint]) -> [LiftPoint] {
        guard points.count > 48, let first = points.first?.date, let last = points.last?.date, last > first else { return points }
        let span = last.timeIntervalSince(first)
        var slices: [Int: LiftPoint] = [:]
        for point in points {
            let slice = min(47, Int(point.date.timeIntervalSince(first) / span * 48))
            if slices[slice].map({ point.value > $0.value }) ?? true { slices[slice] = point }
        }
        return slices.keys.sorted().compactMap { slices[$0] }
    }
}

// MARK: Lift row

/// How the Lifts list is ordered.
enum LiftSort: String, CaseIterable, Identifiable {
    case recent, improved, stalled, name
    var id: String { rawValue }
    var title: String {
        switch self { case .recent: return "Recent"; case .improved: return "Most improved"; case .stalled: return "Longest since best"; case .name: return "Name" }
    }

    func sorted(_ rows: [LiftRow]) -> [LiftRow] {
        func recency(_ row: LiftRow) -> Date { row.series.latest?.date ?? .distantPast }
        func byRecency(_ a: LiftRow, _ b: LiftRow) -> Bool { recency(a) != recency(b) ? recency(a) > recency(b) : byName(a, b) }
        func byName(_ a: LiftRow, _ b: LiftRow) -> Bool { a.exercise.name.localizedStandardCompare(b.exercise.name) == .orderedAscending }
        switch self {
        case .recent: return rows.sorted(by: byRecency)
        case .name: return rows.sorted(by: byName)
        case .improved:
            // Percentage lifts first, then rep lifts, then lifts with no change.
            func group(_ row: LiftRow) -> Int { row.change == nil ? 2 : row.series.basis == .reps ? 1 : 0 }
            return rows.sorted { a, b in
                if group(a) != group(b) { return group(a) < group(b) }
                if let left = a.change, let right = b.change, left != right { return left > right }
                return byRecency(a, b)
            }
        case .stalled:
            // Among lifts trained in the last four weeks, the most sessions since their best first.
            let recent = Date.now.addingTimeInterval(-28 * 86_400)
            func stalled(_ row: LiftRow) -> Int? { recency(row) >= recent ? row.series.sinceBest : nil }
            return rows.sorted { a, b in
                switch (stalled(a), stalled(b)) {
                case let (left?, right?) where left != right: return left > right
                case (.some, nil): return true
                case (nil, .some): return false
                default: return byRecency(a, b)
                }
            }
        }
    }
}

/// One lift: its name and latest set, a small trend, and its change over the range.
struct LiftRowView: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let row: LiftRow
    let unit: WeightUnit
    let range: ProgressRange
    var showsTrend = true
    var sort: LiftSort = .recent
    @ScaledMetric(relativeTo: .caption) private var trendWidth = 64.0
    @ScaledMetric(relativeTo: .caption) private var trendHeight = 28.0
    @ScaledMetric(relativeTo: .subheadline) private var trailingWidth = 78.0

    private var series: LiftSeries { row.series }
    private var atBest: Bool { series.sinceBest == 0 && row.points.last?.id == series.latestPoint?.id }

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    title
                    if showsTrend { TrendLine(points: row.points, best: series.best, atBest: atBest).frame(height: 36) }
                    HStack(spacing: 8) {
                        Text(changeText).font(.subheadline.weight(.semibold)).monospacedDigit()
                        if let detail = detailText { Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
                        Spacer(minLength: 0)
                        chevron
                    }
                }
            } else {
                HStack(spacing: 12) {
                    title.frame(maxWidth: .infinity, alignment: .leading)
                    if showsTrend { TrendLine(points: row.points, best: series.best, atBest: atBest).frame(width: trendWidth, height: trendHeight) }
                    VStack(alignment: .trailing, spacing: 4) {
                        Text(changeText).font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(row.change == nil ? .tertiary : .primary)
                        Text(detailText ?? " ").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }.lineLimit(1).minimumScaleFactor(0.8).frame(width: trailingWidth, alignment: .trailing)
                    chevron
                }
            }
        }
        .padding(.vertical, 8).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.exercise.name).accessibilityValue(spokenSummary)
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(row.exercise.name).font(.headline).foregroundStyle(.primary).lineLimit(2)
            if let caption { Text(caption).font(.caption).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
    private var chevron: some View { Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary) }

    private var caption: String? {
        guard let latest = series.latest else { return nil }
        return [shortDate(latest.date), series.trendSet(latest).map { liftSetText($0, mode: row.exercise.mode, unit: unit) }].compactMap { $0 }.joined(separator: " · ")
    }
    private var changeText: String {
        guard let change = row.change else { return "–" }
        return series.basis == .reps ? repChangeText(change) : percentText(change)
    }
    private var detailText: String? {
        if sort == .stalled { return series.sinceBest.flatMap { $0 > 0 ? "Best \(counted($0, "session")) ago" : nil } }
        guard series.basis == .estimatedMax, let latest = series.latestPoint else { return nil }
        return "1RM \(estimateText(latest.value, unit: unit))"
    }
    private var spokenSummary: String {
        var parts: [String] = []
        if let latest = series.latest {
            let set = series.trendSet(latest).map { ", \(spokenSet($0, mode: row.exercise.mode, unit: unit))" } ?? ""
            parts.append("Latest \(latest.date.formatted(.dateTime.month(.wide).day()))\(set).")
        }
        if series.basis == .estimatedMax, let latest = series.latestPoint { parts.append("Estimated one rep max \(spokenWeight(latest.value, unit: unit, decimals: 0)).") }
        if let change = row.change {
            let size = series.basis == .reps ? counted(abs(Int(change.rounded())), "rep") : "\(number(abs(change * 100), decimals: abs(change) < 0.1 ? 1 : 0)) percent"
            parts.append(change == 0 ? "No change over \(range.name)." : "\(change > 0 ? "Up" : "Down") \(size) over \(range.name).")
        }
        if series.sessions.count > 1 {
            if series.sinceBest == 0 { parts.append("At its best.") }
            else if let best = series.best {
                let value = series.basis == .reps ? counted(Int(best.value), "rep") : spokenWeight(best.value, unit: unit, decimals: 0)
                parts.append("Best was \(value) on \(best.date.formatted(.dateTime.month(.wide).day().year())).")
            }
        }
        return parts.joined(separator: " ")
    }
}

// MARK: Records

/// A record: the star, the lift, the set, the date, and what it beat.
struct RecordRowView: View {
    @Environment(\.palette) private var palette
    let record: LiftRecord
    let name: String
    let mode: ExerciseMode
    let unit: WeightUnit

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: record.kind == .reps ? "star" : "star.fill").font(.subheadline).foregroundStyle(palette.best)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(2)
                    Spacer(minLength: 4)
                    Text(liftSetText(record.set, mode: mode, unit: unit)).font(.subheadline).monospacedDigit()
                    Text(shortDate(record.date)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Text(recordKindText(record.kind, value: record.value, previous: record.previous, weight: record.set.weight, mode: mode, unit: unit))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Record. \(name), \(spokenSet(record.set, mode: mode, unit: unit)), \(record.date.formatted(.dateTime.month(.wide).day())). \(spokenKind(record.kind, value: record.value, previous: record.previous, weight: record.set.weight, mode: mode, unit: unit)).")
    }
}

/// Record rows that open their lift.
struct RecordList: View {
    @EnvironmentObject var store: AppStore
    let records: [LiftRecord]
    let history: ProgressHistory
    let programID: UUID?
    var body: some View {
        ForEach(records) { record in
            NavigationLink { ExerciseProgress(exerciseID: record.exerciseID, programID: programID) } label: {
                RecordRowView(record: record, name: history.exerciseName(record.exerciseID), mode: history.data.exercise(record.exerciseID)?.mode ?? .strength, unit: store.data.settings.unit)
            }.buttonStyle(.plain)
            if record.id != records.last?.id { Divider() }
        }
    }
}

/// The newest weight and estimated 1RM records from the last 30 days, with a link to every record.
struct RecordsCard: View {
    let history: ProgressHistory
    let programID: UUID?
    var body: some View {
        let feed = history.recordFeed()
        if !feed.isEmpty {
            let cutoff = Date.now.addingTimeInterval(-30 * 86_400)
            // Weight and estimated 1RM records; rep records only when the month has nothing else.
            let month = feed.filter { $0.date >= cutoff }
            let heavy = month.filter { $0.kind != .reps }
            let recent = Array((heavy.isEmpty ? month : heavy).prefix(3))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Records").font(.headline)
                    Spacer()
                    NavigationLink { RecordsScreen(programID: programID) } label: {
                        HStack(spacing: 4) { Text("All"); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)) }.font(.subheadline)
                    }.accessibilityIdentifier("progress.records.all")
                }
                if recent.isEmpty {
                    Text("No records in the last 30 days.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                } else {
                    RecordList(records: recent, history: history, programID: programID)
                }
            }
            .card(padding: 16)
            .accessibilityIdentifier("progress.records")
        }
    }
}

/// Every record of every kind, newest first, by month.
struct RecordsScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    let programID: UUID?
    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID, includeHidden: false)
        let feed = history.recordFeed()
        let calendar = Calendar.current
        let months = Dictionary(grouping: feed) { calendar.dateInterval(of: .month, for: $0.date)?.start ?? $0.date }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if feed.isEmpty { EmptyState(symbol: "star", text: "No records yet.") }
                ForEach(months.keys.sorted(by: >), id: \.self) { month in
                    let records = months[month] ?? []
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(month, format: .dateTime.month(.wide).year()).font(.headline)
                            Spacer()
                            Text(counted(records.count, "record")).font(.caption).foregroundStyle(.secondary)
                        }.padding(.horizontal, 4)
                        VStack(alignment: .leading, spacing: 0) { RecordList(records: records, history: history, programID: programID) }.card(padding: 16)
                    }
                }
            }.padding(16).readableWidth()
        }
        .background(palette.background)
        .navigationTitle("Records").inlineTitle()
    }
}

// MARK: Lifts card

/// Every logged lift with its trend and change over the range, sortable and searchable.
struct LiftsCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    let history: ProgressHistory
    let programID: UUID?
    @Binding var range: ProgressRange
    var showsTrend = true
    @AppStorage("progress.liftSort") private var sort = LiftSort.recent
    @State private var search = ""

    var body: some View {
        let hidden = ProgressHistory.current(store.data, programID: programID).exercises.filter { $0.hiddenFromProgress == true }
        let all = history.liftRows(range: range)
        let rows = sort.sorted(all.filter { search.isEmpty || $0.exercise.name.localizedCaseInsensitiveContains(search) })
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Lifts").font(.headline)
                Spacer()
                Menu {
                    Picker("Sort", selection: $sort) { ForEach(LiftSort.allCases) { Text($0.title).tag($0) } }
                } label: {
                    HStack(spacing: 4) { Text(sort.title).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)) }.font(.subheadline)
                }.accessibilityLabel("Sort lifts").accessibilityValue(sort.title).accessibilityIdentifier("progress.sort")
            }
            ProgressRangePicker(range: $range)
            if all.count > 10 { SearchField(prompt: "Search lifts", text: $search) }
            if rows.isEmpty {
                if !all.isEmpty { EmptyState(symbol: "magnifyingglass", text: "No matching exercises.", compact: true) }
            } else {
                HStack {
                    Text("Lift")
                    Spacer()
                    Text(sort == .stalled ? "Change · Best" : "Change · Est. 1RM")
                }.font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(rows) { row in
                        NavigationLink { ExerciseProgress(exerciseID: row.id, programID: programID) } label: {
                            LiftRowView(row: row, unit: store.data.settings.unit, range: range, showsTrend: showsTrend, sort: sort)
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Hide from Progress", systemImage: "eye.slash") { store.setHiddenFromProgress(row.id, true) } }
                        .accessibilityIdentifier("progress.lift.\(row.exercise.name)")
                        if row.id != rows.last?.id { Divider() }
                    }
                }
            }
            if !hidden.isEmpty {
                Divider()
                HiddenExercisesRow(count: hidden.count, programID: programID)
            }
        }
        .card(padding: 16)
    }
}

/// The last row of the Lifts card, opening the exercises hidden from Progress.
struct HiddenExercisesRow: View {
    let count: Int
    let programID: UUID?
    var body: some View {
        NavigationLink { HiddenExercisesView(programID: programID) } label: {
            HStack {
                Text("Hidden exercises").foregroundStyle(.primary)
                Spacer()
                Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(.vertical, 7).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityIdentifier("progress.hidden")
    }
}

/// The Lifts card on its own screen, reached from the Week layout.
struct LiftsScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    let programID: UUID?
    @AppStorage("progress.range") private var range = ProgressRange.quarter
    var body: some View {
        ScrollView {
            LiftsCard(history: ProgressHistory.current(store.data, programID: programID, includeHidden: false), programID: programID, range: $range)
                .padding(16).readableWidth()
        }
        .background(palette.background)
        .navigationTitle("Lifts").inlineTitle()
    }
}

struct SearchField: View {
    @Environment(\.palette) private var palette
    let prompt: String
    @Binding var text: String
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain).accessibilityIdentifier("progress.search")
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(palette.field, in: Capsule())
    }
}

struct ProgressRangePicker: View {
    @Binding var range: ProgressRange
    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(ProgressRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityIdentifier("progress.range")
    }
}
