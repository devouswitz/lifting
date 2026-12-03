import SwiftUI
import LiftingCore

struct RoutineEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dismiss) private var dismiss
    let routineID: UUID
    @State private var picker = false
    @State private var lifted: LiftedRow?
    @State private var rows = RowFrames()
    @State private var expanded: UUID?
    /// The slot whose superset or circuit is being edited. The sheet is keyed on it, so it always opens on that exercise.
    @State private var linking: LinkTarget?
    /// The slot whose exercise is being swapped.
    @State private var swapping: LinkTarget?
    @State private var warmups = false
    @State private var renaming = false
    @State private var name = ""
    private var routine: Routine? { store.data.routine(routineID) }

    var body: some View {
        ScrollView {
            if let routine {
                LazyVStack(alignment: .leading, spacing: 12) {
                    // Every day can be started from its own screen, however it was opened.
                    if !routine.slots.isEmpty { StartDayButton(day: routine) }
                    DeferredTextField(title: "Day note", value: routine.notes, axis: .vertical) { value in update { $0.notes = value } }
                        .lineLimit(1...6).padding(16).card(padding: 0)
                    if !routine.slots.isEmpty {
                        let lifts = routine.slots.contains { store.data.variant($0.variantID).flatMap { store.data.exercise($0.exerciseID) }?.mode != .cardio }
                        GestureHintRow(hints: GestureHint.day(lifts: lifts))
                    }
                    ForEach(routine.slots) { slot in
                        if let initial = store.data.variant(slot.variantID) {
                            TemplateExerciseCard(
                                variant: Binding(get: { store.data.variant(slot.variantID) ?? initial }, set: { _ = store.saveVariant($0) }),
                                expanded: expanded == slot.id,
                                groupTitle: groupTitle(slot, in: routine),
                                toggle: { withAnimation(.snappy) { expanded = expanded == slot.id ? nil : slot.id } },
                                link: { linking = LinkTarget(id: slot.id) },
                                move: { offset in move(slot.id, by: offset) },
                                canMoveUp: routine.slots.first?.id != slot.id,
                                canMoveDown: routine.slots.last?.id != slot.id,
                                slotID: slot.id, reordering: reordering,
                                remove: { remove(slot) },
                                swap: { id in store.perform { try $0.swapSlotExercise(routineID: routineID, slotID: slot.id, to: id) } },
                                substitute: { swapping = LinkTarget(id: slot.id) }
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
                ToolbarItem(placement: .primaryAction) {
                    DayMenu(day: routine, program: store.data.programForDay(routineID),
                            onDelete: { dismiss() }, onRename: { name = routine.name; renaming = true },
                            onWarmups: { warmups = true })
                }
            }
        }
        .alert("Rename Day", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { update { $0.name = name.trimmingCharacters(in: .whitespacesAndNewlines) } }.disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 200)
            Button("Cancel", role: .cancel) {}
        }
        .onAppear { if expanded == nil { expanded = routine?.slots.first?.id } }
        .sheet(isPresented: $picker) { ExercisePicker(title: "Add Exercises", onAdd: { store.add($0, to: routineID) }).sheetSize() }
        .sheet(item: $linking) { LinkedExerciseEditor(routineID: routineID, exerciseID: $0.id).sheetSize() }
        .sheet(item: $swapping) { target in
            let current = routine?.slots.first { $0.id == target.id }.flatMap { store.data.variant($0.variantID) }.flatMap { store.data.exercise($0.exerciseID) }
            let inDay = Set(routine?.slots.compactMap { store.data.variant($0.variantID)?.exerciseID } ?? [])
            ExercisePicker(title: "Swap Exercise", similarMuscle: current?.muscle, excluded: inDay, onSelect: { exercise in
                store.perform { try $0.swapSlotExercise(routineID: routineID, slotID: target.id, to: exercise.id) }
            }).sheetSize()
        }
        .sheet(isPresented: $warmups) { WarmupsSheet(routineID: routineID).sheetSize() }
    }

    private var reordering: Reordering {
        let slots = routine?.slots ?? []
        return Reordering(space: "day", lifted: $lifted, rows: rows, linked: { id in
            guard let group = slots.first(where: { $0.id == id })?.group, !group.isEmpty else { return [id] }
            return slots.filter { $0.group == group }.map(\.id)
        }) { source, target, after in
            store.perform { $0.moveSlot(source, routineID: routineID, relativeTo: target, after: after) }
        }
    }
    private func groupTitle(_ slot: RoutineSlot, in routine: Routine) -> String? {
        guard !slot.group.isEmpty else { return nil }
        let count = routine.slots.filter { $0.group == slot.group }.count
        return count > 1 ? (count > 2 ? "Circuit" : "Superset") : nil
    }

    private func update(_ change: (inout Routine) -> Void) {
        store.perform { data in
            guard let index = data.routines.firstIndex(where: { $0.id == routineID }) else { return }
            change(&data.routines[index])
        }
    }
    /// Takes an exercise out of the day at once; the notice offers Undo.
    private func remove(_ slot: RoutineSlot) {
        guard let index = routine?.slots.firstIndex(where: { $0.id == slot.id }) else { return }
        let name = store.data.variant(slot.variantID).flatMap { store.data.exercise($0.exerciseID)?.name } ?? "exercise"
        update { $0.slots.remove(at: index) }
        store.announce("Removed \(name)", symbol: "trash.fill", role: .failure) {
            update { day in if !day.slots.contains(where: { $0.id == slot.id }) { day.slots.insert(slot, at: min(index, day.slots.count)) } }
        }
    }
    private func move(_ id: UUID, by offset: Int) { store.perform { $0.moveSlot(id, routineID: routineID, offset: offset) } }
}

struct LinkTarget: Identifiable { let id: UUID }

struct ExercisePicker: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.palette) private var palette
    let title: String
    var similarMuscle: String? = nil
    /// Exercises left out of the list, such as the one being swapped and the others already in the day or workout.
    var excluded: Set<UUID> = []
    var substitution = false
    var onSelect: (Exercise) -> Void = { _ in }
    var onSubstitute: ((Exercise, Bool) -> Void)? = nil
    var onAdd: (([Exercise]) -> Bool)? = nil
    @State private var selected: [UUID] = []
    @State private var search = ""
    @State private var future = false
    @State private var creating = false
    @State private var committed = false
    @State private var discarding = false
    @State private var lists = PickerLists()
    /// Adding remembers its filters between visits. A swap starts from every exercise with the same muscle first,
    /// and its filters last while it is open.
    @AppStorage("exercisePicker.muscle") private var savedMuscle = ""
    @AppStorage("exercisePicker.equipment") private var savedEquipment = ""
    @State private var swapMuscle = ""
    @State private var swapEquipment = ""
    private var muscleChoice: Binding<String> { onAdd != nil ? $savedMuscle : $swapMuscle }
    private var equipmentChoice: Binding<String> { onAdd != nil ? $savedEquipment : $swapEquipment }
    /// The chosen filters, or none when a remembered one no longer has exercises.
    private var muscle: String { lists.muscles.contains(muscleChoice.wrappedValue) ? muscleChoice.wrappedValue : "" }
    private var equipment: String { lists.equipment.contains(equipmentChoice.wrappedValue) ? equipmentChoice.wrappedValue : "" }

    private func passesFilters(_ exercise: Exercise) -> Bool {
        !excluded.contains(exercise.id) && (muscle.isEmpty || lists.isMuscle(exercise, muscle)) && (equipment.isEmpty || ExerciseCategory.key(lists.equipment(of: exercise)) == ExerciseCategory.key(equipment))
    }
    /// Searched: names that start with the search, then names that hold it, then other names, muscles and equipment.
    /// Otherwise A to Z, a swap's muscle first.
    var matches: [Exercise] {
        let filtered = lists.exercises.filter(passesFilters)
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !query.isEmpty else {
            guard let similarMuscle else { return filtered }
            return filtered.filter { $0.muscle == similarMuscle } + filtered.filter { $0.muscle != similarMuscle }
        }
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
    private var recent: [Exercise] {
        guard search.trimmingCharacters(in: .whitespaces).isEmpty else { return [] }
        return lists.recent.compactMap { store.data.exercise($0) }.filter(passesFilters)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Exercise, muscle, equipment", text: $search)
                        .textFieldStyle(.plain).accessibilityIdentifier("exercise.search")
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).accessibilityLabel("Clear search") }
                }.padding(12).background(.quaternary, in: RoundedRectangle(cornerRadius: 12)).padding(.horizontal, 16).padding(.top, 8)
                HStack(spacing: 8) {
                    filterMenu("All muscles", label: "Muscle", choice: muscleChoice, current: muscle, choices: lists.muscles)
                    filterMenu("All equipment", label: "Equipment", choice: equipmentChoice, current: equipment, choices: lists.equipment)
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16).padding(.vertical, 10)
            List {
                if substitution {
                    Section {
                        Picker("Scope", selection: $future) { Text("Today only").tag(false); Text("Future sessions").tag(true) }.pickerStyle(.segmented)
                    } footer: { Text(future ? "Future sessions of this day use the new exercise." : "The saved day stays unchanged.") }
                }
                let recent = recent, matches = matches
                if !recent.isEmpty {
                    Section("Recent") { ForEach(recent) { row($0, identifier: "exercise.recent.\($0.id)") } }
                }
                if recent.isEmpty { Section { allRows(matches) } } else { Section("All Exercises") { allRows(matches) } }
            }.listStyle(.plain)
            }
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
        }
        .onChange(of: store.data.exercises, initial: true) { lists = PickerLists(store.data) }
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
            if substitution { onSubstitute?(picked, future) } else { onSelect(picked) }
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

    @ViewBuilder func allRows(_ matches: [Exercise]) -> some View {
        ForEach(matches) { row($0, identifier: "exercise.pick.\($0.id)") }
        if matches.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("No exercises match.").foregroundStyle(.secondary)
                if !muscle.isEmpty || !equipment.isEmpty {
                    Button("Clear Filters") { muscleChoice.wrappedValue = ""; equipmentChoice.wrappedValue = "" }
                        .buttonStyle(.borderless).foregroundStyle(palette.action)
                }
            }.padding(.vertical, 6)
        }
        Button { creating = true } label: { Label(search.isEmpty ? "Create Exercise" : "Create \"\(search)\"", systemImage: "plus") }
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
    }

    /// A choice menu drawn as a chip: plain for all, in the Action color when it narrows the list.
    func filterMenu(_ allTitle: String, label: String, choice: Binding<String>, current: String, choices: [String]) -> some View {
        Menu {
            Picker(label, selection: Binding(get: { current }, set: { choice.wrappedValue = $0 })) {
                Text(allTitle).tag("")
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(current.isEmpty ? allTitle : current).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline.weight(current.isEmpty ? .regular : .semibold))
            .foregroundStyle(current.isEmpty ? Color.primary : palette.action)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .background(current.isEmpty ? AnyShapeStyle(.quaternary) : AnyShapeStyle(palette.wash(.action)), in: Capsule())
            .overlay { if !current.isEmpty { Capsule().strokeBorder(palette.action, lineWidth: 1.5) } }
            // A 44-point hit area around the 36-point chip.
            .padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
        }
        .compactMenu()
        .accessibilityLabel("\(label), \(current.isEmpty ? allTitle : current)")
        .accessibilityIdentifier("exercise.filter.\(label.lowercased())")
    }
}

