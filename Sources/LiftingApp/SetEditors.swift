import SwiftUI
import LiftingCore

/// Only exercise-plan configuration lives here; sets are edited in the primary card.
struct PlanSettingsEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.changingDay) private var changingDay
    @Draft var variant: Variant
    private var unit: WeightUnit { store.data.unit(for: variant.exerciseID) }
    /// Progression adds to a strength plan's working weight, so it needs a working or failure set at that weight.
    private var progresses: Bool {
        store.data.exercise(variant.exerciseID)?.mode == .strength
            && variant.sets.contains { ($0.kind == .working || $0.kind == .failure) && $0.load == .working }
    }
    private var valid: Bool {
        !variant.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && variant.label.count <= 200
            && variant.rounding.isFinite && variant.rounding >= 0
            && variant.progression.increment.isFinite && variant.progression.increment >= 0
            && (0...100).contains(variant.progression.deloadPercent)
    }
    /// The plan to save: the fields this form edits that the user changed, applied to the plan as it is now. A field
    /// added to the form is added here.
    static func saving(_ edit: EditedCopy<Variant>, onto current: Variant) -> Variant {
        edit.applied(to: current, \.rounding, \.label, \.progression.mode, \.progression.increment, \.progression.deloadAfter, \.progression.deloadPercent)
    }
    var body: some View {
        DraftEditor(valid: valid, changed: _variant.changed, save: {
            guard let current = store.library(for: changingDay).variant(variant.id) else { return false }
            return store.saveVariant(Self.saving(_variant.edit, onto: current), forNextWorkout: changingDay)
        }) {
            ThemedForm {
                if progresses {
                    Section("Progression") {
                        Picker("Rule", selection: $variant.progression.mode.animatedSet()) { ForEach(ProgressionMode.allCases) { Text($0.title).tag($0) } }
                        if variant.progression.mode != .manual {
                            NumberRow("Increase (\(unit.rawValue))", value: $variant.progression.increment, factor: unit.kilograms(1))
                            Stepper(variant.progression.deloadAfter == 0 ? "Never deload" : "Deload after \(counted(variant.progression.deloadAfter, "miss", plural: "misses"))", value: $variant.progression.deloadAfter, in: 0...10)
                            if variant.progression.deloadAfter > 0 { NumberRow("Deload by (%)", value: $variant.progression.deloadPercent) }
                        }
                    }
                }
                Section {
                    NumberRow("Round % weights down to (\(unit.rawValue))", value: $variant.rounding, factor: unit.kilograms(1))
                    LabeledContent("Plan") { TextField("Plan name", text: $variant.label).multilineTextAlignment(.trailing) }
                }
            }.navigationTitle("Plan Settings").inlineTitle()
        }
    }
}

/// Saved Plan in a workout: the day's saved plan for the exercise, on the same card the day shows.
struct SavedExerciseEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let variantID: UUID
    @State private var expanded = true
    @State private var linking = false
    private var day: Routine? { store.data.routines.first { $0.slots.contains { $0.variantID == variantID } } }
    private var slot: RoutineSlot? { day?.slots.first { $0.variantID == variantID } }
    var body: some View {
        NavigationStack {
            ScrollView {
                if let variant = store.data.variant(variantID) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(day?.name ?? variant.label).font(.subheadline).foregroundStyle(.secondary)
                        TemplateExerciseCard(
                            variant: Binding(get: { store.data.variant(variantID) ?? variant }, set: { store.saveVariant($0) }),
                            expanded: expanded, toggle: { expanded.toggle() },
                            link: day == nil ? nil : { linking = true }, move: { _ in },
                            canMoveUp: false, canMoveDown: false, slotID: slot?.id ?? variantID,
                            remove: nil
                        )
                    }.padding(16)
                }
            }.reorderingScroll().navigationTitle("Saved Plan").inlineTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly) } }
                .sheet(isPresented: $linking) { LinkedExerciseEditor(routineID: day?.id, exerciseID: slot?.id).sheetSize() }
        }
    }
}

