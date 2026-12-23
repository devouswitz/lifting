import SwiftUI
import LiftingCore

struct RoutineEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let routineID: UUID
    /// Opened from Train, before the day is started: changes are for the next workout only, until Save Day.
    var forNextWorkout = false
    @State private var picker = false
    @State private var lifted: LiftedRow?
    @State private var rows = RowFrames()
    @State private var expanded: UUID?
    /// The slot whose superset or circuit is being edited. The sheet is keyed on it, so it always opens on that exercise.
    @State private var linking: LinkTarget?
    /// The slot whose exercise is being swapped.
    @State private var swapping: LinkTarget?
    /// The slot swapped to an exercise whose max is not known, asked for once the picker has closed.
    @State private var needsMax: UUID?
    @State private var asksMax: UUID?
    @State private var warmups = false
    @State private var renaming = false
    @State private var name = ""
    @State private var summary: PlanSummarySource?
    private var library: TrainingData { store.library(for: routineID) }
    private var routine: Routine? { library.routine(routineID) }
    /// The day, while edits are for its next workout only. A day with such changes takes more wherever it is opened.
    private var scope: UUID? { forNextWorkout || store.data.hasDayChanges(routineID) ? routineID : nil }

    var body: some View {
        ScrollView {
            if let routine {
                LazyVStack(alignment: .leading, spacing: 12) {
                    // Every day can be started from its own screen, however it was opened.
                    if !routine.slots.isEmpty { StartDayButton(day: routine) }
                    DeferredTextField(title: "Day note", value: routine.notes, axis: .vertical) { value in update { $0.notes = value } }
                        .lineLimit(1...6).padding(16).card(padding: 0)
                    if !routine.slots.isEmpty {
                        let lifts = routine.slots.contains { library.variant($0.variantID).flatMap { store.data.exercise($0.exerciseID) }?.mode != .cardio }
                        GestureHintRow(hints: GestureHint.day(lifts: lifts, moves: routine.slots.count > 1), lifts: lifts)
                    }
                    ForEach(routine.slots) { slot in
                        if let initial = library.variant(slot.variantID) {
                            TemplateExerciseCard(
                                variant: Binding(get: { library.variant(slot.variantID) ?? initial }, set: { _ = store.saveVariant($0, forNextWorkout: scope) }),
                                expanded: expanded == slot.id,
                                groupTitle: groupTitle(slot, in: routine),
                                toggle: { withAnimation(.snappy) { expanded = expanded == slot.id ? nil : slot.id } },
                                link: { linking = LinkTarget(id: slot.id) },
                                move: { offset in move(slot.id, by: offset) },
                                canMoveUp: routine.slots.first?.id != slot.id,
                                canMoveDown: routine.slots.last?.id != slot.id,
                                slotID: slot.id, reordering: reordering,
                                remove: { store.removeSlot(slot.id, from: routineID, forNextWorkout: scope != nil) },
                                swap: { id in swap(slot.id, to: id); askMax() },
                                substitute: { swapping = LinkTarget(id: slot.id) },
                                asksMax: Binding(get: { asksMax == slot.id }, set: { if !$0 { asksMax = nil } })
                            )
                        }
                    }
                    Button { picker = true } label: { Label("Add Exercises", systemImage: "plus") }.buttonStyle(FieldButtonStyle()).accessibilityIdentifier("routine.addExercises")
                }.padding(16).readableWidth().reorderingStack("day")
            }
        }
        .reorderingScroll().background(palette.background).navigationTitle(routine?.name ?? "Day").inlineTitle()
        .toolbar {
            if let routine {
                if store.data.hasDayChanges(routineID) {
                    ToolbarItem(placement: .primaryAction) { Button("Save Day") { store.saveDayChanges(routine) }.accessibilityIdentifier("day.save") }
                }
                ToolbarItem(placement: .primaryAction) {
                    DayMenu(day: routine, program: store.data.programForDay(routineID),
                            onDelete: { dismiss() }, onRename: { name = routine.name; renaming = true },
                            onWarmups: { warmups = true },
                            onSummary: { summary = store.data.programForDay(routineID).map { .program($0.id, at: routineID) } ?? .day(routineID) })
                }
            }
        }
        .alert("Rename Day", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { update { $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines) } }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 200)
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { if expanded == nil { expanded = routine?.slots.first?.id } }
        .sheet(isPresented: $picker) { ExercisePicker(title: "Add Exercises", onAdd: { exercises in withAnimation(.snappy(duration: 0.35)) { store.add(exercises, to: routineID, forNextWorkout: scope != nil) } }).sheetSize() }
        .sheet(item: $linking) { LinkedExerciseEditor(routineID: routineID, exerciseID: $0.id).sheetSize() }
        .sheet(item: $swapping, onDismiss: askMax) { target in
            let current = routine?.slots.first { $0.id == target.id }.flatMap { library.variant($0.variantID) }.flatMap { store.data.exercise($0.exerciseID) }
            let inDay = Set(routine?.slots.compactMap { library.variant($0.variantID)?.exerciseID } ?? [])
            // A swap for the next workout alone is of this day.
            let others = scope == nil ? current.map { store.data.otherDays(training: $0.id, as: routineID) } ?? [] : []
            ExercisePicker(title: "Swap Exercise", similarMuscle: current?.muscle, excluded: inDay, scopes: others.isEmpty ? [] : ["This Day", "Every Day"], onSwap: { exercise, choice in
                swap(target.id, to: exercise.id, everyDay: choice == 1)
            }).sheetSize()
        }
        .sheet(isPresented: $warmups) { WarmupsSheet(routineID: routineID).sheetSize() }
        .sheet(item: $summary) { PlanSummarySheet(source: $0).sheetSize() }
        .environment(\.changingDay, scope)
    }

    private func swap(_ slot: UUID, to exercise: UUID, everyDay: Bool = false) {
        guard store.perform(forNextWorkout: scope, { try $0.swapSlotExercise(routineID: routineID, slotID: slot, to: exercise, everyDay: everyDay) }) else { return }
        if let plan = routine?.slots.first(where: { $0.id == slot }).flatMap({ library.variant($0.variantID) }), plan.hasPercentages || (library.cycleTable(for: plan.id) ?? store.data.weeks(shownFor: plan))?.weeks.hasPercentages == true, plan.workingWeight == 0 { needsMax = slot }
    }
    private func askMax() {
        guard let slot = needsMax else { return }
        needsMax = nil; expanded = slot; asksMax = slot
    }

    private var reordering: Reordering {
        let slots = routine?.slots ?? []
        return Reordering(space: "day", lifted: $lifted, rows: rows, linked: { id in
            guard let group = slots.first(where: { $0.id == id })?.group, !group.isEmpty else { return [id] }
            return slots.filter { $0.group == group }.map(\.id)
        }) { source, target, after in
            store.perform(forNextWorkout: scope) { $0.moveSlot(source, routineID: routineID, relativeTo: target, after: after) }
        }
    }
    private func groupTitle(_ slot: RoutineSlot, in routine: Routine) -> String? {
        guard !slot.group.isEmpty else { return nil }
        let count = routine.slots.filter { $0.group == slot.group }.count
        return count > 1 ? (count > 2 ? "Circuit" : "Superset") : nil
    }

    @discardableResult private func update(_ change: (inout Routine) -> Void) -> Bool {
        store.perform(forNextWorkout: scope) { data in
            guard let index = data.routines.firstIndex(where: { $0.id == routineID }) else { return }
            change(&data.routines[index])
        }
    }
    private func move(_ id: UUID, by offset: Int) { store.perform(forNextWorkout: scope) { $0.moveSlot(id, routineID: routineID, offset: offset) } }
}

