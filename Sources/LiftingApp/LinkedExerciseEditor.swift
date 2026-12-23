import SwiftUI
import LiftingCore

struct LinkedExerciseEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.changingDay) private var changingDay
    var routineID: UUID?
    var exerciseID: UUID?
    /// The day of a program being built, whose exercises are in no library yet.
    var draft: DraftLinks?
    struct DraftLinks { let members: [Member]; let link: (_ ids: Set<UUID>, _ rest: Int, _ transition: Int) -> Void; let unlink: () -> Void }
    @State private var selection: Set<UUID> = []
    @State private var rest = 90
    @State private var transition = 0
    @State private var future = false
    @State private var originalGroup: String?
    @State private var initialSelection: Set<UUID> = []
    @State private var initialRest = 90
    @State private var initialTransition = 0
    @State private var loaded = false
    struct Member: Identifiable { var id: UUID; var name: String; var group: String; var rest: Int?; var transition: Int? }
    private var members: [Member] {
        if let draft { return draft.members }
        let library = store.library(for: changingDay)
        if let routineID, let routine = library.routine(routineID) {
            return routine.slots.compactMap { slot in
                guard let v = library.variant(slot.variantID), let e = store.data.exercise(v.exerciseID) else { return nil }
                return Member(id: slot.id, name: e.name, group: slot.group, rest: slot.groupRestSeconds, transition: slot.transitionSeconds)
            }
        }
        // One row per exercise of the workout: a swap with sets done leaves its place two cards.
        return (store.data.activeSession?.linkChoices ?? []).map { Member(id: $0.id, name: $0.name, group: $0.group ?? "", rest: $0.groupRestSeconds, transition: $0.transitionSeconds) }
    }
    var body: some View {
        DraftEditor(valid: selection.count >= 2 && (0...86400).contains(rest) && (0...86400).contains(transition), changed: loaded && (selection != initialSelection || rest != initialRest || transition != initialTransition || future), saveID: "link.save", confirmation: originalGroup == nil ? "Link" : nil, save: {
            if let draft { draft.link(selection, rest, transition); return true }
            // A link made for this workout alone can be taken back from the undo pill; one saved to the day is kept.
            // Exercises unchecked from the superset or circuit being changed are unlinked.
            if routineID == nil, !future {
                return store.undoable(originalGroup == nil ? "Linked exercises" : "Changed \(selection.count > 2 ? "circuit" : "superset")") { try $0.linkSessionExercises(selection, rest: rest, transition: transition, replacing: originalGroup) }
            }
            return store.perform(forNextWorkout: changingDay) { data in
                if let routineID { try data.linkRoutineExercises(routineID: routineID, slots: selection, rest: rest, transition: transition, replacing: originalGroup) }
                else { try data.linkSessionExercises(selection, rest: rest, transition: transition, saveFuture: future, replacing: originalGroup) }
            }
        }) { close in
            ThemedForm {
                Section {
                    ForEach(members) { member in
                        Button { if selection.contains(member.id) { selection.remove(member.id) } else { selection.insert(member.id) } } label: {
                            HStack {
                                Text(member.name).foregroundStyle(Color.primary)
                                Spacer()
                                if selection.contains(member.id) { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.technique) }
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(selection.contains(member.id) ? .isSelected : []).accessibilityIdentifier("link.member.\(member.id)")
                    }
                } header: { Text("Exercises") }
                Section("Rest") {
                    Stepper(value: $transition, in: 0...600, step: 5) { LabeledContent("Between exercises", value: transition == 0 ? "None" : clockText(Double(transition))) }
                    Stepper(value: $rest, in: 0...3600, step: 15) { LabeledContent("Between rounds", value: rest == 0 ? "None" : clockText(Double(rest))) }
                }
                if draft == nil, routineID == nil, store.data.activeSession?.routineID != nil { Toggle("Save to this day", isOn: $future) }
                if let originalGroup {
                    Button("Unlink Exercises", role: .destructive) {
                        if let draft { draft.unlink(); return close() }
                        let done = routineID == nil && !future
                            ? store.undoable("Unlinked exercises") { $0.unlinkSessionGroup(originalGroup) }
                            : store.perform(forNextWorkout: changingDay) { d in
                                if let routineID { d.unlinkRoutineGroup(routineID: routineID, group: originalGroup) }
                                else { d.unlinkSessionGroup(originalGroup, saveFuture: future) }
                            }
                        if done { close() }
                    }
                }
            }.formStyle(.grouped).navigationTitle(selection.count > 2 ? "Circuit" : "Superset").inlineTitle()
        }.onAppear {
            guard !loaded else { return }
            let start = routineID == nil && draft == nil ? exerciseID.flatMap { store.data.activeSession?.currentCard(of: $0)?.id } : exerciseID
            if let start, let member = members.first(where: { $0.id == start }) {
                selection = [start]
                // A group key the rest of its superset left, as on removing them, links nothing.
                let linked = member.group.isEmpty ? [] : members.filter { $0.group == member.group }
                if linked.count > 1 {
                    originalGroup = member.group; selection = Set(linked.map(\.id))
                    rest = member.rest ?? 90; transition = member.transition ?? 0
                }
            }
            initialSelection = selection; initialRest = rest; initialTransition = transition; loaded = true
        }
    }
}
