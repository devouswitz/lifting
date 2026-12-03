import SwiftUI
import LiftingCore

struct DayImportPicker: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let programID: UUID
    @State private var selected: [UUID] = []
    @State private var discarding = false

    var body: some View {
        let programs = store.data.programs.filter { $0.id != programID && !$0.dayIDs.isEmpty }
        NavigationStack {
            ThemedForm {
                if programs.isEmpty && store.data.dayTemplates.isEmpty {
                    Text("No days to import. Days in your other programs and in Saved Days show here.").foregroundStyle(.secondary)
                }
                ForEach(programs) { program in
                    Section(program.name) { ForEach(program.dayIDs.compactMap { store.data.routine($0) }) { day in row(day) } }
                }
                if !store.data.dayTemplates.isEmpty {
                    Section("Saved Days") { ForEach(store.data.dayTemplates) { day in row(day) } }
                }
            }.navigationTitle("Import Day").inlineTitle()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { if selected.isEmpty { dismiss() } else { discarding = true } } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(selected.isEmpty ? "Add" : "Add (\(selected.count))") {
                            if store.perform({ data in for id in selected { _ = try data.addDay(to: programID, templateID: id) } }) { dismiss() }
                        }.disabled(selected.isEmpty)
                    }
                }
        }
        // Selected days are not swiped away; Cancel asks first.
        .interactiveDismissDisabled(!selected.isEmpty)
        .discardAlert(isPresented: $discarding) { dismiss() }
    }

    private func row(_ day: Routine) -> some View {
        Button {
            if let index = selected.firstIndex(of: day.id) { selected.remove(at: index) }
            else { selected.append(day.id) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(day.name).foregroundStyle(.primary)
                    Text(counted(day.slots.count, "exercise")).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected.contains(day.id) ? "checkmark.circle.fill" : "circle")
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected.contains(day.id) ? .isSelected : [])
    }
}

struct SavedDaysView: View {
    @EnvironmentObject private var store: AppStore
    #if os(iOS)
    @State private var editMode = EditMode.inactive
    #endif
    @State private var creating = false
    @State private var name = ""
    @State private var createdDay: UUID?
    @State private var deleting: Routine?
    private var isEditing: Bool {
        #if os(iOS)
        editMode == .active
        #else
        false
        #endif
    }
    var body: some View {
        ThemedForm {
            ForEach(store.data.dayTemplates) { day in
                NavigationLink { RoutineEditor(routineID: day.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(day.name)
                        Text(counted(day.slots.count, "exercise")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Delete", role: .destructive) { deleting = day }
                    Button("Duplicate") { store.perform { _ = try $0.saveDayAsTemplate(day.id, name: TrainingData.uniqueName(day.name + " copy", among: $0.dayTemplates.map(\.name))) } }
                }
            }
            .onMove { source, destination in
                var ids = store.data.dayTemplates.map(\.id)
                ids.move(fromOffsets: source, toOffset: destination)
                store.perform { try $0.reorderTemplates(ids) }
            }
            AddRow(title: "New Saved Day") { name = ""; creating = true }
        }.navigationTitle("Saved Days")
        #if os(iOS)
        .environment(\.editMode, $editMode)
        .toolbar {
            // Reorder only, as on Programs; delete is a swipe.
            ToolbarItem(placement: .primaryAction) {
                if store.data.dayTemplates.count > 1 || isEditing { Button(isEditing ? "Done" : "Reorder") { withAnimation { editMode = isEditing ? .inactive : .active } } }
            }
        }
        #endif
        .navigationDestination(item: $createdDay) { RoutineEditor(routineID: $0) }
        .alert("New Saved Day", isPresented: $creating) {
            TextField("Name", text: $name)
            Button("Create") {
                let day = Routine(name: TrainingData.uniqueName(name.trimmingCharacters(in: .whitespacesAndNewlines), among: store.data.dayTemplates.map(\.name)))
                if store.perform({ $0.routines.append(day) }) { createdDay = day.id }
            }.disabled(!isValidName(name))
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete \(deleting?.name ?? "day")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Saved Day", role: .destructive) {
                if let deleting { store.perform { $0.removeDay(deleting.id) } }
                deleting = nil
            }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: { Text("Days already added to programs and workout history are kept.") }
    }
}
