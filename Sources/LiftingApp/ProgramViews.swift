import SwiftUI
import LiftingCore

/// All programs and day templates. Tap a program to load it; the info button opens it.
struct ProgramsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @State private var creatingProgram = false
    @State private var detail: UUID?
    @State private var deleting: TrainingProgram?
    var body: some View {
        ThemedForm {
            Section {
                ForEach(store.data.programs) { program in
                    HStack(spacing: 12) {
                        Button { withAnimation(.snappy(duration: 0.3)) { _ = store.perform { try $0.loadProgram(program.id) } } } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.action)
                                    .opacity(program.id == store.data.activeProgramID ? 1 : 0).frame(width: 20)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(program.name).foregroundStyle(.primary)
                                    Text(counted(program.dayIDs.count, "day")).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityLabel("\(program.name), \(counted(program.dayIDs.count, "day"))").accessibilityAddTraits(program.id == store.data.activeProgramID ? .isSelected : [])
                        Button { detail = program.id } label: { Image(systemName: "info.circle").font(.title3).foregroundStyle(palette.action) }
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                            .buttonStyle(.borderless).accessibilityLabel("Open \(program.name)").accessibilityIdentifier("programs.info.\(program.id)")
                    }
                    .contextMenu {
                        Button("Duplicate", systemImage: "plus.square.on.square") { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { _ = try $0.duplicateProgram(program.id) } } }
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = program }
                    }
                }
                .onMove { source, target in store.perform { $0.programs.move(fromOffsets: source, toOffset: target) } }
                AddRow(title: "New Program") { creatingProgram = true }.accessibilityIdentifier("programs.new")
            }
            Section {
                NavigationLink { SavedDaysView() } label: { Label("Saved Days", systemImage: "doc.on.doc") }
                NavigationLink { ExerciseLibraryView() } label: {
                    HStack { Label("Exercises", systemImage: "dumbbell"); Spacer(); Text("\(store.data.exercises.count)").foregroundStyle(.secondary).monospacedDigit() }
                }.accessibilityIdentifier("programs.exercises")
            }
        }
        .formStyle(.grouped).navigationTitle("Programs")
        .reorderToolbar(canReorder: store.data.programs.count > 1)
        .navigationDestination(item: $detail) { ProgramEditor(programID: $0) }
        // A new program has no days yet, so it opens on its own screen, where Add Day and Copy Day are.
        .sheet(isPresented: $creatingProgram) { NewProgramView { detail = $0 }.environmentObject(store).sheetSize() }
        .alert("Delete \(deleting?.name ?? "program") and its days?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Cancel", role: .cancel) { deleting = nil }
            Button("Delete Program", role: .destructive) { if let deleting { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.removeProgram(deleting.id) } } }; deleting = nil }
        }
    }
}

