import Foundation

public extension SessionExercise {
    var hasTimer: Bool { timerStartedAt != nil || timerElapsed > 0 }

    func timerDuration(at now: Date) -> TimeInterval {
        timerElapsed + (timerStartedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    mutating func pauseTimer(at now: Date) {
        guard let start = timerStartedAt else { return }
        timerElapsed = timerDuration(at: now)
        timerOrigin = timerElapsed > 0 ? (timerOrigin ?? start) : nil
        timerStartedAt = nil
    }

    internal mutating func resetTimer() {
        timerOrigin = nil
        timerStartedAt = nil
        timerElapsed = 0
    }

    /// Carries on another card's clock, for the sets it was timing that moved here.
    internal mutating func continueTimer(of other: SessionExercise) {
        timerOrigin = other.timerOrigin
        timerStartedAt = other.timerStartedAt
        timerElapsed = other.timerElapsed
    }

    /// Capture Log time once, including when its weight still needs to be entered.
    mutating func takeTimer(at now: Date) -> UUID? {
        guard hasTimer, let index = sets.firstIndex(where: \.isPending) else { return nil }
        sets[index].seconds = timerDuration(at: now)
        resetTimer()
        return sets[index].id
    }

    /// A set checked by hand since the clock started has taken its time. The clock may have stopped and started
    /// again since that check.
    var timerIsAccountedFor: Bool {
        guard let start = timerOrigin ?? timerStartedAt else { return false }
        return sets.contains { $0.completedAt.map { $0 >= start } == true }
    }

    /// Finish takes the time only if no manual check has already accounted for it.
    func timedSet(at end: Date) -> LoggedSet? {
        guard hasTimer, !timerIsAccountedFor, var set = sets.first(where: \.isPending) else { return nil }
        let elapsed = timerDuration(at: end)
        guard elapsed > 0 else { return nil }
        set.seconds = elapsed
        return set
    }
}

public extension Session {
    /// Preview the same sets that Finish will save, leaving the live timers alone until Save.
    func includingTimedSets(at end: Date) -> Session {
        var preview = self
        for (i, item) in exercises.enumerated() {
            guard var set = item.timedSet(at: end), let s = item.sets.firstIndex(where: { $0.id == set.id }) else { continue }
            if !item.needsWeight(set) { set.completedAt = end; set.skipped = nil }
            preview.exercises[i].sets[s] = set
        }
        return preview
    }

    mutating func changeStart(to date: Date) {
        let offset = date.timeIntervalSince(startedAt)
        startedAt = date
        endedAt = endedAt?.addingTimeInterval(offset)
        pausedAt = pausedAt?.addingTimeInterval(offset)
        lastActivityAt = lastActivityAt?.addingTimeInterval(offset)
        pauses = pauses?.map { DateInterval(start: $0.start.addingTimeInterval(offset), duration: $0.duration) }
        for index in exercises.indices {
            exercises[index].timerStartedAt = exercises[index].timerStartedAt?.addingTimeInterval(offset)
            exercises[index].timerOrigin = exercises[index].timerOrigin?.addingTimeInterval(offset)
            for set in exercises[index].sets.indices {
                exercises[index].sets[set].completedAt = exercises[index].sets[set].completedAt?.addingTimeInterval(offset)
            }
        }
    }
}

public extension Session {
    /// When a running workout was last touched. Nil while it is paused, finished, or timing an exercise:
    /// a long timed effort looks the same as a phone left in a bag.
    var lastTouched: Date? {
        guard endedAt == nil, pausedAt == nil, !exercises.contains(where: { $0.timerStartedAt != nil }) else { return nil }
        let logged = exercises.flatMap(\.sets).compactMap(\.completedAt).max() ?? startedAt
        return max(lastActivityAt ?? startedAt, logged, pauses?.last?.end ?? startedAt)
    }

    /// The moment a workout was left, once it has gone untouched for as long as the unfinished-workout reminder waits.
    func forgottenSince(at now: Date) -> Date? {
        lastTouched.flatMap { $0.addingTimeInterval(WorkoutReminder.idleDelay) <= now ? $0 : nil }
    }
}

public extension TrainingData {
    /// Carries on with a forgotten workout, leaving out the time since it was last touched the way a pause would.
    mutating func resumeForgotten(now: Date = Date()) {
        guard let since = activeSession?.forgottenSince(at: now) else { return }
        setWorkoutPaused(true, now: since)
        setWorkoutPaused(false, now: now)
    }

    /// Finishes a forgotten workout at the moment it was last touched.
    mutating func finishForgotten(now: Date = Date()) throws {
        try finish(now: activeSession?.forgottenSince(at: now) ?? now)
    }

    /// Throws the running workout away, with the plans it made (`Session.createdPlans`) that nothing else uses: no
    /// day, workout in History, import, or plan swapped in for it refers to it. A plan that was there before the
    /// workout stays. Changes its day was given for this workout wait for the next one again.
    mutating func discardWorkout() {
        guard let session = activeSession else { return }
        activeSession = nil; restDeadline = nil
        dropUnusedPlans(Set(session.createdPlans ?? []))
        takeChangesBack(from: session)
    }

    /// Deletes the plans in `ids` that nothing uses: no day, saved or as changed for its next workout, workout, import,
    /// or plan swapped in for it refers to it.
    internal mutating func dropUnusedPlans(_ ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        var used = Set(routines.flatMap { $0.slots.map(\.variantID) } + sessions.flatMap { $0.exercises.map(\.variantID) } + (activeSession?.exercises.map(\.variantID) ?? []) + historyImports.map(\.variantID))
        for changes in dayChanges ?? [] {
            used.formUnion(changes.slots.map(\.variantID))
            used.formUnion(changes.plans.compactMap(\.substitutionSourceID))
        }
        let unused = ids.subtracting(used)
        let sources = Set(variants.filter { !unused.contains($0.id) }.compactMap(\.substitutionSourceID))
        variants.removeAll { unused.contains($0.id) && !sources.contains($0.id) }
    }

    mutating func setWorkoutPaused(_ paused: Bool, now: Date = Date()) {
        guard var session = activeSession else { return }
        // The workout's own times keep their order; a running timer counts by the device's clock, as it started.
        let moment = max(now, session.lastTimedMoment)
        if paused, session.pausedAt == nil {
            session.pausedAt = moment
            restDeadline = nil
            session.interruptedRest = nil
            for index in session.exercises.indices { session.exercises[index].pauseTimer(at: now) }
        } else if !paused, let start = session.pausedAt {
            session.pauses = (session.pauses ?? []) + [DateInterval(start: start, end: max(start, moment))]
            session.pausedAt = nil
        }
        session.lastActivityAt = moment
        activeSession = session
    }

    mutating func moveSessionExercise(_ exerciseID: UUID, relativeTo targetID: UUID, after: Bool = false) {
        guard let session = activeSession else { return }
        activeSession!.exercises = session.exercises.movingLinked(exerciseID, relativeTo: targetID, after: after) { $0.group }
    }
    mutating func moveSessionExercise(_ exerciseID: UUID, offset: Int) {
        guard let session = activeSession else { return }
        activeSession!.exercises = session.exercises.movingLinked(exerciseID, by: offset) { $0.group }
    }
    mutating func moveSlot(_ slotID: UUID, routineID: UUID, relativeTo targetID: UUID, after: Bool) {
        guard let r = routines.firstIndex(where: { $0.id == routineID }) else { return }
        routines[r].slots = routines[r].slots.movingLinked(slotID, relativeTo: targetID, after: after) { $0.group }
    }
    mutating func moveSlot(_ slotID: UUID, routineID: UUID, offset: Int) {
        guard let r = routines.firstIndex(where: { $0.id == routineID }) else { return }
        routines[r].slots = routines[r].slots.movingLinked(slotID, by: offset) { $0.group }
    }
    /// Takes an exercise out of a day.
    mutating func removeSlot(_ slotID: UUID, from routineID: UUID) {
        guard let r = routines.firstIndex(where: { $0.id == routineID }) else { return }
        routines[r].slots.removeAll { $0.id == slotID }
    }
    /// Puts an exercise taken out of a day back in its place, or last in a day that is shorter now. Refused once the
    /// day is deleted or has the exercise again. `plans` come back with it when they went with it, as from a day
    /// changed for its next workout (`planWithSource`).
    mutating func restoreSlot(_ slot: RoutineSlot, at index: Int, in routineID: UUID, plans: [Variant] = []) throws {
        guard let r = routines.firstIndex(where: { $0.id == routineID }) else { throw TrainingError.invalid("The day has been deleted since, so this can't be undone.") }
        guard !routines[r].slots.contains(where: { $0.id == slot.id }) else { throw TrainingError.invalid("The exercise is back in the day already.") }
        for plan in plans {
            if let v = variants.firstIndex(where: { $0.id == plan.id }) { variants[v] = plan } else { variants.append(plan) }
        }
        routines[r].slots.insert(slot, at: min(index, routines[r].slots.count))
    }

    mutating func addExercises(_ exerciseIDs: [UUID], to routineID: UUID) throws {
        guard let index = routines.firstIndex(where: { $0.id == routineID }),
              exerciseIDs.allSatisfy({ exercise($0) != nil }) else { throw TrainingError.invalid("Day or exercise unavailable.") }
        let base = [programForDay(routineID)?.name, routines[index].name].compactMap { $0 }.joined(separator: " · ")
        let done = DonePlans(sessions)
        for id in exerciseIDs {
            guard let exercise = exercise(id) else { continue }
            let label = Self.uniqueName(base, among: variants.filter { $0.exerciseID == id }.map(\.label))
            let variant = newVariant(for: exercise, label: label, done: done, day: routineID)
            variants.append(variant)
            routines[index].slots.append(RoutineSlot(variantID: variant.id))
        }
    }
}

extension Array where Element: Identifiable, Element.ID == UUID {
    /// Each item's place in the array, by id: the first, should two share an id.
    var placesByID: [UUID: Int] { Dictionary(enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first }) }

    /// Moves an item before or after a target. A superset or circuit moves as one block, gathered together if
    /// its members had drifted apart, and nothing lands inside a group: a drop on a member goes before or after it.
    func movingLinked(_ id: UUID, relativeTo targetID: UUID, after: Bool, group: (Element) -> String?) -> [Element] {
        let keys = map { group($0).flatMap { $0.isEmpty ? nil : $0 } }
        guard let source = firstIndex(where: { $0.id == id }), let target = firstIndex(where: { $0.id == targetID }) else { return self }
        let moving = indices.filter { $0 == source || (keys[source] != nil && keys[$0] == keys[source]) }
        guard !moving.contains(target) else { return self }
        let landing = indices.filter { $0 == target || (keys[target] != nil && keys[$0] == keys[target]) }
        let edge = after ? landing.last! + 1 : landing.first!
        var result = self.enumerated().filter { !moving.contains($0.offset) }.map(\.element)
        result.insert(contentsOf: moving.map { self[$0] }, at: edge - moving.filter { $0 < edge }.count)
        return result
    }

    /// Moves an item, with its group, past the nearest item or group on that side of it. A member is passed by
    /// whatever sits beside it, even an exercise between it and a partner that drifted apart from it.
    func movingLinked(_ id: UUID, by offset: Int, group: (Element) -> String?) -> [Element] {
        let keys = map { group($0).flatMap { $0.isEmpty ? nil : $0 } }
        guard let source = firstIndex(where: { $0.id == id }) else { return self }
        let members = indices.filter { $0 == source || (keys[source] != nil && keys[$0] == keys[source]) }
        let others = indices.filter { !members.contains($0) }
        guard let neighbour = offset < 0 ? others.last(where: { $0 < source }) : others.first(where: { $0 > source }) else { return self }
        return movingLinked(id, relativeTo: self[neighbour].id, after: offset > 0, group: group)
    }

    /// Moves a set before or after another set of its exercise. Warm-ups stay among the warm-ups and the work among
    /// the work, as the set tables show them, so a workout offers its sets in the order they read.
    func movingSet(_ id: UUID, relativeTo targetID: UUID, after: Bool, isWarmup: (Element) -> Bool) -> [Element] {
        guard id != targetID, let source = firstIndex(where: { $0.id == id }), let target = first(where: { $0.id == targetID }),
              isWarmup(self[source]) == isWarmup(target) else { return self }
        var result = self
        let set = result.remove(at: source)
        let landing = result.firstIndex { $0.id == targetID }!
        result.insert(set, at: after ? landing + 1 : landing)
        return result
    }

    /// Moves a set past the next set of its group, warm-ups or work.
    func movingSet(_ id: UUID, by offset: Int, isWarmup: (Element) -> Bool) -> [Element] {
        guard let set = first(where: { $0.id == id }) else { return self }
        let group = filter { isWarmup($0) == isWarmup(set) }.map(\.id)
        guard let index = group.firstIndex(of: id), group.indices.contains(index + offset) else { return self }
        return movingSet(id, relativeTo: group[index + offset], after: offset > 0, isWarmup: isWarmup)
    }

    /// Warm-ups ahead of the work, each in the order it had: the order the set tables show.
    func warmupsFirst(_ isWarmup: (Element) -> Bool) -> [Element] {
        filter(isWarmup) + filter { !isWarmup($0) }
    }

    /// An exercise's sets after one was taken out, moved, copied or given another type, laid out by the rules a
    /// workout and a saved day share: warm-ups ahead of the work (`warmupsFirst`), and a set that gave up its rest to
    /// lead straight into a drop (a rest of 0), with no drop after it any more, rests as usual again. So does one
    /// given a time to rest before a drop, once that drop is deleted or given another type; a drop moved elsewhere
    /// leaves that time be. A rest given to a set that led into no drop stays. `before` is the sets before the
    /// change; `plan` reads a set's plan.
    func settled(since before: [Element], plan: WritableKeyPath<Element, SetPlan>) -> [Element] {
        func leadingIntoDrops(_ sets: [Element]) -> [UUID: UUID] {
            Dictionary(uniqueKeysWithValues: zip(sets, sets.dropFirst()).filter { $0.1[keyPath: plan].kind == .drop }.map { ($0.0.id, $0.1.id) })
        }
        var sets = warmupsFirst { $0[keyPath: plan].kind == .warmup }
        let led = leadingIntoDrops(before), lead = leadingIntoDrops(sets)
        let drops = Set(sets.filter { $0[keyPath: plan].kind == .drop }.map(\.id))
        for s in sets.indices {
            guard let drop = led[sets[s].id], lead[sets[s].id] == nil else { continue }
            if sets[s][keyPath: plan].restSeconds == 0 || !drops.contains(drop) { sets[s][keyPath: plan].restSeconds = nil }
        }
        return sets
    }
}

public enum WorkoutReminder {
    public static let idleDelay: TimeInterval = 45 * 60
    public static let pausedDelay: TimeInterval = 30 * 60

    public static func dates(for session: Session) -> [Date] {
        guard session.endedAt == nil else { return [] }
        let anchor = session.lastActivityAt ?? session.pausedAt ?? session.startedAt
        let first = anchor.addingTimeInterval(session.pausedAt == nil ? idleDelay : pausedDelay)
        return [first, first.addingTimeInterval(90 * 60)]
    }

    public static func isOverdue(_ session: Session, at now: Date) -> Bool {
        dates(for: session).first.map { $0 <= now } ?? false
    }
}
