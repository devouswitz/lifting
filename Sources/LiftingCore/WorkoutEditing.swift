import Foundation

public extension TrainingData {
    /// Adds an exercise to the workout, collapsed when another exercise is open.
    mutating func addExerciseToSession(_ exerciseID: UUID) throws {
        guard let session = activeSession, let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Workout or exercise unavailable.") }
        let selected = plan(adding: exercise, to: session)
        if variant(selected.id) == nil { variants.append(selected) }
        var item = SessionExercise(variant: selected, exercise: exercise, plates: plateSet(for: exerciseID))
        if activeSession!.exercises.contains(where: { $0.collapsed != true }) { item.collapsed = true }
        activeSession!.exercises.append(item)
    }

    /// Adds an exercise to a finished workout, such as one done but not logged before Finish: one set of its plan,
    /// done at the end of the workout, which the lifter then edits. A skipped day keeps every set not done, so
    /// there the set is added skipped. So is a set with nothing to log yet, such as a No count target with no
    /// weight, as Add Set adds one with nothing to copy; the lifter fills it in and checks it.
    mutating func addExercise(_ exerciseID: UUID, toSaved sessionID: UUID) throws {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Workout or exercise unavailable.") }
        var selected = plan(adding: exercise, to: sessions[index])
        if variant(selected.id) == nil { variants.append(selected) }
        // A plan with no sets yet is done as the first set a new plan for the exercise would have.
        if selected.sets.isEmpty { selected.sets = Variant.standard(for: exercise, label: selected.label, unit: settings.unit).sets }
        var item = SessionExercise(variant: selected, exercise: exercise, plates: plateSet(for: exerciseID))
        guard var set = item.sets.first(where: { $0.plan.kind == .working }) ?? item.sets.first(where: { $0.plan.kind != .warmup }) ?? item.sets.first else { throw TrainingError.invalid("Exercise unavailable.") }
        try Self.validateSetValues(set)
        var done = set; done.completedAt = sessions[index].endedAt ?? sessions[index].startedAt
        if sessions[index].skipped != true, (try? Self.validateLoggedSet(done)) != nil { set = done } else { set.skipped = true }
        item.sets = [set]
        sessions[index].exercises.append(item)
    }

    /// The plan an exercise added to a workout is done with: its plan already in the workout, the day's, the one it
    /// had the last time the day (or a workout of the same name) was done, or a new plan for the day.
    private func plan(adding exercise: Exercise, to session: Session) -> Variant {
        let current = session.exercises.first { $0.exerciseID == exercise.id }.flatMap { variant($0.variantID) }
        let prescribed = session.routineID.flatMap(routine)?.slots.compactMap { variant($0.variantID) }.first { $0.exerciseID == exercise.id }
        let previous = sessions.sorted { $0.startedAt > $1.startedAt }.lazy.filter { $0.routineID == session.routineID && (session.routineID != nil || $0.name == session.name) }
            .flatMap(\.exercises).first { $0.exerciseID == exercise.id && $0.mode == exercise.mode }.flatMap { variant($0.variantID) }
        let base = [session.programID.flatMap(program)?.name, session.name].compactMap { $0 }.joined(separator: " · ")
        return current ?? prescribed ?? previous ?? newVariant(for: exercise, label: Self.uniqueName(base, among: variants.filter { $0.exerciseID == exercise.id }.map(\.label)))
    }

    /// A plan for an exercise new to a day. It starts as a copy of the plan the exercise was last done with,
    /// so set types, targets, loads and rests carry over; an exercise never planned starts from the standard plan.
    /// The other day's pinned note stays with that day.
    func newVariant(for exercise: Exercise, label: String) -> Variant {
        let lastDone = sessions.filter { $0.skipped != true }.sorted { $0.startedAt > $1.startedAt }.lazy.flatMap(\.exercises)
            .first { $0.exerciseID == exercise.id && $0.mode == exercise.mode }.flatMap { variant($0.variantID) }
        guard var plan = lastDone ?? variants.last(where: { $0.exerciseID == exercise.id }) else { return .standard(for: exercise, label: label, unit: settings.unit) }
        plan.id = UUID(); plan.label = label; plan.substitutionSourceID = nil; plan.progression.failures = 0; plan.notes = ""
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
        if session.exercises[index].sets.allSatisfy({ !$0.isPending }) { session.exercises[index].keepExpanded = expanded }
        activeSession = session
    }

