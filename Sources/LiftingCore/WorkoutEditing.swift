import Foundation

public extension TrainingData {
    /// Adds an exercise to the workout, collapsed when another exercise is open.
    mutating func addExerciseToSession(_ exerciseID: UUID) throws { try addExercisesToSession([exerciseID]) }

    /// Adds exercises to the workout, in order, each collapsed when another exercise is open.
    mutating func addExercisesToSession(_ exerciseIDs: [UUID]) throws {
        let done = DonePlans(sessions)
        for exerciseID in exerciseIDs {
            guard let session = activeSession, let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Workout or exercise unavailable.") }
            let selected = plan(adding: exercise, to: session, done: done)
            if variant(selected.id) == nil { addWorkoutPlan(selected) }
            var item = SessionExercise(variant: selected, exercise: exercise, plates: plateSet(for: exerciseID))
            item.rememberStart(of: selected)
            if activeSession!.exercises.contains(where: { $0.collapsed != true }) { item.collapsed = true }
            activeSession!.exercises.append(item)
        }
    }

    /// The day Previous is read from in the running workout. Nil reads every day.
    var previousDay: UUID? { settings.sharesWeightsBetweenDays ? nil : activeSession?.routineID }

    /// Adds a plan made for the running workout (`Session.createdPlans`).
    internal mutating func addWorkoutPlan(_ plan: Variant) {
        variants.append(plan)
        let made = (activeSession?.createdPlans ?? []) + [plan.id]
        activeSession?.createdPlans = made
    }

    /// Adds an exercise to a finished workout, such as one done but not logged before Finish: one set of its plan,
    /// done at the end of the workout, which the lifter then edits. A skipped day keeps every set not done, so
    /// there the set is added skipped. So is a set with nothing to log yet, such as a No count target with no
    /// weight, as Add Set adds one with nothing to copy; the lifter fills it in and checks it.
    mutating func addExercise(_ exerciseID: UUID, toSaved sessionID: UUID) throws { try addExercises([exerciseID], toSaved: sessionID) }

    /// Adds exercises to a finished workout, in order, as `addExercise(_:toSaved:)` does.
    mutating func addExercises(_ exerciseIDs: [UUID], toSaved sessionID: UUID) throws {
        let done = DonePlans(sessions)
        for exerciseID in exerciseIDs { try addExercise(exerciseID, toSaved: sessionID, done: done) }
    }

    private mutating func addExercise(_ exerciseID: UUID, toSaved sessionID: UUID, done: DonePlans) throws {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Workout or exercise unavailable.") }
        var selected = plan(adding: exercise, to: sessions[index], done: done)
        if variant(selected.id) == nil { variants.append(selected) }
        // A plan with no sets yet is done as the first set a new plan for the exercise would have.
        if selected.sets.isEmpty { selected.sets = Variant.standard(for: exercise, label: selected.label, unit: settings.unit).sets }
        var item = SessionExercise(variant: selected, exercise: exercise, plates: plateSet(for: exerciseID))
        item.rememberStart(of: selected)
        guard var set = item.sets.first(where: { $0.plan.kind == .working }) ?? item.sets.first(where: { $0.plan.kind != .warmup }) ?? item.sets.first else { throw TrainingError.invalid("Exercise unavailable.") }
        try Self.validateSetValues(set)
        var done = set; done.completedAt = sessions[index].endedAt ?? sessions[index].startedAt
        if sessions[index].skipped != true, (try? Self.validateLoggedSet(done)) != nil { set = done } else { set.skipped = true }
        item.sets = [set]
        sessions[index].exercises.append(item)
    }