struct LinkTarget: Identifiable { let id: UUID }

extension EnvironmentValues {
    /// The day being changed for its next workout only, on its screen and the sheets opened from it: they read plans
    /// with those changes (`AppStore.library`) and save edits to them. Nil where edits are saved to the library.
    @Entry var changingDay: UUID? = nil
}

struct ExercisePicker: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.palette) private var palette
    let title: String
    var similarMuscle: String? = nil
    /// Exercises left out of the list, such as the one being swapped and the others already in the day or workout.
    var excluded: Set<UUID> = []
    var substitution = false
    /// The swap can also change the saved day, so Future sessions is offered.
    var swapsForFuture = false
    var onSelect: (Exercise) -> Void = { _ in }
    /// How far a swap can go, such as this day or every day, and the choice made of them.
    var scopes: [String] = []
    var onSwap: ((Exercise, Int) -> Void)? = nil
    var onSubstitute: ((Exercise, Bool) -> Void)? = nil
    var onAdd: (([Exercise]) -> Bool)? = nil
    @State private var selected: [UUID] = []
    @State private var search = ""
    @State private var future = false
    @State private var scope = 0
    @State private var creating = false
    /// The exercise held to edit its name, muscles, or equipment without leaving the picker.
    @State private var editing: Exercise?
    @State private var committed = false
    @State private var discarding = false
    @State private var lists = PickerLists()
    /// The type shown, All or one of strength, bodyweight, and cardio. Adding remembers it between visits; a swap
    /// starts from All.
    @AppStorage("exercisePicker.type") private var savedType = "All"
    @State private var swapType = "All"
    private var typeChoice: Binding<String> { onAdd != nil ? $savedType : $swapType }

    private func passesFilters(_ exercise: Exercise) -> Bool {
        !excluded.contains(exercise.id) && (typeChoice.wrappedValue == "All" || exercise.mode.title == typeChoice.wrappedValue)
    }
    /// The library A to Z, a swap's muscle first. A search also reaches the built-in exercises not in the library:
    /// names that start with it, then names that hold it, then other names, muscles, and equipment.
    var matches: [Exercise] {
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else {
            let library = lists.exercises.filter { store.data.exercise($0.id) != nil && passesFilters($0) }
            guard let similarMuscle else { return library }
            return library.filter { $0.muscle == similarMuscle } + library.filter { $0.muscle != similarMuscle }
        }
        let filtered = lists.exercises.filter(passesFilters)
        let words = query.split(separator: " "), compact = ExternalHistoryCSV.normalized(query)
        func rank(_ exercise: Exercise) -> Int? {
            let name = exercise.name.lowercased()
            if name.hasPrefix(query) { return 0 }
            if name.contains(query) || (!compact.isEmpty && ExternalHistoryCSV.normalized(name).contains(compact)) { return 1 }
            if words.allSatisfy({ name.contains($0) }) { return 2 }
            return words.allSatisfy({ lists.text(of: exercise).contains($0) }) ? 3 : nil
        }
        // Ties keep A to Z.
        return filtered.enumerated().compactMap { item in rank(item.element).map { ($0, item.offset, item.element) } }
            .sorted { ($0.0, $0.1) < ($1.0, $1.1) }.map(\.2)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Exercise, muscle, equipment", text: $search)
                        .textFieldStyle(.plain).accessibilityIdentifier("exercise.search")
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                }.padding(12).background(palette.field, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16).padding(.top, 8)
                Picker("Type", selection: typeChoice.animatedSet()) { Text("All").tag("All"); ForEach(ExerciseMode.allCases) { Text($0.title).tag($0.title) } }
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.vertical, 10).accessibilityIdentifier("exercise.type")
            List {
                if substitution, swapsForFuture {
                    Picker("Scope", selection: $future) { Text("Today only").tag(false); Text("Future sessions").tag(true) }.pickerStyle(.segmented)
                        .accessibilityIdentifier("exercise.scope").listRowBackground(Color.clear)
                }
                if scopes.count > 1 {
                    Picker("Scope", selection: $scope) { ForEach(Array(scopes.enumerated()), id: \.offset) { Text($1).tag($0) } }.pickerStyle(.segmented)
                        .accessibilityIdentifier("exercise.scope").listRowBackground(Color.clear)
                }
                ForEach(matches) { row($0, identifier: "exercise.pick.\($0.id)") }
                Button { creating = true } label: { Label(search.isEmpty ? "Create Exercise" : "Create \"\(search)\"", systemImage: "plus") }
                    .listRowBackground(Color.clear)
            }.listStyle(.plain).scrollContentBackground(.hidden)
            }
            // One surface from the title to the last row, as the keypad's.
            .background(palette.card)
            #if os(iOS)
            .toolbarBackground(palette.card, for: .navigationBar)
            #endif
            .navigationTitle(title).inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if selected.isEmpty { dismiss() } else { discarding = true } } }
                if let onAdd {
                    // Exercises are added in the order they were ticked.
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Add", systemImage: "checkmark") {
                            guard !committed, let exercises = library(selected), onAdd(exercises) else { return }
                            committed = true; dismiss()
                        }.labelStyle(.iconOnly).disabled(selected.isEmpty || committed).accessibilityIdentifier("exercise.addSelected")
                    }
                }
            }
            .sheet(isPresented: $creating) {
                ExerciseEditor(initialName: search) { exercise in
                    guard store.perform({ $0.exercises.append(exercise) }) else { return false }
                    choose(exercise)
                    return true
                }.sheetSize()
            }
            .sheet(item: $editing) { exercise in
                // A built-in exercise not yet in the library joins it, with its own id, when saved.
                ExerciseEditor(initialExercise: exercise) { value in
                    store.perform { data in
                        if data.exercise(value.id) != nil { data.updateExercise(value) }
                        else { data.exercises.append(value) }
                    }
                }.sheetSize()
            }
        }
        .presentationBackground(palette.card)
        .onChange(of: store.data.exercises, initial: true) { old, new in
            lists = PickerLists(store.data)
            // An exercise deleted from its editor here is no longer ticked.
            let deleted = Set(old.map(\.id)).subtracting(new.map(\.id))
            selected.removeAll { deleted.contains($0) }
        }
        // Ticked exercises are not swiped away; Cancel asks first.
        .interactiveDismissDisabled(!selected.isEmpty && !committed)
        .discardAlert(isPresented: $discarding) { dismiss() }
        .storeErrorAlert()
    }
}