    mutating func setAllExercisesExpanded(_ expanded: Bool) {
        guard var session = activeSession else { return }
        for i in session.exercises.indices {
            session.exercises[i].collapsed = !expanded
            if session.exercises[i].sets.allSatisfy({ !$0.isPending }) { session.exercises[i].keepExpanded = expanded }
        }
        activeSession = session
    }

    /// Closes an exercise with every set done or skipped and opens the next one with a set still to do. One already
    /// closed is left as it is: a superset's flow closes it as it moves on to a partner, which stays the one open.
    @discardableResult mutating func collapseCompletedExercise(_ exerciseID: UUID) -> UUID? {
        guard settings.collapsesCompletedExercises, var session = activeSession,
              let index = session.exercises.firstIndex(where: { $0.id == exerciseID }), session.exercises[index].collapsed != true,
              session.exercises[index].isSettled, session.exercises[index].keepExpanded != true else { return nil }
        session.exercises[index].collapsed = true
        let pending = session.exercises.indices.filter { i in session.exercises[i].sets.contains(where: \.isPending) }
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
                // With no working set before it, a set's percentage is of the plan's working weight, as the plan reads it.
                let base = plan.kind == .warmup ? item.workingLoad(fallback: variant.workingWeight)
                    : item.sets.prefix(s).last(where: { $0.plan.kind != .warmup && $0.plan.load == .working })?.weight ?? variant.workingWeight
                let weight = plan.resolvedWeight(working: base, increment: item.roundingIncrement ?? variant.rounding, plates: plateSet(for: item.exerciseID))
                try setLoggedWeight(weight, exerciseID: exerciseID, setID: setID)
                activeSession!.exercises[e].sets[s].weightIsEdited = plan.load == .working ? plan.weightOverride != nil : false
            }
            if previous.reps == previous.plan.initialReps { activeSession!.exercises[e].sets[s].reps = plan.initialReps }
            if previous.seconds == previous.plan.seconds { activeSession!.exercises[e].sets[s].seconds = plan.seconds }
            if previous.meters == previous.plan.meters { activeSession!.exercises[e].sets[s].meters = plan.meters }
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

public extension TrainingData {
    /// Takes back one change to the running workout. `before` is the workout as it stood and `after` as the change
    /// left it. A workout nobody has touched since goes back exactly. Otherwise only what the change did goes back:
    /// exercises and sets it removed return to their places, those it added go, and sets and links it altered read
    /// as before, so a weight typed somewhere else in the meantime stays.
    mutating func undoSessionChange(from before: Session, to after: Session) {
        guard var session = activeSession, session.id == before.id else { return }
        if session == after { activeSession = before; return }
        session.exercises = Self.takingBack(session.exercises, before: before.exercises, after: after.exercises) { current, was, became in
            var item = current
            if was.group != became.group { item.group = was.group }
            if was.groupRestSeconds != became.groupRestSeconds { item.groupRestSeconds = was.groupRestSeconds }
            if was.transitionSeconds != became.transitionSeconds { item.transitionSeconds = was.transitionSeconds }
            if was.workingWeight != became.workingWeight { item.workingWeight = was.workingWeight }
            if was.roundingIncrement != became.roundingIncrement { item.roundingIncrement = was.roundingIncrement }
            if was.removedMiniSets != became.removedMiniSets { item.removedMiniSets = was.removedMiniSets }
            if was.collapsed != became.collapsed { item.collapsed = was.collapsed }
            if was.keepExpanded != became.keepExpanded { item.keepExpanded = was.keepExpanded }
            if was.recurringNotes != became.recurringNotes { item.recurringNotes = was.recurringNotes }
            if was.notes != became.notes { item.notes = was.notes }
            item.sets = Self.takingBack(current.sets, before: was.sets, after: became.sets) { _, was, _ in was }
            return item
        }
        if before.removedExercises != after.removedExercises { session.removedExercises = before.removedExercises }
        activeSession = session
    }