    /// Changes a finished workout, as History's editor does. A skipped day with a set logged on it was trained after
    /// all, so it counts as a workout from then on. Its program stays where the skip moved it.
    mutating func editSavedSession(_ sessionID: UUID, _ change: (inout Session) -> Void) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        change(&sessions[index])
        if sessions[index].skipped == true, sessions[index].completedSets > 0 { sessions[index].skipped = nil }
    }

    /// The plan an exercise added to a workout is done with: its plan already in the workout, the day's, the one it
    /// had the last time the day (or a workout of the same name) was done, or a new plan for the day.
    private func plan(adding exercise: Exercise, to session: Session, done: DonePlans) -> Variant {
        let current = session.exercises.first { $0.exerciseID == exercise.id }.flatMap { variant($0.variantID) }
        let prescribed = session.routineID.flatMap(routine)?.slots.compactMap { variant($0.variantID) }.first { $0.exerciseID == exercise.id }
        let previous = done.last(exercise, like: session).flatMap(variant)
        let base = [session.programID.flatMap(program)?.name, session.name].compactMap { $0 }.joined(separator: " · ")
        return current ?? prescribed ?? previous
            ?? newVariant(for: exercise, label: Self.uniqueName(base, among: variants.filter { $0.exerciseID == exercise.id }.map(\.label)), done: done, day: session.routineID)
    }

    /// A plan for an exercise new to a day. It starts as a copy of the plan the exercise was last done with
    /// (`done`), so set types, targets, loads and rests carry over; an exercise never planned starts from the
    /// standard plan. The other day's pinned note stays with that day.
    /// With weights kept to each day (`Settings.sharesWeightsBetweenDays`), one for a day takes that day's own last
    /// plan whole, and from another day's its sets without their weights.
    internal func newVariant(for exercise: Exercise, label: String, done: DonePlans, day: UUID? = nil) -> Variant {
        let own = day.flatMap { done.last(exercise, on: $0) }.flatMap(variant)
        guard var plan = own ?? done.last(exercise).flatMap(variant) ?? variants.last(where: { $0.exerciseID == exercise.id }) else {
            return .standard(for: exercise, label: label, unit: settings.unit)
        }
        if own == nil, day != nil, !settings.sharesWeightsBetweenDays {
            plan.workingWeight = 0
            for index in plan.sets.indices where plan.sets[index].kind != .warmup {
                plan.sets[index].fixedWeight = 0; plan.sets[index].clearWeightEntry()
            }
        }
        plan.id = UUID(); plan.label = label; plan.substitutionSourceID = nil; plan.progression.failures = 0; plan.notes = ""
        plan.sets = plan.sets.map { set in var copy = set; copy.id = UUID(); return copy }
        return plan
    }

    /// Takes an exercise out of the workout and returns it with its place, so the removal can be undone
    /// (`Session.removeExercise`).
    @discardableResult mutating func removeSessionExercise(_ exerciseID: UUID) -> (item: SessionExercise, index: Int)? {
        guard let item = activeSession?.exercises.first(where: { $0.id == exerciseID }) else { return nil }
        cancelRest(forRemovedSets: Set(item.sets.map(\.id)))
        return activeSession!.removeExercise(exerciseID)
    }

    /// Puts back an exercise taken out with `removeSessionExercise`.
    mutating func restoreSessionExercise(_ item: SessionExercise, at index: Int) {
        activeSession?.restoreExercise(item, at: index)
    }

    mutating func setExerciseExpanded(_ exerciseID: UUID, expanded: Bool, focus: Bool = false) {
        guard var session = activeSession, let index = session.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        if focus {
            let parts = session.swapParts(above: index)
            for i in session.exercises.indices { session.exercises[i].collapsed = i != index && !parts.contains(i) }
            for part in parts { session.exercises[part].keepExpanded = true }
        }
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
        // The sets done before a swap close with the exercise swapped in for them.
        for part in session.swapParts(above: index) { session.exercises[part].collapsed = true }
        let pending = session.exercises.indices.filter { i in session.exercises[i].sets.contains(where: \.isPending) }
        let next = pending.first(where: { $0 > index }) ?? pending.first
        if let next { session.exercises[next].collapsed = false }
        activeSession = session
        return next.map { session.exercises[$0].id }
    }

    mutating func replaceSetPlan(exerciseID: UUID, setID: UUID, plan: SetPlan, keepEnteredWeight: Bool = false) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              let variant = variant(activeSession!.exercises[e].variantID) else { throw TrainingError.invalid("Set unavailable.") }
        let item = activeSession!.exercises[e]
        let previous = item.sets[s]
        activeSession!.exercises[e].sets[s].plan = plan
        if previous.plan.kind == .myoMini && plan.kind != .myoMini {
            activeSession!.exercises[e].forgetCluster(after: setID)
        }
        // A weight typed for a drop stays with the set when it becomes a set at the working load.
        let keepsEntry = keepEnteredWeight || (previous.plan.isReduction && !plan.isReduction && plan.load == .working)
        if previous.completedAt == nil {
            if !previous.plan.hasSameLoad(as: plan), !(keepsEntry && previous.weightIsEdited == true) {
                let increment = item.roundingIncrement ?? variant.rounding, plates = plateSet(for: item.exerciseID)
                let weight = item.plannedWeight(for: plan, at: s, fallback: variant.workingWeight, increment: increment, plates: plates)
                let entered = (plan.load == .working && plan.weightOverride != nil)
                    || (item.mode == .bodyweight && (plan.load == .fixed || plan.load == .none))
                try updateWeight(weight, exerciseID: exerciseID, setID: setID, entered: entered)
            }
            if previous.followsRepTarget { activeSession!.exercises[e].sets[s].reps = plan.initialReps }
            if previous.seconds == previous.plan.seconds { activeSession!.exercises[e].sets[s].seconds = plan.seconds }
            if previous.meters == previous.plan.meters { activeSession!.exercises[e].sets[s].meters = plan.meters }
        }
        // A set made a warm-up, or work, moves to its group, where the table shows it and Next Set finds it.
        settleSets(e, since: item.sets)
    }

    /// Changes a set's rep target. Later sets still to do, of the same type, that shared the old target follow it,
    /// as later weights follow an entered one; a count nobody has typed follows the new target too.
    mutating func setRepTarget(_ plan: SetPlan, exerciseID: UUID, setID: UUID) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        let sets = activeSession!.exercises[e].sets, old = sets[s].plan
        for i in sets.indices where i == s || (i > s && sets[i].isPending && sets[i].plan.hasSameTypeAndTarget(as: old)) {
            var set = sets[i]
            let untyped = set.completedAt == nil && set.followsRepTarget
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
        // The rest a newer set interrupted comes back as the rest timer does: not after a pause, which ends it.
        if session.interruptedRest == after.interruptedRest, !session.pausedSince(after) { session.interruptedRest = before.interruptedRest }
        session.exercises = Self.takingBack(session.exercises, before: before.exercises, after: after.exercises) { current, was, became in
            // A swap can reuse the row identity. Never copy the old exercise's sets onto its replacement.
            guard current.exerciseID == became.exerciseID else { return current }
            var item = current
            func revert<Value: Equatable>(_ key: WritableKeyPath<SessionExercise, Value>) {
                if current[keyPath: key] == became[keyPath: key] { item[keyPath: key] = was[keyPath: key] }
            }
            revert(\.group)
            revert(\.groupRestSeconds)
            revert(\.transitionSeconds)
            revert(\.workingWeight)
            revert(\.roundingIncrement)
            revert(\.removedMiniSets)
            revert(\.endedClusters)
            revert(\.collapsed)
            revert(\.keepExpanded)
            revert(\.recurringNotes)
            revert(\.notes)
            // A removal passes the mark of a place's last swap to another card; taking it back takes the mark back.
            revert(\.lastSwappedTo)
            // The clock a deleted set took with it, unless another has been started since.
            if current.timerStartedAt == became.timerStartedAt, current.timerElapsed == became.timerElapsed { item.continueTimer(of: was) }
            item.sets = Self.takingBack(current.sets, before: was.sets, after: became.sets, restore: Self.undoSetChange)
            if was.sets != became.sets, current.sets != became.sets, let plan = variant(item.variantID) {
                item.replayWeightEdits(in: current, since: became, fallback: plan.workingWeight, plates: plateSet(for: item.exerciseID))
            }
            return item
        }
        if session.removedExercises == after.removedExercises { session.removedExercises = before.removedExercises }
        activeSession = session
    }

    /// Takes back one change, as above, and the rest it ended or moved from `restBefore` to `restAfter`. The rest
    /// comes back only while the timer is as the change left it: no newer rest has started, and the workout has not
    /// been paused since, as a pause ends any rest. A change to an exercise swapped or taken out since cannot be taken
    /// back: it throws, and nothing changes.
    mutating func undoSessionChange(from before: Session, to after: Session, restBefore: Date?, restAfter: Date?) throws {
        let altered = after.exercises.filter { item in before.exercises.first { $0.id == item.id } != item }
        // A card the change took out can't come back to a place swapped since: the swap made a card the change never saw.
        let removed = before.exercises.filter { item in !after.exercises.contains { $0.id == item.id } }
        let seen = Set(after.exercises.map(\.id))
        guard let session = activeSession, !altered.contains(where: { session.swappedSince(after, card: $0.id) }),
              !removed.contains(where: { item in session.exercises.contains { $0.place == item.place && !seen.contains($0.id) } }) else {
            throw TrainingError.invalid("The exercise has been swapped or removed since, so this can't be undone.")
        }
        let timerAsLeft = restDeadline == restAfter && activeSession?.pausedSince(after) == false
        undoSessionChange(from: before, to: after)
        if restBefore != restAfter, timerAsLeft { restDeadline = restBefore }
    }

    /// A fill or skip can be undone after the lifter has already corrected another value on that same set.
    private static func undoSetChange(_ current: LoggedSet, _ was: LoggedSet, _ became: LoggedSet) -> LoggedSet {
        if current == became { return was }
        guard current.completedAt == became.completedAt else { return current }
        var set = current
        // Weight and its inheritance flag describe a single entry.
        if current.weight == became.weight && current.weightIsEdited == became.weightIsEdited {
            set.weight = was.weight
            set.weightIsEdited = was.weightIsEdited
        }
        if current.repCount == became.repCount && current.repSource == became.repSource {
            set.repCount = was.repCount
            set.repSource = was.repSource
        }
        if current.seconds == became.seconds { set.seconds = was.seconds }
        if current.meters == became.meters { set.meters = was.meters }
        if current.rpe == became.rpe { set.rpe = was.rpe }
        if current.skipped == became.skipped { set.skipped = was.skipped }
        // Duplicating the last mini-set can change the rest on its source.
        if current.plan.restSeconds == became.plan.restSeconds { set.plan.restSeconds = was.plan.restSeconds }
        if current.plan.outOfGroup == became.plan.outOfGroup { set.plan.outOfGroup = was.plan.outOfGroup }
        return set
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

    /// Takes a set out of the workout. A lift's clock is there for its timed sets, so it goes with the last of them.
    mutating func removeSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { return }
        cancelRest(forRemovedSets: [setID])
        let before = activeSession!.exercises[e].sets
        activeSession!.exercises[e].sets.remove(at: s)
        activeSession!.exercises[e].forgetCluster(after: setID)
        settleSets(e, since: before)
        let item = activeSession!.exercises[e]
        if item.mode != .cardio, before[s].seconds != nil, !item.sets.contains(where: { $0.seconds != nil }) { activeSession!.exercises[e].resetTimer() }
    }

    /// Every change to the sets of a card in the workout ends here: the sets are laid out as a saved day's are
    /// (`settled`), and the percentage loads still to do are worked out again from the sets now before them
    /// (`reworkPercentages`). `before` is the card's sets before the change.
    internal mutating func settleSets(_ e: Int, since before: [LoggedSet]) {
        activeSession!.exercises[e].sets = activeSession!.exercises[e].sets.settled(since: before, plan: \.plan)
        reworkPercentages(e)
    }

    private mutating func cancelRest(forRemovedSets ids: Set<UUID>) {
        if let owner = activeSession?.latestCompletion?.id, ids.contains(owner) { restDeadline = nil }
        if let rest = activeSession?.interruptedRest, ids.contains(rest.owner) || ids.contains(rest.interruptedBy) {
            activeSession!.interruptedRest = nil
        }
    }

    /// Passes over a set still to do. It keeps its place and its values, leaves the set counts, and is never
    /// offered as the next set. No rest starts, and a running one is left alone. A logged set stays logged.
    mutating func skipSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              activeSession!.exercises[e].sets[s].isPending else { return }
        let before = activeSession!.exercises[e].sets
        activeSession!.exercises[e].sets[s].skipped = true
        activeSession!.exercises[e].keepExpanded = nil
        settleSets(e, since: before)
    }

    /// Makes a skipped set one still to do again.
    mutating func restoreSessionSet(exerciseID: UUID, setID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == setID }),
              activeSession!.exercises[e].sets[s].skipped != nil else { return }
        let before = activeSession!.exercises[e].sets
        activeSession!.exercises[e].sets[s].skipped = nil
        settleSets(e, since: before)
    }

    /// Skips every set of an exercise still to do and keeps the logged ones. The card closes; if it was the open
    /// one, the next exercise with a set left opens, as it does when an exercise is finished.
    mutating func skipSessionExercise(_ exerciseID: UUID) {
        guard var session = activeSession, let index = session.exercises.firstIndex(where: { $0.id == exerciseID }),
              session.exercises[index].sets.contains(where: \.isPending) else { return }
        let before = session.exercises[index].sets
        for s in before.indices where before[s].isPending { session.exercises[index].sets[s].skipped = true }
        let wasOpen = session.exercises[index].collapsed != true
        session.exercises[index].collapsed = true; session.exercises[index].keepExpanded = nil
        if wasOpen, !session.exercises.contains(where: { $0.collapsed != true }) {
            let pending = session.exercises.indices.filter { i in session.exercises[i].sets.contains(where: \.isPending) }
            if let next = pending.first(where: { $0 > index }) ?? pending.first { session.exercises[next].collapsed = false }
        }
        activeSession = session
        settleSets(index, since: before)
    }

    /// Makes every skipped set of an exercise one still to do again.
    mutating func restoreSessionExercise(_ exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let before = activeSession!.exercises[e].sets
        for s in before.indices where before[s].skipped != nil { activeSession!.exercises[e].sets[s].skipped = nil }
        settleSets(e, since: before)
    }

    /// Copies last time's set into a set still to do: its weight, as typing it would, and its reps, time, distance
    /// and RPE. A logged set keeps what was logged, and a skipped set is left as it is.
    mutating func fillSessionSet(exerciseID: UUID, setID: UUID, from previous: LoggedSet) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        guard activeSession!.exercises[e].sets[s].isPending else { return }
        try setLoggedWeight(previous.weight, exerciseID: exerciseID, setID: setID)
        activeSession!.exercises[e].sets[s].enterReps(previous.repCount)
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
        copy.weightIsEdited = false; copy.plan.clearWeightEntry()
        copy.repSource = nil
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
            break
        }
        activeSession!.exercises[e].sets.insert(copy, at: place)
        // A set with no rest before its drop: the copy now comes before the drop, and the set rests as usual.
        settleSets(e, since: sets)
        return copy.id
    }

    /// Moves a set to just before or after another set of the same exercise, warm-ups among the warm-ups and the
    /// work among the work (`movingSet`).
    mutating func moveSessionSet(exerciseID: UUID, setID: UUID, relativeTo targetID: UUID, after: Bool) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let before = activeSession!.exercises[e].sets
        activeSession!.exercises[e].sets = before.movingSet(setID, relativeTo: targetID, after: after) { $0.plan.kind == .warmup }
        settleSets(e, since: before)
    }

    /// Moves a set up or down past the next set of its group, warm-ups or work.
    mutating func moveSessionSet(exerciseID: UUID, setID: UUID, offset: Int) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let before = activeSession!.exercises[e].sets
        activeSession!.exercises[e].sets = before.movingSet(setID, by: offset) { $0.plan.kind == .warmup }
        settleSets(e, since: before)
    }
}

