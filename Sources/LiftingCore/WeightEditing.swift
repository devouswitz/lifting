import Foundation

extension SetPlan {
    /// A drop, or a custom lighter set that counts as work. Like any percentage it is of the nearest
    /// working set before it, not of a percentage or fixed back-off. A run of them is one chain,
    /// 80% then 64% of that working set, and a weight entered on one leads the rest of its chain.
    public var isReduction: Bool { load == .percent && kind != .warmup && (kind == .drop || reducesPrevious == true) }
}

public extension Variant {
    /// Warm-ups use the first working set; later working sets inherit the nearest entry.
    var referenceWeight: Double { referenceWeight(plates: nil) }

    func referenceWeight(plates: PlateSet?) -> Double {
        sets.first(where: { $0.kind != .warmup && $0.load != .none })?
            .resolvedWeight(working: workingWeight, increment: rounding, plates: plates) ?? workingWeight
    }

    /// The first working set's weight, which progression judges against, adds to and deloads from. A percentage or
    /// fixed set ahead of it leads `referenceWeight` but is not the working weight.
    var workingSetWeight: Double {
        sets.first(where: { $0.kind != .warmup && $0.load == .working })?.weightOverride ?? workingWeight
    }

    var resolvedWeights: [Double?] { resolvedWeights(plates: nil) }

    /// Each set's load. `plates` rounds percentages for a lift loaded on a bar, as the workout does.
    func resolvedWeights(plates: PlateSet?) -> [Double?] {
        let firstWeight = referenceWeight(plates: plates)
        var inherited = workingWeight
        return sets.map { plan in
            if plan.kind == .warmup {
                return plan.resolvedWeight(working: firstWeight, increment: rounding, plates: plates)
            }
            let weight = plan.resolvedWeight(working: inherited, increment: rounding, plates: plates)
            if plan.load == .working, let weight { inherited = weight }
            return weight
        }
    }

    /// The value a working set follows when its own entry is cleared.
    func inheritedWeight(for plan: SetPlan, plates: PlateSet? = nil) -> Double {
        guard plan.kind != .warmup, let index = sets.firstIndex(where: { $0.id == plan.id }) else {
            return referenceWeight(plates: plates)
        }
        return sets.prefix(index).last { $0.kind != .warmup && $0.load == .working && $0.weightOverride != nil }?.weightOverride ?? workingWeight
    }

    /// Resolve the draft itself so the preview changes as its percentage is edited.
    func weight(for plan: SetPlan, plates: PlateSet? = nil) -> Double? {
        plan.resolvedWeight(working: inheritedWeight(for: plan, plates: plates), increment: rounding, plates: plates)
    }

    /// Moves the plan to the weights a finished workout lifted, set by set, matched by plan, so the next workout
    /// starts as the Previous column reads. The working weight moves to the first working set done when that set
    /// follows the working weight (its plan's first working set, or a set after skipped ones that all follow it),
    /// and sets entered at the old working weight move with it, as progression moves them; a back-off with its own
    /// weight done after a skipped top set is not taken for the working weight. Then each working set done takes
    /// its own weight only where it differs from the set before it, so a weight typed on the first set still flows
    /// down next time, and a set not done keeps what it had. Fixed loads take the weight lifted, and a bodyweight
    /// set its added or assisted load (`takeFixedLoadsLifted`). Percentages follow the working weight.
    mutating func takeWeightsLifted(in item: SessionExercise) {
        if item.mode == .bodyweight {
            takeBodyweightLoads(in: item)
            return
        }
        var lifted: [UUID: Double?] = [:]
        for set in item.sets where set.completedAt != nil && set.plan.kind != .warmup { lifted[set.plan.id] = set.weight }
        guard !lifted.isEmpty else { return }
        let old = referenceWeight
        let working = sets.indices.filter { sets[$0].kind != .warmup && sets[$0].load == .working }
        // The working weight is the first loaded set's only when that set is a working set, not a percentage or fixed.
        let led = sets.first(where: { $0.kind != .warmup && $0.load != .none })?.load == .working
        let lead = led ? working.first : nil
        func follows(_ index: Int) -> Bool { sets[index].weightOverride.map { sameWeight($0, old) } ?? true }
        if led, let first = working.first(where: { (lifted[sets[$0].id] ?? nil).map { $0 > 0 } == true }),
           first == working.first || working.prefix(while: { $0 != first }).allSatisfy(follows) && follows(first),
           let weight = lifted[sets[first].id] ?? nil, !sameWeight(weight, old) {
            progressWeight(to: weight)
        }
        var inherited = workingWeight
        for index in working {
            guard let weight = lifted[sets[index].id] ?? nil, weight > 0 else {
                // Not done today: it keeps what it had, and the sets after it inherit from it as before.
                inherited = sets[index].weightOverride ?? inherited
                continue
            }
            if let own = sets[index].weightOverride, sameWeight(own, weight) {
                // Already held at the weight lifted.
            } else if index == lead, sets[index].weightOverride == nil, sameWeight(weight, workingWeight) {
                // Follows the working weight, which is the weight lifted.
            } else {
                sets[index].weightOverride = sameWeight(weight, inherited) && index != lead ? nil : weight
                if index == lead { workingWeight = weight }
            }
            inherited = weight
        }
        takeFixedLoadsLifted(in: item)
    }

