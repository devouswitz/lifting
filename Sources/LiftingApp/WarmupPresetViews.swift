import SwiftUI
import LiftingCore

/// Settings > Warm-up Presets. Each preset opens in the Warm-ups sheet.
struct WarmupPresetLibrary: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: WarmupPreset?
    var body: some View {
        ThemedForm {
            ForEach(store.data.warmupPresets) { preset in
                Button { editing = preset } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(preset.name).font(.headline).foregroundStyle(.primary)
                        Text(preset.sets.map { setPlanSummary($0, unit: store.data.settings.unit) }.joined(separator: " → ")).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }.buttonStyle(.plain)
                .contextMenu {
                    Button("Duplicate") {
                        var copy = preset; copy.id = UUID(); copy.name = TrainingData.uniqueName(preset.name + " copy", among: store.data.warmupPresets.map(\.name)); editing = copy
                    }
                    Button("Delete", role: .destructive) { delete(preset) }
                }
            }.onDelete { offsets in if let index = offsets.first { delete(store.data.warmupPresets[index]) } }
            Button("New Preset", systemImage: "plus") { editing = WarmupPreset(name: "", sets: [WarmupsSheet.newRow()]) }.accessibilityIdentifier("warmups.new")
        }.formStyle(.grouped).navigationTitle("Warm-up Presets").inlineTitle()
        .sheet(item: $editing) { WarmupsSheet(preset: $0).environmentObject(store).sheetSize() }
    }
    /// Deletes a preset at once; the undo pill puts it back where it was.
    private func delete(_ preset: WarmupPreset) {
        guard let index = store.data.warmupPresets.firstIndex(where: { $0.id == preset.id }),
              store.perform({ $0.warmupPresets.removeAll { $0.id == preset.id } }) else { return }
        store.announce("Deleted \(preset.name)", symbol: "trash.fill", role: .failure) { [weak store] in
            store?.perform { data in
                guard !data.warmupPresets.contains(where: { $0.id == preset.id }) else { return }
                data.warmupPresets.insert(preset, at: min(index, data.warmupPresets.count))
            } ?? false
        }
    }
}