/// Every exercise, with New Exercise; a tap on one edits it.
struct ExerciseLibraryView: View {
    @EnvironmentObject var store: AppStore
    @State private var search = ""
    @State private var creating = false
    @State private var editing: Exercise?
    private var matches: [Exercise] {
        store.data.exercises.filter { search.isEmpty || "\($0.name) \($0.muscle) \($0.equipment)".localizedCaseInsensitiveContains(search) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    var body: some View {
        ThemedForm {
            Section { AddRow(title: "New Exercise") { creating = true }.accessibilityIdentifier("exercises.new") }
            Section {
                if matches.isEmpty { Text("No matching exercises").foregroundStyle(.secondary) }
                ForEach(matches) { exercise in
                    Button { editing = exercise } label: {
                        HStack(spacing: 12) {
                            Image(systemName: exercise.mode.symbol).foregroundStyle(.secondary).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(exercise.name).foregroundStyle(Color.primary)
                                let detail = [exercise.muscle, exercise.equipment].filter { !$0.isEmpty }.joined(separator: " · ")
                                if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Edit exercise")
                }
            }
        }
        .formStyle(.grouped).navigationTitle("Exercises")
        .searchable(text: $search, prompt: "Exercise, muscle, equipment")
        .sheet(isPresented: $creating) {
            ExerciseEditor(initialName: search) { exercise in store.perform { $0.exercises.append(exercise) } }.environmentObject(store).sheetSize()
        }
        .sheet(item: $editing) { exercise in
            ExerciseEditor(initialExercise: exercise) { value in
                store.perform { data in data.updateExercise(value) }
            }.environmentObject(store).sheetSize()
        }
    }
}

/// A new program starts empty, its days added on its own screen, or from a preset with its days, sets and weeks, given
/// the exercise and the max of each of its lifts.
struct NewProgramView: View {
    @EnvironmentObject var store: AppStore
    /// Called with the new program once it exists.
    var created: (UUID) -> Void = { _ in }
    private struct Lift: Identifiable { let id: Int; let tier: String?; var exercise: Exercise?; var max: Double? }
    @State private var name = ""
    @State private var preset: ProgramPreset?
    @State private var lifts: [Lift] = []
    @State private var choosing: Lift?
    @FocusState private var naming: Bool
    private var unit: WeightUnit { store.data.settings.unit }
    var clean: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        DraftEditor(valid: !clean.isEmpty && clean.count <= 200 && lifts.allSatisfy { $0.exercise != nil }, changed: !name.isEmpty || preset != nil, saveID: "program.create", confirmation: "Create", save: {
            guard let id = store.create({ data in
                let new: UUID
                if let preset { new = try data.createProgram(from: preset, name: clean, lifts: lifts.map { ($0.exercise!.id, $0.max ?? 0) }) }
                else { new = try data.createProgram(name: clean) }
                try data.loadProgram(new)
                return new
            }) else { return false }
            created(id)
            return true
        }) {
            ThemedForm {
                Section { TextField("Program name", text: $name).focused($naming).accessibilityIdentifier("program.name") }
                Section {
                    Picker("Start From", selection: Binding(get: { preset?.id }, set: choose)) {
                        Text("Empty Program").tag(String?.none)
                        ForEach(ProgramPreset.all(unit)) { Text($0.name).tag(String?.some($0.id)) }
                    }.accessibilityIdentifier("program.preset")
                    if let preset {
                        LabeledContent("Days", value: "\(preset.days.count)")
                        if preset.weeks > 1 { LabeledContent("Weeks", value: "\(preset.weeks)") }
                    }
                }
                if !lifts.isEmpty {
                    Section(maxTitle) {
                        ForEach($lifts) { $lift in
                            HStack(spacing: 12) {
                                Button { choosing = lift } label: {
                                    Text([lift.exercise?.name ?? "Choose Exercise", lift.tier].compactMap { $0 }.joined(separator: " · ")).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.borderless)
                                MaxField(title: "\(lift.exercise?.name ?? "Lift") (\(unit.rawValue))", value: $lift.max, factor: unit.kilograms(1))
                            }
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("New Program").inlineTitle()
            .onAppear { if name.isEmpty { naming = true } }
            .sheet(item: $choosing) { lift in
                ExercisePicker(title: "Exercise", onSelect: { exercise in
                    if let index = lifts.firstIndex(where: { $0.id == lift.id }) { lifts[index].exercise = exercise; lifts[index].max = suggestedMax(exercise) }
                }).environmentObject(store).sheetSize()
            }
        }
    }
    private var maxTitle: String {
        guard let share = preset?.share else { return "Starting Weight (\(unit.rawValue))" }
        return share == 100 ? "1RM (\(unit.rawValue))" : "Training Max, \(number(share))% of 1RM (\(unit.rawValue))"
    }
    /// The preset's share of the lift's best estimated 1RM, down to a weight that can be loaded.
    private func suggestedMax(_ exercise: Exercise) -> Double? {
        guard let share = preset?.share, let best = store.data.bestEstimatedMax(exercise.id) else { return nil }
        return roundDown(best * share / 100, to: unit.defaultRounding)
    }
    private func choose(_ id: String?) {
        let value = ProgramPreset.all(unit).first { $0.id == id }
        // A name left as the last choice gave it follows the new one.
        if clean.isEmpty || clean == preset?.name { name = value?.name ?? "" }
        naming = false
        withAnimation(.snappy) {
            preset = value
            lifts = (value?.lifts ?? []).enumerated().map {
                let exercise = store.data.presetExercise($0.element.name)
                return Lift(id: $0.offset, tier: $0.element.tier, exercise: exercise, max: exercise.flatMap(suggestedMax))
            }
        }
    }
}

/// A weight typed at the end of a row whose title is a button of its own.
private struct MaxField: View {
    let title: String
    @Binding var value: Double?
    let factor: Double
    @State private var focused = false
    var body: some View {
        NumberField(title: title, value: $value, placeholder: "None", factor: factor, focused: $focused).frame(width: 100).padding(.vertical, -11)
    }
}

struct ProgramEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dismiss) var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The day numbers' column, which grows with the text so a two-digit day still fits.
    @ScaledMetric(relativeTo: .subheadline) private var dayNumberWidth = 20.0
    let programID: UUID
    @State private var addingBlank = false
    @State private var copyingDay = false
    @State private var newDay: UUID?
    @State private var dayName = ""
    @State private var deleting = false
    @State private var deletingDay: Routine?
    @State private var export: CSVExportRequest?
    @State private var summary: PlanSummarySource?
    var program: TrainingProgram? { store.data.program(programID) }
    func update(_ change: @escaping (inout TrainingProgram) -> Void) { store.perform { d in if let i = d.programs.firstIndex(where: { $0.id == programID }) { change(&d.programs[i]) } } }
    var body: some View {
        ThemedForm {
            if let program {
                EditableTitle(name: program.name) { value in update { $0.name = value } }
                Section {
                    ForEach(Array(program.dayIDs.enumerated()), id: \.element) { index, id in
                        if let day = store.data.routine(id) {
                            NavigationLink { RoutineEditor(routineID: id) } label: {
                                HStack(spacing: 12) {
                                    Text("\(index + 1)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).frame(width: dayNumberWidth)
                                    // At accessibility text sizes Next goes under the day, so the day keeps the row's width.
                                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 12))
                                    layout {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(day.name)
                                            Text(counted(day.slots.count, "exercise")).font(.caption).foregroundStyle(.secondary)
                                        }
                                        if !typeSize.isAccessibilitySize { Spacer() }
                                        if program.nextDayID == id { Chip(title: "Next", accent: true) }
                                    }
                                }
                            }
                            .modifier(ReorderActions(canMoveUp: index > 0, canMoveDown: index + 1 < program.dayIDs.count) { move(id, by: $0) })
                            .swipeActions(edge: .leading) {
                                if program.nextDayID != id { Button("Make Next") { withAnimation(.snappy(duration: 0.3)) { _ = store.perform { try $0.selectNextDay(id, in: programID) } } }.tint(palette.action) }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Delete", role: .destructive) { deletingDay = day }.tint(.red)
                            }
                        }
                    }
                    .onMove { source, target in var ids = program.dayIDs; ids.move(fromOffsets: source, toOffset: target); store.perform { try $0.reorderDays(ids, in: programID) } }
                    AddRow(title: "Add Day") { dayName = ""; addingBlank = true }.accessibilityIdentifier("program.addDay")
                    AddRow(title: "Copy Day", symbol: "doc.on.doc") { copyingDay = true }.accessibilityIdentifier("program.copyDay")
                } header: { Text("Days") }
                Section("Notes") {
                    DeferredTextField(title: "Notes", value: program.notes, axis: .vertical) { value in update { $0.notes = value } }
                }
                Section {
                    if store.data.activeProgramID == programID { Label("Current program", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary) }
                    else { AddRow(title: "Make Current Program", symbol: "checkmark.circle") { withAnimation(.snappy(duration: 0.3)) { _ = store.perform { try $0.loadProgram(programID) } } }.accessibilityIdentifier("program.load") }
                    AddRow(title: "Duplicate Program", symbol: "plus.square.on.square") { store.perform { _ = try $0.duplicateProgram(programID) } }
                    AddRow(title: "Export CSV", symbol: "square.and.arrow.up") { do { export = try .program(programID, in: store.data) } catch { store.error = error.localizedDescription } }
                }
                Section { Button("Delete Program", role: .destructive) { deleting = true } }
            }
        }.formStyle(.grouped).titleInContent(program?.name ?? "Program")
        .reorderToolbar(canReorder: (program?.dayIDs.count ?? 0) > 1)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Sets and Volume", systemImage: "chart.bar.xaxis") { summary = .program(programID, at: nil) }
                    .disabled(program?.dayIDs.isEmpty != false).accessibilityIdentifier("program.summary")
            }
        }
        .sheet(item: $summary) { PlanSummarySheet(source: $0).sheetSize() }
        .navigationDestination(item: $newDay) { RoutineEditor(routineID: $0) }
        .sheet(isPresented: $copyingDay) { DayImportPicker(programID: programID).sheetSize() }
        .alert("New Day", isPresented: $addingBlank) {
            TextField("Name", text: $dayName)
            Button("Create") { newDay = store.create { try $0.addDay(to: programID, name: dayName.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                .disabled(!isValidName(dayName))
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \(program?.name ?? "program") and its days?", isPresented: $deleting) { Button("Cancel", role: .cancel) {} ; Button("Delete Program", role: .destructive) { if store.perform({ $0.removeProgram(programID) }) { dismiss() } } }
        .alert("Delete \(deletingDay?.name ?? "day")?", isPresented: Binding(get: { deletingDay != nil }, set: { if !$0 { deletingDay = nil } })) {
            Button("Delete", role: .destructive) { if let deletingDay { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.removeDay(deletingDay.id) } } }; deletingDay = nil }
            Button("Cancel", role: .cancel) { deletingDay = nil }
        }
        .modifier(CSVExportModifier(request: $export))
    }
    func move(_ id: UUID, by offset: Int) {
        guard var ids = program?.dayIDs, let i = ids.firstIndex(of: id), ids.indices.contains(i + offset) else { return }
        ids.swapAt(i, i + offset); store.perform { try $0.reorderDays(ids, in: programID) }
    }
}

/// Reorder in the toolbar turns on dragging the rows, and Done turns it off. It shows while there is more than one row
/// to reorder, or while reordering. Deleting stays a swipe.
private struct ReorderToolbar: ViewModifier {
    let canReorder: Bool
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif
    func body(content: Content) -> some View {
        #if os(iOS)
        let editing = editMode == .active
        content
            .environment(\.editMode, $editMode)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    if canReorder || editing { Button(editing ? "Done" : "Reorder") { withAnimation { editMode = editing ? .inactive : .active } } }
                }
            }
        #else
        content
        #endif
    }
}

extension View {
    func reorderToolbar(canReorder: Bool) -> some View { modifier(ReorderToolbar(canReorder: canReorder)) }
}