    /// Moves fixed loads to the weight lifted, and a bodyweight set to its added or assisted load. Progression does
    /// not judge them, so a plan that progressed or deloaded takes these too, as the back-offs were done.
    mutating func takeFixedLoadsLifted(in item: SessionExercise) {
        if item.mode == .bodyweight {
            takeBodyweightLoads(in: item, onlyFixed: true)
            return
        }
        var lifted: [UUID: Double?] = [:]
        for set in item.sets where set.completedAt != nil && set.plan.kind != .warmup { lifted[set.plan.id] = set.weight }
        for index in sets.indices where sets[index].kind != .warmup {
            guard let done = lifted[sets[index].id] else { continue }
            if sets[index].load == .fixed, let weight = done, weight > 0, !sameWeight(weight, sets[index].fixedWeight) {
                sets[index].fixedWeight = weight
            }
        }
    }

    /// Save to Plan takes every entry. Finishing takes only completed work,
    /// leaving any working loads just moved by progression alone.
    fileprivate mutating func takeBodyweightLoads(in item: SessionExercise, includePending: Bool = false, onlyFixed: Bool = false) {
        let entries = Dictionary(item.sets.map { ($0.plan.id, $0) }, uniquingKeysWith: { _, last in last })
        var inherited = workingWeight
        for i in sets.indices {
            defer { if sets[i].kind != .warmup, sets[i].load == .working, let own = sets[i].weightOverride { inherited = own } }
            guard let set = entries[sets[i].id], sets[i].load != .percent,
                  includePending || (set.completedAt != nil && sets[i].kind != .warmup) else { continue }
            let entered = set.weightIsEdited == true
            if sets[i].load == .working {
                guard !onlyFixed else { continue }
                sets[i].clearWeightEntry()
                if let weight = set.weight {
                    if entered || weight != inherited {
                        // The preceding added weight can be fixed. An override
                        // that carries it across the change of rule still follows.
                        sets[i].weightOverride = weight
                        if !entered { sets[i].bodyweightEntry = false }
                    }
                    continue
                }
                if !entered, inherited == 0 { continue }
                // Clearing a working entry means bodyweight alone, even if
                // the preceding set still has assistance.
            }
            let weight = set.weight ?? 0
            sets[i].load = weight == 0 ? .none : .fixed
            sets[i].fixedWeight = weight
            sets[i].weightOverride = nil
            sets[i].bodyweightEntry = entered ? true : nil
        }
    }