    /// `current` with one change taken back: what the change added is dropped, what it altered is handed to `restore`,
    /// and what it removed returns after the nearest item that stood above it and is still there.
    private static func takingBack<T: Identifiable & Equatable>(_ current: [T], before: [T], after: [T], restore: (_ current: T, _ was: T, _ became: T) -> T) -> [T] where T.ID == UUID {
        let was = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let became = Dictionary(after.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var result = current.filter { was[$0.id] != nil || became[$0.id] == nil }.map { item -> T in
            guard let old = was[item.id], let new = became[item.id], old != new else { return item }
            return restore(item, old, new)
        }
        for (index, item) in before.enumerated() where became[item.id] == nil && !result.contains(where: { $0.id == item.id }) {
            let above = before[..<index].last { earlier in result.contains { $0.id == earlier.id } }
            let place = above.flatMap { above in result.firstIndex { $0.id == above.id } }.map { $0 + 1 } ?? 0
            result.insert(item, at: place)
        }
        return result
    }

    /// Takes a set out of the workout.
    mutating func removeSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        activeSession!.exercises[e].sets.removeAll { $0.id == setID }
    }

    /// Passes over a set still to do. It keeps its place and its values, leaves the set counts, and is never
    /// offered as the next set. No rest starts, and a running one is left alone. A logged set stays logged.
    mutating func skipSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              activeSession!.exercises[e].sets[s].isPending else { return }
        activeSession!.exercises[e].sets[s].skipped = true
        activeSession!.exercises[e].keepExpanded = nil
    }

    /// Makes a skipped set one still to do again.
    mutating func restoreSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              activeSession!.exercises[e].sets[s].skipped != nil else { return }
        activeSession!.exercises[e].sets[s].skipped = nil
    }

    /// Skips every set of an exercise still to do and keeps the logged ones. The card closes; if it was the open
    /// one, the next exercise with a set left opens, as it does when an exercise is finished.
    mutating func skipSessionExercise(_ exerciseID: UUID) {
        guard var session = activeSession, let index = session.exercises.firstIndex(where: { $0.id == exerciseID }),
              session.exercises[index].sets.contains(where: \.isPending) else { return }
        for s in session.exercises[index].sets.indices where session.exercises[index].sets[s].isPending { session.exercises[index].sets[s].skipped = true }
        let wasOpen = session.exercises[index].collapsed != true
        session.exercises[index].collapsed = true; session.exercises[index].keepExpanded = nil
        if wasOpen, !session.exercises.contains(where: { $0.collapsed != true }) {
            let pending = session.exercises.indices.filter { i in session.exercises[i].sets.contains(where: \.isPending) }
            if let next = pending.first(where: { $0 > index }) ?? pending.first { session.exercises[next].collapsed = false }
        }
        activeSession = session
    }

    /// Makes every skipped set of an exercise one still to do again.
    mutating func restoreSessionExercise(_ exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        for s in activeSession!.exercises[e].sets.indices where activeSession!.exercises[e].sets[s].skipped != nil { activeSession!.exercises[e].sets[s].skipped = nil }
    }

    /// Copies last time's set into a set still to do: its weight, as typing it would, and its reps, time, distance
    /// and RPE. A logged set keeps what was logged, and a skipped set is left as it is.
    mutating func fillSessionSet(exerciseID: UUID, setID: UUID, from previous: LoggedSet) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        guard activeSession!.exercises[e].sets[s].isPending else { return }
        try setLoggedWeight(previous.weight, exerciseID: exerciseID, setID: setID)
        activeSession!.exercises[e].sets[s].reps = previous.reps
        activeSession!.exercises[e].sets[s].seconds = previous.seconds
        activeSession!.exercises[e].sets[s].meters = previous.meters
        activeSession!.exercises[e].sets[s].rpe = previous.rpe
    }

    /// Fills every set still to do from last time's set in the same place, top to bottom. `previous` holds
    /// last time's set by the id of the set it fills. Returns how many sets were filled.
    @discardableResult mutating func fillSessionSets(exerciseID: UUID, from previous: [UUID: LoggedSet]) throws -> Int {
        guard let item = activeSession?.exercises.first(where: { $0.id == exerciseID }) else { throw TrainingError.invalid("Exercise unavailable.") }
        var filled = 0
        for set in item.sets where set.isPending {
            guard let last = previous[set.id] else { continue }
            try fillSessionSet(exerciseID: exerciseID, setID: set.id, from: last)
            filled += 1
        }
        return filled
    }

    /// Adds a copy of a set right below it, still to do: the set's plan and weight, and none of what was logged.
    /// Like an added set, the copy follows a weight typed above it. A copied MYO activation goes after its
    /// mini-sets, and the rests around a drop or a mini-set stay where they belong. Returns the copy's id.
    @discardableResult mutating func duplicateSessionSet(exerciseID: UUID, setID: UUID) throws -> UUID {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        let sets = activeSession!.exercises[e].sets, source = sets[s]
        var copy = source
        copy.id = UUID(); copy.plan.id = UUID(); copy.completedAt = nil; copy.skipped = nil; copy.sourceFields = nil
        copy.weightIsEdited = false; copy.plan.weightOverride = nil
        copy.reps = copy.plan.initialReps; copy.seconds = copy.plan.seconds; copy.meters = copy.plan.meters; copy.rpe = nil
        var place = s + 1
        switch source.plan.kind {
        case .myoActivation:
            while place < sets.count, sets[place].plan.kind == .myoMini { place += 1 }
            copy.plan.restSeconds = nil
        case .myoMini where source.plan.restSeconds == nil:
            // The last mini-set of a cluster has no rest of its own; with a copy after it, it rests as the others do.
            activeSession!.exercises[e].sets[s].plan.restSeconds = sets.prefix(s).last(where: { $0.plan.kind == .myoActivation || $0.plan.kind == .myoMini })?.plan.restSeconds ?? 20
        default:
            // A set with no rest before its drop: the copy now comes before the drop, and the set rests as usual.
            if source.plan.kind != .drop, source.plan.restSeconds == 0, sets.indices.contains(s + 1), sets[s + 1].plan.kind == .drop {
                activeSession!.exercises[e].sets[s].plan.restSeconds = nil
            }
        }
        activeSession!.exercises[e].sets.insert(copy, at: place)
        return copy.id
    }

    /// Moves a set to just before or after another set of the same exercise. Warm-ups stay among the warm-ups
    /// and the work among the work, as the table shows them.
    mutating func moveSessionSet(exerciseID: UUID, setID: UUID, relativeTo targetID: UUID, after: Bool) {
        guard setID != targetID, let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        var sets = activeSession!.exercises[e].sets
        guard let from = sets.firstIndex(where: { $0.id == setID }), let target = sets.first(where: { $0.id == targetID }),
              (sets[from].plan.kind == .warmup) == (target.plan.kind == .warmup) else { return }
        let set = sets.remove(at: from)
        guard let to = sets.firstIndex(where: { $0.id == targetID }) else { return }
        sets.insert(set, at: to + (after ? 1 : 0))
        activeSession!.exercises[e].sets = sets
    }

    /// Moves a set up or down past the next set of its group, warm-ups or work.
    mutating func moveSessionSet(exerciseID: UUID, setID: UUID, offset: Int) {
        guard let item = activeSession?.exercises.first(where: { $0.id == exerciseID }), let set = item.sets.first(where: { $0.id == setID }) else { return }
        let group = item.sets.filter { ($0.plan.kind == .warmup) == (set.plan.kind == .warmup) }.map(\.id)
        guard let index = group.firstIndex(of: setID), group.indices.contains(index + offset) else { return }
        moveSessionSet(exerciseID: exerciseID, setID: setID, relativeTo: group[index + offset], after: offset > 0)
    }
}