private extension ExercisePicker {
    func choose(_ exercise: Exercise) {
        guard !committed else { return }
        if onAdd != nil {
            if let index = selected.firstIndex(of: exercise.id) { selected.remove(at: index) }
            else { selected.append(exercise.id) }
        } else {
            guard let picked = library([exercise.id])?.first else { return }
            committed = true
            if substitution { onSubstitute?(picked, future) } else if let onSwap { onSwap(picked, scope) } else { onSelect(picked) }
            dismiss()
        }
    }

    /// The picked exercises as library exercises. A built-in one joins the library here, once, with the id it
    /// has on every device, so the day or workout it goes into can refer to it.
    func library(_ ids: [UUID]) -> [Exercise]? {
        let missing = ids.filter { store.data.exercise($0) == nil }
        if !missing.isEmpty { guard store.perform({ $0.addCatalogExercises(missing) }) else { return nil } }
        return ids.compactMap { store.data.exercise($0) }
    }

    func row(_ exercise: Exercise, identifier: String) -> some View {
        Button {
            choose(exercise)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: exercise.mode.symbol).frame(width: 28)
                VStack(alignment: .leading, spacing: 4) {
                    Text(exercise.name).foregroundStyle(.primary)
                    Text([exercise.muscle, lists.equipment(of: exercise)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if onAdd != nil {
                    if let order = selected.firstIndex(of: exercise.id) {
                        Text("\(order + 1)").font(.footnote.weight(.bold)).monospacedDigit().foregroundStyle(palette.on(.action))
                            .frame(width: 24, height: 24).background(palette.action, in: Circle())
                    } else { Image(systemName: "circle").font(.title3).foregroundStyle(.tertiary) }
                }
                if exercise.muscle == similarMuscle { Image(systemName: "arrow.left.arrow.right").foregroundStyle(.secondary) }
            }.padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(exercise.id) ? .isSelected : []).accessibilityIdentifier(identifier)
        .longPress("Edit Exercise") { editing = exercise }
        .listRowBackground(Color.clear)
    }
}

/// The picker's lists, worked out when the library changes rather than on every keystroke: the library and the
/// built-in exercises it has no version of, A to Z, and each one's equipment and search text.
private struct PickerLists {
    var exercises: [Exercise] = []
    private var equipmentByID: [UUID: String] = [:]
    private var textByID: [UUID: String] = [:]