public extension TrainingData {
    /// The note written on each plan's exercise the last time that plan was in a workout, by plan. A plan whose
    /// last workout had no note for it has none here, however many earlier workouts did. Skipped days are not
    /// workouts.
    var lastExerciseNotes: [UUID: String] {
        var notes: [UUID: String] = [:], seen: Set<UUID> = []
        var here = activeSession ?? Session(name: "")
        here.gymID = here.gymID ?? currentGym?.id
        for session in sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
            var read: Set<UUID> = []
            for item in session.exercises where !seen.contains(item.variantID) && (gyms.isEmpty || gymKey(item.exerciseID, in: session) == gymKey(item.exerciseID, in: here)) {
                read.insert(item.variantID)
                let note = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                if notes[item.variantID] == nil, !note.isEmpty { notes[item.variantID] = note }
            }
            seen.formUnion(read)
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

    /// Takes back a pin. The plan's pinned note goes back from `pinned`, what the pin made it, to `before`; one
    /// edited since, such as in the day editor, keeps that edit. `today`, the note a pin took from today's field,
    /// goes back into it, above anything written there since. Throws, changing nothing, when today's note has no
    /// field to go back to because the exercise was swapped or removed since.
    mutating func undoPin(variantID: UUID, before: String, pinned: String, today: String?, exerciseID: UUID) throws {
        let e = activeSession?.exercises.firstIndex { $0.id == exerciseID }
        if today != nil, e == nil { throw TrainingError.invalid("The exercise has been swapped or removed since, so this can't be undone.") }
        if variant(variantID)?.notes == pinned { setPinnedNote(before, variantID: variantID) }
        if let today, let e { activeSession!.exercises[e].notes = Self.adding(activeSession!.exercises[e].notes, to: today) }
    }

    /// Unpins the note on the plan an exercise of the running workout is on: its text goes into today's note, under
    /// anything already written there, and the plan has no pinned note.
    mutating func unpinSessionNote(_ exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        let variantID = activeSession!.exercises[e].variantID
        guard let pinned = variant(variantID)?.notes, !pinned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        activeSession!.exercises[e].notes = Self.adding(pinned, to: activeSession!.exercises[e].notes)
        setPinnedNote("", variantID: variantID)
    }

    /// Takes back an unpin. `pinned` goes back on the plan, under any note pinned there since. Today's note goes
    /// back from `after`, what the unpin made it, to `before`; one edited since keeps that edit.
    mutating func undoUnpin(variantID: UUID, pinned: String, before: String, after: String, exerciseID: UUID) {
        if let current = variant(variantID)?.notes { setPinnedNote(Self.adding(pinned, to: current), variantID: variantID) }
        if let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }), activeSession!.exercises[e].notes == after {
            activeSession!.exercises[e].notes = before
        }
    }

    /// Copies a note, such as last time's, into today's note on an exercise of the running workout, on a new
    /// line under anything already written there.
    mutating func addSessionNote(_ text: String, exerciseID: UUID) {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        activeSession!.exercises[e].notes = Self.adding(text, to: activeSession!.exercises[e].notes)
    }

    /// `note` with `text` on a new line under it, or as it is when the text is empty or already in it.
    static func adding(_ text: String, to note: String) -> String {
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
    /// of it. Positive fixed loads stay. Cardio carries no load and leaves the plans as they are.
    mutating func updateExercise(_ value: Exercise) {
        guard let index = exercises.firstIndex(where: { $0.id == value.id }) else { return }
        let old = exercises[index].mode
        exercises[index] = value
        guard value.mode != old, value.mode != .cardio else { return }
        updatePlans { if $0.exerciseID == value.id { $0.adaptLoads(to: value.mode) } }
    }
}

