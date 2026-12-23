import Foundation

public extension TrainingData {
    mutating func start(routineID: UUID, now: Date = Date()) throws {
        guard activeSession == nil else { throw TrainingError.invalid("Finish or cancel the current workout first.") }
        // A session emptied on its day has no workout to end it.
        let sessions = cycles
        passEmptySessions()
        if cycles != sessions { settleCycles() }
        // The day as changed for this workout, if it was.
        let changed = withChanges(to: routineID)
        guard let routine = changed.routine(routineID), !routine.slots.isEmpty else { throw TrainingError.invalid("Add an exercise to this day first.") }
        // An exercise with no sets this week is left out of the workout.
        let slots = routine.slots.filter { !restsThisWeek($0.variantID) }
        guard !slots.isEmpty else { throw TrainingError.invalid("This day has no sets this week.") }
        let items = try slots.map { slot -> SessionExercise in
            guard let variant = changed.variant(slot.variantID), let exercise = exercise(variant.exerciseID) else { throw TrainingError.invalid("An exercise is missing.") }
            var item = SessionExercise(variant: variant, exercise: exercise, slotID: slot.id, plates: plateSet(for: exercise.id))
            item.rememberStart(of: variant)
            item.group = slot.group.isEmpty ? nil : slot.group
            item.groupRestSeconds = slot.groupRestSeconds; item.transitionSeconds = slot.transitionSeconds
            return item
        }
        let owner = programForDay(routine.id), here = currentGym?.id
        activeSession = Session(routineID: routine.id, name: routine.name, startedAt: now, exercises: items)
        activeSession?.gymID = here
        activeSession?.programID = owner?.id
        activeSession?.programName = owner?.name
        activeSession?.advancesProgram = owner?.nextDayID == routine.id
        for index in activeSession!.exercises.indices { activeSession!.exercises[index].collapsed = index != 0 }
        // The workout's own note starts empty. The day's note belongs to the day and is read from it.
        restDeadline = nil
        giveChangesToWorkout()
    }

