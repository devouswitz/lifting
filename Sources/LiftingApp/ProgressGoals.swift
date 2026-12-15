import SwiftUI
import Charts
import LiftingCore

/// A lift whose goal is being set, and the measure its sheet opens on: the goal's, or the chart's.
struct GoalRequest: Identifiable {
    let id: UUID
    let measure: Metric
}

/// The best so far toward a goal: of the regular sessions, or of every session when all were light.
func goalBest(_ series: LiftSeries) -> Double? {
    let regular = series.points.filter { !series.light.contains($0.id) }
    let values = (regular.isEmpty ? series.points : regular).map(\.value)
    return series.metric.lowerIsBetter ? values.min() : values.max()
}

/// A goal across a chart: a dashed line with its figure above the trailing end, or below it near the top.
func goalRule(_ value: Double, label: String, color: Color, in domain: ClosedRange<Double>) -> some ChartContent {
    let high = value > domain.lowerBound + (domain.upperBound - domain.lowerBound) * 0.85
    return RuleMark(y: .value("Goal", value))
        .foregroundStyle(color.opacity(0.85))
        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        .annotation(position: high ? .bottom : .top, alignment: .trailing, spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityLabel("Goal").accessibilityValue(label)
}

/// A lift's one goal: its measure, its value on the keypad in the lifter's unit, and Remove Goal.
struct LiftGoalSheet: View {
    @EnvironmentObject private var store: AppStore
    let request: GoalRequest
    @State private var measure: Metric
    init(request: GoalRequest) {
        self.request = request
        _measure = State(initialValue: request.measure)
    }

    private var exercise: Exercise? { store.data.exercise(request.id) }
    private var unit: WeightUnit { store.data.unit(for: request.id) }
    /// The measures the lift's card offers, with the goal's and the one the sheet opened on.
    private var measures: [Metric] {
        guard let exercise else { return [measure] }
        var offered = ProgressHistory.current(store.data).measures(for: exercise)
        for kept in [exercise.goal?.metric, request.measure].compactMap({ $0 }) where !offered.contains(kept) { offered.append(kept) }
        return offered
    }

    var body: some View {
        let goal = exercise?.goal
        let shown = goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil }
        GoalSheet(title: exercise?.name ?? "Goal", hasGoal: goal != nil, remove: { _ = store.perform { try $0.setGoal(nil, exerciseID: request.id) } }) {
            Picker("Measure", selection: $measure) { ForEach(measures) { Text($0.title).tag($0) } }
                .accessibilityIdentifier("goal.measure")
            GoalValueRow(value: shown.map { measureText($0, metric: measure, unit: unit) }, edit: edit)
        }
    }

    /// The goal in the chosen measure. Clearing it takes the goal away only when the goal is in that measure.
    private func edit() -> NumericEdit {
        let store = self.store, measure = self.measure, unit = self.unit, id = request.id
        let current = exercise?.goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil }
        // Assistance on a bodyweight lift is a negative load.
        let signed = measure == .weight && exercise?.mode == .bodyweight
        let step: Double, maximum: Double
        switch measure {
        case .volume: step = unit == .kg ? 250 : 500; maximum = 1_000_000
        case .topReps: step = 1; maximum = 10_000
        case .bodyWeightRatio: step = 0.05; maximum = 100
        default: step = unit == .kg ? 2.5 : 5; maximum = 10_000
        }
        // The step keys start from the best so far, on the step.
        let best = goalBest(ProgressHistory.current(store.data).series(id, metric: measure)).map { ($0 / step).rounded() * step }
        return NumericEdit(title: "Goal", context: exercise?.name, value: current, base: best, step: step, maximum: maximum,
                           integer: measure == .topReps, format: signed ? .signed : .number) { value in
            let goal = value.map { LiftGoal(metric: measure, shown: $0, unit: unit) }
            guard goal != nil || store.data.exercise(id)?.goal?.metric == measure else { return true }
            return withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.setGoal(goal, exerciseID: id) } }
        }
    }
}

/// A goal under the figures it is judged on: "Goal 315 lb · 20 lb to go", or "reached" once the best so far is at it
/// or past it.
struct GoalLine: View {
    @Environment(\.palette) private var palette
    /// "Goal 315 lb", "Est. 1RM goal 315 lb".
    let title: String
    /// Nil before there is anything to judge it on.
    let progress: GoalProgress?
    /// What is left as shown, "20 lb"; nil when it rounds to nothing, which reads as reached, as the figures round.
    let left: (Double) -> String?
    var body: some View {
        let lead = Text(title).foregroundStyle(palette.best)
        let text: Text
        if case .remaining(let value)? = progress, let shown = left(value) {
            text = Text("\(lead)\(Text(" · \(shown) to go").foregroundStyle(Color.secondary))")
        } else if progress != nil {
            text = Text("\(lead)\(Text(" · reached").foregroundStyle(palette.completed))")
        } else {
            text = lead
        }
        return text.contentTransition(.numericText())
    }
}

/// A goal's sheet: what sets it, Remove Goal while there is one, and Done.
struct GoalSheet<Content: View>: View {
    let title: String
    let hasGoal: Bool
    let remove: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        NavigationStack {
            ThemedForm {
                Section { content }
                if hasGoal {
                    Section {
                        Button("Remove Goal", role: .destructive) { withAnimation(.snappy(duration: 0.35)) { remove() } }
                            .accessibilityIdentifier("goal.remove")
                    }
                }
            }
            .formStyle(.grouped).navigationTitle(title).inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("goal.done") } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A goal's value in a form row; a tap opens the keypad.
struct GoalValueRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    /// "315 lb"; nil is none.
    let value: String?
    let edit: () -> NumericEdit
    @State private var editing: NumericEdit?
    var body: some View {
        Button { editing = edit() } label: {
            LabeledContent("Goal") {
                Text(value ?? "None").monospacedDigit().foregroundStyle(value == nil ? Color.secondary : palette.best).contentTransition(.numericText())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("goal.value")
        .sheet(item: $editing) { NumberEditor(edit: $0).environmentObject(store) }
    }
}