struct PlanEditor: View {
    @Environment(\.palette) var palette
    @Binding var plan: SetPlan
    let unit: WeightUnit
    let mode: ExerciseMode
    var suggestedWeight: Double? = nil
    var loggedSet: Binding<LoggedSet>? = nil
    /// Converts the set to a drop or MYO set with the lifter's setup, as its number's list does.
    var convert: ((Technique) -> Void)? = nil
    var preceding: SetPlan? = nil
    /// Off for a week's sets. Warm-ups belong to the exercise, whatever its week.
    var warmups = true
    var body: some View {
        ThemedForm {
            Section("Set") { SetTypePicker(plan: $plan, convert: convert, preceding: preceding, warmups: warmups) }
            SetLoadFields(plan: $plan, unit: unit, mode: mode, suggestedWeight: suggestedWeight)
            Section("Targets") {
                SetTargetFields(plan: $plan)
            }
            Section {
                DurationRow("Rest after", seconds: $plan.restSeconds, placeholder: "Exercise default").accessibilityIdentifier("plan.rest")
            }
            if let loggedSet {
                Section("Logged Values") {
                    DurationRow(title: "Time", seconds: loggedSet.seconds)
                    NumberRow("Distance (\(DistanceDisplay.unit.rawValue))", value: loggedSet.meters, factor: DistanceDisplay.unit.meters)
                    NumberRow("RPE", value: loggedSet.rpe, range: rpeScale)
                }
            }
        }.formStyle(.grouped).navigationTitle(palette.title(plan)).inlineTitle()
        .navigationBarBackButtonHidden(!plan.isValid)
        .interactiveDismissDisabled(!plan.isValid)
        #if os(iOS)
        .keyboardType(.decimalPad)
        #endif
    }
}

/// A built-in kind or a custom type, as one picker value.
enum SetTypeChoice: Hashable { case kind(SetKind), custom(UUID) }

/// The Type row of a set's details: the choices the set number's list offers, behaving the same way. Given
/// `convert`, Drop and MYO convert the set with the lifter's Drop and MYO setup, adding a MYO set's mini-sets;
/// without it, on a row that belongs to no exercise, they only name the set.
struct SetTypePicker: View {
    @Environment(\.palette) private var palette
    @Binding var plan: SetPlan
    var convert: ((Technique) -> Void)? = nil
    var preceding: SetPlan? = nil
    var warmups = true
    var body: some View {
        Picker("Type", selection: choice.animatedSet()) {
            Text("Working").tag(SetTypeChoice.kind(.working))
            if warmups { Text("Warm-up").tag(SetTypeChoice.kind(.warmup)) }
            Text("Drop").tag(SetTypeChoice.kind(.drop))
            Text("MYO").tag(SetTypeChoice.kind(.myoActivation))
            Text("Failure").tag(SetTypeChoice.kind(.failure))
            ForEach(palette.setTypes.filter { warmups || $0.counts }) { Text($0.name).tag(SetTypeChoice.custom($0.id)) }
        }.accessibilityIdentifier("plan.type")
    }
    private var choice: Binding<SetTypeChoice> {
        let named = setTypeChoice($plan, types: palette.setTypes, preceding: preceding)
        // A mini-set reads as MYO, as it does in the set number's list.
        return Binding(get: { named.wrappedValue == .kind(.myoMini) ? .kind(.myoActivation) : named.wrappedValue }, set: { value in
            if let convert, value == .kind(.drop) { convert(.drop) }
            else if let convert, value == .kind(.myoActivation) { convert(.myo) }
            else { named.wrappedValue = value }
        })
    }
}

