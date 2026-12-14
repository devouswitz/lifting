import SwiftUI
import LiftingCore

struct LivePlanEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    let exerciseID: UUID
    let setID: UUID
    @State var plan: SetPlan
    /// Deleted from the details: nothing is left to save.
    @State private var removed = false
    init(exerciseID: UUID, setID: UUID, initial: SetPlan) { self.exerciseID = exerciseID; self.setID = setID; _plan = State(initialValue: initial) }
    private var item: SessionExercise? { store.data.activeSession?.exercises.first { $0.id == exerciseID } }
    private var unit: WeightUnit { item.map { store.data.unit(for: $0.exerciseID) } ?? store.data.settings.unit }
    /// The set's plan as saved; nil once the set is gone, by Delete Set here or from elsewhere.
    private var saved: SetPlan? { item?.sets.first { $0.id == setID }?.plan }
    var body: some View {
        DraftEditor(valid: plan.isValid, changed: !removed && saved != nil && saved != plan, save: {
            // A set deleted while its details were open has nothing left to save.
            guard saved != nil else { return true }
            return store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: setID, plan: plan) }
        }) {
            if plan.kind == .warmup, let item {
                let variant = store.data.variant(item.variantID)
                let weight = plan.resolvedWeight(working: item.workingLoad(fallback: variant?.workingWeight ?? 0),
                    increment: item.roundingIncrement ?? variant?.rounding ?? 0, plates: store.data.plateSet(for: item.exerciseID))
                WarmupSetEditor(plan: $plan, badge: draftSetBadge(plan, in: item.sets.map(\.plan), types: store.data.customSetTypes),
                                name: item.name, unit: store.data.unit(for: item.exerciseID), mode: item.mode,
                                weight: saved?.hasSameLoad(as: plan) == true ? loggedSet?.wrappedValue.weight : plan.initialWeight(weight), loggedSet: loggedSet,
                                remove: { removed = true; store.removeSet(exerciseID, setID) }, convert: convert)
            } else {
                PlanEditor(plan: $plan, unit: unit, mode: item?.mode ?? .strength, suggestedWeight: loggedSet?.wrappedValue.weight,
                           ownsDraft: false, loggedSet: loggedSet, convert: convert,
                           preceding: item?.sets.prefix { $0.id != setID }.last?.plan)
            }
        }
    }
    /// Drop or MYO chosen in the Type row. The set is converted in the workout at once, as its number's list does,
    /// since converting can add mini-sets after it; what else was changed in the sheet is saved with it.
    private func convert(_ technique: Technique) {
        guard plan.isValid, let before = saved else { return }
        let draft = plan
        guard store.perform({ data in
            if before != draft { try data.replaceSetPlan(exerciseID: exerciseID, setID: setID, plan: draft) }
            try data.convertSessionSet(exerciseID: exerciseID, setID: setID, to: technique)
        }), let converted = saved else { return }
        plan = converted
    }
    private var loggedSet: Binding<LoggedSet>? {
        guard let current = item?.sets.first(where: { $0.id == setID }) else { return nil }
        return Binding(get: {
            item?.sets.first(where: { $0.id == setID }) ?? current
        }, set: { edited in
            store.editExercise(exerciseID) { exercise in
                guard let index = exercise.sets.firstIndex(where: { $0.id == setID }) else { return }
                exercise.sets[index].seconds = edited.seconds
                exercise.sets[index].meters = edited.meters
                exercise.sets[index].rpe = edited.rpe
            }
        })
    }
}
