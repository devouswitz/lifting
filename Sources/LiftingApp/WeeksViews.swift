import SwiftUI
import LiftingCore

/// An exercise's weeks: its max, the weeks in order, and what the end of each does. Edits are saved as it closes.
struct WeeksSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    let variantID: UUID
    @Draft private var edit: WeeksEdit
    @State private var naming = false
    @State private var newName = ""

    /// The weeks the sheet opens on, in place of the plan's.
    private let start: WeekPreset?
    @State private var started = false
    /// The max typed here, and the working weight.
    @State private var typedMax: Double?
    @State private var typedWeight: Double?

    init(variantID: UUID, edit: WeeksEdit, taking start: WeekPreset? = nil) { self.variantID = variantID; _edit = Draft(wrappedValue: edit); self.start = start }

    private var plan: Variant? { store.data.variant(variantID) }
    private var exercise: Exercise? { plan.flatMap { store.data.exercise($0.exerciseID) } }
    private var unit: WeightUnit { plan.map { store.data.unit(for: $0.exerciseID) } ?? store.data.settings.unit }
    private var hasWeeks: Bool { store.data.cycleTable(for: variantID) != nil }
    private var valid: Bool {
        !edit.weeks.isEmpty && edit.weeks.contains { !$0.sets.isEmpty } && edit.weeks.allSatisfy { week in
            week.sets.allSatisfy(\.isValid) && (week.name?.count ?? 0) <= 200
        }
    }

    var body: some View {
        DraftEditor(valid: valid, changed: _edit.changed, save: { store.perform { try $0.setWeeks(edit, for: variantID) } }) { close in
            ThemedForm {
                Section {
                    startFrom
                    NumberRow("\(edit.weeks.hasPercentages ? "Max" : "Working Weight") (\(unit.rawValue))", value: Binding(get: { edit.max }, set: { edit.max = $0; if edit.weeks.hasPercentages { typedMax = $0 } else { typedWeight = $0 } }), factor: unit.kilograms(1)).accessibilityIdentifier("weeks.max")
                    sharing
                    Picker("Week Ends", selection: $edit.workoutsPerWeek) {
                        Text("With the Program").tag(Int?.none)
                        ForEach(1...7, id: \.self) { Text("After \(counted($0, "Workout"))").tag(Int?.some($0)) }
                    }
                    if edit.weeks.contains(where: { ($0.rules ?? []).contains { $0.reps > 0 } }) {
                        Stepper(edit.resetAfter == 0 ? "Never lower the max" : "Lower the max after \(counted(edit.resetAfter, "miss", plural: "misses"))", value: $edit.resetAfter, in: 0...10)
                        if edit.resetAfter > 0 { NumberRow("Lower by (%)", value: $edit.resetPercent, range: 0...100) }
                    }
                }
                Section("Weeks") {
                    ForEach(Array(edit.weeks.enumerated()), id: \.element.id) { index, week in row(week, index: index) }
                        .onMove { source, target in keepingCurrent { $0.move(fromOffsets: source, toOffset: target) } }
                    AddRow(title: "Add Week") {
                        withAnimation(.snappy) { edit.weeks.append(edit.weeks.last.map { var week = $0.copied(); week.name = nil; return week } ?? CycleWeek()) }
                    }.accessibilityIdentifier("weeks.add")
                }
                Section {
                    AddRow(title: "Save as Preset", symbol: "square.and.arrow.down") { newName = exercise?.name ?? ""; naming = true }
                    if hasWeeks {
                        Button("Remove Weeks", role: .destructive) { if store.perform({ $0.removeWeeks(for: variantID) }) { close() } }.accessibilityIdentifier("weeks.remove")
                    }
                }
            }.formStyle(.grouped).navigationTitle(exercise?.name ?? "Weeks").inlineTitle()
            .alert("Save as Preset", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Save") { store.perform { try $0.saveWeekPreset(WeekPreset(name: newName, weeks: edit.weeks, resetAfter: edit.resetAfter, resetPercent: edit.resetPercent, workoutsPerWeek: edit.workoutsPerWeek)) } }
                    .disabled(!isValidName(newName))
                Button("Cancel", role: .cancel) {}
            }
        }.undoOverSheet()
        .onAppear { if !started { started = true; if let start { take(start) } } }
    }

    // MARK: Rows

    private var startFrom: some View {
        Menu {
            WeekPresetItems(exercise: exercise, unit: unit, pick: take)
            if !store.data.weekPresets.isEmpty {
                Divider()
                Menu("Delete Preset") {
                    ForEach(store.data.weekPresets) { preset in Button(preset.name, role: .destructive) { store.deleteWeekPreset(preset) } }
                }
            }
        } label: {
            HStack {
                Text("Start From").foregroundStyle(Color.primary)
                Spacer()
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.accessibilityIdentifier("weeks.preset")
    }

    @ViewBuilder private var sharing: some View {
        let others = store.data.cyclesToShare(for: variantID)
        if !others.isEmpty {
            Picker("Shares Max With", selection: Binding(get: { others.contains { $0.id == edit.cycleID } ? edit.cycleID : nil }, set: { id in
                edit.cycleID = id ?? ownCycle
                if let shared = others.first(where: { $0.id == id }) {
                    edit.max = shared.max; typedMax = nil; typedWeight = nil; edit.resetAfter = shared.resetAfter; edit.resetPercent = shared.resetPercent; edit.workoutsPerWeek = shared.workoutsPerWeek
                }
            })) {
                Text("None").tag(UUID?.none)
                ForEach(others) { cycle in Text(title(of: cycle)).tag(UUID?.some(cycle.id)) }
            }
        }
    }
    /// The plan's cycle when it holds no other plan.
    private var ownCycle: UUID? { store.data.cycles.first { $0.tables.map(\.variantID) == [variantID] }?.id }
    private func title(of cycle: Cycle) -> String {
        let days = store.data.routines.filter { day in day.slots.contains { slot in cycle.tables.contains { $0.variantID == slot.variantID && slot.variantID != variantID } } }.map(\.name)
        return ([store.data.exercise(cycle.exerciseID)?.name ?? "Exercise"] + days.prefix(1)).joined(separator: " · ")
    }

    private func row(_ week: CycleWeek, index: Int) -> some View {
        NavigationLink {
            WeekEditor(week: binding(week), weeks: edit.weeks, number: index + 1, basis: basis, mode: exercise?.mode ?? .strength, unit: unit) { set in
                withAnimation(.snappy) {
                    for w in edit.weeks.indices where w != index { var copy = set; copy.id = UUID(); edit.weeks[w].sets.append(copy) }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(weekTitle(week, number: index + 1)).font(.headline)
                    if index == edit.week, edit.weeks.count > 1 { Chip(title: "Current", accent: true) }
                }
                Text(week.sets.isEmpty ? "No sets" : weekSummary(week.sets, unit: unit)).font(.subheadline).foregroundStyle(.secondary)
                ForEach(Array((week.rules ?? []).enumerated()), id: \.offset) { _, rule in
                    Text(ruleText(rule, weeks: edit.weeks, unit: unit)).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.vertical, 2)
        }
        .swipeActions(edge: .trailing) { if edit.weeks.count > 1 { Button("Delete", role: .destructive) { delete(week.id) }.tint(.red) } }
        .swipeActions(edge: .leading) {
            if index != edit.week { Button("Make Current") { withAnimation(.snappy) { edit.week = index } }.tint(palette.action) }
            Button("Duplicate") { duplicate(index) }.tint(.gray)
        }
        .modifier(ReorderActions(canMoveUp: index > 0, canMoveDown: index + 1 < edit.weeks.count) { offset in keepingCurrent { $0.swapAt(index, index + offset) } })
        .accessibilityIdentifier("weeks.week.\(index + 1)")
    }

    // MARK: Changes

    /// The plan at the sheet's max, for the weights its percentages come to.
    private var basis: Variant {
        var basis = plan ?? Variant(exerciseID: UUID(), label: "")
        basis.workingWeight = edit.max
        return basis
    }
    private func binding(_ week: CycleWeek) -> Binding<CycleWeek> {
        Binding(get: { edit.weeks.first { $0.id == week.id } ?? week }, set: { value in
            if let index = edit.weeks.firstIndex(where: { $0.id == week.id }) { edit.weeks[index] = value }
        })
    }
    private func keepingCurrent(_ change: (inout [CycleWeek]) -> Void) {
        let current = edit.weeks[edit.week].id
        change(&edit.weeks)
        edit.week = edit.weeks.firstIndex { $0.id == current } ?? min(edit.week, edit.weeks.count - 1)
    }
    private func delete(_ id: UUID) {
        withAnimation(.snappy) {
            keepingCurrent { $0.removeAll { $0.id == id } }
            for w in edit.weeks.indices { for r in (edit.weeks[w].rules ?? []).indices where edit.weeks[w].rules![r].goTo == id { edit.weeks[w].rules![r].goTo = nil } }
        }
    }
    private func duplicate(_ index: Int) {
        withAnimation(.snappy) { keepingCurrent { $0.insert($0[index].copied(), at: index + 1) } }
    }
    private func take(_ preset: WeekPreset) {
        var next = store.data.weeksEdit(for: variantID, taking: preset)
        // A max typed on this sheet stays, but for a block that goes on from another day.
        if let typed = next.weeks.hasPercentages ? typedMax : typedWeight, typed > 0, next.cycleID == nil || next.cycleID == ownCycle { next.max = typed }
        withAnimation(.snappy) { edit = next }
    }
}

/// The weeks to start from: the lifter's own presets, then the built-in programs as one exercise runs them.
struct WeekPresetItems: View {
    @EnvironmentObject private var store: AppStore
    let exercise: Exercise?
    let unit: WeightUnit
    let pick: (WeekPreset) -> Void
    var body: some View {
        ForEach(store.data.weekPresets) { preset in Button(preset.name) { pick(preset) } }
        ForEach(ProgramPreset.all(unit)) { program in
            let blocks = program.blocks(for: exercise)
            if blocks.count == 1 { Button(program.name) { pick(blocks[0]) } }
            else { Menu(program.name) { ForEach(blocks) { block in Button(block.name) { pick(block) } } } }
        }
    }
}

/// One week: its sets, with the weights they come to, and its rules.
private struct WeekEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Binding var week: CycleWeek
    let weeks: [CycleWeek]
    let number: Int
    let basis: Variant
    let mode: ExerciseMode
    let unit: WeightUnit
    let addToEvery: (SetPlan) -> Void
    @State private var sheet: Sheet?

    private enum Sheet: Identifiable {
        case keypad(NumericEdit), reps(SetPlan), load(SetPlan), details(UUID)
        var id: String {
            switch self {
            case .keypad(let edit): return "keypad.\(edit.id)"
            case .reps(let plan): return "reps.\(plan.id)"
            case .load(let plan): return "load.\(plan.id)"
            case .details(let id): return "details.\(id)"
            }
        }
    }

    var body: some View {
        let weights = variant.resolvedWeights(plates: store.data.plateSet(for: basis.exerciseID))
        ThemedForm {
            Section { TextField("Week \(number)", text: Binding(get: { week.name ?? "" }, set: { week.name = $0.isEmpty ? nil : $0 })).accessibilityIdentifier("week.name") }
            Section("Sets") {
                ForEach(Array(week.sets.enumerated()), id: \.element.id) { index, plan in
                    row(plan, index: index, weight: weights.indices.contains(index) ? weights[index] : nil)
                        .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { withAnimation(.snappy) { edit { $0.removeSet(plan.id) } } }.tint(.red) }
                        .swipeActions(edge: .leading) {
                            Button("Duplicate") { withAnimation(.snappy) { edit { $0.duplicateSet(plan.id) } } }.tint(palette.action)
                            if weeks.count > 1 { Button("Add to Every Week") { addToEvery(plan) }.tint(.gray) }
                        }
                }
                .onMove { source, target in week.sets.move(fromOffsets: source, toOffset: target) }
                AddRow(title: "Add Set", action: addSet).accessibilityIdentifier("week.addSet")
            }
            WeekRulesSection(rules: Binding(get: { week.rules ?? [] }, set: { week.rules = $0.isEmpty ? nil : $0 }), weeks: weeks, reps: week.sets.last?.reps ?? 0, unit: unit)
        }.formStyle(.grouped).navigationTitle(weekTitle(week, number: number)).inlineTitle()
        .sheet(item: $sheet) { sheetContent($0).environmentObject(store) }
    }

    private func row(_ plan: SetPlan, index: Int, weight: Double?) -> some View {
        let badge = setBadge(week.sets, index: index, types: store.data.customSetTypes)
        return HStack(spacing: 8) {
            Button { sheet = .details(plan.id) } label: { SetBadge(text: badge, plan: plan).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Set \(badge) details")
            if mode == .cardio {
                SetValueCell(title: "Target", value: [plan.seconds.map(clockText), plan.meters.map(distanceText)].compactMap { $0 }.joined(separator: " · ")) { sheet = .details(plan.id) }
            } else {
                if plan.load == .percent {
                    SetValueCell(title: "Percent", value: percentText(plan, unit: unit)) { sheet = .keypad(percentEdit(plan)) }
                        .longPress("Weight settings") { sheet = .load(plan) }
                    Text(loadText(weight, mode: mode, unit: unit) ?? "–").font(.figure(15, weight: .regular)).foregroundStyle(.secondary).frame(width: 52)
                } else {
                    SetValueCell(title: "Weight", value: loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–") { sheet = .load(plan) }
                }
                SetValueCell(title: "Reps", value: plan.repTarget.map(displayTarget) ?? "–") { sheet = .reps(plan) }
            }
        }
    }

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .keypad(let edit): NumberEditor(edit: edit)
        case .reps(let plan): RepValuesEditor(plan: plan) { edited in edit { $0.setRepTarget(edited) }; return true }
        case .load(let plan):
            LoadRuleEditor(plan: plan, unit: unit, suggestedWeight: variant.inheritedWeight(for: plan, plates: store.data.plateSet(for: basis.exerciseID)), mode: mode) { edited in replace(edited); return true }
        case .details(let id):
            if let original = week.sets.first(where: { $0.id == id }) {
                NavigationStack {
                    PlanEditor(plan: Binding(get: { week.sets.first { $0.id == id } ?? original }, set: { replace($0) }), unit: unit, mode: mode, convert: { technique in
                        edit { $0.convertSet(id, to: technique, defaults: store.data.techniqueDefaults(for: basis.exerciseID)) }
                    }, warmups: false).toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
                }.sheetSize()
            }
        }
    }

    /// The week as a plan, so sets are added, converted and numbered as on a day.
    private var variant: Variant { var plan = basis; plan.sets = week.sets; return plan }
    private func edit(_ change: (inout Variant) -> Void) { var plan = variant; change(&plan); week.sets = plan.sets }
    private func replace(_ plan: SetPlan) { if let index = week.sets.firstIndex(where: { $0.id == plan.id }) { week.sets[index] = plan } }
    private func addSet() {
        func plain(_ sets: [SetPlan]) -> SetPlan? { sets.last { $0.kind == .working || $0.kind == .failure } }
        var set = plain(week.sets) ?? plain(weeks.flatMap(\.sets)) ?? SetPlan.standard(for: mode)
        set.id = UUID()
        withAnimation(.snappy) { week.sets.append(set) }
    }
    private func percentEdit(_ plan: SetPlan) -> NumericEdit {
        SetField.percent.edit(value: plan.percent, context: weekTitle(week, number: number), unit: unit, mode: mode, previous: nil, next: nil) { percent in
            guard let percent else { return false }
            var edited = plan; edited.percent = percent; replace(edited); return true
        }
    }
}