struct RepTargetFields: View {
    @Binding var plan: SetPlan
    /// Read from the plan each time, so a setup loaded, reset or given another set type shows its own target. A ceiling
    /// keeps the range fields up while a bound is typed past the other.
    private var repSelection: RepTargetMode {
        plan.amrap ? .amrap : plan.reps == nil ? .none : plan.repCeiling == nil ? .exact : .range
    }
    var body: some View {
        Picker("Rep target", selection: repMode.animatedSet()) { ForEach(RepTargetMode.allCases) { Text($0.rawValue).tag($0) } }.accessibilityIdentifier("plan.repMode")
        switch repSelection {
        case .none: EmptyView()
        case .exact, .range:
            NumberRow(repSelection == .range ? "Minimum reps" : "Target reps", value: Binding(get: { plan.reps ?? 8 }, set: {
                plan.reps = $0
                if repSelection == .exact { plan.repCeiling = nil }
            })).accessibilityIdentifier("plan.reps")
            if repSelection == .range {
                NumberRow("Maximum reps", value: Binding(get: { plan.repCeiling ?? 12 }, set: { plan.repCeiling = $0 })).accessibilityIdentifier("plan.repCeiling")
            }
        case .amrap:
            NumberRow("Goal reps", value: goalReps, placeholder: "None", integer: true).accessibilityIdentifier("plan.reps")
        }
    }
    /// Goal reps go through `SetPlan.setAMRAPGoal`, as on the rep keypad: a Failure set keeps its range behind a goal
    /// within it and drops it for a goal past it.
    var goalReps: Binding<Double?> {
        Binding(get: { plan.reps.map(Double.init) }, set: { plan.setAMRAPGoal($0.map { Int($0) }) })
    }
    private var repMode: Binding<RepTargetMode> {
        Binding(get: { repSelection }, set: { mode in
            if mode != .amrap { plan.amrap = false }
            switch mode {
            case .none: plan.reps = nil; plan.repCeiling = nil
            case .exact: plan.reps = plan.reps ?? 8; plan.repCeiling = nil
            case .range: plan.reps = plan.reps ?? 8; plan.repCeiling = max((plan.reps ?? 8) + 1, plan.repCeiling ?? 12)
            case .amrap: plan.setAMRAPGoal(plan.reps)
            }
        })
    }
}

struct SetTargetFields: View {
    @Binding var plan: SetPlan
    var body: some View {
        Group {
            RepTargetFields(plan: $plan)
                NumberRow("RPE", value: $plan.rpe).accessibilityIdentifier("plan.rpe")
                DurationRow(title: "Time", seconds: $plan.seconds).accessibilityIdentifier("plan.seconds")
                NumberRow("Distance (\(DistanceDisplay.unit.rawValue))", value: $plan.meters, factor: DistanceDisplay.unit.meters).accessibilityIdentifier("plan.meters")
        }
    }
}

enum RepTargetMode: String, CaseIterable, Identifiable {
    case none = "No count", exact = "Reps", range = "Range", amrap = "AMRAP"
    var id: Self { self }
    init(_ plan: SetPlan) { self = plan.amrap ? .amrap : plan.reps == nil ? .none : plan.repRange == nil ? .exact : .range }
}

func setPlanSummary(_ plan: SetPlan, unit: WeightUnit) -> String {
    var parts: [String] = []
    switch plan.load { case .percent: parts.append("\(percentText(plan, unit: unit)) of working set"); case .fixed: parts.append("\(weightNumber(unit.display(plan.fixedWeight))) \(unit.rawValue)"); case .working: parts.append("Working weight"); case .none: break }
    if let target = plan.repTarget { parts.append(plan.amrap && plan.reps == nil ? target : "\(displayTarget(target)) \(target == "1" ? "rep" : "reps")") }
    if let seconds = plan.seconds { parts.append(clockText(seconds)) }
    if let meters = plan.meters { parts.append(distanceText(meters)) }
    if let rpe = plan.rpe { parts.append("RPE \(number(rpe))") }
    if let rest = plan.restSeconds { parts.append(rest == 0 ? "no rest" : "\(clockText(Double(rest))) rest") }
    return parts.joined(separator: " · ")
}