    mutating func setWeight(_ weight: Double, for setID: UUID, mode: ExerciseMode = .strength) {
        guard let index = sets.firstIndex(where: { $0.id == setID }) else { return }
        if sets[index].load == .working {
            sets[index].weightOverride = weight
            sets[index].bodyweightEntry = nil
            // Assistance on a bodyweight lift is below zero and stays on its set; the working weight never is.
            if weight >= 0, index == sets.firstIndex(where: { $0.kind != .warmup && $0.load == .working }) {
                workingWeight = weight
            }
        } else {
            fixWeight(weight, at: index)
            if mode == .bodyweight { sets[index].bodyweightEntry = true }
        }
    }

    /// Entering a weight in place of a percentage fixes that set. The rest of its drop chain keeps the loads
    /// that weight leads to, still as percentages of the working set: on a 100 working set, 50 entered on an
    /// 80% drop turns the 64% and 51.2% drops after it into 40% and 32%.
    fileprivate mutating func fixWeight(_ weight: Double, at index: Int) {
        let entry = sets[index]
        let planned = entry.isReduction ? inheritedWeight(for: entry) * entry.percent / 100 : 0
        sets[index].load = .fixed
        sets[index].fixedWeight = weight
        sets[index].clearWeightEntry()
        guard planned > 0, weight >= 0 else { return }
        var previous = entry.percent
        for next in sets.indices.dropFirst(index + 1) {
            guard sets[next].isReduction, sets[next].percent <= previous else { break }
            previous = sets[next].percent
            sets[next].percent = Swift.min(previous * weight / planned, 1000)
        }
    }

    /// The working weight follows the first working set's own entry, as an edit in the day editor saves it.
    /// Assistance on a bodyweight lift is below zero and stays on its set; the working weight never is.
    mutating func followFirstWorkingSet() {
        guard let weight = sets.first(where: { $0.kind != .warmup && $0.load == .working })?.weightOverride, weight >= 0 else { return }
        workingWeight = weight
    }

    /// Progression changes matching anchors as well as the legacy base. A typed weight matches when it is the
    /// same load, as `finish` judges it, even if it differs from the progressed one in the last bit. `shiftingHeld`,
    /// for a progression or deload, moves the working sets held at weights of their own by as much, so a ramp or a
    /// back-off keeps its spacing; one the move would take to nothing keeps its weight.
    mutating func progressWeight(to weight: Double, shiftingHeld: Bool = false) {
        let previous = workingSetWeight
        for index in sets.indices where sets[index].load == .working {
            guard let own = sets[index].weightOverride else { continue }
            if sameWeight(own, previous) {
                sets[index].weightOverride = weight
            } else if shiftingHeld, sets[index].kind != .warmup, own + weight - previous > 0 {
                sets[index].weightOverride = own + weight - previous
            }
        }
        workingWeight = weight
    }
}

extension SessionExercise {
    /// Whether the plan's weights are not the ones the workout started with.
    func isPlanChanged(in plan: Variant) -> Bool {
        if let start = startingWeight, !sameWeight(start, plan.workingSetWeight) { return true }
        let now = Dictionary(plan.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return startingSets?.contains { set in set.kind != .warmup && now[set.id].map { !$0.hasSameLoad(as: set) } == true } == true
    }
    /// The sets whose weights the lifter typed, for a plan changed since the workout started. The first working set done
    /// reads as done at the weight `plan` has now, and the others as not done, which leaves theirs as the plan has them.
    func typedWeights(over plan: Variant) -> SessionExercise {
        let now = Dictionary(zip(plan.sets.map(\.id), plan.resolvedWeights), uniquingKeysWith: { first, _ in first })
        var item = self
        let lead = sets.firstIndex { $0.plan.kind != .warmup && $0.plan.load == .working && $0.completedAt != nil }
        for s in sets.indices where sets[s].plan.kind != .warmup {
            let own = sets[s].plan.load == .fixed ? sets[s].plan.fixedWeight : sets[s].plan.weightOverride
            if s == lead { item.sets[s].weight = now[sets[s].plan.id] ?? nil }
            else if sets[s].weightIsEdited != true || sets[s].weight.map({ weight in own.map { sameWeight(weight, $0) } ?? false }) == true { item.sets[s].completedAt = nil }
        }
        return item
    }
}

public extension SessionExercise {
    /// A typed drop is the starting point for its remaining reductions. For
    /// example, a 64% drop following an 80% drop uses 64/80 of the typed load.
    /// Use the unrounded ratio until the final plate calculation.
    internal func plannedWeight(for plan: SetPlan, at index: Int, fallback: Double, increment: Double, plates: PlateSet?) -> Double? {
        var rule = plan
        var base = loadBase(for: plan, at: index, fallback: fallback)
        if plan.isReduction {
            var percent = plan.percent
            for prior in sets.prefix(index).reversed() {
                guard prior.plan.isReduction, prior.plan.percent > 0, prior.plan.percent >= percent else { break }
                if prior.weightIsEdited == true || prior.completedAt != nil {
                    guard let weight = prior.weight else { return nil }
                    base = weight
                    rule.percent = plan.percent / prior.plan.percent * 100
                    break
                }
                percent = prior.plan.percent
            }
        }
        return rule.initialWeight(rule.resolvedWeight(working: base, increment: increment, plates: plates))
    }

