import Foundation

public extension Variant {
    /// Warm-ups use the first working set; later working sets inherit the nearest entry.
    var referenceWeight: Double {
        sets.first(where: { $0.kind != .warmup && $0.load != .none })?
            .resolvedWeight(working: workingWeight, increment: rounding) ?? workingWeight
    }

    /// The first working set's weight, which progression judges against, adds to and deloads from. A percentage or
    /// fixed set ahead of it leads `referenceWeight` but is not the working weight.
    var workingSetWeight: Double {
        sets.first(where: { $0.kind != .warmup && $0.load == .working })?.weightOverride ?? workingWeight
    }

    var resolvedWeights: [Double?] { resolvedWeights(plates: nil) }

    /// Each set's load. `plates` rounds percentages for a lift loaded on a bar, as the workout does.
    func resolvedWeights(plates: PlateSet?) -> [Double?] {
        let firstWeight = referenceWeight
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

    func weight(for plan: SetPlan) -> Double? {
        guard let index = sets.firstIndex(where: { $0.id == plan.id }) else {
            return plan.resolvedWeight(working: referenceWeight, increment: rounding)
        }
        return resolvedWeights[index]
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
        var lifted: [UUID: Double?] = [:]
        for set in item.sets where set.completedAt != nil && set.plan.kind != .warmup { lifted[set.plan.id] = set.weight }
        guard !lifted.isEmpty else { return }
        let old = referenceWeight
        if item.mode != .bodyweight {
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
        }
        takeFixedLoadsLifted(in: item)
    }

    /// Moves fixed loads to the weight lifted, and a bodyweight set to its added or assisted load. Progression does
    /// not judge them, so a plan that progressed or deloaded takes these too, as the back-offs were done.
    mutating func takeFixedLoadsLifted(in item: SessionExercise) {
        var lifted: [UUID: Double?] = [:]
        for set in item.sets where set.completedAt != nil && set.plan.kind != .warmup { lifted[set.plan.id] = set.weight }
        for index in sets.indices where sets[index].kind != .warmup {
            guard let done = lifted[sets[index].id] else { continue }
            switch (item.mode, sets[index].load) {
            case (.bodyweight, .fixed), (.bodyweight, .none):
                // Added weight, or assistance below zero; none is bodyweight only.
                if let added = done, added != 0 {
                    if sets[index].load != .fixed || !sameWeight(added, sets[index].fixedWeight) { sets[index].load = .fixed; sets[index].fixedWeight = added }
                } else if sets[index].load == .fixed { sets[index].load = .none; sets[index].fixedWeight = 0 }
            case (_, .fixed):
                if let weight = done, weight > 0, !sameWeight(weight, sets[index].fixedWeight) { sets[index].fixedWeight = weight }
            default:
                continue
            }
        }
    }

    mutating func setWeight(_ weight: Double, for setID: UUID) {
        guard let index = sets.firstIndex(where: { $0.id == setID }) else { return }
        if sets[index].load == .working {
            sets[index].weightOverride = weight
            // Assistance on a bodyweight lift is below zero and stays on its set; the working weight never is.
            if weight >= 0, index == sets.firstIndex(where: { $0.kind != .warmup && $0.load == .working }) {
                workingWeight = weight
            }
        } else {
            sets[index].load = .fixed
            sets[index].fixedWeight = weight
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

public extension SessionExercise {
    /// A set still to do of a lift that uses weight, with no weight entered or worked out. Checking it asks for the
    /// weight first, so a weighted lift is never logged without one.
    func needsWeight(_ set: LoggedSet) -> Bool {
        mode == .strength && set.isPending && set.plan.load != .none && set.weight == nil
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

    /// Enters a set's weight. Pending sets after it with no entry of their own follow it, whether this set is
    /// logged or not, up to the next entry or logged set; warm-ups follow the first working set.
    fileprivate mutating func setWeight(_ weight: Double?, at index: Int, fallback: Double, plates: PlateSet?) {
        resolveLegacyWeightEntries(fallback: fallback, plates: plates)
        sets[index].weight = weight
        sets[index].weightIsEdited = true
        if followsEntries(sets[index].plan), sets[index].plan.kind != .warmup {
            for next in sets.indices.dropFirst(index + 1) {
                let set = sets[next]
                if set.plan.kind == .warmup { continue }
                // An explicit entry or completed working set starts its own chain.
                if followsEntries(set.plan) && (set.weightIsEdited == true || set.completedAt != nil) { break }
                guard set.completedAt == nil, set.weightIsEdited != true,
                      followsEntries(set.plan) || set.plan.load == .percent else { continue }
                if isBodyweightEntry(set.plan) { sets[next].weight = weight; continue }
                sets[next].weight = weight.flatMap { set.plan.resolvedWeight(working: $0, increment: roundingIncrement ?? 0, plates: plates) }
            }
        }
        workingWeight = workingLoad(fallback: fallback)
        for warmup in sets.indices where sets[warmup].plan.kind == .warmup && sets[warmup].completedAt == nil && sets[warmup].weightIsEdited != true {
            sets[warmup].weight = sets[warmup].plan.resolvedWeight(working: workingWeight ?? fallback, increment: roundingIncrement ?? 0, plates: plates)
        }
    }

    /// Percentage loads still to do that nobody typed, worked out again after the rounding, plates, or bar changed:
    /// other sets from the working set before them, or from the plan's working weight (`fallback`) with none before,
    /// as the plan works them out, then warm-ups from the working load those give.
    fileprivate mutating func resolvePendingPercentages(fallback: Double, plates: PlateSet?) {
        let pending = sets.indices.filter { sets[$0].completedAt == nil && sets[$0].plan.load == .percent && sets[$0].weightIsEdited != true }
        for index in pending.filter({ sets[$0].plan.kind != .warmup }) + pending.filter({ sets[$0].plan.kind == .warmup }) {
            let plan = sets[index].plan
            let base = plan.kind == .warmup ? workingLoad(fallback: fallback)
                : sets.prefix(index).last(where: { $0.plan.kind != .warmup && $0.plan.load == .working })?.weight ?? fallback
            // A load from an unset working weight is unknown, not zero.
            sets[index].weight = plan.resolvedWeight(working: base, increment: roundingIncrement ?? 0, plates: plates).flatMap { $0 == 0 ? nil : $0 }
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
        for v in variants.indices where ids?.contains(variants[v].exerciseID) ?? true {
            variants[v].rounding = old.step(variants[v].rounding, standard: \.defaultRounding, to: unit)
            variants[v].progression.increment = old.step(variants[v].progression.increment, standard: \.defaultIncrement, to: unit)
        }
        guard activeSession != nil else { return }
        for e in activeSession!.exercises.indices where ids?.contains(activeSession!.exercises[e].exerciseID) ?? true {
            let item = activeSession!.exercises[e], plan = variant(item.variantID)
            activeSession!.exercises[e].roundingIncrement = item.roundingIncrement.map { old.step($0, standard: \.defaultRounding, to: unit) } ?? plan?.rounding
            activeSession!.exercises[e].resolvePendingPercentages(fallback: plan?.workingWeight ?? 0, plates: plateSet(for: item.exerciseID))
        }
    }
}

public extension TrainingData {
    mutating func setLoggedWeight(_ weight: Double?, exerciseID: UUID, setID: UUID) throws {
        guard let exerciseIndex = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              weight.map({ $0.isFinite && abs($0) <= 100_000 && ($0 >= 0 || activeSession!.exercises[exerciseIndex].mode == .bodyweight) }) ?? true,
              let setIndex = activeSession?.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == setID }),
              let variant = variant(activeSession!.exercises[exerciseIndex].variantID) else {
            throw TrainingError.invalid("Enter a valid weight.")
        }
        activeSession!.exercises[exerciseIndex].roundingIncrement = activeSession!.exercises[exerciseIndex].roundingIncrement ?? variant.rounding
        activeSession!.exercises[exerciseIndex].setWeight(weight, at: setIndex, fallback: variant.workingWeight, plates: plateSet(for: activeSession!.exercises[exerciseIndex].exerciseID))
    }

    /// Save to Plan for every exercise in the workout, in workout order, so an exercise added after another one
    /// lands after it in the day. All or nothing: one that cannot be saved leaves the plan as it was.
    mutating func saveSessionPlans() throws {
        guard let session = activeSession, !session.exercises.isEmpty else { throw TrainingError.invalid("Add an exercise first.") }
        var next = self
        for item in session.exercises { try next.saveSessionPlan(item.id) }
        self = next
    }

    /// Makes today's version of an exercise its saved prescription: its sets, types, targets, entered loads,
    /// and rest. Inherited weights stay inherited, so later edits to the first set still flow down.
    /// The day the workout came from takes the exercise too: one swapped in replaces the planned exercise in the
    /// day, as a swap for future sessions does, and one added today joins the day after the planned exercises
    /// before it. A planned exercise taken out of the workout and added again is already in the day: it takes its
    /// own place back rather than a second one.
    mutating func saveSessionPlan(_ exerciseID: UUID) throws {
        guard let position = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
              var item = activeSession?.exercises[position], let source = variant(item.variantID) else {
            throw TrainingError.invalid("Exercise unavailable.")
        }
        // A repeated lift shares a plan until saved. The original slot keeps
        // it, or the first occurrence if the lift was added during the workout.
        let uses = activeSession!.exercises.filter { $0.variantID == item.variantID }
        let owner = uses.first { $0.slotID != nil } ?? uses.first
        if owner?.id != item.id {
            item.variantID = copyPlan(source, label: source.label)
            activeSession!.exercises[position].variantID = item.variantID
        }
        if let routineID = activeSession!.routineID, let r = routines.firstIndex(where: { $0.id == routineID }) {
            if let slotID = item.slotID {
                if let s = routines[r].slots.firstIndex(where: { $0.id == slotID }) { routines[r].slots[s].variantID = item.variantID }
            } else {
                let exercises = activeSession!.exercises
                let held = Set(exercises.compactMap(\.slotID))
                let slotID: UUID
                if let own = routines[r].slots.first(where: { $0.variantID == item.variantID && !held.contains($0.id) }) {
                    slotID = own.id
                    // Back in the workout, so History no longer lists it as left out.
                    if let listed = activeSession!.removedExercises?.lastIndex(of: item.name) {
                        activeSession!.removedExercises!.remove(at: listed)
                        if activeSession!.removedExercises!.isEmpty { activeSession!.removedExercises = nil }
                    }
                } else {
                    let before = exercises.prefix(position).compactMap(\.slotID).last.flatMap { id in routines[r].slots.firstIndex { $0.id == id } }
                    let slot = RoutineSlot(variantID: item.variantID)
                    routines[r].slots.insert(slot, at: before.map { $0 + 1 } ?? 0)
                    slotID = slot.id
                }
                activeSession!.exercises[position].slotID = slotID
            }
        }
        guard let index = variants.firstIndex(where: { $0.id == item.variantID }) else {
            throw TrainingError.invalid("Exercise unavailable.")
        }
        // A cluster a missed mini-set ended today is saved as planned, with the mini-sets the miss took out.
        var today = item
        for key in item.removedMiniSets?.keys.sorted() ?? [] { if let id = UUID(uuidString: key) { today.restoreMiniSets(removedBy: id) } }
        variants[index].sets = today.sets.map { set in
            var plan = set.plan
            switch plan.load {
            case .working: plan.weightOverride = set.weightIsEdited == true ? set.weight : nil
            case .fixed where item.mode == .bodyweight, .none where item.mode == .bodyweight:
                // A bodyweight set saves its added or assisted load; empty is bodyweight only.
                if let added = set.weight, added != 0 { plan.load = .fixed; plan.fixedWeight = added }
                else { plan.load = .none; plan.fixedWeight = 0 }
            case .fixed: plan.fixedWeight = set.weight ?? plan.fixedWeight
            case .none: break
            case .percent: break
            }
            return plan
        }
        // The working weight is a working set's. A percentage or fixed set ahead of them is not it, so a plan of
        // percentages keeps the weight they are worked out from.
        if item.mode == .bodyweight {
            variants[index].workingWeight = item.workingLoad(fallback: variants[index].workingWeight)
        } else if let lead = item.sets.first(where: { $0.plan.kind != .warmup && $0.plan.load == .working })?.weight {
            variants[index].workingWeight = lead
        }
        variants[index].rounding = item.roundingIncrement ?? variants[index].rounding
        variants[index].restSeconds = item.restSeconds
        variants[index].warmupRestSeconds = item.warmupRestSeconds
        variants[index].failRestSeconds = item.failRestSeconds
    }
}

public extension TrainingData {
    /// Gives a bar lift a bar of its own, in kilograms, or nil for the bar in Settings.
    mutating func setExerciseBar(_ kilograms: Double?, exerciseID: UUID) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        exercises[index].bar = kilograms.map { Swift.min(500, Swift.max(0, $0)) }
    }

    /// After lifts' bars change, by any route, the open workout's untyped percentage sets on those lifts are worked
    /// out again on the new bar.
    mutating func refreshBars(since old: TrainingData) {
        guard activeSession != nil, exercises != old.exercises else { return }
        let before = Dictionary(old.exercises.map { ($0.id, $0.bar) }, uniquingKeysWith: { first, _ in first })
        let changed = Set(exercises.filter { exercise in before[exercise.id].map { $0 != exercise.bar } ?? false }.map(\.id))
        guard !changed.isEmpty else { return }
        for e in activeSession!.exercises.indices where changed.contains(activeSession!.exercises[e].exerciseID) {
            let item = activeSession!.exercises[e]
            activeSession!.exercises[e].resolvePendingPercentages(fallback: variant(item.variantID)?.workingWeight ?? 0, plates: plateSet(for: item.exerciseID))
        }
    }
}