extension Variant {
    mutating func adaptLoads(to mode: ExerciseMode) {
        guard mode != .cardio else { return }
        if mode == .strength { removeAssistance() }
        for i in sets.indices {
            let load = sets[i].load
            if mode == .strength {
                sets[i].bodyweightEntry = nil
                if load == .none || (load == .fixed && sets[i].fixedWeight == 0) || (load == .working && sets[i].weightOverride == 0) {
                    sets[i].load = sets[i].kind == .warmup ? .percent : .working
                    sets[i].clearWeightEntry()
                }
            } else if load == .working || load == .percent {
                sets[i].load = .none
                sets[i].clearWeightEntry()
                sets[i].fixedWeight = 0
            }
        }
    }

    /// A negative entry only describes assistance. Older libraries can
    /// still hold one on a plan that changed from bodyweight to strength.
    mutating func removeAssistance() {
        for i in sets.indices where sets[i].fixedWeight < 0 || (sets[i].weightOverride ?? 0) < 0 {
            if sets[i].load == .fixed && sets[i].fixedWeight < 0 {
                sets[i].load = sets[i].kind == .warmup ? .percent : .working
                sets[i].clearWeightEntry()
            }
            if sets[i].fixedWeight < 0 { sets[i].fixedWeight = 0 }
            if (sets[i].weightOverride ?? 0) < 0 { sets[i].clearWeightEntry() }
        }
    }
}

