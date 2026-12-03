import Foundation

public extension TrainingData {
    /// Adds an exercise to the workout, collapsed when another exercise is open.
    mutating func addExerciseToSession(_ exerciseID: UUID) throws {
        guard let session = activeSession, let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Workout or exercise unavailable.") }
        let current = session.exercises.first { $0.exerciseID == exerciseID }.flatMap { variant($0.variantID) }
        let prescribed = session.routineID.flatMap(routine)?.slots.compactMap { variant($0.variantID) }.first { $0.exerciseID == exerciseID }
        let previous = sessions.sorted { $0.startedAt > $1.startedAt }.lazy.filter { $0.routineID == session.routineID && (session.routineID != nil || $0.name == session.name) }
            .flatMap(\.exercises).first { $0.exerciseID == exerciseID && $0.mode == exercise.mode }.flatMap { variant($0.variantID) }
        let base = [session.programID.flatMap(program)?.name, session.name].compactMap { $0 }.joined(separator: " · ")
        let selected = current ?? prescribed ?? previous ?? newVariant(for: exercise, label: Self.uniqueName(base, among: variants.filter { $0.exerciseID == exerciseID }.map(\.label)))
        if variant(selected.id) == nil { variants.append(selected) }
        var item = SessionExercise(variant: selected, exercise: exercise)
        if activeSession!.exercises.contains(where: { $0.collapsed != true }) { item.collapsed = true }
        activeSession!.exercises.append(item)
    }

    /// A plan for an exercise new to a day. It starts as a copy of the plan the exercise was last done with,
    /// so set types, targets, loads and rests carry over; an exercise never planned starts from the standard plan.
    func newVariant(for exercise: Exercise, label: String) -> Variant {
        let lastDone = sessions.filter { $0.skipped != true }.sorted { $0.startedAt > $1.startedAt }.lazy.flatMap(\.exercises)
            .first { $0.exerciseID == exercise.id && $0.mode == exercise.mode }.flatMap { variant($0.variantID) }
        guard var plan = lastDone ?? variants.last(where: { $0.exerciseID == exercise.id }) else { return .standard(for: exercise, label: label, unit: settings.unit) }
        plan.id = UUID(); plan.label = label; plan.substitutionSourceID = nil; plan.progression.failures = 0
        plan.sets = plan.sets.map { set in var copy = set; copy.id = UUID(); return copy }
        return plan
    }