    /// Logs or unlogs a set. `previous` is last time's set in the same place, which a range or AMRAP set
    /// checked without a count takes its count from.
    mutating func toggleSet(exerciseID: UUID, setID: UUID, now: Date = Date(), previous: LoggedSet? = nil, restStartedAt: Date? = nil) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { return }
        if activeSession!.exercises[e].sets[s].completedAt == nil {
            if activeSession?.pausedAt != nil { setWorkoutPaused(false, now: now) }
            if settings.fillsRepsOnCheck {
                activeSession!.exercises[e].sets[s].fillRepsOnCheck(previous: previous)
            }
            try Self.validateLoggedSet(activeSession!.exercises[e].sets[s])
            if let deadline = restDeadline, deadline > now, let owner = activeSession?.latestCompletion, owner.date < now {
                activeSession!.interruptedRest = .init(owner: owner.id, interruptedBy: setID, deadline: deadline, startedAt: restStartedAt)
            } else {
                activeSession!.interruptedRest = nil
            }
            activeSession!.exercises[e].sets[s].completedAt = now
            activeSession!.exercises[e].sets[s].skipped = nil
            activeSession!.exercises[e].keepExpanded = nil
            endMyoClusterIfMissed(exercise: e, set: s)
            let rest = activeSession!.exercises[e].rest(after: activeSession!.exercises[e].sets[s], settings: settings)
            restDeadline = settings.autoRest && rest > 0 ? now.addingTimeInterval(Double(rest)) : nil
            advanceLinkedFlow(after: exerciseID, setID: setID, now: now)
            if settings.ordersExercisesAsLogged { orderAsLogged(exercise: e) }
        } else {
            // The rest belongs to the latest logged set; unchecking an earlier set leaves it running.
            // A batch can share one timestamp. Don't infer a check order from the order of rows.
            let latest = activeSession?.latestCompletion?.date == activeSession!.exercises[e].sets[s].completedAt
            let interrupted = activeSession?.interruptedRest
            activeSession!.exercises[e].sets[s].completedAt = nil
            activeSession!.exercises[e].sets[s].undoFilledReps()
            if latest {
                restDeadline = nil
                if let interrupted, interrupted.interruptedBy == setID, interrupted.deadline > now,
                   interrupted.owner == activeSession?.latestCompletion?.id {
                    restDeadline = interrupted.deadline
                }
            }
            if latest || interrupted?.owner == setID { activeSession!.interruptedRest = nil }
            resumeMyoCluster(exercise: e, set: s)
        }
    }

    /// Correcting the count of a checked set does not check it again. A
    /// corrected miss can end or restore its MYO cluster and change the rest
    /// that started with this set. Preserve a skipped, expired or adjusted rest.
    mutating func setLoggedReps(_ reps: Double?, exerciseID: UUID, setID: UUID, now: Date = Date()) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else {
            throw TrainingError.invalid("Set unavailable.")
        }
        let previous = activeSession!.exercises[e].sets[s]
        var corrected = previous
        corrected.enterReps(reps)
        if corrected.completedAt != nil { try Self.validateLoggedSet(corrected) }
        else { try Self.validateSetValues(corrected) }
        guard let completed = previous.completedAt, previous.missedTarget != corrected.missedTarget else {
            activeSession!.exercises[e].sets[s] = corrected
            return
        }
        let previousRest = restAfterSet(e, s)
        // A superset may have a zero-second transition. Correcting a miss
        // then restores only the part of the mini-set rest still remaining.
        let automatic = restDeadline.map { $0 > now && abs($0.timeIntervalSince(completed) - Double(previousRest)) < 0.001 }
            ?? (previousRest == 0)
        let adjusting = automatic && settings.autoRest && activeSession?.pausedAt == nil && activeSession?.latestCompletion?.id == setID
        activeSession!.exercises[e].sets[s] = corrected
        if corrected.plan.kind == .myoMini {
            if corrected.missedTarget { endMyoClusterIfMissed(exercise: e, set: s) }
            else { resumeMyoCluster(exercise: e, set: s) }
        }
        if adjusting {
            let deadline = completed.addingTimeInterval(Double(restAfterSet(e, s)))
            restDeadline = deadline > now ? deadline : nil
        }
    }

    private func restAfterSet(_ exercise: Int, _ set: Int) -> Int {
        let item = activeSession!.exercises[exercise], logged = item.sets[set]
        return linkedStep(after: item.id, setID: logged.id)?.rest ?? item.rest(after: logged, settings: settings)
    }

    /// Unchecking the mini-set whose miss ended a cluster puts back the mini-sets the miss removed,
    /// so a mistyped count can be corrected and logged again. A cluster that ran its course stays as it is.
    private mutating func resumeMyoCluster(exercise e: Int, set s: Int) {
        activeSession!.exercises[e].restoreMiniSets(removedBy: activeSession!.exercises[e].sets[s].id)
    }

    /// When an exercise's first set is logged, it moves up to follow the exercises already worked on,
    /// so the list reads in the order the workout happens. Linked exercises keep their places.
    private mutating func orderAsLogged(exercise e: Int) {
        let exercises = activeSession!.exercises
        guard activeSession!.linkTitle(for: exercises[e].id) == nil, exercises[e].sets.filter({ $0.completedAt != nil }).count == 1 else { return }
        var target = (exercises.indices.last { $0 != e && exercises[$0].sets.contains { $0.completedAt != nil } } ?? -1) + 1
        // Never land inside a superset or circuit.
        if target > 0, let group = exercises[target - 1].group {
            while target < e, exercises[target].group == group { target += 1 }
        }
        guard target < e else { return }
        let item = activeSession!.exercises.remove(at: e)
        activeSession!.exercises.insert(item, at: target)
    }

    /// MYO mini-sets continue until one misses its target. The miss ends the cluster: the pending
    /// mini-sets right after it are removed and the exercise's normal rest follows.
    private mutating func endMyoClusterIfMissed(exercise e: Int, set s: Int) {
        let set = activeSession!.exercises[e].sets[s]
        guard set.plan.kind == .myoMini, let goal = set.plan.reps, let reps = set.reps, reps < goal else { return }
        var sets = activeSession!.exercises[e].sets
        var end = s + 1
        while end < sets.count, sets[end].plan.kind == .myoMini, sets[end].completedAt == nil { end += 1 }
        let removed = SessionExercise.EndedCluster(restSeconds: set.plan.restSeconds, following: Array(sets[(s + 1)..<end]))
        sets.removeSubrange((s + 1)..<end)
        sets[s].plan.restSeconds = nil
        activeSession!.exercises[e].sets = sets
        activeSession!.exercises[e].rememberCluster(removed, after: set.id)
    }

    /// Saves the workout and moves its plans on. `savingDayChanges` first writes the changes its day was given for
    /// this workout into the day; otherwise a plan whose weights were changed for it alone keeps its saved ones.
    mutating func finish(now: Date = Date(), savingDayChanges: Bool = false) throws {
        // A running timer counts by the device's clock; the workout's end comes after every time it holds.
        let end = max(now, activeSession?.lastTimedMoment ?? now)
        guard var session = activeSession?.includingTimedSets(at: max(now, activeSession?.startedAt ?? now)), session.completedSets > 0 else {
            throw TrainingError.invalid("Log a set before finishing, or cancel this workout.")
        }
        if let paused = session.pausedAt {
            session.pauses = (session.pauses ?? []) + [DateInterval(start: paused, end: end)]
            session.pausedAt = nil
        }
        session.endedAt = end
        session.interruptedRest = nil
        if savingDayChanges {
            let old = self
            saveWorkoutDayChanges()
            settleCycles(since: old)
        }
        let temporary = plansWithTemporaryWeights
        session.createdPlans = nil
        session.dayChanges = nil
        session.keepEndedCards()
        for index in session.exercises.indices {
            session.exercises[index].removedMiniSets = nil
            session.exercises[index].endedClusters = nil
            session.exercises[index].resetTimer()
            // A set still unchecked was not done: it is saved as skipped, so History shows one look for both.
            for s in session.exercises[index].sets.indices where session.exercises[index].sets[s].completedAt == nil { session.exercises[index].sets[s].skipped = true }
        }
        // One decision per plan. A plan done twice in a workout is judged on all of its sets together,
        // so the outcome does not depend on which copy comes first.
        // History keeps the mode used in this session. If the library changed
        // mid-workout, its new plan must not take the old kind of load.
        let current = session.exercises.filter { exercise($0.exerciseID)?.mode == $0.mode && !temporary.contains($0.variantID) }
        // Plans with weeks move by their weeks' rules, not by progression or the weights lifted.
        let weekly = Set(cycles.flatMap(\.tables).map(\.variantID))
        let plansBefore = Dictionary(variants.filter { weekly.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let eligible = current.filter { $0.progressionEligible && $0.mode == .strength }
        var progressed = Set<UUID>()
        for variantID in eligible.map(\.variantID).reduce(into: [UUID](), { if !$0.contains($1) { $0.append($1) } }) {
            guard let v = variants.firstIndex(where: { $0.id == variantID }), variants[v].progression.mode != .manual, !weekly.contains(variantID) else { continue }
            let reference = variants[v].workingSetWeight
            let all = eligible.filter { $0.variantID == variantID }.flatMap(\.sets)
            // Only sets planned at the working weight are judged, each against its own planned weight, so a set held
            // at a weight of its own does not stop the plan. Percentage and fixed sets, such as back-offs, have to be
            // done, but their weights and counts do not decide; a plan of percentages alone is not judged.
            let sets = all.filter { ($0.plan.kind == .working || $0.plan.kind == .failure) && $0.plan.load == .working }
            let planned = Dictionary(zip(variants[v].sets.map(\.id), variants[v].resolvedWeights), uniquingKeysWith: { first, _ in first })
            guard !sets.isEmpty, all.filter({ $0.plan.kind != .warmup }).allSatisfy({ $0.completedAt != nil }),
                  sets.allSatisfy({ ($0.reps != nil || $0.plan.amrap) && $0.weight != nil }),
                  sets.allSatisfy({ sameWeight($0.weight ?? 0, planned[$0.plan.id].flatMap { $0 } ?? $0.plan.weightOverride ?? reference) }) else { continue }
            let mode = variants[v].progression.mode
            func target(_ plan: SetPlan) -> Int { mode == .double ? (plan.repCeiling ?? plan.reps ?? 1) : (plan.reps ?? 1) }
            // AMRAP sets count as done when completed; a logged count only has to reach the goal.
            let passed = sets.allSatisfy { set in set.plan.amrap ? (set.reps ?? .max) >= (set.plan.reps ?? 0) : (set.reps ?? 0) >= target(set.plan) }
            if passed {
                variants[v].progressWeight(to: reference + variants[v].progression.increment, shiftingHeld: true)
                variants[v].progression.failures = 0
                progressed.insert(variantID)
            } else {
                // Double progression is successful within its rep range, but does not add weight yet.
                // An AMRAP set fails only when a logged count falls short of its goal.
                let failed = sets.contains { set in set.plan.amrap ? (set.reps ?? .max) < (set.plan.reps ?? 0) : (set.reps ?? 0) < (set.plan.reps ?? 1) }
                if failed { variants[v].progression.failures = min(1000, variants[v].progression.failures + 1) }
                else { variants[v].progression.failures = 0 }
                let limit = variants[v].progression.deloadAfter
                if limit > 0 && variants[v].progression.failures >= limit {
                    // A deload rounds as a percentage does, down to the plates on a bar, and never takes the load
                    // away: when one step is already the lightest it goes, the plan stays where it is.
                    var deloaded = roundDown(reference * (1 - variants[v].progression.deloadPercent / 100), to: variants[v].rounding)
                    if let plates = plateSet(for: variants[v].exerciseID) { deloaded = plates.roundedPercentage(deloaded) }
                    variants[v].progressWeight(to: deloaded > 0 || reference <= 0 ? deloaded : reference, shiftingHeld: true)
                    variants[v].progression.failures = 0
                    progressed.insert(variantID)
                }
            }
        }
        // Progression judges only sets done at the planned weight and moves the working sets with it. Every other plan
        // takes the weights lifted today, set by set, so the next workout starts as the Previous column reads; a plan
        // that progressed or deloaded takes only its fixed loads, which are not judged. A plan done twice takes them
        // once, from the day's own copy, or from the first copy done when that one was not.
        var taken = Set<UUID>()
        for item in current.filter({ $0.slotID != nil }) + current.filter({ $0.slotID == nil })
        where !taken.contains(item.variantID) && item.sets.contains(where: { $0.completedAt != nil && $0.plan.kind != .warmup }) {
            if weekly.contains(item.variantID) { takeCycleWeight(from: item); taken.insert(item.variantID); continue }
            guard let v = variants.firstIndex(where: { $0.id == item.variantID }) else { continue }
            // Started at the weight planned then, on a plan whose weights were changed since: only weights typed are taken.
            if !progressed.contains(item.variantID), let start = item.startingWeight, item.isPlanChanged(in: variants[v]),
               let lead = item.sets.first(where: { $0.plan.kind != .warmup && $0.plan.load == .working && $0.completedAt != nil })?.weight, sameWeight(lead, start) {
                variants[v].takeWeightsLifted(in: item.typedWeights(over: variants[v]))
                taken.insert(item.variantID); continue
            }
            if progressed.contains(item.variantID) { variants[v].takeFixedLoadsLifted(in: item) } else { variants[v].takeWeightsLifted(in: item) }
            taken.insert(item.variantID)
        }
        session.bodyWeight = sessionBodyWeight(at: session.endedAt!)
        for index in session.exercises.indices { session.exercises[index].startingWeight = nil; session.exercises[index].startingSets = nil }
        let isOfAnotherWeek = isOfAnotherWeek(session)
        // What was changed for this workout alone is as it was done, whatever week comes next.
        activeSession?.dayChanges = nil
        recordCycleResults(session, plans: plansBefore)
        sessions.append(session)
        if isOfAnotherWeek {
            // The week and day chosen while it ran are still to do.
        } else if session.advancesProgram == true, let programID = session.programID, let dayID = session.routineID,
           let p = programs.firstIndex(where: { $0.id == programID }), programs[p].nextDayID == dayID, let day = programs[p].dayIDs.firstIndex(of: dayID) {
            moveOn(program: p, from: day)
        } else if let dayID = session.routineID, programForDay(dayID) == nil { endWeek(of: dayID) }
        settleCycles()
        activeSession = nil; restDeadline = nil
    }

    /// Swaps an exercise of the workout for another, today and, with `future`, in the day. The sets done stay on the
    /// card as they are. The sets still to do go to the exercise swapped in: on a new card below, or, swapped back to
    /// a plan the exercise left in its place (`SessionExercise.place`), on the card that holds the sets done on that
    /// plan, so one exercise in one place is one card. Returns that card's id, or nil when the exercise is already
    /// the one asked for.
    @discardableResult mutating func substitute(sessionExerciseID: UUID, with exerciseID: UUID, future: Bool) throws -> UUID? {
        guard let index = activeSession?.exercises.firstIndex(where: { $0.id == sessionExerciseID }),
              let exercise = exercise(exerciseID), let source = variant(activeSession!.exercises[index].variantID) else { throw TrainingError.invalid("Exercise unavailable.") }
        let old = activeSession!.exercises[index]
        guard old.exerciseID != exerciseID else { return nil }
        guard old.sets.contains(where: { $0.completedAt == nil }) else { throw TrainingError.invalid("All sets are complete. Add another exercise instead.") }
        let replacement = substitutionVariant(from: source, to: exercise)
        if variant(replacement.id) == nil { addWorkoutPlan(replacement) }
        let home = activeSession!.card(on: replacement.id, inPlaceOf: index).map { activeSession!.exercises[$0].id }
        var item = swapCard(for: old, to: exercise, plan: replacement)
        if exercise.mode == old.mode {
            carrySetsToDo(from: index, onto: &item, plan: replacement)
        } else if home != nil {
            // Back from an exercise of another type, only the plan's sets the place has not done yet come back.
            let done = activeSession!.planSetsDone(inPlaceOf: index, for: replacement.id, plan: item.sets.map(\.plan))
            item.sets.removeAll { done.contains($0.plan.id) }
        }
        let target = placeSwap(item, from: index, home: home, plan: replacement)
        // A percentage is of the working set before it, as when the exercise starts, not of the working weight.
        if exercise.mode == old.mode || home != nil { reworkPercentages(target) }
        // The exercise swapped in arrives open, and as when a card is opened, the others close. The sets already
        // done stay open right above a new card, where they were, until the exercise swapped in is finished.
        let card = activeSession!.exercises[target].id
        setExerciseExpanded(card, expanded: true, focus: true)
        if future, let day = daySlot(of: old) { routines[day.routine].slots[day.slot].variantID = replacement.id }
        return card
    }

    /// The card `exercise` starts on when swapped in for `old`, on `plan`, with the plan's sets: in `old`'s place and
    /// link, naming the exercise planned there. It takes today's note when no set was done yet.
    private func swapCard(for old: SessionExercise, to exercise: Exercise, plan: Variant) -> SessionExercise {
        var item = SessionExercise(variant: plan, exercise: exercise, slotID: old.slotID, plates: plateSet(for: exercise.id))
        item.rememberStart(of: plan)
        if old.slotID == nil { item.addedCardID = old.place }
        item.group = old.group; item.groupRestSeconds = old.groupRestSeconds; item.transitionSeconds = old.transitionSeconds
        // History names the planned exercise, however many swaps it took, and nothing once it is back.
        let planned = old.substitutedFrom ?? old.name
        item.substitutedFrom = planned == exercise.name ? nil : planned
        let started = old.sets.contains { $0.completedAt != nil }
        if !started { item.notes = old.notes }
        // An exercise swapped with sets done is not judged for progression on either card, swapped back or not.
        item.progressionEligible = old.progressionEligible && !started
        return item
    }

    /// Gives `item`, an exercise of the same type swapped in on `plan`, the sets still to do of the card at `index`,
    /// with their rest and clock. Today's structure stays, including edited targets, drop sets, and MYO mini-sets.
    /// Each set takes the plan's set it stands in for across the place's cards (`standIns`), never one the plan's own
    /// card holds. Finish and Save to Plan use those plan IDs to carry each weight.
    private func carrySetsToDo(from index: Int, onto item: inout SessionExercise, plan: Variant) {
        let old = activeSession!.exercises[index], plates = plateSet(for: item.exerciseID)
        let planSets = Dictionary(item.sets.map { ($0.plan.id, $0) }, uniquingKeysWith: { first, _ in first })
        let standIns = activeSession!.standIns(inPlaceOf: index, for: plan.id, plan: item.sets.map(\.plan))
        let bodyweight = item.mode == .bodyweight
        item.sets = old.sets.compactMap { logged in
            guard logged.completedAt == nil else { return nil }
            let match = standIns[logged.id].flatMap { planSets[$0.id] }
            var setPlan = logged.plan
            setPlan.id = match?.plan.id ?? UUID()
            setPlan.clearWeightEntry()
            setPlan.seconds = logged.seconds; setPlan.meters = logged.meters
            if setPlan.load == .fixed { setPlan.fixedWeight = 0 }
            if let match, match.plan.load == setPlan.load || bodyweight {
                setPlan.load = match.plan.load
                setPlan.fixedWeight = match.plan.fixedWeight
                setPlan.weightOverride = match.plan.weightOverride
                setPlan.bodyweightEntry = match.plan.bodyweightEntry
            }
            var set = LoggedSet(plan: setPlan, variant: plan, plates: plates)
            if let match, setPlan.load == .working { set.weight = match.weight }
            if let match, bodyweight { set.weightIsEdited = match.weightIsEdited }
            set.repCount = logged.repCount; set.rpe = logged.rpe
            set.repSource = logged.repSource
            set.skipped = logged.skipped
            // A substitute with no working weight yet has an unknown load, not an empty bar.
            if set.weight == 0 { set.weight = nil }
            return set
        }
        item.restSeconds = old.restSeconds
        // A clock whose time a set checked by hand already took stays with that set.
        if !old.timerIsAccountedFor { item.continueTimer(of: old) }
    }

    /// Puts `item`, swapped in for the card at `index`, on the card `home` of its plan (`SessionExercise.join`), or on
    /// a new card in that card's place, or right below it when it keeps the sets done. Returns the index of the card
    /// `item` went to.
    private mutating func placeSwap(_ item: SessionExercise, from index: Int, home: UUID?, plan: Variant) -> Int {
        let completed = activeSession!.exercises[index].sets.filter { $0.completedAt != nil }
        if completed.isEmpty {
            activeSession!.exercises.remove(at: index)
        } else {
            activeSession!.exercises[index].sets = completed
            activeSession!.exercises[index].progressionEligible = false
            // With no set left to do, the card has nothing to time.
            activeSession!.exercises[index].resetTimer()
        }
        let target: Int
        if let home, let card = activeSession!.exercises.firstIndex(where: { $0.id == home }) {
            target = card
            activeSession!.exercises[target].join(item, plan: plan.sets)
        } else {
            target = completed.isEmpty ? index : index + 1
            activeSession!.exercises.insert(item, at: target)
        }
        for part in activeSession!.placeParts(of: target) { activeSession!.exercises[part].lastSwappedTo = part == target ? true : nil }
        return target
    }

    /// A swap of the workout's exercise can change future sessions: it has a place in the workout's saved day. An
    /// exercise added today and not saved to the plan, or one in a workout started empty, has none.
    func swapsForFuture(_ sessionExerciseID: UUID) -> Bool {
        activeSession?.exercises.first { $0.id == sessionExerciseID }.flatMap(daySlot(of:)) != nil
    }

    /// The routine and slot a workout's exercise stands for in the workout's day.
    private func daySlot(of item: SessionExercise) -> (routine: Int, slot: Int)? {
        guard let routineID = activeSession?.routineID, let r = routines.firstIndex(where: { $0.id == routineID }),
              let s = routines[r].slots.firstIndex(where: { $0.id == item.slotID }) else { return nil }
        return (r, s)
    }

    /// The track an exercise uses when it stands in for another, or a new one for the caller to add. Returning to
    /// an exercise resumes its own track, so each substitute keeps one variant per original.
    func substitutionVariant(from source: Variant, to exercise: Exercise) -> Variant {
        let originID = source.substitutionSourceID ?? source.id
        if let existing = variants.first(where: { $0.exerciseID == exercise.id && ($0.substitutionSourceID ?? $0.id) == originID }) { return existing }
        let sourceMode = self.exercise(source.exerciseID)?.mode
        var replacement = Variant.standard(for: exercise, label: Self.uniqueName(source.label, among: variants.filter { $0.exerciseID == exercise.id }.map(\.label)), unit: settings.unit)
        replacement.restSeconds = exercise.mode == .cardio ? 0 : source.restSeconds
        replacement.substitutionSourceID = originID
        replacement.workingWeight = swapMax(from: source, to: exercise) ?? replacement.workingWeight
        if exercise.mode == sourceMode {
            replacement.sets = source.sets.swappedIn(mode: exercise.mode, on: replacement.id)
        }
        return replacement
    }

    /// What the percentages of a swapped exercise are of, for the one taking its place: the max that exercise has in the
    /// program, or its best estimated 1RM times the share of 1RM the old one was trained at. Nil for sets that are not
    /// percentages, and for an exercise with no history.
    func swapMax(from source: Variant, to exercise: Exercise) -> Double? {
        let cycle = cycle(for: source.id)
        guard cycle?.hasPercentages ?? source.sets.contains(where: { $0.kind != .warmup && $0.load == .percent && !$0.isReduction }),
              exercise.mode == .strength, self.exercise(source.exerciseID)?.mode == .strength else { return nil }
        if let owner = cycleOwner(of: source.id), let shared = percentCycle(of: exercise.id, in: owner), shared.max > 0 { return shared.max }
        guard let best = bestEstimatedMax(exercise.id), best > 0 else { return nil }
        let old = cycle?.max ?? source.workingWeight
        let share = old > 0 ? bestEstimatedMax(source.exerciseID).map { $0 > 0 ? min(1, old / $0) : 0.9 } ?? 0.9 : 0.9
        return roundDown(best * share, to: unit(for: exercise.id).defaultRounding)
    }

    /// Points a day's exercise slot at another exercise, such as the same movement on other equipment. With
    /// `everyDay`, the program's other days that train the old exercise change too.
    mutating func swapSlotExercise(routineID: UUID, slotID: UUID, to exerciseID: UUID, everyDay: Bool = false) throws {
        guard let r = routines.firstIndex(where: { $0.id == routineID }), let s = routines[r].slots.firstIndex(where: { $0.id == slotID }),
              let source = variant(routines[r].slots[s].variantID), let exercise = exercise(exerciseID) else { throw TrainingError.invalid("Exercise unavailable.") }
        guard source.exerciseID != exerciseID else { return }
        let others = everyDay ? otherDays(training: source.exerciseID, as: routineID).flatMap { day in day.slots.filter { variant($0.variantID)?.exerciseID == source.exerciseID }.map { (day.id, $0.id) } } : []
        let suggested = swapMax(from: source, to: exercise)
        let replacement = substitutionVariant(from: source, to: exercise)
        let isNew = variant(replacement.id) == nil
        if isNew { variants.append(replacement) }
        // One swapped in for a workout before does the week in progress, and not that workout's.
        else if cycleTable(for: source.id) != nil, cycleTable(for: replacement.id) == nil, self.exercise(source.exerciseID)?.mode == exercise.mode,
                let v = variants.firstIndex(where: { $0.id == replacement.id }) {
            variants[v].writeWeek(source.weekSets.swappedIn(mode: exercise.mode, on: replacement.id))
            if cycle(for: source.id)?.hasPercentages == true, let owner = cycleOwner(of: source.id), let max = percentCycle(of: exercise.id, in: owner)?.max, max > 0 { variants[v].workingWeight = max }
        }
        routines[r].slots[s].variantID = replacement.id
        // One trained here before with no max yet takes one now.
        if !isNew, let suggested, (cycle(for: replacement.id)?.max ?? replacement.workingWeight) == 0 { try setTrainingMax(suggested, for: replacement.id) }
        for (day, slot) in others { try swapSlotExercise(routineID: day, slotID: slot, to: exerciseID) }
    }

    /// The other days of a day's program that train an exercise.
    func otherDays(training exerciseID: UUID, as routineID: UUID) -> [Routine] {
        (programForDay(routineID)?.dayIDs ?? []).filter { $0 != routineID }.compactMap(routine).filter { day in day.slots.contains { variant($0.variantID)?.exerciseID == exerciseID } }
    }

    /// One value per session for a metric, from the sets logged as the lift's type now (`measuredMode`). `repCap`
    /// is the most reps an estimated 1RM is drawn from.
    /// The body weight ratio divides by the weigh-in in effect at the workout, or the first weigh-in for a workout
    /// logged before any; with no weigh-ins it has no points.
    func points(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, since: Date = .distantPast, repCap: Int = 12) -> [ProgressPoint] {
        let firstWeighIn = bodyWeights.min { $0.date < $1.date }?.kilograms, mode = measuredMode(of: exerciseID), counting = counting
        return sessions.filter { $0.startedAt >= since }.sorted { $0.startedAt < $1.startedAt }.compactMap { session in
            let sets = metricSets(session, exerciseID: exerciseID, variantID: variantID, mode: mode, firstWeighIn: firstWeighIn, counting: counting)
            let values = sets.compactMap { $0.value(metric, repCap: repCap) }
            guard !values.isEmpty else { return nil }
            let value: Double
            switch metric {
            case .volume, .reps, .duration, .distance: value = values.reduce(0, +)
            case .rpe: value = values.reduce(0, +) / Double(values.count)
            // Seconds per kilometer over the sets with a pace, rather than the average of their paces.
            case .pace:
                let timed = sets.filter { $0.value(.pace) != nil }
                let seconds = timed.reduce(0) { $0 + ($1.set.seconds ?? 0) }, meters = timed.reduce(0) { $0 + ($1.set.meters ?? 0) }
                guard let pace = CardioEffort.pace(seconds: seconds, meters: meters) else { return nil }
                value = pace
            default: value = values.max()!
            }
            return ProgressPoint(id: session.id, date: session.startedAt, value: value)
        }
    }

    /// The metrics `points` has a point for, found in one pass over the sets rather than by building each
    /// metric's points.
    func loggedMetrics(exerciseID: UUID, variantID: UUID? = nil) -> Set<Metric> {
        let firstWeighIn = bodyWeights.min { $0.date < $1.date }?.kilograms, mode = measuredMode(of: exerciseID), counting = counting
        var found: Set<Metric> = []
        for session in sessions {
            for set in metricSets(session, exerciseID: exerciseID, variantID: variantID, mode: mode, firstWeighIn: firstWeighIn, counting: counting) {
                for metric in Metric.allCases where !found.contains(metric) && set.value(metric) != nil { found.insert(metric) }
            }
        }
        return found
    }

    /// A completed set that counts toward volume or records, as `points` and `loggedMetrics` read it.
    private struct MetricSet {
        let set: LoggedSet
        /// What the set moved: `SessionExercise.load(of:bodyWeight:)`.
        let load: Double?
        /// The type the set was logged as.
        let mode: ExerciseMode
        /// The weigh-in a body weight ratio divides by.
        let bodyWeight: Double?
        /// Whether it adds to the metrics that add up (`SetCounting.volume`) and is drawn in the ones of best sets
        /// (`SetCounting.records`).
        let volume: Bool, records: Bool

        /// The set's value in a metric, or nil when the metric leaves the set out.
        func value(_ metric: Metric, repCap: Int = 12) -> Double? {
            switch metric {
            case .volume, .reps, .duration, .distance, .pace: guard volume else { return nil }
            default: guard records else { return nil }
            }
            // Drop and MYO mini-sets are done fatigued, so estimates and most reps leave them out.
            let fatigued = set.plan.kind.isFatigued
            switch metric {
            // A top weight needs a rep, as records do, or a time or distance, as a carry or hold logs it: a missed
            // attempt or a set checked without a count is not one. A bodyweight lift's is the weight added or
            // assisted; any other lift's is its load, which leaves out a negative weight.
            case .weight:
                guard set.reps.map({ $0 >= 1 }) ?? ((set.seconds ?? 0) > 0 || (set.meters ?? 0) > 0) else { return nil }
                return mode == .bodyweight ? set.weight : load
            case .volume: return load.flatMap { load in set.repCount.map { load * $0 } }
            case .estimatedMax:
                guard !fatigued, let load, let reps = set.repCount else { return nil }
                return estimatedMax(load: load, reps: reps, cap: repCap)
            case .bodyWeightRatio:
                guard let bodyWeight, bodyWeight > 0 else { return nil }
                return value(.estimatedMax, repCap: repCap).map { $0 / bodyWeight }
            case .topReps: return fatigued ? nil : set.repCount
            case .reps: return set.repCount
            // A zero time or distance is none, as the cardio efforts read it.
            case .duration: return set.seconds.flatMap { $0 > 0 ? $0 / 60 : nil }
            case .distance: return set.meters.flatMap { $0 > 0 ? $0 / 1000 : nil }
            case .pace: return CardioEffort.pace(seconds: set.seconds ?? 0, meters: set.meters ?? 0)
            case .rpe: return set.rpe
            }
        }
    }

    /// An exercise's completed sets that count toward volume or records in one workout, or those of one plan, logged
    /// as `mode`.
    private func metricSets(_ session: Session, exerciseID: UUID, variantID: UUID?, mode: ExerciseMode?, firstWeighIn: Double?, counting: SetCounting) -> [MetricSet] {
        session.exercises.filter { $0.logs(exerciseID, variantID: variantID, as: mode) }.flatMap { item in
            item.sets.filter { $0.completedAt != nil }.compactMap { set in
                let volume = counting.volume(set.plan), records = counting.records(set.plan)
                guard volume || records else { return nil }
                return MetricSet(set: set, load: item.load(of: set, bodyWeight: session.bodyWeight), mode: item.mode, bodyWeight: session.bodyWeight ?? firstWeighIn,
                                 volume: volume, records: records)
            }
        }
    }

    /// A set about to be logged: its values are in range and something was entered or targeted.
    static func validateLoggedSet(_ set: LoggedSet) throws {
        try validateSetValues(set)
        guard set.reps != nil || set.seconds != nil || set.meters != nil || set.rpe != nil || set.weight != nil || set.plan.reps != nil || set.plan.amrap || set.plan.rpe != nil else { throw TrainingError.invalid("Enter reps, time, distance, weight, or RPE.") }
    }

    /// Range checks for any stored set. A pending set may be empty: a day can plan a set whose values are
    /// filled in only when it is done, so emptiness is checked when a set is logged, not when it is stored.
    static func validateSetValues(_ set: LoggedSet) throws {
        if set.completedAt?.isTrainingDate == false { throw TrainingError.invalid("Invalid set date.") }
        if let weight = set.weight, !weight.isFinite || abs(weight) > 10_000_000 { throw TrainingError.invalid("Enter a valid weight.") }
        for value in [set.seconds, set.meters].compactMap({ $0 }) {
            guard value.isFinite && value >= 0 && value <= 10_000_000 else { throw TrainingError.invalid("Enter a valid nonnegative value.") }
        }
        if let reps = set.repCount, !(0...10000).contains(reps) { throw TrainingError.invalid("Reps must be between 0 and 10,000.") }
        if let rpe = set.rpe, !rpe.isFinite || !(0...10).contains(rpe) { throw TrainingError.invalid("RPE must be between 0 and 10.") }
    }

    /// The store already validated the previous snapshot. Editing a live set cannot invalidate
    /// unchanged history when its exercise references and the active workout ID are unchanged too.
    /// Loading, saving and syncing always validate the complete library.
    func validateEdit(from previous: TrainingData) throws {
        var candidate = self
        if activeSession?.id == previous.activeSession?.id,
           sessions == previous.sessions, variants == previous.variants, exercises == previous.exercises {
            candidate.sessions = []
        }
        _ = try candidate.validated()
    }

    /// The rules every stored library meets, whether it comes from an edit, a load, an import, or a sync merge:
    /// ids are unique, references resolve, and values are in range. Uniqueness of names and tracks (one custom set
    /// type per name, one substitute track per planned exercise, one exercise per imported source) is kept by the
    /// edits that create them (`saveSetType`, `substitutionVariant`, `importHistory`), not here, so two devices
    /// that each made a valid edit can always merge; `settleConcurrentEdits` tidies what it can after a merge.
    func validated() throws -> TrainingData {
        guard schemaVersion == 1 else { throw TrainingError.invalid("This backup uses an unsupported version.") }
        guard restDeadline?.isTrainingDate != false else { throw TrainingError.invalid("Invalid rest timer.") }
        func unique<T: Identifiable>(_ values: [T]) -> Bool where T.ID == UUID { Set(values.map(\.id)).count == values.count }
        guard unique(exercises), unique(variants), unique(routines), unique(sessions), sessions.count <= 100_000 else { throw TrainingError.invalid("The backup contains duplicate or excessive records.") }
        // Looked up once, so checking every workout stays linear in the size of the library.
        let exerciseIDs = Set(exercises.map(\.id)), routineIDs = Set(routines.map(\.id)), programIDs = Set(programs.map(\.id))
        let variantByID = Dictionary(variants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard historyImports.count <= 100_000, Set(historyImports.map(\.sourceVariantID)).count == historyImports.count,
              historyImports.allSatisfy({ link in exerciseIDs.contains(link.exerciseID) && variantByID[link.variantID]?.exerciseID == link.exerciseID }) else { throw TrainingError.invalid("The backup contains invalid history import references.") }
        guard variants.allSatisfy({ value in value.substitutionSourceID.map { origin in variantByID[origin].map { $0.substitutionSourceID == nil } ?? false } ?? true }) else { throw TrainingError.invalid("The backup contains invalid substitution references.") }
        let ownedDays = programs.flatMap(\.dayIDs)
        guard unique(programs), Set(ownedDays).count == ownedDays.count,
              programs.allSatisfy({ p in !p.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && p.name.count <= 200 && p.dayIDs.allSatisfy { routineIDs.contains($0) } && (p.dayIDs.isEmpty ? p.nextDayIndex == 0 : p.dayIDs.indices.contains(p.nextDayIndex)) }),
              activeProgramID.map({ programIDs.contains($0) }) ?? true else { throw TrainingError.invalid("The backup contains invalid programs or days.") }
        func number(_ n: Double, max: Double = 10_000_000) -> Bool { n.isFinite && n >= 0 && n <= max }
        func group(_ key: String?, rest: Int?, transition: Int?) -> Bool { (key?.count ?? 0) <= 200 && (rest.map { (0...86400).contains($0) } ?? true) && (transition.map { (0...86400).contains($0) } ?? true) }
        guard exercises.allSatisfy({ $0.muscle.count <= 200 && ($0.secondaryMuscles ?? []).count <= 50 && ($0.secondaryMuscles ?? []).allSatisfy { $0.count <= 200 } }),
              routines.flatMap(\.slots).allSatisfy({ group($0.group, rest: $0.groupRestSeconds, transition: $0.transitionSeconds) }) else { throw TrainingError.invalid("Invalid muscle groups or linked exercise settings.") }
        guard unique(customSetTypes), customSetTypes.count <= 100, customSetTypes.allSatisfy(\.isValid),
              (settings.quickAdd ?? []).count <= 4, (settings.quickAdd ?? []).allSatisfy({ ["drop", "myo", "warmup", "failure", "working", "myoActivation", "myoMini"].contains($0) || ($0.hasPrefix("type:") && UUID(uuidString: String($0.dropFirst(5))) != nil) }) else { throw TrainingError.invalid("Invalid set types.") }
        guard unique(bodyWeights), bodyWeights.count <= 100_000, bodyWeights.allSatisfy(\.isValid), settings.bodyWeightGoal?.isValid ?? true, (healthCopiesToDelete ?? []).count <= 100_000,
              cycles.count <= 10_000, unique(cycles), cycles.allSatisfy(\.isValid),
              unique(weekPresets), weekPresets.allSatisfy(\.isValid),
              unique(gyms), gyms.count <= 1000, gyms.allSatisfy(\.isValid), unique(gymWeights), gymWeights.allSatisfy(\.isValid), settings.techniques?.isValid ?? true, exercises.allSatisfy({ $0.techniques?.isValid ?? true }),
              settings.restStep.map({ (1...600).contains($0) }) ?? true, settings.muscleTargetsAreValid, settings.areaTargetsAreValid, settings.volumeTargetsAreValid, settings.muscleAreasAreValid,
              [settings.warmupRest, settings.failRest].allSatisfy({ $0.map { (0...86400).contains($0) } ?? true }),
              variants.allSatisfy({ [$0.warmupRestSeconds, $0.failRestSeconds].allSatisfy { $0.map { (0...86400).contains($0) } ?? true } }) else { throw TrainingError.invalid("Invalid body weight or workout settings.") }
        // The warm-ups applied last are rows the Warm-ups sheet checked before applying them, of any set type, so only
        // their values are checked.
        guard unique(warmupPresets), warmupPresets.count <= 10000, warmupPresets.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 200 && (1...1000).contains($0.sets.count) && unique($0.sets) && $0.sets.allSatisfy { $0.kind == .warmup && $0.isValid } }),
              settings.lastWarmups?.sets.allSatisfy(\.isValid) ?? true else { throw TrainingError.invalid("Invalid warm-up preset.") }
        guard exercises.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.name.count <= 200 && ($0.bar.map { number($0, max: 500) } ?? true) && ($0.goal?.isValid ?? true) }),
              variants.allSatisfy({ v in exerciseIDs.contains(v.exerciseID) && !v.label.isEmpty && v.label.count <= 200 && number(v.workingWeight) && number(v.rounding) && (0...86400).contains(v.restSeconds) && (0...1000).contains(v.sets.count) && unique(v.sets) && v.sets.allSatisfy(\.isValid) && number(v.progression.increment) && number(v.progression.deloadPercent, max: 100) && (0...100).contains(v.progression.deloadAfter) && (0...1000).contains(v.progression.failures) }),
              routines.allSatisfy({ r in !r.name.isEmpty && r.name.count <= 200 && unique(r.slots) && r.slots.allSatisfy { variantByID[$0.variantID] != nil } }),
              number(settings.barWeight), (settings.platesLB + settings.platesKG).allSatisfy({ number($0) && $0 > 0 }), ["system", "light", "dark"].contains(settings.theme), settings.colors?.isValid ?? true else { throw TrainingError.invalid("The backup contains invalid exercises or prescriptions.") }
        // A pause is stored as its start and duration, so its end is recomputed on decode and can land a fraction of
        // a microsecond past the moment it was closed at, such as the finish of a workout finished while paused.
        let slack: TimeInterval = 0.001
        for session in sessions + [activeSession].compactMap({ $0 }) {
            guard session.startedAt.isTrainingDate, session.endedAt?.isTrainingDate != false,
                  session.interruptedRest?.deadline.isTrainingDate != false, session.interruptedRest?.startedAt?.isTrainingDate != false,
                  session.pausedAt?.isTrainingDate != false, session.lastActivityAt?.isTrainingDate != false else {
                throw TrainingError.invalid("Invalid workout date.")
            }
            let pauses = session.pauses ?? []
            var previousEnd = session.startedAt
            guard pauses.count <= 1000 else { throw TrainingError.invalid("Too many workout pauses.") }
            for pause in pauses {
                guard pause.start.isTrainingDate, pause.end.isTrainingDate,
                      pause.start >= previousEnd.addingTimeInterval(-slack), pause.duration.isFinite, pause.duration >= 0,
                      (session.endedAt ?? session.pausedAt).map({ pause.end <= $0.addingTimeInterval(slack) }) ?? true else {
                    throw TrainingError.invalid("Invalid workout pauses.")
                }
                previousEnd = pause.end
            }
            guard session.pausedAt.map({ $0 >= previousEnd.addingTimeInterval(-slack) && session.endedAt == nil }) ?? true,
                  (session.programName?.count ?? 0) <= 200, unique(session.exercises),
                  session.endedAt.map({ $0 >= session.startedAt }) ?? true, session.health?.isValid ?? true,
                  session.bodyWeight.map({ $0.isFinite && (1...1000).contains($0) }) ?? true else {
                throw TrainingError.invalid("Invalid session records.")
            }
            for item in session.exercises {
                guard item.timerStartedAt?.isTrainingDate != false, item.timerOrigin?.isTrainingDate != false else {
                    throw TrainingError.invalid("Invalid exercise timer.")
                }
                guard [item.warmupRestSeconds, item.failRestSeconds].allSatisfy({ $0.map { (0...86400).contains($0) } ?? true }) else {
                    throw TrainingError.invalid("Invalid exercise rest time.")
                }
                // A miss stores a count to restore on uncheck. Never expand an unbounded count from a backup.
                if let missing = item.removedMiniSets {
                    var available = SessionExercise.maxRestoredMiniSets
                    for count in missing.values {
                        guard (0...available).contains(count) else { throw TrainingError.invalid("Invalid MYO cluster size.") }
                        available -= count
                    }
                }
                if let clusters = item.endedClusters {
                    var ids = Set(item.sets.map(\.id))
                    for (key, cluster) in clusters {
                        guard item.removedMiniSets?[key] == cluster.following.count,
                              cluster.restSeconds.map({ (0...86400).contains($0) }) ?? true else {
                            throw TrainingError.invalid("Invalid MYO cluster.")
                        }
                        for set in cluster.following {
                            guard ids.insert(set.id).inserted, set.completedAt == nil, set.plan.kind == .myoMini, set.plan.isValid else {
                                throw TrainingError.invalid("Invalid MYO mini-set.")
                            }
                            try Self.validateSetValues(set)
                        }
                    }
                }
                guard group(item.group, rest: item.groupRestSeconds, transition: item.transitionSeconds), (item.muscle?.count ?? 0) <= 200, (item.secondaryMuscles ?? []).count <= 50, (item.secondaryMuscles ?? []).allSatisfy({ $0.count <= 200 }) else { throw TrainingError.invalid("Invalid workout muscle or group settings.") }
                guard variantByID[item.variantID]?.exerciseID == item.exerciseID, exerciseIDs.contains(item.exerciseID), unique(item.sets), (0...86400).contains(item.restSeconds), number(item.timerElapsed), item.workingWeight.map({ number($0) }) ?? true, item.roundingIncrement.map({ number($0) }) ?? true, item.sets.allSatisfy({ $0.plan.isValid }) else { throw TrainingError.invalid("A session references a missing exercise or variant.") }
                for set in item.sets { try set.completedAt == nil ? Self.validateSetValues(set) : Self.validateLoggedSet(set) }
            }
        }
        guard sessions.allSatisfy({ $0.endedAt != nil }), activeSession?.endedAt == nil,
              activeSession.map({ active in !sessions.contains { $0.id == active.id } }) ?? true else { throw TrainingError.invalid("Invalid active workout.") }
        return self
    }
}