/// The picker's lists, worked out when the library changes rather than on every keystroke: the library and the
/// built-in exercises it has no version of, A to Z, the recent ones, and the muscles and equipment to filter by.
private struct PickerLists {
    var exercises: [Exercise] = []
    var recent: [UUID] = []
    var muscles: [String] = []
    var equipment: [String] = []
    private var equipmentByID: [UUID: String] = [:]
    private var textByID: [UUID: String] = [:]

    init() {}
    init(_ data: TrainingData) {
        exercises = (data.exercises + data.catalogExercisesNotInLibrary()).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        recent = data.recentExerciseIDs()
        for exercise in exercises {
            let gear = ExerciseCategory.clean(EquipmentFamily.equipment(exercise))
            equipmentByID[exercise.id] = gear
            textByID[exercise.id] = ([exercise.name, exercise.muscle, gear] + (exercise.secondaryMuscles ?? []) + [ExerciseCatalog.otherNames(of: exercise.id) ?? ""])
                .joined(separator: " ").lowercased()
        }
        muscles = MuscleGroups.sorted(Array(Set(exercises.map { MuscleGroups.clean($0.muscle) })))
        var seen = Set<String>()
        let gear = exercises.compactMap { equipmentByID[$0.id] }.filter { !$0.isEmpty && seen.insert(ExerciseCategory.key($0)).inserted }
        let usual = EquipmentFamily.choices.compactMap { choice in gear.first { ExerciseCategory.key($0) == ExerciseCategory.key(choice) } }
        let others = gear.filter { !usual.contains($0) }.sorted { a, b in
            a == "Other" || b == "Other" ? b == "Other" && a != "Other" : a.localizedStandardCompare(b) == .orderedAscending
        }
        equipment = usual + others
    }

