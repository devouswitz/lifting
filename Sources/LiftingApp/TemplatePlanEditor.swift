import SwiftUI
import LiftingCore

struct TemplatePlanEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var variant: Variant
    @State var plan: SetPlan
    let save: (Variant) -> Bool

    /// Deleting saves the day without the set; the draft then has nothing left to save.
    private func remove() {
        guard var edited = store.data.variant(variant.id) else { return }
        edited.sets.removeAll { $0.id == plan.id }
        if save(edited) { variant = edited }
    }

    /// Drop or MYO chosen in the Type row. The set is converted in the day at once, as its number's list does,
    /// since converting can add mini-sets after it; what else was changed in the sheet is saved with it.
    private func convert(_ technique: Technique) {
        guard plan.isValid, var edited = store.data.variant(variant.id), let index = edited.sets.firstIndex(where: { $0.id == plan.id }) else { return }
        edited.sets[index] = plan
        edited.convertSet(plan.id, to: technique, defaults: store.data.techniqueDefaults(for: variant.exerciseID))
        guard save(edited), let converted = edited.sets.first(where: { $0.id == plan.id }) else { return }
        variant = edited; plan = converted
    }

    var body: some View {
        DraftEditor(valid: plan.isValid, changed: variant.sets.first { $0.id == plan.id } != plan, save: {
            guard variant.sets.contains(where: { $0.id == plan.id }) else { return false }
            var edited = store.data.variant(variant.id) ?? variant
            guard let currentIndex = edited.sets.firstIndex(where: { $0.id == plan.id }) else { return false }
            edited.sets[currentIndex] = plan
            return save(edited)
        }) {
            let exercise = store.data.exercise(variant.exerciseID)
            let mode = exercise?.mode ?? .strength
            if plan.kind == .warmup {
                WarmupSetEditor(plan: $plan, badge: draftSetBadge(plan, in: variant.sets, types: store.data.customSetTypes),
                                name: exercise?.name, unit: store.data.unit(for: variant.exerciseID), mode: mode,
                                weight: variant.weight(for: plan, plates: store.data.plateSet(for: variant.exerciseID)), remove: remove, convert: convert)
            } else {
                PlanEditor(plan: $plan, unit: store.data.unit(for: variant.exerciseID), mode: mode,
                           suggestedWeight: variant.inheritedWeight(for: plan, plates: store.data.plateSet(for: variant.exerciseID)),
                           ownsDraft: false, convert: convert, preceding: variant.sets.prefix { $0.id != plan.id }.last)
            }
        }
    }
}