    /// A bodyweight set can always return to bodyweight alone.
    func requiresWeight(_ set: LoggedSet) -> Bool { mode == .strength && set.plan.load != .none }

    /// A set still to do of a lift that uses weight, with no weight entered or worked out. Checking it asks for the
    /// weight first, so a weighted lift is never logged without one.
    func needsWeight(_ set: LoggedSet) -> Bool {
        requiresWeight(set) && set.isPending && set.weight == nil
    }

    /// Classify older saves before changing their base. Unequal entries stay independent.
    fileprivate mutating func resolveLegacyWeightEntries(fallback: Double, plates: PlateSet?) {
        let base = workingWeight ?? fallback
        for index in sets.indices where sets[index].weightIsEdited == nil {
            let expected = sets[index].plan.resolvedWeight(working: base, increment: roundingIncrement ?? 0, plates: plates)
            let actual = sets[index].weight
            sets[index].weightIsEdited = actual.flatMap { a in expected.map { abs(a - $0) > 0.00001 } } ?? (actual != expected)
        }
    }

    /// Working-weight sets, and bodyweight sets whose entry is the added or assisted load. A plan saves that
    /// load as a fixed weight, so a bodyweight set with a fixed load is an entry too.
    private func followsEntries(_ plan: SetPlan) -> Bool { plan.load == .working || isBodyweightEntry(plan) }
    private func isBodyweightEntry(_ plan: SetPlan) -> Bool { mode == .bodyweight && (plan.load == .none || plan.load == .fixed) }