    /// Takes an exercise out of the workout and returns it with its place, so the removal can be undone.
    /// A planned exercise is remembered by name for History.
    @discardableResult mutating func removeSessionExercise(_ exerciseID: UUID) -> (item: SessionExercise, index: Int)? {
        guard let index = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return nil }
        let item = activeSession!.exercises.remove(at: index)
        if item.slotID != nil { activeSession!.removedExercises = (activeSession!.removedExercises ?? []) + [item.substitutedFrom ?? item.name] }
        return (item, index)
    }

    /// Puts back an exercise taken out with `removeSessionExercise`.
    mutating func restoreSessionExercise(_ item: SessionExercise, at index: Int) {
        guard activeSession != nil, !activeSession!.exercises.contains(where: { $0.id == item.id }) else { return }
        activeSession!.exercises.insert(item, at: min(index, activeSession!.exercises.count))
        if item.slotID != nil, let last = activeSession!.removedExercises?.lastIndex(of: item.substitutedFrom ?? item.name) {
            activeSession!.removedExercises!.remove(at: last)
            if activeSession!.removedExercises!.isEmpty { activeSession!.removedExercises = nil }
        }
    }

    mutating func setExerciseExpanded(_ exerciseID: UUID, expanded: Bool, focus: Bool = false) {
        guard var session = activeSession, let index = session.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        if focus { for i in session.exercises.indices { session.exercises[i].collapsed = i != index } }
        session.exercises[index].collapsed = !expanded
        if session.exercises[index].sets.allSatisfy({ $0.completedAt != nil }) { session.exercises[index].keepExpanded = expanded }
        activeSession = session
    }

    mutating func setAllExercisesExpanded(_ expanded: Bool) {
        guard var session = activeSession else { return }
        for i in session.exercises.indices {
            session.exercises[i].collapsed = !expanded
            if session.exercises[i].sets.allSatisfy({ $0.completedAt != nil }) { session.exercises[i].keepExpanded = expanded }
        }
        activeSession = session
    }

    @discardableResult mutating func collapseCompletedExercise(_ exerciseID: UUID) -> UUID? {
        guard settings.collapsesCompletedExercises, var session = activeSession,
              let index = session.exercises.firstIndex(where: { $0.id == exerciseID }),
              !session.exercises[index].sets.isEmpty, session.exercises[index].sets.allSatisfy({ $0.completedAt != nil }), session.exercises[index].keepExpanded != true else { return nil }
        session.exercises[index].collapsed = true
        let pending = session.exercises.indices.filter { i in session.exercises[i].sets.contains { $0.completedAt == nil } }
        let next = pending.first(where: { $0 > index }) ?? pending.first
        if let next { session.exercises[next].collapsed = false }
        activeSession = session
        return next.map { session.exercises[$0].id }
    }

    mutating func replaceSetPlan(exerciseID: UUID, setID: UUID, plan: SetPlan) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              let variant = variant(activeSession!.exercises[e].variantID) else { throw TrainingError.invalid("Set unavailable.") }
        let item = activeSession!.exercises[e]
        let previous = item.sets[s]
        activeSession!.exercises[e].sets[s].plan = plan
        if previous.completedAt == nil {
            let loadChanged = previous.plan.load != plan.load || previous.plan.weightOverride != plan.weightOverride
                || previous.plan.fixedWeight != plan.fixedWeight || previous.plan.percent != plan.percent
            if loadChanged {
                let base = plan.kind == .warmup ? item.workingLoad(fallback: variant.workingWeight)
                    : item.sets.prefix(s).last(where: { $0.plan.kind != .warmup && $0.plan.load == .working })?.weight ?? item.workingLoad(fallback: variant.workingWeight)
                let weight = plan.resolvedWeight(working: base, increment: item.roundingIncrement ?? variant.rounding)
                try setLoggedWeight(weight, exerciseID: exerciseID, setID: setID)
                activeSession!.exercises[e].sets[s].weightIsEdited = plan.load == .working ? plan.weightOverride != nil : false
            }
            if previous.reps == previous.plan.initialReps { activeSession!.exercises[e].sets[s].reps = plan.initialReps }
            if previous.seconds == previous.plan.seconds { activeSession!.exercises[e].sets[s].seconds = plan.seconds }
            if previous.meters == previous.plan.meters { activeSession!.exercises[e].sets[s].meters = plan.meters }
            if previous.rpe == previous.plan.rpe { activeSession!.exercises[e].sets[s].rpe = plan.rpe }
        }
    }

    /// Changes a set's rep target. Later pending sets of the same kind that shared the old target follow it,
    /// as later weights follow an entered one; a count nobody has typed follows the new target too.
    mutating func setRepTarget(_ plan: SetPlan, exerciseID: UUID, setID: UUID) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        let sets = activeSession!.exercises[e].sets, old = sets[s].plan
        for i in sets.indices where i == s || (i > s && sets[i].completedAt == nil && sets[i].plan.kind == old.kind && sets[i].plan.hasSameTarget(as: old)) {
            var set = sets[i]
            let untyped = set.completedAt == nil && set.reps == set.plan.initialReps
            set.plan.takeTarget(from: plan)
            if untyped { set.reps = set.plan.initialReps }
            activeSession!.exercises[e].sets[i] = set
        }
    }

}

public extension Variant {
    /// The saved-day version of a rep target change; later sets that shared the old target follow it.
    mutating func setRepTarget(_ plan: SetPlan) {
        guard let s = sets.firstIndex(where: { $0.id == plan.id }) else { return }
        let old = sets[s]
        for i in sets.indices where i == s || (i > s && sets[i].kind == old.kind && sets[i].hasSameTarget(as: old)) { sets[i].takeTarget(from: plan) }
    }

    /// A new exercise's plan, rounding and progressing in the library's unit.
    static func standard(for exercise: Exercise, label: String, unit: WeightUnit = .lb) -> Variant {
        var variant = Variant(exerciseID: exercise.id, label: label, rounding: unit.defaultRounding)
        variant.progression.increment = unit.defaultIncrement
        if exercise.mode == .cardio { variant.sets = [SetPlan(load: .none, reps: nil, repCeiling: nil, seconds: 1200, rpe: 6)]; variant.restSeconds = 0 }
        if exercise.mode == .bodyweight { variant.sets = (0..<3).map { _ in SetPlan(load: .none) } }
        return variant
    }
}
