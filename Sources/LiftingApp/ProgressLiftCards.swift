import SwiftUI
import Charts
import LiftingCore

/// Several lifts on one chart, each in its slot's color. The legend switches each line on and off.
struct CompareCard: View {
    @Environment(\.colorScheme) private var scheme
    static let measures: [Metric] = [.estimatedMax, .weight, .volume]
    /// The measures offered: `measures`, and the body weight ratio once there are weigh-ins.
    let measures: [Metric]
    let lifts: [ComparedLift]
    /// The lifts in the menu, A to Z.
    let choices: [Exercise]
    let tracks: [ProgressTrack]
    let unit: WeightUnit
    /// Six lifts are compared; another can be added once one is removed.
    let full: Bool
    @Binding var measure: Metric
    @Binding var range: ProgressRange
    let setCompared: (UUID, Bool) -> Void
    let toggleShown: (UUID) -> Void
    let showOne: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) { liftsMenu; Spacer(minLength: 0); measureMenu }
                VStack(alignment: .leading, spacing: 8) { liftsMenu; measureMenu }
            }
            ProgressLineChart(tracks: tracks, metric: measure, unit: unit, height: 270, showsLegend: false, labelsLineEnds: true, emptyText: emptyText)
            legend
            RangeMenu(range: $range)
        }
        .card(padding: 16)
    }

    private var emptyText: String {
        if lifts.isEmpty { return "No lifts chosen." }
        return lifts.contains(where: \.on) ? "No logged values in this range." : "No lifts shown."
    }

    private var liftsMenu: some View {
        let compared = Set(lifts.map(\.exercise.id))
        return Menu {
            Button("One Lift at a Time", systemImage: "chart.xyaxis.line", action: showOne)
                .accessibilityIdentifier("progress.oneLift")
            Section("Compare up to \(compareLimit) lifts") {
                ForEach(choices) { lift in
                    Toggle(lift.name, isOn: Binding(get: { compared.contains(lift.id) }, set: { setCompared(lift.id, $0) }))
                        .disabled(full && !compared.contains(lift.id))
                        #if os(iOS)
                        .menuActionDismissBehavior(.disabled)
                        #endif
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lifts.isEmpty ? "Choose lifts" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
                    .font(.title3.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1).contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
        }
        .compactMenu()
        .accessibilityLabel("Compared lifts")
        .accessibilityValue(lifts.isEmpty ? "None" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
        .accessibilityIdentifier("progress.lifts")
    }

    private var measureMenu: some View {
        Menu { Picker("Measure", selection: $measure) { ForEach(measures) { Text($0.title).tag($0) } } } label: {
            HStack(spacing: 4) {
                Text(measure == .estimatedMax ? "Est. 1RM" : measure.title)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(Color.secondary).fixedSize()
        }
        .compactMenu()
        .accessibilityLabel("Measure").accessibilityValue(measure.title).accessibilityIdentifier("progress.measure")
    }

    /// The legend doubles as the switch for each compared lift.
    private var legend: some View {
        let showsLightDays = tracks.contains { track in track.points.contains { track.light.contains($0.id) } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 2) {
            ForEach(lifts, id: \.exercise.id) { lift in
                let color = progressColor(lift.slot, scheme: scheme)
                Button { toggleShown(lift.exercise.id) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(lift.on ? color : .clear).overlay(Circle().strokeBorder(lift.on ? color : Color.secondary.opacity(0.6), lineWidth: 1.5)).frame(width: 9, height: 9)
                        Text(lift.exercise.name).font(.footnote).foregroundStyle(lift.on ? Color.primary : Color.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lift.exercise.name).accessibilityValue(lift.on ? "Shown" : "Hidden").accessibilityHint("Shows or hides this lift on the chart")
            }
            if showsLightDays {
                HStack(spacing: 7) {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("Light day").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

/// One lift at a time: its latest value, the change over the range, and its chart.
struct LiftCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let lift: Exercise
    /// The lifts in the menu, A to Z.
    let lifts: [Exercise]
    let history: ProgressHistory
    let unit: WeightUnit
    let programID: UUID?
    @Binding var liftID: UUID
    @Binding var measure: Metric
    @Binding var range: ProgressRange
    /// Switches the card to several lifts on one chart; nil on the lift's own screen.
    var compare: (() -> Void)? = nil
    /// One day's plan of the lift; nil is all of them.
    var variantID: UUID? = nil
    /// The lift over all programs, which decides its best, as History's records do.
    var allTime: LiftSeries? = nil
    /// On the lift's own screen the title is the lift, so the card has no lift menu and no Details.
    var standalone = false
    /// The goal sheet, from a hold on the figure or the chart.
    @State private var goalRequest: GoalRequest?

    var body: some View {
        let series = history.series(lift.id, variantID: variantID, metric: measure)
        let points = series.points(since: range.since)
        VStack(alignment: .leading, spacing: 16) {
            if standalone {
                figureRow(series)
                figures(series, points: points).padding(.top, -12)
            } else {
                liftMenu
                VStack(alignment: .leading, spacing: 4) {
                    // The measure's name sits beside the figure it names; tapping the figure moves to the next measure.
                    figureRow(series)
                    figures(series, points: points)
                }
            }
            // One chart for every lift, plan, measure, and range, so Charts moves its marks from one to the next.
            LiftChart(lift: lift, series: series, points: points, allTimeBest: allTimeBest(series), range: range, unit: unit,
                      sessions: history.data(for: lift.id).sessions, counting: history.counting, variantID: variantID, goal: lift.goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil })
                .longPress(goalAction, teaches: .goal, perform: requestGoal)
            HStack(spacing: 8) {
                RangeMenu(range: $range)
                Spacer(minLength: 8)
                if !standalone { details }
            }
        }
        .card(padding: 16)
        .sheet(item: $goalRequest) { LiftGoalSheet(request: $0).environmentObject(store) }
    }

    private var goalAction: String { lift.goal == nil ? "Set Goal" : "Edit Goal" }
    /// Opens the goal sheet on the goal's measure, or on the card's when there is none.
    private func requestGoal() { goalRequest = GoalRequest(id: lift.id, measure: lift.goal?.metric ?? measure) }

    /// The change over the range, and under it the lift's goal.
    private func figures(_ series: LiftSeries, points: [ProgressPoint]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            summary(series, points: points).contentTransition(.numericText())
            if let goal = lift.goal, let metric = goal.metric { goalLine(goal, metric: metric) }
        }
        .font(.subheadline)
    }

    /// "Goal 315 lb · 20 lb to go" from the best across all programs, or "reached" once it is met. A goal on another
    /// measure than the card's starts with that measure's name.
    private func goalLine(_ goal: LiftGoal, metric: Metric) -> some View {
        let target = goal.shown(in: unit)
        let name = metric == measure ? "Goal" : "\(metric == .estimatedMax ? "Est. 1RM" : metric.title) goal"
        let best = goalBest(ProgressHistory.current(store.data).series(lift.id, metric: metric))
        return GoalLine(title: "\(name) \(measureText(target, metric: metric, unit: unit))",
                        progress: best.map { GoalProgress(goal: target, best: $0, lowerIsBetter: metric.lowerIsBetter) },
                        left: { measureFigure($0, metric: metric) == "0" ? nil : measureText($0, metric: metric, unit: unit) })
            .accessibilityIdentifier("progress.goal")
    }

    private var liftMenu: some View {
        Menu {
            if let compare {
                Button("Compare Lifts", systemImage: "chart.line.uptrend.xyaxis", action: compare)
                    .accessibilityIdentifier("progress.compare")
                Divider()
            }
            Picker("Lift", selection: $liftID.animatedSet()) { ForEach(lifts) { Text($0.name).tag($0.id) } }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lift.name).font(.title3.weight(.semibold)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
        }
        .compactMenu()
        .accessibilityLabel("Lift").accessibilityValue(lift.name).accessibilityIdentifier("progress.lift")
    }

    /// The figure with its measure's menu beside it. At accessibility text sizes the menu goes under the figure, so
    /// the figure has the card's width.
    private func figureRow(_ series: LiftSeries) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            latest(series).longPress(goalAction, teaches: .goal, perform: requestGoal)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            measureMenu
        }
    }

    @ViewBuilder private var measureMenu: some View {
        let measures = history.measures(for: lift)
        let label = HStack(spacing: 4) {
            Text(measure == .estimatedMax ? "Est. 1RM" : measure.title)
            if measures.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)) }
        }
        // Under the figure at accessibility sizes, a long name wraps rather than running past the card.
        .font(.subheadline).foregroundStyle(Color.secondary).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        if measures.count > 1 {
            Menu { Picker("Measure", selection: $measure.animatedSet()) { ForEach(measures) { Text($0.title).tag($0) } } } label: { label }
                .compactMenu()
                .accessibilityLabel("Measure").accessibilityValue(measure.title).accessibilityIdentifier("progress.measure")
        } else {
            label
        }
    }

    /// The latest regular session's value: "234 lb", "12 reps". With more than one measure to show, a tap moves to
    /// the next one; the measure menu beside it names the measure and chooses one directly.
    @ViewBuilder private func latest(_ series: LiftSeries) -> some View {
        let measures = history.measures(for: lift)
        let value = series.latest.map { measureText($0.value, metric: measure, unit: unit) } ?? "None"
        let figure = HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let latest = series.latest {
                Text(measureFigure(latest.value, metric: measure)).font(.figure(34)).foregroundStyle(Color.primary).contentTransition(.numericText())
                Text(measureUnit(latest.value, metric: measure, unit: unit)).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            } else {
                Text("–").font(.figure(34)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        if measures.count > 1 {
            Button {
                let index = measures.firstIndex(of: measure) ?? -1
                withAnimation(.snappy) { measure = measures[(index + 1) % measures.count] }
            } label: {
                // At least 44 points to tap, taking no extra room.
                figure.padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: measure) { _, _ in store.data.settings.haptics }
            .accessibilityLabel("Latest \(measure.title)").accessibilityValue(value)
            .accessibilityHint("Shows the next measure").accessibilityIdentifier("progress.latest")
        } else {
            figure.accessibilityElement(children: .ignore)
                .accessibilityLabel("Latest \(measure.title)").accessibilityValue(value)
        }
    }

    /// The change over the range, "+12 lb in 3 months", then "· best ever" when the latest is the best.
    private func summary(_ series: LiftSeries, points: [ProgressPoint]) -> Text {
        let first = points.first { !series.light.contains($0.id) }?.date
        let phrase = rangePhrase(range, from: first)
        let lead: Text
        if let change = TrainingData.change(points, light: series.light) {
            if let text = changeText(change, metric: measure, unit: unit) {
                lead = Text("\(text) \(phrase)").foregroundStyle(isUp(change, metric: measure) ? palette.completed : Color.secondary)
            } else {
                lead = Text("No change \(phrase)").foregroundStyle(Color.secondary)
            }
        } else if points.isEmpty {
            // The lift's own last workout, which the measure may have no value for.
            let last = variantID == nil ? history.latestSession(lift.id) : history.data(for: lift.id).liftSessions(exerciseID: lift.id, variantID: variantID).last
            lead = Text(last.map { "Last trained \(shortDate($0.date))" } ?? "").foregroundStyle(Color.secondary)
        } else {
            lead = Text(points.count == 1 ? "One session \(phrase)" : "Too few sessions to compare").foregroundStyle(Color.secondary)
        }
        guard let best = allTimeBest(series) else { return lead }
        if best.id == series.latest?.id { return Text("\(lead)\(Text(" · best ever").foregroundStyle(palette.best))") }
        return Text("\(lead)\(Text(" · best \(measureText(best.value, metric: measure, unit: unit))").foregroundStyle(palette.best))")
    }

    /// The best across all programs when the card has them, as History's records judge it.
    private func allTimeBest(_ series: LiftSeries) -> ProgressPoint? { (allTime ?? series).best }

    private var details: some View {
        NavigationLink { ExerciseProgress(exerciseID: lift.id, programID: programID) } label: {
            HStack(spacing: 3) {
                Text("Details")
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(palette.action)
            .frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("progress.details")
    }
}

/// A lift's measure over the range: a line through its regular sessions with a light fill under it, light days
/// as hollow points off the line, and its all-time best as a dot in the Best color. Tapping or sliding shows a
/// session's sets.
private struct LiftChart: View {
    @Environment(\.palette) private var palette
    let lift: Exercise
    let series: LiftSeries
    /// The range's points, oldest first.
    let points: [ProgressPoint]
    /// The best that `LiftCard` names, drawn in the Best color when it is one of `points`.
    let allTimeBest: ProgressPoint?
    let range: ProgressRange
    let unit: WeightUnit
    /// The lift's sessions in scope, for a selected session's sets.
    let sessions: [Session]
    let counting: SetCounting
    /// The plan charted, whose sets a selected session lists; nil is all of them.
    let variantID: UUID?
    /// The lift's goal in this measure, as shown.
    var goal: Double? = nil
    @State private var selectedDate: Date?
    private static let height: CGFloat = 200

    private var regular: [ProgressPoint] { points.filter { !series.light.contains($0.id) } }
    private var light: [ProgressPoint] { points.filter { series.light.contains($0.id) } }
    /// The all-time best, when it falls in the range.
    private var best: ProgressPoint? { allTimeBest.flatMap { best in points.contains { $0.id == best.id } ? best : nil } }
    private var selected: ProgressPoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
    /// The axis's length, which picks its date labels: the range, or across all of history the drawn axis, which
    /// runs on to today however long ago the lift was last trained.
    private var span: TimeInterval {
        range == .all ? dateDomain.upperBound.timeIntervalSince(dateDomain.lowerBound) : Double(range.rawValue) * 86_400
    }
    private var dateDomain: ClosedRange<Date> {
        let end = max(Date.now, points.last?.date ?? .now)
        let start = range == .all ? points.first?.date ?? end : range.since
        let padding = max(end.timeIntervalSince(start) * 0.03, 43_200)
        return start.addingTimeInterval(-padding)...end.addingTimeInterval(padding)
    }
    private var valueDomain: ClosedRange<Double> {
        // The goal is in range too, so its line shows however far off it is.
        let values = points.map(\.value) + [goal].compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 1
        // At least a pound, kilogram, or rep of room either side; a body weight ratio moves in hundredths.
        let padding = max((high - low) * 0.2, max(abs(high) * 0.05, series.metric == .bodyWeightRatio ? 0.05 : 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...(high + padding)
    }

    var body: some View {
        Group {
            if points.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.xyaxis.line").font(.title)
                    Text("No logged values in this range.").font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: Self.height)
            } else {
                chart
            }
        }
        // A selection belongs to the lift and range it was made in.
        .onChange(of: [lift.id] + points.map(\.id)) { _, _ in selectedDate = nil }
    }

    private var chart: some View {
        let domain = valueDomain
        let selection = selected
        return Chart {
            if let goal { goalRule(goal, label: measureFigure(goal, metric: series.metric), color: palette.best, in: domain) }
            ForEach(regular) { point in
                area(point, base: domain.lowerBound)
                line(point)
            }
            ForEach(light) { point in
                dot(point) { Circle().strokeBorder(palette.action, lineWidth: 1.5).background(Circle().fill(palette.card)).frame(width: 8, height: 8) }
            }
            // A single session has no line to sit on.
            if regular.count == 1, let only = regular.first {
                dot(only) { Circle().fill(palette.action).frame(width: 8, height: 8) }
            }
            if let best {
                dot(best) { Circle().fill(palette.best).frame(width: 7, height: 7).padding(2).background(Circle().fill(palette.card)) }
            }
            if let selection {
                RuleMark(x: .value("Date", selection.date))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                dot(selection) { Circle().fill(palette.action).frame(width: 10, height: 10).padding(2).background(Circle().fill(palette.card)) }
                    // Below a point in the top half and above one in the bottom half, so it never covers the point.
                    .annotation(position: selection.value > (domain.lowerBound + domain.upperBound) / 2 ? .bottom : .top, spacing: 8,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { readout(selection) }
            }
        }
        .chartXScale(domain: dateDomain)
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: axisDateFormat(span: span))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let value = mark.as(Double.self) { Text(axisText(value)) } }
            }
        }
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: Self.height)
        .accessibilityLabel("\(lift.name), \(series.metric.title) by date")
        .accessibilityIdentifier("progress.chart")
    }

    private func area(_ point: ProgressPoint, base: Double) -> some ChartContent {
        AreaMark(x: .value("Date", point.date), yStart: .value("Base", base), yEnd: .value(series.metric.title, point.value))
            // Monotone, so the curve never rises past a session that was actually lifted.
            .interpolationMethod(.monotone)
            .foregroundStyle(LinearGradient(colors: [palette.action.opacity(0.2), palette.action.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }

    private func line(_ point: ProgressPoint) -> some ChartContent {
        LineMark(x: .value("Date", point.date), y: .value(series.metric.title, point.value))
            .interpolationMethod(.monotone)
            .foregroundStyle(palette.action)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }

    private func dot<Symbol: View>(_ point: ProgressPoint, @ViewBuilder symbol: () -> Symbol) -> some ChartContent {
        PointMark(x: .value("Date", point.date), y: .value(series.metric.title, point.value)).symbol(symbol: symbol)
    }

    /// The session's value, date, and sets: "238 lb", "Nov 20", "225 × 5, 5, 5".
    private func readout(_ point: ProgressPoint) -> some View {
        // The sets logged as the lift's type now, the ones the point was drawn from (`TrainingData.measuredMode`).
        let items = sessions.first { $0.id == point.id }?.exercises.filter { $0.logs(lift.id, variantID: variantID, as: lift.mode) && $0.hasLoggedWork(counting) } ?? []
        return VStack(alignment: .leading, spacing: 2) {
            Text(measureText(point.value, metric: series.metric, unit: unit)).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(series.light.contains(point.id) ? "\(shortDate(point.date)) · light day" : shortDate(point.date)).font(.caption).foregroundStyle(.secondary)
            ForEach(items) { item in Text(setsText(item, unit: unit)).font(.caption).monospacedDigit() }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(palette.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("progress.selection")
    }

    private func axisText(_ value: Double) -> String { axisFigure(value, metric: series.metric) }
}

/// Volume reads in thousands on an axis: "12k".
func axisFigure(_ value: Double, metric: Metric) -> String {
    if metric == .bodyWeightRatio { return number(value, decimals: 2) }
    guard metric == .volume, abs(value) >= 1000 else { return number(value) }
    return "\(number(value / 1000, decimals: abs(value) >= 10_000 ? 0 : 1))k"
}

/// One lift's values for one measure: a point per workout across all its tracks, oldest first, in the app's unit.
struct LiftSeries {
    let metric: Metric
    let points: [ProgressPoint]
    /// Deloads and light days: drawn off the line, and left out of the latest value, the best, and the change.
    let light: Set<UUID>
    /// The latest regular session.
    let latest: ProgressPoint?
    /// The best regular session, once there are two to compare.
    let best: ProgressPoint?

    init(metric: Metric, points: [ProgressPoint], light: Set<UUID>) {
        self.metric = metric; self.points = points; self.light = light
        let regular = points.filter { !light.contains($0.id) }
        latest = regular.last
        best = regular.count >= 2 ? TrainingData.bestPoint(regular) : nil
    }

    func points(since: Date) -> [ProgressPoint] { points.filter { $0.date >= since } }
}

/// A measure's figure: estimates whole, weights as on the keypad, volume grouped by thousands, reps as logged.
func measureFigure(_ value: Double, metric: Metric) -> String {
    switch metric {
    case .weight: return weightNumber(value)
    case .estimatedMax: return number(value, decimals: 0)
    case .bodyWeightRatio: return number(value, decimals: 2)
    case .volume: return grouped(value)
    case .topReps: return repsText(value)
    default: return number(value)
    }
}

private func measureUnit(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .topReps ? (value == 1 ? "rep" : "reps") : metric == .bodyWeightRatio ? "× body weight" : unit.rawValue
}

/// "234 lb", "12,400 lb", "12 reps", "1.42×".
func measureText(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .bodyWeightRatio ? "\(measureFigure(value, metric: metric))×" : "\(measureFigure(value, metric: metric)) \(measureUnit(value, metric: metric, unit: unit))"
}

/// "+12 lb", "−2.5 kg", "+2 reps"; nil when the change rounds to nothing.
func changeText(_ change: Double, metric: Metric, unit: WeightUnit) -> String? {
    guard measureFigure(abs(change), metric: metric) != "0" else { return nil }
    return "\(change > 0 ? "+" : "−")\(measureText(abs(change), metric: metric, unit: unit))"
}

/// Up once rounded as it is shown.
func isUp(_ change: Double, metric: Metric) -> Bool { change > 0 && measureFigure(change, metric: metric) != "0" }

/// "in 3 months", or across all of history "since Mar 2024".
private func rangePhrase(_ range: ProgressRange, from first: Date?) -> String {
    switch range {
    case .month: return "in a month"
    case .quarter: return "in 3 months"
    case .year: return "in a year"
    case .all: return first.map { "since \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "so far"
    }
}

/// "Dec 3", with the year when it is not this year: "Dec 3, 2025".
func shortDate(_ date: Date) -> String {
    Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
}