public extension Variant {
    /// The saved-day version of a rep target change; later sets of the same type that shared the old target follow it.
    mutating func setRepTarget(_ plan: SetPlan) {
        guard let s = sets.firstIndex(where: { $0.id == plan.id }) else { return }
        let old = sets[s]
        for i in sets.indices where i == s || (i > s && sets[i].hasSameTypeAndTarget(as: old)) { sets[i].takeTarget(from: plan) }
    }

    /// Moves a set as a workout does, warm-ups among the warm-ups and the work among the work (`movingSet`).
    mutating func moveSet(_ id: UUID, relativeTo targetID: UUID, after: Bool) {
        sets = sets.movingSet(id, relativeTo: targetID, after: after) { $0.kind == .warmup }.settled(since: sets, plan: \.self)
    }

    /// Moves a set up or down past the next set of its group, warm-ups or work.
    mutating func moveSet(_ id: UUID, by offset: Int) {
        sets = sets.movingSet(id, by: offset) { $0.kind == .warmup }.settled(since: sets, plan: \.self)
    }

    /// Takes a set out of the plan (`settled`).
    mutating func removeSet(_ id: UUID) {
        sets = sets.filter { $0.id != id }.settled(since: sets, plan: \.self)
    }

    /// Adds a copy of a set right below it (`settled`).
    mutating func duplicateSet(_ id: UUID) {
        guard let index = sets.firstIndex(where: { $0.id == id }) else { return }
        var copy = sets[index]; copy.id = UUID()
        var copied = sets; copied.insert(copy, at: index + 1)
        sets = copied.settled(since: sets, plan: \.self)
    }