/// Drop and MYO setup. Applying adds the chain; the setup can be kept for this exercise or every exercise.
/// Without an apply action it edits the app-wide defaults. Each screen keeps only its own technique's fields.
struct TechniqueEditor: View {
    @EnvironmentObject var store: AppStore
    let technique: Technique
    var exerciseID: UUID? = nil
    var live = false
    var onAdd: (([SetPlan], Bool, Bool) -> Bool)? = nil
    @State private var setup = TechniqueDefaults()
    @State private var initial: TechniqueDefaults?
    @State private var replace = false
    @State private var saveFuture = false
    @State private var remember = Remember.no
    /// Use App Defaults was tapped: Apply removes the exercise's own setup for this technique.
    @State private var useAppDefaults = false
    private enum Remember: Hashable { case no, exercise, everywhere }
    private var exercise: Exercise? { exerciseID.flatMap(store.data.exercise) }
    private var app: TechniqueDefaults { store.data.settings.techniques ?? TechniqueDefaults() }
    /// Only a workout from an existing day has a day to save to.
    private var hasDay: Bool { store.data.activeSession?.routineID.flatMap(store.data.routine) != nil }
    /// The exercise's own setup differs from the app's for this technique.
    private var ownSetup: Bool {
        guard let own = exercise?.techniques else { return false }
        return own.taking(technique, from: app) != own
    }
    var body: some View {
        DraftEditor(valid: setup.isValid, changed: initial.map { $0 != setup } == true || replace || saveFuture || remember != .no || useAppDefaults,
                    saveID: "technique.add", confirmation: onAdd == nil ? nil : "Apply", save: save) {
            ThemedForm {
                if technique == .drop {
                    Section {
                        IntegerControl(title: "Drops", value: $setup.dropCount, range: 1...10)
                        PercentControl(title: "Reduce each drop (%)", value: $setup.dropPercent, range: 0...95)
                    }
                    Section("Drop targets") { SetTargetFields(plan: $setup.drop) }
                } else {
                    Section("Activation") { SetTargetFields(plan: $setup.activation) }
                    Section("Mini-sets") {
                        IntegerControl(title: "Mini-sets", value: $setup.miniCount, range: 1...20)
                        DurationRow("Rest between", seconds: $setup.myoRest, presets: [10, 15, 20, 30])
                        SetTargetFields(plan: $setup.mini)
                    }
                }
                if onAdd != nil {
                    Section {
                        if technique == .myo { Toggle(live ? "Replace remaining work sets" : "Replace working sets", isOn: $replace) }
                        if live, hasDay { Toggle("Save to this day", isOn: $saveFuture) }
                        Picker("Keep this setup", selection: $remember) {
                            Text("This time only").tag(Remember.no)
                            if let exercise { Text("For \(exercise.name)").tag(Remember.exercise) }
                            Text("For all exercises").tag(Remember.everywhere)
                        }
                        if ownSetup, !useAppDefaults {
                            Button("Use App Defaults") {
                                setup = setup.taking(technique, from: app); useAppDefaults = true
                            }
                        }
                    }
                    Section("Preview") {
                        ForEach(setup.plans(technique)) { plan in
                            VStack(alignment: .leading, spacing: 5) { Text(plan.kind.title).font(.headline); Text(setPlanSummary(plan, unit: exerciseID.map { store.data.unit(for: $0) } ?? store.data.settings.unit)).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                } else {
                    let standard = setup.taking(technique, from: TechniqueDefaults())
                    Section { Button("Restore Standard Setup") { setup = standard }.disabled(setup == standard) }
                }
            }.formStyle(.grouped).navigationTitle(technique.title).inlineTitle()
        }.onAppear {
            guard initial == nil else { return }
            setup = onAdd == nil ? app : store.data.techniqueDefaults(for: exerciseID)
            initial = setup
        }
    }
    private func save() -> Bool {
        guard let onAdd else { return store.perform { $0.keepTechnique(technique, setup: setup, .everywhere) } }
        guard onAdd(setup.plans(technique), replace, saveFuture && hasDay) else { return false }
        let keep: TechniqueKeep
        switch remember {
        case .exercise: keep = .exercise
        case .everywhere: keep = .everywhere
        case .no:
            guard useAppDefaults else { return true }
            keep = .appDefaults
        }
        return store.perform { $0.keepTechnique(technique, setup: setup, keep, exerciseID: exerciseID) }
    }
}

/// The RPE a workout accepts. A logged RPE row saves each digit as it is typed, so it is held to this.
let rpeScale: ClosedRange<Double> = 0...10

struct PercentControl: View {
    let title: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var body: some View {
        HStack {
            // A typed percentage stops at the same bounds as the stepper.
            NumberRow(title, value: $value, range: range)
            Stepper(title, value: $value, in: range, step: 5).labelsHidden().fixedSize()
        }
    }
}

struct IntegerControl: View {
    let title: String
    @Binding var value: Int
    var range: ClosedRange<Int>
    var body: some View {
        HStack {
            NumberRow(title, value: $value)
            Stepper(title, value: $value, in: range).labelsHidden().fixedSize()
        }
    }
}