    init() {}
    init(_ data: TrainingData) {
        exercises = (data.exercises + data.catalogExercisesNotInLibrary()).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        for exercise in exercises {
            let gear = ExerciseCategory.clean(EquipmentFamily.equipment(exercise))
            equipmentByID[exercise.id] = gear
            textByID[exercise.id] = ([exercise.name, exercise.muscle, gear] + (exercise.secondaryMuscles ?? []) + [ExerciseCatalog.otherNames(of: exercise.id) ?? ""])
                .joined(separator: " ").lowercased()
        }
    }

    func equipment(of exercise: Exercise) -> String { equipmentByID[exercise.id] ?? ExerciseCategory.clean(EquipmentFamily.equipment(exercise)) }
    func text(of exercise: Exercise) -> String { textByID[exercise.id] ?? exercise.name.lowercased() }
}

struct ExerciseEditor: View {
    @EnvironmentObject private var store: AppStore
    private let original: Exercise
    private let isNew: Bool
    private let onSave: (Exercise) -> Bool
    @Draft private var exercise: Exercise
    @State private var deleting = false

    init(initialName: String = "", initialExercise: Exercise? = nil, onSave: @escaping (Exercise) -> Bool) {
        let value = initialExercise ?? Exercise(name: initialName)
        original = value; isNew = initialExercise == nil; self.onSave = onSave
        _exercise = Draft(wrappedValue: value)
    }
    private var valid: Bool {
        let name = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 200
    }
    /// The exercise to save: the fields this form edits that the user changed, applied to the exercise as it is now,
    /// which sync may have changed while the editor was open. A new exercise, or a built-in one not yet in the
    /// library, is saved as edited.
    static func saving(_ edit: EditedCopy<Exercise>, onto latest: Exercise?) -> Exercise {
        var edited = latest.map { edit.applied(to: $0, \.name, \.mode, \.equipment, \.muscle, \.secondaryMuscles, \.setup) } ?? edit.value
        edited.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let setup = (edited.setup ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        edited.setup = setup.isEmpty ? nil : String(setup.prefix(500))
        return edited
    }
    var body: some View {
        DraftEditor(valid: valid, changed: _exercise.changed, confirmation: isNew ? "Create" : nil, save: {
            onSave(Self.saving(_exercise.edit, onto: store.data.exercise(original.id)))
        }) { close in
            ThemedForm {
                Section {
                    TextField("Name", text: $exercise.name)
                    Picker("Type", selection: $exercise.mode) { ForEach(ExerciseMode.allCases) { Text($0.title).tag($0) } }
                    category("Equipment", kind: .equipment, value: $exercise.equipment, allowsEmpty: true)
                }
                Section("Muscles") {
                    category("Primary muscle", kind: .muscle, value: $exercise.muscle)
                    NavigationLink {
                        CategoryPicker(title: "Secondary Muscles", labels: .muscle, choices: ExerciseCategory.muscle.choices(in: catalog).filter { ExerciseCategory.key($0) != ExerciseCategory.key(exercise.muscle) }, selection: Binding(get: { exercise.secondaryMuscles ?? [] }, set: { exercise.secondaryMuscles = $0 }), multiple: true)
                    } label: { LabeledContent("Secondary muscles", value: (exercise.secondaryMuscles ?? []).isEmpty ? "None" : (exercise.secondaryMuscles ?? []).joined(separator: ", ")) }
                }
                // Seat height, pin hole, grip: shown under the exercise on every day it is done.
                Section("Setup") {
                    TextField("Setup", text: Binding(get: { exercise.setup ?? "" }, set: { exercise.setup = $0.isEmpty ? nil : $0 }), axis: .vertical).lineLimit(1...4)
                        .accessibilityIdentifier("exercise.setupField")
                }
                // Only an exercise no workout has and no day plans can go.
                if !isNew && store.data.canDeleteExercise(original.id) {
                    Section { Button("Delete Exercise", role: .destructive) { deleting = true }.accessibilityIdentifier("exercise.delete") }
                }
            }.formStyle(.grouped).navigationTitle(isNew ? "New Exercise" : "Edit Exercise").inlineTitle()
            .alert("Delete \(original.name)?", isPresented: $deleting) {
                Button("Delete Exercise", role: .destructive) { if store.perform({ try $0.deleteExercise(original.id) }) { close() } }
                Button("Cancel", role: .cancel) {}
            }
        }
    }
    private var catalog: [Exercise] { store.data.exercises + [exercise] }
    private func category(_ title: String, kind: ExerciseCategory, value: Binding<String>, allowsEmpty: Bool = false) -> some View {
        NavigationLink {
            CategoryPicker(title: title, labels: kind == .muscle ? .muscle : .equipment, choices: kind.choices(in: catalog), selection: Binding(get: { value.wrappedValue.isEmpty ? [] : [value.wrappedValue] }, set: { values in
                value.wrappedValue = values.first ?? ""
                if kind == .muscle { exercise.secondaryMuscles?.removeAll { ExerciseCategory.key($0) == ExerciseCategory.key(value.wrappedValue) } }
            }), allowsEmpty: allowsEmpty)
        } label: { LabeledContent(title, value: value.wrappedValue.isEmpty ? "None" : value.wrappedValue) }
    }
}