    /// A new exercise's plan, rounding and progressing in the exercise's unit.
    static func standard(for exercise: Exercise, label: String, unit: WeightUnit = .lb) -> Variant {
        let count = exercise.mode == .cardio ? 1 : 3
        var variant = Variant(exerciseID: exercise.id, label: label, rounding: unit.defaultRounding,
                              sets: (0..<count).map { _ in SetPlan.standard(for: exercise.mode) })
        variant.progression.increment = unit.defaultIncrement
        if exercise.mode == .cardio { variant.restSeconds = 0 }
        return variant
    }
}

public extension SetPlan {
    /// Shared by a new plan and Add Set when there is no working set to copy.
    static func standard(for mode: ExerciseMode) -> SetPlan {
        switch mode {
        case .strength: return SetPlan()
        case .bodyweight: return SetPlan(load: .none)
        case .cardio: return SetPlan(load: .none, reps: nil, repCeiling: nil, seconds: 1200, rpe: 6)
        }
    }
}

/// Last completed sets on each plan. A plan with no history yet (a swapped or added exercise,
/// a copied day) takes the last time the exercise was done on its day, or, given no day, anywhere: a workout with no
/// day, or weights shared between days (`TrainingData.previousDay`). The same lookup drives Previous, tap-to-fill and automatic reps. Changing the exercise type must not turn a bar
/// weight into added weight or assistance.
public struct PreviousSets {
    private struct Source: Hashable {
        let id: UUID
        let mode: ExerciseMode
    }
    private var byVariant: [Source: [LoggedSet]] = [:]
    private var byExercise: [Source: [LoggedSet]] = [:]
    private var byDay: [UUID: [Source: [LoggedSet]]] = [:]

    public init(sessions: [Session]) {
        for session in sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil }) {
                let plan = Source(id: item.variantID, mode: item.mode)
                let lift = Source(id: item.exerciseID, mode: item.mode)
                if byVariant[plan] == nil { byVariant[plan] = item.sets }
                if byExercise[lift] == nil { byExercise[lift] = item.sets }
                if let day = session.routineID, byDay[day]?[lift] == nil { byDay[day, default: [:]][lift] = item.sets }
            }
        }
    }

    public func set(matching set: LoggedSet, in item: SessionExercise, on day: UUID? = nil) -> LoggedSet? {
        let plan = Source(id: item.variantID, mode: item.mode)
        let lift = Source(id: item.exerciseID, mode: item.mode)
        guard let prior = byVariant[plan] ?? (day.map { byDay[$0]?[lift] } ?? byExercise[lift]),
              let index = item.sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        let ordinal = item.sets.prefix(index).filter { $0.plan.kind == set.plan.kind }.count
        let match = prior.lazy.filter { $0.plan.kind == set.plan.kind }.dropFirst(ordinal).first
        return match?.completedAt == nil ? nil : match
    }

    /// The weight a set was last done at on another day, for an exercise its own day has no sets of yet: that day's
    /// set in the same place, or its last one of the kind.
    public func weightElsewhere(for set: LoggedSet, in item: SessionExercise, on day: UUID?) -> Double? {
        let lift = Source(id: item.exerciseID, mode: item.mode)
        guard let day, byVariant[Source(id: item.variantID, mode: item.mode)] == nil, byDay[day]?[lift] == nil, let prior = byExercise[lift],
              let index = item.sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        let done = prior.filter { $0.plan.kind == set.plan.kind && $0.completedAt != nil }
        let ordinal = item.sets.prefix(index).filter { $0.plan.kind == set.plan.kind }.count
        return (done.indices.contains(ordinal) ? done[ordinal] : done.last)?.weight
    }
}

extension Session {
    /// Whether the workout was paused or resumed since it stood as `earlier`. A pause ends any rest.
    func pausedSince(_ earlier: Session) -> Bool { pausedAt != earlier.pausedAt || pauses != earlier.pauses }

    /// Whether the card with `id` was swapped or taken out since the workout stood as `earlier`: it is gone, or a
    /// swap took the sets it had still to do to another card of its place (`SessionExercise.place`), a new card below
    /// it or the plan's own card a swap back rejoined. Cards of other places are not read.
    func swappedSince(_ earlier: Session, card id: UUID) -> Bool {
        guard let item = exercises.first(where: { $0.id == id }) else { return true }
        let toDo = Set(earlier.exercises.first { $0.id == id }?.sets.filter { $0.completedAt == nil }.map(\.id) ?? [])
        guard !toDo.isEmpty, !item.sets.contains(where: { toDo.contains($0.id) }) else { return false }
        let known = Set(earlier.exercises.flatMap(\.sets).map(\.id))
        return exercises.contains { other in other.id != id && other.place == item.place && other.sets.contains { !known.contains($0.id) } }
    }