    /// Undo can expose a chain of inherited weights that was blocked by a fill. Replay just
    /// the entries typed since the fill, using the same rules as entering them on the keypad.
    mutating func replayWeightEdits(in current: SessionExercise, since after: SessionExercise, fallback: Double, plates: PlateSet?) {
        let filled = Dictionary(after.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let edits = Set(current.sets.compactMap { set -> UUID? in
            guard set.weightIsEdited == true, let old = filled[set.id],
                  old.weightIsEdited != true || old.weight != set.weight else { return nil }
            return set.id
        })
        for index in sets.indices where edits.contains(sets[index].id) {
            setWeight(sets[index].weight, at: index, fallback: fallback, plates: plates)
        }
    }

    /// Enters a set's weight. Pending sets after it with no entry of their own follow it, whether this set is
    /// logged or not, up to the next entry or logged set; warm-ups follow the first working set.
    fileprivate mutating func setWeight(_ weight: Double?, at index: Int, fallback: Double, plates: PlateSet?, entered: Bool = true) {
        // A mistyped MYO count can hide the next rows before a weight is
        // corrected. Use the same inheritance and entry boundaries for them,
        // then keep them hidden until the count is corrected or unchecked.
        let hidden = endedClusters?[sets[index].id.uuidString]?.following ?? []
        if !hidden.isEmpty { sets.insert(contentsOf: hidden, at: index + 1) }
        defer {
            if !hidden.isEmpty {
                let range = (index + 1)..<(index + 1 + hidden.count)
                endedClusters?[sets[index].id.uuidString]?.following = Array(sets[range])
                sets.removeSubrange(range)
            }
        }
        resolveLegacyWeightEntries(fallback: fallback, plates: plates)
        sets[index].weight = weight
        sets[index].weightIsEdited = entered
        if followsEntries(sets[index].plan), sets[index].plan.kind != .warmup {
            for next in sets.indices.dropFirst(index + 1) {
                let set = sets[next]
                if set.plan.kind == .warmup { continue }
                // An explicit entry or completed working set starts its own chain.
                if followsEntries(set.plan) && (set.weightIsEdited == true || set.completedAt != nil) { break }
                guard set.completedAt == nil, set.weightIsEdited != true,
                      followsEntries(set.plan) || set.plan.load == .percent else { continue }
                if set.plan.load == .percent {
                    sets[next].weight = plannedWeight(for: set.plan, at: next, fallback: fallback, increment: roundingIncrement ?? 0, plates: plates)
                } else {
                    sets[next].weight = weight
                }
            }
        } else if sets[index].plan.isReduction {
            for next in sets.indices.dropFirst(index + 1) {
                let set = sets[next], prior = sets[next - 1].plan
                guard set.plan.isReduction, set.weightIsEdited != true, set.completedAt == nil else { break }
                if prior.isReduction && (prior.percent <= 0 || set.plan.percent > prior.percent) { break }
                sets[next].weight = plannedWeight(for: set.plan, at: next, fallback: fallback, increment: roundingIncrement ?? 0, plates: plates)
            }
        }
        workingWeight = workingLoad(fallback: fallback)
        for warmup in sets.indices where sets[warmup].plan.kind == .warmup && sets[warmup].completedAt == nil && sets[warmup].weightIsEdited != true {
            let plan = sets[warmup].plan
            sets[warmup].weight = plan.initialWeight(plan.resolvedWeight(working: workingWeight ?? fallback, increment: roundingIncrement ?? 0, plates: plates))
        }
    }

    /// Percentage loads still to do that nobody typed, worked out again after the rounding, plates, bar, or the sets
    /// before them changed: other sets from the working set before them, or from the plan's working weight
    /// (`fallback`) with none before, as the plan works them out, then warm-ups from the working load those give.
    mutating func resolvePendingPercentages(fallback: Double, plates: PlateSet?) {
        let pending = sets.indices.filter { sets[$0].completedAt == nil && sets[$0].plan.load == .percent && sets[$0].weightIsEdited != true }
        for index in pending.filter({ sets[$0].plan.kind != .warmup }) + pending.filter({ sets[$0].plan.kind == .warmup }) {
            let plan = sets[index].plan
            sets[index].weight = plannedWeight(for: plan, at: index, fallback: fallback, increment: roundingIncrement ?? 0, plates: plates)
        }
    }
}

public extension TrainingData {
    /// The unit every lift's weights are shown and typed in: the app's, chosen in Settings.
    func unit(for exerciseID: UUID) -> WeightUnit { settings.unit }

    /// Gives a lift that has its own unit (builds 27 and 28 had an lb | kg switch on the weight keypad) the app's
    /// unit again. Weights stay stored in kilograms as they are. Its plans round and progress by the app unit's
    /// steps again, and in the workout, percentage loads not yet logged or typed are worked out with that rounding.
    mutating func clearExerciseUnits() {
        for index in exercises.indices {
            guard let own = exercises[index].unit else { continue }
            exercises[index].unit = nil
            if own != settings.unit { carrySteps(from: own, to: settings.unit, exercises: [exercises[index].id]) }
        }
    }

    /// Changes the app's weight unit, the one every lift reads in. Weights stay stored in kilograms; plans round
    /// and progress by the new unit's steps (2.5 lb rounding becomes 2.5 kg, 5 lb steps 2.5 kg), and in the workout,
    /// percentage loads not yet logged or typed are worked out again with that rounding and the new unit's plates.
    mutating func setAppUnit(_ unit: WeightUnit) {
        let old = settings.unit
        guard unit != old else { return }
        settings.unit = unit
        carrySteps(from: old, to: unit, exercises: nil)
    }