/// What the end of a week does, and Add Rule. `reps` is what a new rule asks for.
struct WeekRulesSection: View {
    @Binding var rules: [CycleRule]
    let weeks: [CycleWeek]
    let reps: Int
    let unit: WeightUnit
    var body: some View {
        Section("When the Week Ends") {
            ForEach(Array(rules.enumerated()), id: \.offset) { index, rule in
                NavigationLink { WeekRuleEditor(rule: binding(index), weeks: weeks, unit: unit) } label: { Text(ruleText(rule, weeks: weeks, unit: unit)) }
            }
            .onDelete { rules.remove(atOffsets: $0) }
            AddRow(title: "Add Rule") { withAnimation(.snappy) { rules.append(CycleRule(reps: reps, weight: unit.kilograms(unit == .kg ? 2.5 : 5))) } }
                .accessibilityIdentifier("week.addRule")
        }
    }
    private func binding(_ index: Int) -> Binding<CycleRule> {
        Binding(get: { rules.indices.contains(index) ? rules[index] : CycleRule() }, set: { if rules.indices.contains(index) { rules[index] = $0 } })
    }
}

private struct WeekRuleEditor: View {
    @Binding var rule: CycleRule
    let weeks: [CycleWeek]
    let unit: WeightUnit
    var body: some View {
        ThemedForm {
            Section { NumberRow("Reps at least", value: $rule.reps).accessibilityIdentifier("rule.reps") }
            Section("Max") {
                NumberRow("Set to % of estimated 1RM", value: $rule.ofBest, range: 0...1000)
                NumberRow("Add (\(unit.rawValue))", value: $rule.weight, factor: unit.kilograms(1), signed: true).accessibilityIdentifier("rule.weight")
                NumberRow("Add (%)", value: $rule.percent, signed: true, range: -100...1000)
            }
            Section {
                NumberRow("Add reps to every set", value: Binding(get: { rule.addReps.map(Double.init) }, set: { rule.addReps = $0.map { Int($0) } }), integer: true, signed: true, range: -1000...1000)
                Picker("Then", selection: $rule.goTo) {
                    Text("Next Week").tag(UUID?.none)
                    ForEach(Array(weeks.enumerated()), id: \.element.id) { index, week in Text(weekTitle(week, number: index + 1)).tag(UUID?.some(week.id)) }
                }
            }
        }.formStyle(.grouped).navigationTitle("Rule").inlineTitle()
    }
}