    func equipment(of exercise: Exercise) -> String { equipmentByID[exercise.id] ?? ExerciseCategory.clean(EquipmentFamily.equipment(exercise)) }
    func text(of exercise: Exercise) -> String { textByID[exercise.id] ?? exercise.name.lowercased() }
    /// A group such as Legs also takes in the muscles inside it.
    func isMuscle(_ exercise: Exercise, _ muscle: String) -> Bool {
        let primary = MuscleGroups.clean(exercise.muscle)
        return primary == muscle || MuscleGroups.parents[muscle]?.contains(primary) == true
    }
}

struct ExerciseEditor: View {
    @EnvironmentObject private var store: AppStore
    private let original: Exercise
    private let isNew: Bool
    private let onSave: (Exercise) -> Bool
    @State private var exercise: Exercise

    init(initialName: String = "", initialExercise: Exercise? = nil, onSave: @escaping (Exercise) -> Bool) {
        let value = initialExercise ?? Exercise(name: initialName)
        original = value; isNew = initialExercise == nil; self.onSave = onSave
        _exercise = State(initialValue: value)
    }
    private var valid: Bool {
        let name = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name.count <= 200
    }
    var body: some View {
        DraftEditor(valid: valid, changed: exercise != original, confirmation: isNew ? "Create" : nil, save: {
            var edited = exercise
            edited.name = edited.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return onSave(edited)
        }) {
            ThemedForm {
                Section {
                    TextField("Name", text: $exercise.name)
                    Picker("Type", selection: $exercise.mode) { ForEach(ExerciseMode.allCases) { Text($0.title).tag($0) } }
                    category("Equipment", kind: .equipment, value: $exercise.equipment, allowsEmpty: true)
                }
                Section("Muscles") {
                    category("Primary muscle", kind: .muscle, value: $exercise.muscle)
                    NavigationLink {
                        CategoryPicker(title: "Secondary Muscles", choices: ExerciseCategory.muscle.choices(in: catalog).filter { ExerciseCategory.key($0) != ExerciseCategory.key(exercise.muscle) }, selection: Binding(get: { exercise.secondaryMuscles ?? [] }, set: { exercise.secondaryMuscles = $0 }), multiple: true)
                    } label: { LabeledContent("Secondary muscles", value: (exercise.secondaryMuscles ?? []).isEmpty ? "None" : (exercise.secondaryMuscles ?? []).joined(separator: ", ")) }
                }
            }.formStyle(.grouped).navigationTitle(isNew ? "New Exercise" : "Edit Exercise").inlineTitle()
        }
    }
    private var catalog: [Exercise] { store.data.exercises + [exercise] }
    private func category(_ title: String, kind: ExerciseCategory, value: Binding<String>, allowsEmpty: Bool = false) -> some View {
        NavigationLink {
            CategoryPicker(title: title, choices: kind.choices(in: catalog), selection: Binding(get: { value.wrappedValue.isEmpty ? [] : [value.wrappedValue] }, set: { values in
                value.wrappedValue = values.first ?? ""
                if kind == .muscle { exercise.secondaryMuscles?.removeAll { ExerciseCategory.key($0) == ExerciseCategory.key(value.wrappedValue) } }
            }), allowsEmpty: allowsEmpty)
        } label: { LabeledContent(title, value: value.wrappedValue.isEmpty ? "None" : value.wrappedValue) }
    }
}