    /// Carries plans' rounding and progression steps, and the workout's rounding, from one unit to another, for some
    /// exercises or all of them.
    private mutating func carrySteps(from old: WeightUnit, to unit: WeightUnit, exercises ids: Set<UUID>?) {
        updatePlans { plan in
            guard ids?.contains(plan.exerciseID) ?? true else { return }
            plan.rounding = old.step(plan.rounding, standard: \.defaultRounding, to: unit)
            plan.progression.increment = old.step(plan.progression.increment, standard: \.defaultIncrement, to: unit)
        }
        for c in cycles.indices where ids?.contains(cycles[c].exerciseID) ?? true { cycles[c].carrySteps(from: old, to: unit) }
        guard activeSession != nil else { return }
        let changed = activeSession!.exercises.indices.filter { ids?.contains(activeSession!.exercises[$0].exerciseID) ?? true }
        for e in changed {
            let item = activeSession!.exercises[e]
            activeSession!.exercises[e].roundingIncrement = item.roundingIncrement.map { old.step($0, standard: \.defaultRounding, to: unit) } ?? variant(item.variantID)?.rounding
        }
        for e in changed { reworkPercentages(e) }
    }

    /// Works out again the percentage loads still to do on the card at `e` (`resolvePendingPercentages`).
    internal mutating func reworkPercentages(_ e: Int) {
        let item = activeSession!.exercises[e]
        activeSession!.exercises[e].resolvePendingPercentages(fallback: variant(item.variantID)?.workingWeight ?? 0, plates: plateSet(for: item.exerciseID))
    }
}

public extension TrainingData {
    mutating func setLoggedWeight(_ weight: Double?, exerciseID: UUID, setID: UUID) throws {
        try updateWeight(weight, exerciseID: exerciseID, setID: setID, entered: true)
    }

    /// A recalculated suggestion contributes its original percentage to later drops.
    /// A weight the lifter entered supplies the actual load, even if it equals that suggestion.
    internal mutating func updateWeight(_ weight: Double?, exerciseID: UUID, setID: UUID, entered: Bool) throws {
        guard let exerciseIndex = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              weight.map({ $0.isFinite && abs($0) <= 100_000 && ($0 >= 0 || activeSession!.exercises[exerciseIndex].mode == .bodyweight) }) ?? true,
              let setIndex = activeSession?.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }),
              let variant = variant(activeSession!.exercises[exerciseIndex].variantID) else {
            throw TrainingError.invalid("Enter a valid weight.")
        }
        // A check can arrive from the Lock Screen while the keypad is open.
        // Recheck the live set before a Clear can propagate to later sets.
        if entered, weight == nil {
            let item = activeSession!.exercises[exerciseIndex], set = item.sets[setIndex]
            if set.completedAt != nil, item.requiresWeight(set) {
                throw TrainingError.invalid("Enter a weight or uncheck the set first.")
            }
        }
        activeSession!.exercises[exerciseIndex].roundingIncrement = activeSession!.exercises[exerciseIndex].roundingIncrement ?? variant.rounding
        activeSession!.exercises[exerciseIndex].setWeight(weight, at: setIndex, fallback: variant.workingWeight,
                                                         plates: plateSet(for: activeSession!.exercises[exerciseIndex].exerciseID), entered: entered)
    }

    /// Save to Plan for every exercise in the workout, in workout order, so an exercise added after another one
    /// lands after it in the day. A place swapped with sets done saves its current card last (`Session.saveOrder`),
    /// so the day takes the exercise it was last swapped to. All or nothing: one that cannot be saved leaves the plan
    /// as it was.
    mutating func saveSessionPlans() throws {
        guard let session = activeSession, !session.exercises.isEmpty else { throw TrainingError.invalid("Add an exercise first.") }
        var next = self
        for id in session.saveOrder { try next.saveSessionPlan(id) }
        self = next
    }