// MARK: Text

func weekTitle(_ week: CycleWeek, number: Int) -> String { week.name ?? "Week \(number)" }

/// "Week 2 of 4", or "Deload · 4 of 4" for a named week.
func weekProgress(_ place: (week: CycleWeek, number: Int, count: Int)) -> String {
    place.week.name.map { "\($0) · \(place.number) of \(place.count)" } ?? "Week \(place.number) of \(place.count)"
}

/// "75%", or "75% +10" with a weight added.
func percentText(_ plan: SetPlan, unit: WeightUnit) -> String {
    let added = plan.addedWeight ?? 0
    return "\(number(plan.percent))%" + (added == 0 ? "" : " \(added > 0 ? "+" : "−")\(weightNumber(unit.display(abs(added))))")
}

/// A week's sets in order, alike ones together: "5 at 65%, 5 at 75%, 5+ at 85%" or "4 × 9 at 70%".
func weekSummary(_ sets: [SetPlan], unit: WeightUnit) -> String {
    var parts: [(text: String, target: String, count: Int)] = []
    for set in sets {
        let target = set.repTarget.map(displayTarget) ?? set.seconds.map(clockText) ?? set.meters.map(distanceText) ?? "–"
        let load: String
        switch set.load {
        case .percent: load = " at \(percentText(set, unit: unit))"
        case .fixed: load = " at \(weightNumber(unit.display(set.fixedWeight))) \(unit.rawValue)"
        case .working: load = set.weightOverride.map { " at \(weightNumber(unit.display($0))) \(unit.rawValue)" } ?? ""
        case .none: load = ""
        }
        let text = target + load + (set.rpe.map { " RPE \(number($0))" } ?? "")
        if parts.last?.text == text { parts[parts.count - 1].count += 1 } else { parts.append((text, target, 1)) }
    }
    return parts.map { $0.count > 1 ? "\($0.count) × \($0.text)" : $0.text }.joined(separator: ", ")
}

/// "5+ reps: +10 lb, then Week 1".
func ruleText(_ rule: CycleRule, weeks: [CycleWeek], unit: WeightUnit) -> String {
    func signed(_ value: Double) -> String { "\(value < 0 ? "−" : "+")\(number(abs(value), decimals: 2))" }
    var parts: [String] = []
    if let share = rule.ofBest { parts.append("max to \(number(share))% of est. 1RM") }
    if rule.weight != 0 { parts.append("\(rule.weight < 0 ? "−" : "+")\(weightNumber(unit.display(abs(rule.weight)))) \(unit.rawValue)") }
    if rule.percent != 0 { parts.append("\(signed(rule.percent))%") }
    if let reps = rule.addReps, reps != 0 { parts.append("\(signed(Double(reps))) \(abs(reps) == 1 ? "rep" : "reps")") }
    if let id = rule.goTo, let index = weeks.firstIndex(where: { $0.id == id }) { parts.append("then \(weekTitle(weeks[index], number: index + 1))") }
    return "\(rule.reps == 0 ? "Any reps" : "\(rule.reps)+ reps"): \(parts.isEmpty ? "no change" : parts.joined(separator: ", "))"
}