    /// The cards right above an exercise that hold the sets done before it was swapped in: settled, in the same
    /// place (`SessionExercise.place`). They open and close with it.
    func swapParts(above index: Int) -> [Int] {
        let place = exercises[index].place
        var parts: [Int] = []
        for above in exercises.indices.prefix(index).reversed() {
            let part = exercises[above]
            guard part.isSettled, part.place == place else { break }
            parts.append(above)
        }
        return parts
    }

    /// The cards of the place the card at `index` stands in (`SessionExercise.place`), in workout order: its own, and
    /// when the exercise was swapped with sets done, the ones holding the sets done before each swap.
    func placeParts(of index: Int) -> [Int] {
        let place = exercises[index].place
        return exercises.indices.filter { exercises[$0].place == place }
    }

    /// The card of the place of the card at `index` that the place's last swap went to (`lastSwappedTo`). A workout
    /// saved before that was recorded reads it from the sets: a swap takes every set not done to that card, so it is
    /// the one holding a set still to do or skipped, else the one holding the set done last.
    func currentCard(inPlaceOf index: Int) -> Int {
        let parts = placeParts(of: index)
        if let swappedTo = parts.first(where: { exercises[$0].lastSwappedTo == true }) { return swappedTo }
        func rank(_ part: Int) -> (Int, Date) {
            let sets = exercises[part].sets
            return (sets.contains { $0.completedAt == nil } ? 1 : 0, sets.compactMap(\.completedAt).max() ?? .distantPast)
        }
        return parts.max { rank($0) < rank($1) }!
    }

    /// Marks the current card (`currentCard(inPlaceOf:)`) of each place of more than one card, and no other card, as
    /// the workout finishes: History's Add Set and Completed toggle time sets at the workout's end, so its sets no
    /// longer tell which exercise the place ended as.
    mutating func keepEndedCards() {
        let ended = Set(exercises.indices.filter { placeParts(of: $0).count > 1 }.map { currentCard(inPlaceOf: $0) })
        for index in exercises.indices { exercises[index].lastSwappedTo = ended.contains(index) ? true : nil }
    }

    /// The cards in the order Save All saves them: each place at its first card, its current card
    /// (`currentCard(inPlaceOf:)`) after its others, so the day takes the exercise the place was last swapped to.
    var saveOrder: [UUID] {
        exercises.indices.flatMap { index -> [UUID] in
            let parts = placeParts(of: index)
            guard parts.first == index else { return [] }
            let current = currentCard(inPlaceOf: index)
            return (parts.filter { $0 != current } + [current]).map { exercises[$0].id }
        }
    }

    /// The card on the plan `planID` among the cards of the place of the card at `index` (`placeParts`): the one an
    /// exercise swapped away from that plan left, which a swap back to it rejoins. A place holds one card per plan.
    func card(on planID: UUID, inPlaceOf index: Int) -> Int? {
        placeParts(of: index).first { exercises[$0].variantID == planID }
    }

    /// Joins each later card of a plan in a place to the first (`card(on:inPlaceOf:)`, `SessionExercise.join`), as a
    /// swap back does. Builds before 47 left an exercise swapped away and back on a second card of its plan.
    /// `plan` gives a plan's sets by its id.
    mutating func joinSplitExercises(plan: (UUID) -> [SetPlan]) {
        var e = 0
        while e < exercises.count {
            guard let first = card(on: exercises[e].variantID, inPlaceOf: e), first < e else { e += 1; continue }
            let later = exercises.remove(at: e)
            exercises[first].join(later, plan: plan(later.variantID))
        }
    }

    /// The plan's sets the place of the card at `index` has done: those the plan's own card holds and those a set on
    /// another card stands in for (`standIns`). The sets still to do on the card at `index` are left out, as a swap
    /// takes them away.
    func planSetsDone(inPlaceOf index: Int, for planID: UUID, plan: [SetPlan]) -> Set<UUID> {
        let toDo = Set(exercises[index].sets.filter { $0.completedAt == nil }.map(\.id))
        let own = card(on: planID, inPlaceOf: index).map { exercises[$0].setsAsPlanned.map(\.plan.id) } ?? []
        let stoodIn = standIns(inPlaceOf: index, for: planID, plan: plan).filter { !toDo.contains($0.key) }.values.map(\.id)
        return Set(own + stoodIn)
    }

