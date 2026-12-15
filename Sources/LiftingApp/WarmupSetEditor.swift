import SwiftUI
import LiftingCore

/// A warm-up's details, trimmed to what a warm-up uses: its load and reps up front, rest and type below,
/// and RPE, time, and distance folded away.
struct WarmupSetEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Binding var plan: SetPlan
    var badge: String? = nil
    var name: String? = nil
    /// The exercise's unit; nil is the app's.
    var unit: WeightUnit? = nil
    var mode: ExerciseMode = .strength
    /// The resolved weight, shown under the percentage.
    var weight: Double? = nil
    var loggedSet: Binding<LoggedSet>? = nil
    /// Delete Set. It deletes the set and closes the details.
    var remove: (() -> Void)? = nil
    /// Converts the set to a drop or MYO set with the lifter's setup, as its number's list does.
    var convert: ((Technique) -> Void)? = nil
    @State private var editing: Edit?
    @State private var more = false
    private enum Edit: Identifiable {
        case keypad(NumericEdit), reps
        var id: String { if case .keypad(let edit) = self { return "keypad.\(edit.id)" }; return "reps" }
    }
    private var shownUnit: WeightUnit { unit ?? store.data.settings.unit }

    var body: some View {
        ThemedForm {
            Section {
                HStack(spacing: 12) {
                    tile(load.title, load.value, load.caption, action: load.edit.map { edit in { editing = .keypad(edit) } })
                    tile("Reps", plan.repTarget.map(displayTarget) ?? "–", repCaption) { editing = .reps }
                }
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Section {
                Picker("Warm-up weight", selection: $plan.load.animatedSet()) {
                    Text("% of working").tag(LoadRule.percent)
                    Text("Fixed weight").tag(LoadRule.fixed)
                    if plan.load == .working { Text("Working").tag(LoadRule.working) }
                    Text("No weight").tag(LoadRule.none)
                }.pickerStyle(.segmented).labelsHidden()
            }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            Section {
                DurationRow("Rest after", seconds: $plan.restSeconds, placeholder: "Warm-up default").accessibilityIdentifier("plan.rest")
                SetTypePicker(plan: $plan, convert: convert)
            }
            Section {
                DisclosureGroup(isExpanded: $more) {
                    NumberRow("RPE", value: $plan.rpe).accessibilityIdentifier("plan.rpe")
                    DurationRow(title: "Time", seconds: $plan.seconds).accessibilityIdentifier("plan.seconds")
                    NumberRow("Distance (\(DistanceDisplay.unit.rawValue))", value: $plan.meters, factor: DistanceDisplay.unit.meters).accessibilityIdentifier("plan.meters")
                    if let loggedSet {
                        DurationRow(title: "Logged time", seconds: loggedSet.seconds)
                        NumberRow("Logged distance (\(DistanceDisplay.unit.rawValue))", value: loggedSet.meters, factor: DistanceDisplay.unit.meters)
                        NumberRow("Logged RPE", value: loggedSet.rpe, range: rpeScale)
                    }
                } label: {
                    LabeledContent("RPE, time, distance") { Text(extras).foregroundStyle(.secondary) }
                }
            }
            if let remove {
                Section { Button("Delete Set", role: .destructive, action: remove).frame(maxWidth: .infinity) }
            }
        }
        .formStyle(.grouped).inlineTitle()
        .navigationTitle(name ?? "Warm-up")
        .toolbar {
            if let badge {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 8) { SetBadge(text: badge, plan: plan); Text(name ?? palette.title(plan)).font(.headline) }
                }
            }
        }
        .sheet(item: $editing) { edit in
            switch edit {
            case .keypad(let numeric): NumberEditor(edit: numeric)
            case .reps: RepValuesEditor(plan: plan) { edited in plan.takeTarget(from: edited); return true }
            }
        }
    }

    private func tile(_ title: String, _ value: String, _ caption: String, action: (() -> Void)?) -> some View {
        Button { action?() } label: {
            VStack(spacing: 4) {
                Text(title).font(.footnote).foregroundStyle(.secondary)
                Text(value).font(.figure(34)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.6).contentTransition(.numericText())
                Text(caption).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }.frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        }.buttonStyle(.plain).disabled(action == nil)
    }

    private var load: (title: String, value: String, caption: String, edit: NumericEdit?) {
        let unit = shownUnit
        let weightCaption = weight.map { "\(weightNumber(unit.display($0))) \(unit.rawValue)" } ?? ""
        switch plan.load {
        case .percent:
            let edit = SetField.percent.edit(value: plan.percent, context: name ?? "Warm-up", unit: unit, mode: mode, previous: nil, next: nil) { percent in
                guard let percent else { return false }
                plan.percent = percent
                return true
            }
            return ("% of working", number(plan.percent), weightCaption, edit)
        case .fixed, .working:
            let fixed = plan.load == .fixed
            let current = fixed ? plan.fixedWeight : plan.weightOverride
            let edit = SetField.weight.edit(value: current.map(unit.display), context: name ?? "Warm-up", unit: unit,
                                            mode: mode, previous: nil, next: nil, base: current == nil ? weight.map(unit.display) : nil) { value in
                if fixed { plan.fixedWeight = unit.kilograms(value ?? 0) }
                else { plan.weightOverride = value.map(unit.kilograms) }
                return true
            }
            let display = (fixed ? current : weight).map { weightNumber(unit.display($0)) } ?? "–"
            return (mode == .bodyweight ? "Added Weight" : "Weight", display, unit.rawValue, edit)
        case .none:
            return ("Weight", "–", "", nil)
        }
    }
    private var repCaption: String {
        RepTargetMode(plan) == .amrap ? "AMRAP" : ""
    }
    private var extras: String {
        let parts = [plan.rpe.map { "RPE \(number($0))" }, plan.seconds.map(clockText), plan.meters.map(distanceText)].compactMap { $0 }
        return parts.isEmpty ? "None" : parts.joined(separator: " · ")
    }
}

/// A set's type as one picker value, a built-in kind or a custom type.
func setTypeChoice(_ plan: Binding<SetPlan>, types: [CustomSetType], preceding: SetPlan? = nil) -> Binding<SetTypeChoice> {
    Binding(get: { plan.wrappedValue.customTypeID.flatMap { id in types.contains { $0.id == id } ? .custom(id) : nil } ?? .kind(plan.wrappedValue.kind) }, set: { choice in
        switch choice {
        case .kind(let kind): plan.wrappedValue.changeType(to: kind)
        case .custom(let id):
            if let type = types.first(where: { $0.id == id }) { type.assign(to: &plan.wrappedValue, after: preceding) }
            else { plan.wrappedValue.changeType(to: .working, customTypeID: id) }
        }
    })
}