extension SessionExercise {
    static let maxRestoredMiniSets = 1000

    mutating func rememberCluster(_ cluster: EndedCluster, after id: UUID) {
        if endedClusters == nil { endedClusters = [:] }
        if removedMiniSets == nil { removedMiniSets = [:] }
        endedClusters?[id.uuidString] = cluster
        removedMiniSets?[id.uuidString] = cluster.following.count
    }

    mutating func forgetCluster(after id: UUID) {
        endedClusters?[id.uuidString] = nil
        if endedClusters?.isEmpty == true { endedClusters = nil }
        removedMiniSets?[id.uuidString] = nil
        if removedMiniSets?.isEmpty == true { removedMiniSets = nil }
    }

    /// A mistyped miss must not replace later entries with copies of the missed set.
    mutating func restoreMiniSets(removedBy setID: UUID) {
        let key = setID.uuidString
        guard let missing = removedMiniSets?[key] else { return }
        defer { forgetCluster(after: setID) }
        guard let s = sets.firstIndex(where: { $0.id == setID && $0.plan.kind == .myoMini }) else { return }
        if let cluster = endedClusters?[key] {
            sets[s].plan.restSeconds = cluster.restSeconds
            sets.insert(contentsOf: cluster.following, at: s + 1)
            return
        }
        // Workouts started on an earlier build only recorded how many mini-sets to recreate.
        guard (1...Self.maxRestoredMiniSets).contains(missing),
              let start = sets.prefix(s).lastIndex(where: { $0.plan.kind != .myoMini }), sets[start].plan.kind == .myoActivation else { return }
        let rest = sets[start].plan.restSeconds
        sets[s].plan.restSeconds = rest
        let added = (0..<missing).map { index -> LoggedSet in
            var set = sets[s]
            set.id = UUID(); set.plan.id = UUID(); set.completedAt = nil; set.skipped = nil; set.reps = set.plan.initialReps
            set.rpe = nil; set.repSource = nil; set.weightIsEdited = false; set.sourceFields = nil
            set.plan.restSeconds = index == missing - 1 ? nil : rest
            return set
        }
        sets.insert(contentsOf: added, at: s + 1)
    }

    /// The sets as planned: a cluster a missed mini-set ended today has the mini-sets the miss took out.
    var setsAsPlanned: [LoggedSet] {
        var planned = self
        for key in removedMiniSets?.keys.sorted() ?? [] { if let id = UUID(uuidString: key) { planned.restoreMiniSets(removedBy: id) } }
        return planned.sets
    }
}

extension [SetPlan] {
    /// These sets for another exercise in place of the one they are of, without its weights. Each has the id its set
    /// always has on that exercise's plan, which tells it from one added there.
    func swappedIn(mode: ExerciseMode, on plan: UUID) -> [SetPlan] {
        map { set in
            var copy = set; copy.id = ExternalHistoryCSV.stableID("swap|\(plan)|\(set.id)"); copy.fixedWeight = 0; copy.clearWeightEntry()
            if mode == .bodyweight { copy.load = .none }
            return copy
        }
    }
}