    /// The set of a plan that each set on a card of another plan in the place stands in for, by the id of the set
    /// standing in: in workout order, the next of the plan's sets of its type that the plan's own card does not hold.
    /// Cards count their sets as planned, so a cluster a miss ended still stands in for the whole cluster. `plan`
    /// holds the plan's sets.
    func standIns(inPlaceOf index: Int, for planID: UUID, plan: [SetPlan]) -> [UUID: SetPlan] {
        let place = placeParts(of: index).flatMap { part in exercises[part].setsAsPlanned.map { (set: $0, planID: exercises[part].variantID) } }
        let held = Set(place.filter { $0.planID == planID }.map(\.set.plan.id))
        var free = Dictionary(grouping: plan.filter { !held.contains($0.id) }, by: \.kind)
        var standIns: [UUID: SetPlan] = [:]
        for entry in place where entry.planID != planID {
            guard let next = free[entry.set.plan.kind]?.first else { continue }
            free[entry.set.plan.kind]?.removeFirst()
            standIns[entry.set.id] = next
        }
        return standIns
    }
}

extension TrainingData {
    /// Brings a library an earlier build wrote up to this build's rules. A file read and a sync merge both call it,
    /// so a rule added here reaches both. Each step derives what it makes from what it reads, so every device and
    /// every read tidies a library the same way.
    mutating func tidyAfterReading() {
        joinSplitExercises()
        separateSharedPlans()
        dropInvalidDayChanges()
        settleCycles()
    }

    /// Joins the exercises an earlier build split across two cards, in every workout, finished or running
    /// (`Session.joinSplitExercises`).
    mutating func joinSplitExercises() {
        let plans = Dictionary(variants.map { ($0.id, $0.sets) }, uniquingKeysWith: { first, _ in first })
        for s in sessions.indices { sessions[s].joinSplitExercises { plans[$0] ?? [] } }
        activeSession?.joinSplitExercises { plans[$0] ?? [] }
    }
}

extension SessionExercise {
    /// Takes in the sets of another card of the same exercise, as a swap back does: each goes before the first set
    /// here that comes later in the plan (`plan`), so the sets keep the plan's order, and one the plan does not have
    /// goes last (`inserting`). A set of the plan this card already holds, which an earlier build could repeat on the
    /// other card, comes in as a set of its own, and a set whose id is already here takes a new one, so the card stays
    /// readable. New ids are made from the old ones, so a library read twice is joined the same way both times. The
    /// other card's clock, note and ended MYO clusters come too.
    mutating func join(_ other: SessionExercise, plan: [SetPlan]) {
        var planIDs = Set(setsAsPlanned.map(\.plan.id)), ids = Set(sets.map(\.id))
        let arriving = other.sets.map { set in
            var set = set
            if !planIDs.insert(set.plan.id).inserted { set.plan.id = ExternalHistoryCSV.stableID("joined plan|\(other.id)|\(set.id)") }
            if !ids.insert(set.id).inserted { set.id = ExternalHistoryCSV.stableID("joined set|\(other.id)|\(set.id)") }
            return set
        }
        let places = plan.placesByID
        sets = sets.inserting(arriving) { places[$0.plan.id] }.settled(since: sets, plan: \.plan)
        if !hasTimer { continueTimer(of: other) }
        notes = TrainingData.adding(other.notes, to: notes)
        if let removed = other.removedMiniSets { removedMiniSets = (removedMiniSets ?? [:]).merging(removed) { own, _ in own } }
        if let clusters = other.endedClusters { endedClusters = (endedClusters ?? [:]).merging(clusters) { own, _ in own } }
        progressionEligible = progressionEligible && other.progressionEligible
        if collapsed == true { collapsed = other.collapsed }
    }
}

extension Array {
    /// The array with `items` put in, each before the first element already in it that `place` puts later, so an
    /// array in that order stays in it. An item with no place, or none later, goes last.
    func inserting(_ items: [Element], place: (Element) -> Int?) -> [Element] {
        var result = self
        for item in items {
            let later = place(item).flatMap { own in result.firstIndex { place($0).map { $0 > own } == true } }
            result.insert(item, at: later ?? result.endIndex)
        }
        return result
    }
}

/// The plans exercises were done with in History, newest first, by exercise and mode: from workouts done, not
/// skipped, in which one of the exercise's sets was logged. Built once for an operation that adds several
/// exercises, so History is sorted once, and every lookup in it picks a plan by the same rule.
struct DonePlans {
    private struct Key: Hashable { let exerciseID: UUID; let mode: ExerciseMode }
    private struct Use { let routineID: UUID?; let name: String; let planID: UUID }
    private var uses: [Key: [Use]] = [:]

    init(_ sessions: [Session]) {
        for session in sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil }) {
                uses[Key(exerciseID: item.exerciseID, mode: item.mode), default: []]
                    .append(Use(routineID: session.routineID, name: session.name, planID: item.variantID))
            }
        }
    }

    /// The plan `exercise` was last done with on a day.
    func last(_ exercise: Exercise, on day: UUID) -> UUID? {
        uses[Key(exerciseID: exercise.id, mode: exercise.mode)]?.first { $0.routineID == day }?.planID
    }

    /// The plan `exercise` was last done with in its mode; given `session`, in a workout of the same day, or of the
    /// same name when it has no day.
    func last(_ exercise: Exercise, like session: Session? = nil) -> UUID? {
        uses[Key(exerciseID: exercise.id, mode: exercise.mode)]?.first { use in
            guard let session else { return true }
            return use.routineID == session.routineID && (session.routineID != nil || use.name == session.name)
        }?.planID
    }
}