    /// Makes today's version of an exercise its saved prescription: its sets, types, targets, entered loads,
    /// and rest. Inherited weights stay inherited, so later edits to the first set still flow down.
    /// The day the workout came from takes the exercise too: one swapped in replaces the planned exercise in the
    /// day, as a swap for future sessions does, and one added today, or to the day for this workout alone, joins the
    /// day after the planned exercises before it. A planned exercise taken out of the workout and added again is already in the day: it takes its
    /// own place back rather than a second one.
    mutating func saveSessionPlan(_ exerciseID: UUID) throws {
        guard let position = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              let source = variant(activeSession!.exercises[position].variantID) else {
            throw TrainingError.invalid("Exercise unavailable.")
        }
        givePlanOfItsOwn(position, source: source)
        putInDay(position)
        let planID = activeSession!.exercises[position].variantID
        guard let index = variants.firstIndex(where: { $0.id == planID }) else {
            throw TrainingError.invalid("Exercise unavailable.")
        }
        writePlan(index, from: position, source: source)
        // A plan saved from the workout stays, whatever becomes of the workout.
        activeSession!.createdPlans?.removeAll { $0 == planID }
        activeSession!.dayChanges?.planWasSaved(planID)
    }

    /// A repeated lift shares a plan until saved. The original slot keeps it, or the first occurrence if the lift
    /// was added during the workout; the card at `position`, if another, takes a copy of `source`.
    private mutating func givePlanOfItsOwn(_ position: Int, source: Variant) {
        let item = activeSession!.exercises[position]
        let uses = activeSession!.exercises.filter { $0.variantID == item.variantID }
        guard let owner = uses.first(where: { $0.slotID != nil }) ?? uses.first, owner.id != item.id else { return }
        activeSession!.exercises[position].variantID = copyPlan(source, label: source.label)
    }

    /// Points the workout's day at the plan of the card at `position`: its slot takes the plan, or an exercise added
    /// today gets a slot (`addedSlot`).
    private mutating func putInDay(_ position: Int) {
        guard let routineID = activeSession!.routineID, let r = routines.firstIndex(where: { $0.id == routineID }) else { return }
        let item = activeSession!.exercises[position]
        if let slotID = item.slotID {
            if let s = routines[r].slots.firstIndex(where: { $0.id == slotID }) {
                routines[r].slots[s].variantID = item.variantID
            } else if let changed = activeSession!.dayChanges?.slots, let place = changed.firstIndex(where: { $0.id == slotID }) {
                // Added to the day for this workout alone: it joins the day after the exercises before it.
                let before = changed.prefix(place).compactMap { slot in routines[r].slots.firstIndex { $0.id == slot.id } }.last
                routines[r].slots.insert(RoutineSlot(id: slotID, variantID: item.variantID), at: before.map { $0 + 1 } ?? 0)
            }
            return
        }
        let slotID = addedSlot(position, routine: r)
        // The cards of the exercise's place (`Session.placeParts`) all take the slot, so they stay one place.
        for part in activeSession!.placeParts(of: position) { activeSession!.exercises[part].slotID = slotID }
    }

    /// The slot in the day `routines[r]` for the exercise added today at `position`: its own, when it is a planned
    /// exercise taken out and added again, else a new one after the planned exercises before its place.
    private mutating func addedSlot(_ position: Int, routine r: Int) -> UUID {
        let exercises = activeSession!.exercises, item = exercises[position]
        let held = Set(exercises.compactMap(\.slotID))
        if let own = routines[r].slots.first(where: { $0.variantID == item.variantID && !held.contains($0.id) }) {
            // Back in the workout, so History no longer lists it as left out.
            if let listed = activeSession!.removedExercises?.lastIndex(of: item.name) {
                activeSession!.removedExercises!.remove(at: listed)
                if activeSession!.removedExercises!.isEmpty { activeSession!.removedExercises = nil }
            }
            return own.id
        }
        // A place is where its first card is.
        let first = activeSession!.placeParts(of: position)[0]
        let before = exercises.prefix(first).compactMap(\.slotID).last.flatMap { id in routines[r].slots.firstIndex { $0.id == id } }
        let slot = RoutineSlot(variantID: item.variantID)
        routines[r].slots.insert(slot, at: before.map { $0 + 1 } ?? 0)
        return slot.id
    }