public extension TrainingData {
    /// The note written on each plan's exercise the last time that plan was in a workout, by plan. A plan whose
    /// last workout had no note for it has none here, however many earlier workouts did. Skipped days are not
    /// workouts.
    var lastExerciseNotes: [UUID: String] {
        var notes: [UUID: String] = [:], seen: Set<UUID> = []
        for session in sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
            var here: Set<UUID> = []
            for item in session.exercises where !seen.contains(item.variantID) {
                here.insert(item.variantID)
                let note = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if notes[item.variantID] == nil, !note.isEmpty { notes[item.variantID] = note }
            }
            seen.formUnion(here)
        }
        return notes
    }

    /// Sets the note pinned to a day's plan for an exercise, here and on that plan's exercise in the running workout.
    mutating func setPinnedNote(_ text: String, variantID: UUID) {
        guard let v = variants.firstIndex(where: { $0.id == variantID }) else { return }
        variants[v].notes = text
        guard activeSession != nil else { return }
        for e in activeSession!.exercises.indices where activeSession!.exercises[e].variantID == variantID { activeSession!.exercises[e].recurringNotes = text }
    }

    /// Pins a note to a day's plan for an exercise. A plan that already has a pinned note keeps it: the new text
    /// goes on a new line under it, unless it is already there.
    mutating func pinNote(_ text: String, variantID: UUID) {
        guard let pinned = variant(variantID)?.notes else { return }
        setPinnedNote(Self.adding(text, to: pinned), variantID: variantID)
    }

    /// Pins today's note on an exercise of the running workout to its plan, where it shows from then on, and
    /// leaves today's note empty.
    mutating func pinSessionNote(_ exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let item = activeSession!.exercises[e]
        guard !item.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, variant(item.variantID) != nil else { return }
        pinNote(item.notes, variantID: item.variantID)
        activeSession!.exercises[e].notes = ""
    }

    /// Copies a note, such as last time's, into today's note on an exercise of the running workout, on a new
    /// line under anything already written there.
    mutating func addSessionNote(_ text: String, exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        activeSession!.exercises[e].notes = Self.adding(text, to: activeSession!.exercises[e].notes)
    }

    /// `note` with `text` on a new line under it, or as it is when the text is empty or already in it.
    private static func adding(_ text: String, to note: String) -> String {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines), held = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty, !noteHolds(note, line) else { return note }
        return held.isEmpty ? line : held + "\n" + line
    }

    /// Whether a note already says `text`: as the whole note or as one of its lines.
    static func noteHolds(_ note: String, _ text: String) -> Bool {
        let line = text.trimmingCharacters(in: .whitespacesAndNewlines), held = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return held == line || held.components(separatedBy: "\n").contains { $0.trimmingCharacters(in: .whitespaces) == line }
    }

    /// Sets how an exercise is set up, on every day it is done. Empty text clears it.
    mutating func setExerciseSetup(_ text: String, exerciseID: UUID) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let setup = text.trimmingCharacters(in: .whitespacesAndNewlines)
        exercises[index].setup = setup.isEmpty ? nil : String(setup.prefix(500))
    }

    /// Saves an edit to an exercise in the library. A change of type gives its plans the loads the new type reads, as
    /// a swap does: a bodyweight set's weight is the added or assisted load, so working weights and percentages
    /// become bodyweight only, and a strength set with no weight follows the working weight, a warm-up a percentage
    /// of it. Fixed loads stay, and a change to cardio, which carries no load, leaves the plans as they are.
    mutating func updateExercise(_ value: Exercise) {
        guard let index = exercises.firstIndex(where: { $0.id == value.id }) else { return }
        let old = exercises[index].mode
        exercises[index] = value
        guard value.mode != old, value.mode != .cardio else { return }
        for v in variants.indices where variants[v].exerciseID == value.id {
            for s in variants[v].sets.indices {
                switch (value.mode, variants[v].sets[s].load) {
                case (.bodyweight, .working), (.bodyweight, .percent):
                    variants[v].sets[s].load = .none; variants[v].sets[s].weightOverride = nil; variants[v].sets[s].fixedWeight = 0
                case (.strength, .none):
                    variants[v].sets[s].load = variants[v].sets[s].kind == .warmup ? .percent : .working
                default:
                    continue
                }
            }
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

    /// A new exercise's plan, rounding and progressing in the exercise's unit.
    static func standard(for exercise: Exercise, label: String, unit: WeightUnit = .lb) -> Variant {
        var variant = Variant(exerciseID: exercise.id, label: label, rounding: unit.defaultRounding)
        variant.progression.increment = unit.defaultIncrement
        if exercise.mode == .cardio { variant.sets = [SetPlan(load: .none, reps: nil, repCeiling: nil, seconds: 1200, rpe: 6)]; variant.restSeconds = 0 }
        if exercise.mode == .bodyweight { variant.sets = (0..<3).map { _ in SetPlan(load: .none) } }
        return variant
    }
}

/// Last completed sets on each plan. Only a workout started without a day may borrow
/// another plan's history. The same lookup drives Previous, tap-to-fill and automatic reps.
public struct PreviousSets {
    private var byVariant: [UUID: [LoggedSet]] = [:]
    private var byExercise: [UUID: [LoggedSet]] = [:]

    public init(sessions: [Session]) {
        for session in sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil }) {
                if byVariant[item.variantID] == nil { byVariant[item.variantID] = item.sets }
                if byExercise[item.exerciseID] == nil { byExercise[item.exerciseID] = item.sets }
            }
        }
    }

    public func set(matching set: LoggedSet, in item: SessionExercise, unplanned: Bool) -> LoggedSet? {
        guard let prior = byVariant[item.variantID] ?? (unplanned ? byExercise[item.exerciseID] : nil),
              let index = item.sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        let ordinal = item.sets.prefix(index).filter { $0.plan.kind == set.plan.kind }.count
        let match = prior.lazy.filter { $0.plan.kind == set.plan.kind }.dropFirst(ordinal).first
        return match?.completedAt == nil ? nil : match
    }
}
