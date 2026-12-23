import Foundation

/// What a program day's next workout does differently (`changeForNextWorkout`). The day and its plans stay as saved.
/// Starting the day uses the changes, Save Day writes them into the day, Discard Changes drops them, and cancelling
/// the workout brings them back.
public struct DayChanges: Codable, Equatable, Sendable {
    var dayID: UUID
    var slots: [RoutineSlot]
    var notes: String
    /// The day as it was saved when it was last changed here, so an edit saved to it since, as from another device or
    /// Save to Plan, is told from a change made here.
    var savedSlots: [RoutineSlot]
    var savedNotes: String
    /// The plans changed or made here. The day's other plans are read from the library.
    var plans: [Variant]

    /// The day's exercises with the changes. One not changed here is as the day has it now, and one saved to the day
    /// since is in it, after the exercise it follows there.
    func slots(over day: Routine) -> [RoutineSlot] {
        if slots == savedSlots { return day.slots }
        func byID(_ slots: [RoutineSlot]) -> [UUID: RoutineSlot] { Dictionary(slots.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        let saved = byID(savedSlots), now = byID(day.slots)
        var result = slots.compactMap { saved[$0.id] == $0 ? now[$0.id] : $0 }
        for (index, slot) in day.slots.enumerated() where saved[slot.id] == nil && !result.contains(where: { $0.id == slot.id }) {
            let before = index == 0 ? nil : result.firstIndex { $0.id == day.slots[index - 1].id }
            result.insert(slot, at: before.map { $0 + 1 } ?? (index == 0 ? 0 : result.count))
        }
        return result
    }
    func notes(over day: Routine) -> String { notes == savedNotes ? day.notes : notes }

    /// Puts a plan's changes aside once the plan has been saved from the workout: what was saved stands.
    mutating func planWasSaved(_ id: UUID) { plans.removeAll { $0.id == id } }
}

extension Variant {
    /// Whether the plan lifts other weights than `saved`: its working weight or the load of a set both have. Warm-ups
    /// don't count, nor do sets added or left out.
    func changesWeights(of saved: Variant) -> Bool {
        let before = Dictionary(saved.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return workingWeight != saved.workingWeight || sets.contains { set in
            set.kind != .warmup && before[set.id].map { !set.hasSameLoad(as: $0) } == true
        }
    }

    /// Takes what `new` has where this copy has what `old` had. Another week's sets come in whole, with any set added
    /// here after them, since a change made to one week's sets says nothing of the next's.
    fileprivate mutating func follow(from old: Variant, to new: Variant) {
        func take<Value: Equatable>(_ field: WritableKeyPath<Variant, Value>) { if self[keyPath: field] == old[keyPath: field] { self[keyPath: field] = new[keyPath: field] } }
        take(\.workingWeight); take(\.label); take(\.notes); take(\.rounding); take(\.progression)
        take(\.restSeconds); take(\.warmupRestSeconds); take(\.failRestSeconds)
        let week = Set(old.weekSets.map(\.id)), next = Set(new.weekSets.map(\.id))
        if week != next, week.isDisjoint(with: next) { return writeWeek(new.weekSets + (next.isEmpty ? [] : weekSets.filter { !week.contains($0.id) })) }
        let before = Dictionary(old.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let after = Dictionary(new.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A set the plan no longer has goes, unless it was changed here.
        sets.removeAll { set in before[set.id] == set && after[set.id] == nil }
        for s in sets.indices {
            guard let was = before[sets[s].id], var now = after[sets[s].id] else { continue }
            let mine = sets[s]
            now.take(changesFrom: was, to: mine)
            if !mine.hasSameLoad(as: was) || mine.bodyweightEntry != was.bodyweightEntry { now.takeLoad(of: mine) }
            sets[s] = now
        }
        // One it has gained comes in after the set it follows there.
        for (index, set) in new.sets.enumerated() where before[set.id] == nil && !sets.contains(where: { $0.id == set.id }) {
            let place = new.sets.prefix(index).last { earlier in sets.contains { $0.id == earlier.id } }.flatMap { earlier in sets.firstIndex { $0.id == earlier.id } }
            sets.insert(set, at: place.map { $0 + 1 } ?? 0)
        }
        // They take the plan's order when it was not changed here, each set added here staying after the one before it.
        let shared = sets.map(\.id).filter { before[$0] != nil && after[$0] != nil }, kept = Set(shared)
        guard shared == old.sets.map(\.id).filter(kept.contains) else { return }
        let mine = Dictionary(sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var ordered = new.sets.compactMap { mine[$0.id] }
        for (index, set) in sets.enumerated() where after[set.id] == nil {
            let place = index == 0 ? nil : ordered.firstIndex { $0.id == sets[index - 1].id }
            ordered.insert(set, at: place.map { $0 + 1 } ?? 0)
        }
        sets = ordered
    }
}

public extension TrainingData {
    func hasDayChanges(_ dayID: UUID) -> Bool { changes(to: dayID) != nil }

    /// The library as the day's next workout sees it: the day and its plans with their changes.
    func withChanges(to dayID: UUID) -> TrainingData {
        guard let changes = changes(to: dayID) else { return self }
        var next = self
        next.apply(changes)
        return next
    }

    /// Makes a change to a day for its next workout only, leaving the day and its plans as saved. What `change` does
    /// elsewhere, as copying the day, is kept as made, and so is a rename. An empty day is being built, and the workout
    /// of a day in progress has started already, so changes to either are saved.
    mutating func changeForNextWorkout(_ dayID: UUID, _ change: (inout TrainingData) throws -> Void) throws {
        guard let day = routine(dayID), activeSession?.routineID != dayID, !day.slots.isEmpty || hasDayChanges(dayID) else { return try change(&self) }
        let before = withChanges(to: dayID)
        var next = before
        try change(&next)
        guard next != before else { return }
        guard let changed = next.routine(dayID), let r = next.routines.firstIndex(where: { $0.id == dayID }) else {
            try change(&self)
            return pruneDayChanges()
        }
        try next.validateEdit(from: before)
        let saved = Dictionary(variants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let used = next.plans(of: changed.slots)
        let own = used.union(changes(to: dayID)?.plans.map(\.id) ?? [])
        let plans = next.variants.filter { used.contains($0.id) && saved[$0.id] != $0 }
        next.routines[r].slots = day.slots
        next.routines[r].notes = day.notes
        let elsewhere = next.plans(of: next.routines.flatMap(\.slots))
        next.variants = next.variants.compactMap { plan in
            if let saved = saved[plan.id] { return own.contains(plan.id) ? saved : plan }
            return elsewhere.contains(plan.id) ? plan : nil
        }
        next.setChanges(DayChanges(dayID: dayID, slots: changed.slots, notes: changed.notes, savedSlots: day.slots, savedNotes: day.notes, plans: plans), to: dayID)
        next.pruneDayChanges()
        self = next
    }

    /// Writes the day's changes into the day, for every workout after the next one too.
    mutating func saveDayChanges(_ dayID: UUID) {
        let plans = changes(to: dayID)?.plans.map(\.id) ?? []
        self = withChanges(to: dayID)
        keepSwappedSets(of: plans)
        setChanges(nil, to: dayID)
    }

    /// Drops the day's changes and returns them, for an undo (`restoreDayChanges`).
    @discardableResult mutating func discardDayChanges(_ dayID: UUID) -> DayChanges? {
        let dropped = changes(to: dayID)
        setChanges(nil, to: dayID)
        return dropped
    }

    /// Undoes Discard Changes.
    mutating func restoreDayChanges(_ changes: DayChanges) throws {
        guard routine(changes.dayID) != nil else { throw TrainingError.invalid("The day has been deleted since, so this can't be undone.") }
        setChanges(changes, to: changes.dayID)
        pruneDayChanges()
    }

    /// A day's plan with the one it was swapped in for, to put back with its exercise (`restoreSlot`).
    func planWithSource(_ id: UUID) -> [Variant] {
        guard let plan = variant(id) else { return [] }
        return [plan.substitutionSourceID.flatMap { variant($0) }, plan].compactMap { $0 }
    }

    /// Whether the running workout's exercises were added, taken out, swapped or reordered on its day before it
    /// started, and the day does not have them.
    var workoutHasUnsavedExercises: Bool {
        guard let changes = activeSession?.dayChanges, let day = routine(changes.dayID) else { return false }
        return changes.slots(over: day).map { [$0.id, $0.variantID] } != day.slots.map { [$0.id, $0.variantID] }
    }

    /// Applies a change to every copy of the plans: the library's, those changed for a day's next workout, and those
    /// the running workout started with. An edit to the whole library goes through here.
    internal mutating func updatePlans(_ change: (inout Variant) -> Void) {
        for v in variants.indices { change(&variants[v]) }
        for d in (dayChanges ?? []).indices { for p in dayChanges![d].plans.indices { change(&dayChanges![d].plans[p]) } }
        for p in (activeSession?.dayChanges?.plans ?? []).indices { change(&activeSession!.dayChanges!.plans[p]) }
    }

    /// Carries a plan's changes for a next workout over to the plan as it now is, after another week or gym changed it:
    /// what was not changed for that workout is read from `new`. The workout running keeps the changes it began with in
    /// step too.
    internal mutating func carryDayChanges(from old: Variant, to new: Variant) {
        guard old != new else { return }
        // An exercise swapped in for the next workout alone does the week its plan is in.
        if Set(old.weekSets.map(\.id)).isDisjoint(with: new.weekSets.map(\.id)) {
            let origin = old.substitutionSourceID ?? old.id, mode = exercise(old.exerciseID)?.mode
            func moved(_ plan: Variant) -> Variant {
                guard plan.id != old.id, plan.substitutionSourceID == origin, cycleTable(for: plan.id) == nil, let other = exercise(plan.exerciseID)?.mode, other == mode else { return plan }
                var plan = plan
                // Sets added to it stay, as they do on a plan of the day's.
                let mine = plan.weekSets, its = Set(old.weekSets.swappedIn(mode: other, on: plan.id).map(\.id))
                let added = new.weekSets.isEmpty ? [] : mine.contains { its.contains($0.id) } ? mine.filter { !its.contains($0.id) } : Array(mine.dropFirst(old.weekSets.count))
                plan.writeWeek(new.weekSets.swappedIn(mode: other, on: plan.id) + added)
                return plan
            }
            for d in (dayChanges ?? []).indices { dayChanges![d].plans = dayChanges![d].plans.map(moved) }
            // So does one of the workout running, which finishing can save with its day.
            if let changes = activeSession?.dayChanges {
                activeSession!.dayChanges!.plans = changes.plans.map(moved)
                let made = Set(activeSession?.createdPlans ?? [])
                for v in variants.indices where made.contains(variants[v].id) { variants[v] = moved(variants[v]) }
            }
        }
        for d in (dayChanges ?? []).indices { for p in dayChanges![d].plans.indices where dayChanges![d].plans[p].id == old.id { dayChanges![d].plans[p].follow(from: old, to: new) } }
        for p in (activeSession?.dayChanges?.plans ?? []).indices where activeSession!.dayChanges!.plans[p].id == old.id { activeSession!.dayChanges!.plans[p].follow(from: old, to: new) }
    }

    /// Hands the day's changes to the workout just started from them, with the plans they made
    /// (`Session.createdPlans`).
    internal mutating func giveChangesToWorkout() {
        guard let dayID = activeSession?.routineID, let changes = changes(to: dayID) else { return }
        for plan in withChanges(to: dayID).variants where variant(plan.id) == nil { addWorkoutPlan(plan) }
        activeSession?.dayChanges = changes
        setChanges(nil, to: dayID)
    }

    /// Gives a cancelled workout's day the changes it was started with again.
    internal mutating func takeChangesBack(from session: Session) {
        guard let changes = session.dayChanges, !hasDayChanges(changes.dayID) else { return }
        setChanges(changes, to: changes.dayID)
        pruneDayChanges()
    }

    /// Saves the changes the running workout was started with into its day.
    internal mutating func saveWorkoutDayChanges() {
        guard var changes = activeSession?.dayChanges else { return }
        // A plan made for the workout is in the library already, with what was saved to it since.
        let made = Set(activeSession?.createdPlans ?? [])
        changes.plans.removeAll { made.contains($0.id) && variant($0.id) != nil }
        apply(changes)
        keepSwappedSets(of: Array(made) + changes.plans.map(\.id))
        activeSession?.dayChanges = nil
    }

    /// The plans whose weights the running workout's day changed for it alone, so finishing leaves them as saved.
    internal var plansWithTemporaryWeights: Set<UUID> {
        let made = Set(activeSession?.createdPlans ?? [])
        return Set((activeSession?.dayChanges?.plans ?? []).filter { plan in
            !made.contains(plan.id) && variant(plan.id).map(plan.changesWeights) == true
        }.map(\.id))
    }

    /// Drops changes to days deleted since, and those the day has as saved.
    internal mutating func pruneDayChanges() {
        let kept = (dayChanges ?? []).compactMap(current)
        dayChanges = kept.isEmpty ? nil : kept
    }

    /// Drops changes read from a file that would not make a valid day.
    internal mutating func dropInvalidDayChanges() {
        func valid(_ changes: DayChanges) -> Bool {
            var next = self
            next.sessions = []; next.activeSession = nil
            next.apply(changes)
            return (try? next.validated()) != nil
        }
        if dayChanges != nil { dayChanges = dayChanges!.filter(valid) }
        if let changes = activeSession?.dayChanges, !valid(changes) { activeSession?.dayChanges = nil }
        pruneDayChanges()
    }

    /// Moves a library written while a changed day was kept in place, with its saved version beside it, to this form.
    internal mutating func readHeldDays(_ held: [HeldDay]) {
        for saved in held {
            guard let r = routines.firstIndex(where: { $0.id == saved.day.id }) else { continue }
            let day = routines[r], used = plans(of: day.slots)
            let library = Dictionary(saved.plans.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let changed = variants.filter { plan in used.contains(plan.id) && library[plan.id] != plan }
            for plan in saved.plans {
                if let v = variants.firstIndex(where: { $0.id == plan.id }) { variants[v] = plan } else { variants.append(plan) }
            }
            routines[r].slots = saved.day.slots; routines[r].notes = saved.day.notes
            setChanges(DayChanges(dayID: day.id, slots: day.slots, notes: day.notes, savedSlots: saved.day.slots, savedNotes: saved.day.notes, plans: changed), to: day.id)
        }
    }

    private func changes(to dayID: UUID) -> DayChanges? { dayChanges?.first { $0.dayID == dayID }.flatMap(current) }

    /// The changes without the plans that are as saved, or nil when nothing differs from the day.
    private func current(_ changes: DayChanges) -> DayChanges? {
        guard let day = routine(changes.dayID) else { return nil }
        var result = changes
        // A plan neither the day nor its changes train any more was swapped or taken out of the saved day.
        // One swapped for the workout keeps the plan it was swapped from.
        var trained = Set((day.slots + changes.slots(over: day)).map(\.variantID))
        while let source = result.plans.first(where: { trained.contains($0.id) && $0.substitutionSourceID.map { !trained.contains($0) } == true })?.substitutionSourceID { trained.insert(source) }
        result.plans.removeAll { exercise($0.exerciseID) == nil || variant($0.id) == $0 || !trained.contains($0.id) }
        return result.plans.isEmpty && changes.slots(over: day) == day.slots && changes.notes(over: day) == day.notes ? nil : result
    }

    private mutating func setChanges(_ changes: DayChanges?, to dayID: UUID) {
        let kept = (dayChanges ?? []).filter { $0.dayID != dayID } + [changes].compactMap { $0 }
        dayChanges = kept.isEmpty ? nil : kept
    }

    /// Writes changes into their day. An exercise deleted since stays out.
    private mutating func apply(_ changes: DayChanges) {
        guard let r = routines.firstIndex(where: { $0.id == changes.dayID }) else { return }
        for plan in changes.plans where exercise(plan.exerciseID) != nil {
            if let v = variants.firstIndex(where: { $0.id == plan.id }) { variants[v] = plan } else { variants.append(plan) }
        }
        let known = Set(variants.map(\.id)), changed = Set(changes.plans.map(\.id))
        for v in variants.indices where changed.contains(variants[v].id) {
            if let source = variants[v].substitutionSourceID, !known.contains(source) { variants[v].substitutionSourceID = nil }
        }
        routines[r].notes = changes.notes(over: routines[r])
        routines[r].slots = changes.slots(over: routines[r]).filter { known.contains($0.variantID) }
    }

    /// The plans exercises of a day use, with the ones they were swapped in for.
    private func plans(of slots: [RoutineSlot]) -> Set<UUID> {
        let used = Set(slots.map(\.variantID))
        return used.union(variants.filter { used.contains($0.id) }.compactMap(\.substitutionSourceID))
    }
}

/// A day's saved version, as an earlier form of these changes stored it (`readHeldDays`).
struct HeldDay: Decodable {
    var day: Routine
    var plans: [Variant]
}