    /// Writes the sets, loads and rests of the card at `position` into the plan `variants[index]`.
    private mutating func writePlan(_ index: Int, from position: Int, source: Variant) {
        let item = activeSession!.exercises[position]
        let entries = planEntries(position, source: source)
        var today = item
        today.sets = entries.compactMap(\.logged)
        variants[index].sets = entries.map { entry in
            guard let set = entry.logged, item.mode != .bodyweight else { return entry.plan }
            var plan = set.plan
            switch plan.load {
            case .working: plan.weightOverride = set.weightIsEdited == true ? set.weight : nil
            case .fixed: plan.fixedWeight = set.weight ?? plan.fixedWeight
            case .none: break
            case .percent: break
            }
            return plan
        }
        if item.mode == .bodyweight { variants[index].takeBodyweightLoads(in: today, includePending: true) }
        // The working weight is a working set's. A percentage or fixed set ahead of them is not it, so a plan of
        // percentages keeps the weight they are worked out from, and a set kept as it was keeps its own.
        if item.mode == .bodyweight {
            variants[index].workingWeight = item.workingLoad(fallback: variants[index].workingWeight)
        } else if let lead = entries.first(where: { $0.plan.kind != .warmup && $0.plan.load == .working })?.logged?.weight {
            variants[index].workingWeight = lead
        }
        // Only an explicitly typed load replaces a percentage. A logged
        // suggestion still follows the working weight or training max.
        // A week's percentages stay percentages.
        if cycleTable(for: variants[index].id) == nil { for (offset, entry) in entries.enumerated() {
            guard let set = entry.logged, set.weightIsEdited == true, let weight = set.weight,
                  set.plan.load == .percent || (set.plan.load == .none && item.mode != .bodyweight) else { continue }
            variants[index].fixWeight(weight, at: offset)
        } }
        variants[index].restSeconds = item.restSeconds
        variants[index].warmupRestSeconds = item.warmupRestSeconds
        variants[index].failRestSeconds = item.failRestSeconds
        if let mode = exercise(item.exerciseID)?.mode, mode != item.mode { variants[index].adaptLoads(to: mode) }
    }

    /// The sets the card at `position` saves to its plan. An exercise swapped away and back is saved whole: its
    /// card's sets, and in place of each set done on a card of another plan, the plan's own set it stood in for, as
    /// it was (`standIns`), in the plan's order. The card's sets carry the ids of `source`, the plan before any copy.
    private func planEntries(_ position: Int, source: Variant) -> [(logged: LoggedSet?, plan: SetPlan)] {
        let item = activeSession!.exercises[position]
        let stoodIn = Set(activeSession!.standIns(inPlaceOf: position, for: item.variantID, plan: source.sets).values.map(\.id))
        let places = source.sets.placesByID
        return item.setsAsPlanned.map { ($0, $0.plan) }
            .inserting(source.sets.filter { stoodIn.contains($0.id) }.map { (nil, $0) }) { places[$0.plan.id] }
    }
}

public extension TrainingData {
    /// Rework only untouched percentage sets when the bar or plates they are loaded with change.
    mutating func refreshBars(since old: TrainingData) {
        guard activeSession != nil, exercises != old.exercises || settings.barWeight != old.settings.barWeight
            || settings.plates(in: settings.unit) != old.settings.plates(in: old.settings.unit) else { return }
        for e in activeSession!.exercises.indices {
            let liftID = activeSession!.exercises[e].exerciseID
            guard plateSet(for: liftID) != old.plateSet(for: liftID) else { continue }
            reworkPercentages(e)
        }
    }
}
