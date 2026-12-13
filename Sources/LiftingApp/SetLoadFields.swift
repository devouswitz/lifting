import SwiftUI
import LiftingCore

struct SetLoadFields: View {
    @Binding var plan: SetPlan
    let unit: WeightUnit
    let mode: ExerciseMode
    var suggestedWeight: Double?
    var body: some View {
        let title = mode == .bodyweight ? "Added Weight (\(unit.rawValue))" : "Weight (\(unit.rawValue))"
        Section(plan.kind == .warmup ? "Warm-up weight" : "Weight") {
            Picker("Based on", selection: $plan.load.animatedSet()) { ForEach(LoadRule.allCases) { Text($0.title).tag($0) } }
            switch plan.load {
            case .working:
                NumberRow(title, value: $plan.weightOverride, placeholder: suggestedWeight.map { weightNumber(unit.display($0)) } ?? "Suggested",
                          factor: unit.kilograms(1), signed: mode == .bodyweight)
            case .percent:
                PercentControl(title: "Percent of working set", value: $plan.percent, range: 0...1000)
            case .fixed:
                NumberRow(title, value: $plan.fixedWeight, factor: unit.kilograms(1), signed: mode == .bodyweight)
            case .none: EmptyView()
            }
        }
    }
}