/// Warm-ups in one place: preset chips, the rows as the card shows them (editable), the exercises they go to,
/// and saving the rows as a preset. Opened from an exercise, a day, or a preset in Settings; from an exercise in a
/// workout it can tick every exercise in the workout.
struct WarmupsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.changingDay) private var changingDay
    private var library: TrainingData { store.library(for: changingDay) }
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    private enum Scope { case day(UUID), variant(UUID), sessionExercise(UUID), preset, draft(DraftWarmups) }
    private enum Source: Hashable { case current, last, preset(UUID), new }
    /// `removable`: it has warm-ups Remove would take away. A workout's logged warm-ups stay.
    private struct Item: Identifiable { var id: UUID; var name: String; var warmups: [SetPlan]; var removable: Bool }
    private enum RowSheet: Identifiable {
        case keypad(NumericEdit), reps(UUID), details(UUID)
        var id: String {
            switch self { case .keypad(let edit): return "keypad.\(edit.id)"; case .reps(let id): return "reps.\(id)"; case .details(let id): return "details.\(id)" }
        }
    }
    private let scope: Scope
    @State private var source = Source.preset(WarmupPreset.standard.id)
    @State private var rows: [SetPlan] = []
    /// Edits not applied yet, by the chip they were made under, kept while another chip is shown.
    @State private var drafts: [Source: [SetPlan]] = [:]
    @State private var loaded = false
    @State private var selected: Set<UUID> = []
    @State private var replacing = true
    @State private var presetID: UUID?
    @State private var presetName = ""
    @State private var naming = false
    @State private var newName = ""
    @State private var sheet: RowSheet?
    /// A preset as it opened, to tell whether it was edited.
    @State private var original: WarmupPreset?
    @State private var resolved = false
    @State private var discarding = false

    init(routineID: UUID) { scope = .day(routineID) }
    init(variantID: UUID) { scope = .variant(variantID) }
    /// The live workout, opened from one of its exercises.
    init(exerciseID: UUID) { scope = .sessionExercise(exerciseID) }
    /// An exercise of a program being built.
    init(draft: DraftWarmups) { scope = .draft(draft) }
    init(preset: WarmupPreset) {
        scope = .preset
        _rows = State(initialValue: preset.sets); _loaded = State(initialValue: true)
        _presetID = State(initialValue: preset.id); _presetName = State(initialValue: preset.name)
        _original = State(initialValue: preset)
    }
    /// The exercises of its day, each as a plan with its warm-ups, and what gives them new ones.
    struct DraftWarmups {
        let focus: UUID
        let plans: [(name: String, plan: Variant)]
        let apply: (_ warmups: [UUID: [SetPlan]], _ replacing: Bool) -> Void
    }
    static func newRow() -> SetPlan { SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if case .preset = scope {
                        TextField("Preset name", text: $presetName).padding(16).card(padding: 0).accessibilityIdentifier("warmups.name")
                    } else { chips }
                    table
                    if !items.isEmpty { targets }
                }.padding(16)
            }
            .background(palette.background)
            .safeAreaInset(edge: .bottom) { actions }
            .navigationTitle(isPresetScope ? (presetName.isEmpty ? "New Preset" : presetName) : "Warm-ups").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark", action: cancel).labelStyle(.iconOnly) }
                if let focus, let subtitle = subtitle(focus) {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) { Text("Warm-ups").font(.headline); Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                    }
                }
            }
            .sheet(item: $sheet) { rowSheet($0).environmentObject(store) }
            .alert("Save as Preset", isPresented: $naming) {
                TextField("Name", text: $newName)
                Button("Save") { saveNewPreset() }.disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel", role: .cancel) {}
            }
        }
        // A preset is edited as other records are: an existing one saves valid edits when swiped away, and a new
        // one is not swiped away once edited. Cancel asks before edits are thrown away.
        .interactiveDismissDisabled(presetEdited && (isNewPreset || !canFinish))
        .discardAlert(isPresented: $discarding) { resolved = true; dismiss() }
        .onAppear(perform: load)
        .onDisappear {
            guard presetEdited, !isNewPreset, !resolved, canFinish else { return }
            resolved = true
            _ = storePreset()
        }
        .storeErrorAlert()
    }

    // MARK: Sections

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if focusWarmups?.isEmpty == false { chip("Current", .current) }
                if let lastRows { chip(lastRows.name, .last) }
                ForEach(presets) { chip($0.name, .preset($0.id)) }
                Button { pick(.new) } label: { Label("New", systemImage: "plus") }.buttonStyle(ChipStyle(selected: source == .new, role: .action))
            }.padding(.horizontal, 2)
        }
    }
    private func chip(_ title: String, _ value: Source) -> some View {
        Button(title) { pick(value) }.buttonStyle(ChipStyle(selected: source == value, role: .warmup))
    }

    private var table: some View {
        let unit = shownUnit
        let allPercent = rows.allSatisfy { $0.load == .percent }
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("Set").frame(width: 44)
                Text(allPercent ? "%" : "Load").frame(maxWidth: .infinity)
                if basis != nil { Text(unit.rawValue).frame(maxWidth: .infinity) }
                Text("Reps").frame(maxWidth: .infinity)
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            // Grows only as far as the cells under it do, so Set fits over its 44-point badges.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, plan in
                SwipeToDelete(action: { rows.removeAll { $0.id == plan.id } }) { row(plan, index: index, unit: unit) }
            }
            Button { var next = rows.last ?? Self.newRow(); next.id = UUID(); rows.append(next) } label: { Label("Add Warm-up", systemImage: "plus") }
                .buttonStyle(FieldButtonStyle()).padding(.top, 2).accessibilityIdentifier("warmups.addSet")
        }.card(padding: 16)
    }

    private func row(_ plan: SetPlan, index: Int, unit: WeightUnit) -> some View {
        HStack(spacing: 8) {
            Button { sheet = .details(plan.id) } label: { SetBadge(text: "W\(index + 1)", plan: plan).frame(width: 44, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain).accessibilityLabel("Warm-up \(index + 1) details")
            switch plan.load {
            case .percent:
                SetValueCell(title: "Percent", value: number(plan.percent)) { sheet = .keypad(percentEdit(plan, unit: unit)) }
            case .fixed:
                SetValueCell(title: "Weight", value: weightNumber(unit.display(plan.fixedWeight))) { sheet = .keypad(weightEdit(plan, unit: unit)) }
            case .working, .none:
                SetValueCell(title: "Load", value: plan.load == .working ? "Work" : "–", dimmed: true) { sheet = .details(plan.id) }
            }
            if let basis {
                Text(basis.weight(for: plan, plates: store.data.plateSet(for: basis.exerciseID)).map { weightNumber(unit.display($0)) } ?? "–")
                    .font(.figure(17, weight: .regular)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
            }
            SetValueCell(title: "Reps", value: plan.repTarget.map(displayTarget) ?? "–") { sheet = .reps(plan.id) }
        }
    }

    private var targets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Apply to").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            FlowLayout {
                ForEach(items) { item in
                    let on = selected.contains(item.id)
                    Button { if on { selected.remove(item.id) } else { selected.insert(item.id) } } label: {
                        HStack(spacing: 6) {
                            if on { Image(systemName: "checkmark").font(.caption.weight(.bold)) }
                            Text(item.name)
                        }
                    }.buttonStyle(ChipStyle(selected: on, role: .action)).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            Picker("Existing warm-ups", selection: $replacing) {
                Text("Replace warm-ups").tag(true)
                Text("Add to existing").tag(false)
            }.pickerStyle(.segmented).padding(.top, 4)
            if removable {
                Button("Remove Warm-ups from \(removeTarget)", role: .destructive, action: removeWarmups).frame(maxWidth: .infinity).padding(.top, 4)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 4) {
            Button {
                if isPresetScope { savePreset() } else { apply() }
            } label: {
                Text(primaryTitle).frame(maxWidth: .infinity)
            }.buttonStyle(AccentButtonStyle()).disabled(!canFinish).accessibilityIdentifier("warmups.apply")
            if !isPresetScope, let title = secondaryTitle {
                Button {
                    if case .preset(let id) = source, editablePreset(id) != nil { saveChanges(id) } else { newName = ""; naming = true }
                } label: {
                    Text(title).font(.subheadline.weight(.medium)).frame(minHeight: 44).contentShape(Rectangle())
                }
            }
        }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 4).background(palette.background)
    }

    @ViewBuilder private func rowSheet(_ sheet: RowSheet) -> some View {
        switch sheet {
        case .keypad(let edit): NumberEditor(edit: edit)
        case .reps(let id):
            if let plan = rows.first(where: { $0.id == id }) { RepValuesEditor(plan: plan) { edited in replace(edited); return true } }
        case .details(let id):
            if let index = rows.firstIndex(where: { $0.id == id }) {
                let original = rows[index]
                NavigationStack {
                    WarmupSetEditor(plan: Binding(get: { rows.first { $0.id == id } ?? original }, set: { replace($0) }),
                                    badge: "W\(index + 1)", name: focus?.name, unit: shownUnit, weight: basis.flatMap { b in b.weight(for: original, plates: store.data.plateSet(for: b.exerciseID)) },
                                    remove: rows.count > 1 ? { rows.removeAll { $0.id == id }; self.sheet = nil } : nil)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } }
                }.sheetSize()
            }
        }
    }

    // MARK: Data

    private var isPresetScope: Bool { if case .preset = scope { return true }; return false }
    private var isLive: Bool { if case .sessionExercise = scope { return true }; return false }
    private var presets: [WarmupPreset] { [WarmupPreset.standard] + store.data.warmupPresets }
    private func editablePreset(_ id: UUID) -> WarmupPreset? { store.data.warmupPresets.first { $0.id == id } }

    /// The exercises warm-ups can go to.
    private var items: [Item] {
        switch scope {
        case .preset: return []
        case .draft(let draft):
            return draft.plans.map { name, plan in let warmups = plan.sets.filter { $0.kind == .warmup }; return Item(id: plan.id, name: name, warmups: warmups, removable: !warmups.isEmpty) }
        case .day(let id): return dayItems(library.routine(id))
        case .variant(let id): return dayItems(library.routines.first { $0.slots.contains { $0.variantID == id } }, fallback: id)
        case .sessionExercise:
            return (store.data.activeSession?.exercises ?? []).filter { $0.mode != .cardio }
                .map { Item(id: $0.id, name: $0.name, warmups: $0.sets.map(\.plan).filter { $0.kind == .warmup },
                            removable: $0.sets.contains { $0.plan.kind == .warmup && $0.completedAt == nil }) }
        }
    }
    private func dayItems(_ day: Routine?, fallback: UUID? = nil) -> [Item] {
        let ids = day?.slots.map(\.variantID) ?? fallback.map { [$0] } ?? []
        return ids.compactMap { id in
            guard let v = library.variant(id), let e = store.data.exercise(v.exerciseID), e.mode != .cardio else { return nil }
            let warmups = v.sets.filter { $0.kind == .warmup }
            return Item(id: v.id, name: e.name, warmups: warmups, removable: !warmups.isEmpty)
        }
    }
    /// The exercise the sheet was opened from, if one.
    private var focus: Item? {
        switch scope {
        case .variant(let id), .sessionExercise(let id): return items.first { $0.id == id }
        case .draft(let draft): return items.first { $0.id == draft.focus }
        default: return nil
        }
    }
    private var focusWarmups: [SetPlan]? { focus?.warmups }
    /// The opened exercise's unit (`TrainingData.unit(for:)`), else the app's.
    private var shownUnit: WeightUnit { basis.map { store.data.unit(for: $0.exerciseID) } ?? store.data.settings.unit }
    /// The weights the rows resolve against, for the opened exercise.
    private var basis: Variant? {
        switch scope {
        case .variant(let id): return library.variant(id)
        case .draft(let draft): return draft.plans.first { $0.plan.id == draft.focus }?.plan
        case .sessionExercise(let id):
            guard let item = store.activeExercise(id), var variant = store.data.variant(item.variantID) else { return nil }
            // Today's first load already includes its percentage and any entered weight.
            variant.sets = []
            variant.workingWeight = item.workingLoad(fallback: variant.workingWeight); variant.rounding = item.roundingIncrement ?? variant.rounding
            return variant
        default: return nil
        }
    }
    private func subtitle(_ focus: Item) -> String? {
        let unit = shownUnit
        guard let basis, let load = loadText(basis.referenceWeight(plates: store.data.plateSet(for: basis.exerciseID)), mode: .strength, unit: unit) else { return focus.name }
        return "\(focus.name) · \(load) \(unit.rawValue) working"
    }

    /// The warm-ups applied last, when they are not one of the presets: rows edited before applying.
    private var lastRows: WarmupPreset? {
        guard let last = store.data.settings.lastWarmups, !presets.contains(where: { $0.id == last.id }) else { return nil }
        return last
    }
    private func sourceRows(_ source: Source) -> [SetPlan] {
        switch source {
        case .current: return focusWarmups ?? []
        case .last: return lastRows?.sets ?? []
        case .preset(let id): return presets.first { $0.id == id }?.sets ?? []
        case .new: return [Self.newRow()]
        }
    }
    private var sourceName: String? { if case .preset(let id) = source { return presets.first { $0.id == id }?.name }; return nil }
    /// Edited compares targets and loads, not set identities.
    private var edited: Bool { Self.stripped(rows) != Self.stripped(sourceRows(source)) }
    private static func stripped(_ plans: [SetPlan]) -> [SetPlan] { plans.map { var plan = $0; plan.id = WarmupPreset.standard.id; plan.kind = .warmup; return plan } }

    private var primaryTitle: String {
        if isPresetScope { return store.data.warmupPresets.contains { $0.id == presetID } ? "Save Preset" : "Create Preset" }
        if selected.count == 1, let item = items.first(where: { selected.contains($0.id) }) { return "Apply to \(item.name)" }
        return "Apply to \(selected.count) Exercises"
    }
    private var secondaryTitle: String? {
        if case .preset(let id) = source, let preset = editablePreset(id) { return edited ? "Save Changes to \(preset.name)" : nil }
        if case .preset = source, !edited { return nil }
        return "Save as New Preset"
    }
    private var canFinish: Bool {
        guard !rows.isEmpty, rows.allSatisfy(\.isValid) else { return false }
        return isPresetScope ? !presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : !selected.isEmpty
    }
    /// The selected exercises Remove takes warm-ups from.
    private var removing: [Item] { items.filter { selected.contains($0.id) && $0.removable } }
    private var removable: Bool { !removing.isEmpty }
    private var removeTarget: String { removing.count == 1 ? removing[0].name : "\(removing.count) Exercises" }
    private var isNewPreset: Bool { !store.data.warmupPresets.contains { $0.id == presetID } }
    private var presetEdited: Bool {
        guard isPresetScope, let original else { return false }
        return presetName != original.name || Self.stripped(rows) != Self.stripped(original.sets)
    }

    // MARK: Actions

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch scope {
        case .variant(let id), .sessionExercise(let id): selected = [id]
        case .draft(let draft): selected = [draft.focus]
        default: selected = Set(items.map(\.id))
        }
        // The sheet opens on the warm-ups applied last, so Apply repeats them in one tap.
        let last = store.data.settings.lastWarmups
        show(last.flatMap { last in presets.contains { $0.id == last.id } ? .preset(last.id) : nil } ?? (lastRows == nil ? .preset(WarmupPreset.standard.id) : .last))
    }
    private func pick(_ value: Source) {
        guard value != source else { return }
        drafts[source] = edited ? rows : nil
        show(value)
    }
    private func show(_ value: Source) { source = value; rows = drafts[value] ?? sourceRows(value) }
    private func replace(_ plan: SetPlan) { if let index = rows.firstIndex(where: { $0.id == plan.id }) { rows[index] = plan } }

    private func apply() {
        let plans = rows
        // Remembered as applied, so the sheet opens on exactly these next time.
        let last = !edited && sourceName != nil ? WarmupPreset(id: presetIDForSource ?? UUID(), name: sourceName!, sets: plans) : WarmupPreset(name: "Last Warm-ups", sets: plans)
        let ids = selected, replacing = replacing
        if case .draft(let draft) = scope {
            guard store.perform({ $0.settings.lastWarmups = last }) else { return }
            var given: [UUID: [SetPlan]] = [:]
            for (_, plan) in draft.plans where ids.contains(plan.id) {
                let fitting = ids.count == 1 ? plans : store.data.warmups(plans, fitting: plan.referenceWeight(plates: store.data.plateSet(for: plan.exerciseID)), exerciseID: plan.exerciseID)
                if !fitting.isEmpty { given[plan.id] = fitting }
            }
            draft.apply(given, replacing)
            return dismiss()
        }
        let live = isLive
        guard store.perform(forNextWorkout: changingDay, { data in
            data.settings.lastWarmups = last
            if live { try data.applyWarmups(plans, toSessionExercises: ids, replacing: replacing) }
            else { try data.applyWarmups(plans, toVariants: ids, replacing: replacing) }
        }) else { return }
        if live {
            // Warm-ups put back by an earlier undo would sit beside these.
            store.clearWorkoutUndo()
            if let first = store.data.activeSession?.exercises.first(where: { ids.contains($0.id) }) {
                store.perform { $0.setExerciseExpanded(first.id, expanded: true, focus: true) }
                store.focusExercise(first.id)
            }
        }
        dismiss()
    }
    private var presetIDForSource: UUID? { if case .preset(let id) = source { return id }; return nil }
    /// Takes the warm-ups off at once; the undo pill puts them back.
    private func removeWarmups() {
        let ids = Set(removing.map(\.id)), text = "Removed warm-ups from \(removing.count == 1 ? removing[0].name : "\(removing.count) exercises")"
        if isLive {
            let done = store.undoable(text) { $0.removePendingWarmups(fromSessionExercises: ids) }
            if done { dismiss() }
            return
        }
        if case .draft(let draft) = scope {
            draft.apply(Dictionary(uniqueKeysWithValues: ids.map { ($0, []) }), true)
            return dismiss()
        }
        var removed: [UUID: [SetPlan]] = [:]
        guard store.perform(forNextWorkout: changingDay, { removed = $0.removeWarmups(fromVariants: ids) }) else { return }
        let taken = removed
        store.announce(text, symbol: "trash.fill", role: .failure) { [weak store, changingDay] in
            store?.perform(forNextWorkout: changingDay) { $0.restoreWarmups(taken) } ?? false
        }
        dismiss()
    }
    private func cancel() {
        if presetEdited { discarding = true } else { resolved = true; dismiss() }
    }
    private func saveChanges(_ id: UUID) {
        guard let preset = editablePreset(id) else { return }
        if store.perform({ try $0.saveWarmupPreset(WarmupPreset(id: id, name: preset.name, sets: rows)) }) { rows = sourceRows(source) }
    }
    private func saveNewPreset() {
        let preset = WarmupPreset(name: newName, sets: rows)
        if store.perform({ try $0.saveWarmupPreset(preset) }) { drafts[source] = nil; show(.preset(preset.id)) }
    }
    private func savePreset() {
        if storePreset() { resolved = true; dismiss() }
    }
    private func storePreset() -> Bool {
        store.perform { try $0.saveWarmupPreset(WarmupPreset(id: presetID ?? UUID(), name: presetName, sets: rows)) }
    }

    private func percentEdit(_ plan: SetPlan, unit: WeightUnit) -> NumericEdit {
        SetField.percent.edit(value: plan.percent, context: focus?.name ?? "Warm-up", unit: unit, mode: .strength, previous: nil, next: nil) { percent in
            guard let percent else { return false }
            var edited = plan; edited.percent = percent; replace(edited); return true
        }
    }
    private func weightEdit(_ plan: SetPlan, unit: WeightUnit) -> NumericEdit {
        NumericEdit(title: "Weight", context: focus?.name, value: unit.display(plan.fixedWeight), step: unit == .kg ? 2.5 : 5, maximum: 10000) { value in
            var edited = plan; edited.fixedWeight = unit.kilograms(value ?? 0); replace(edited); return true
        }
    }
}

/// The checkmark that closes a sheet whose edits are already applied.
struct DoneButton: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly) }
}
