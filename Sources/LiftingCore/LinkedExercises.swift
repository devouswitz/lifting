import Foundation

public extension Session {
    func linkedExercises(for id: UUID) -> [SessionExercise] {
        guard let key = exercises.first(where: { $0.id == id })?.group, !key.isEmpty else { return [] }
        let members = exercises.filter { $0.group == key }
        return Set(members.map(\.place)).count > 1 ? members : []
    }
    func linkTitle(for id: UUID) -> String? {
        let members = linkedExercises(for: id)
        guard !members.isEmpty else { return nil }
        let count = Set(members.map(\.place)).count
        return count > 2 ? "Circuit" : "Superset"
    }
    /// The other exercises in the superset or circuit of the card with `id`, one per place (`SessionExercise.place`):
    /// the card each place's last swap went to.
    func linkPartners(of id: UUID) -> [SessionExercise] {
        guard let item = exercises.first(where: { $0.id == id }) else { return [] }
        var places: Set<UUID> = [item.place]
        return linkedExercises(for: id).compactMap { places.insert($0.place).inserted ? currentCard(of: $0.id) : nil }
    }
    /// The exercises a superset or circuit is chosen from, one per place, in workout order: the card each place's last
    /// swap went to.
    var linkChoices: [SessionExercise] {
        var places: Set<UUID> = []
        return exercises.compactMap { places.insert($0.place).inserted ? currentCard(of: $0.id) : nil }
    }
    /// The card the last swap of the place of the card with `id` went to (`currentCard(inPlaceOf:)`).
    func currentCard(of id: UUID) -> SessionExercise? {
        exercises.firstIndex { $0.id == id }.map { exercises[currentCard(inPlaceOf: $0)] }
    }
    /// The exercise the card with `id` links with from its header: the nearest card above it in another place.
    func exerciseAbove(_ id: UUID) -> SessionExercise? {
        guard let index = exercises.firstIndex(where: { $0.id == id }) else { return nil }
        return exercises.prefix(index).last { $0.place != exercises[index].place }
    }
    /// Whether a set of `item` is done on its own in a superset or circuit: one out of the rounds, or a drop or MYO
    /// mini-set after one.
    func isOutOfGroup(_ set: LoggedSet, in item: SessionExercise) -> Bool {
        linkTitle(for: item.id) != nil && item.sets.firstIndex { $0.id == set.id }.map(item.isOutOfGroup(at:)) == true
    }

    /// The rest shown under a set in the workout. A set done on its own in a superset or circuit has the rest that
    /// runs after it, its own or the exercise's; any other set its own, or none before a drop.
    func shownRest(after set: LoggedSet, in item: SessionExercise, settings: Settings) -> Int? {
        isOutOfGroup(set, in: item) ? item.rest(after: set, settings: settings) : item.setRest(after: set)
    }

    /// The rest shown under a set when it has none of its own: what its rest keypad suggests in grey.
    func shownRestWithoutOwn(after set: LoggedSet, in item: SessionExercise, settings: Settings) -> Int? {
        var plain = set
        plain.plan.restSeconds = nil
        return shownRest(after: plain, in: item, settings: settings)
    }
}

public extension TrainingData {
    /// Links the slots as one superset or circuit. `old` is the group being changed: its slots left out are unlinked.
    mutating func linkRoutineExercises(routineID: UUID, slots ids: Set<UUID>, rest: Int, transition: Int = 0, replacing old: String? = nil) throws {
        guard let r = routines.firstIndex(where: { $0.id == routineID }), ids.count >= 2,
              ids.isSubset(of: Set(routines[r].slots.map(\.id))), (0...86400).contains(rest), (0...86400).contains(transition) else { throw TrainingError.invalid("Choose at least two exercises and valid rest times.") }
        let key = UUID().uuidString
        for i in routines[r].slots.indices where ids.contains(routines[r].slots[i].id) {
            routines[r].slots[i].group = key
            routines[r].slots[i].groupRestSeconds = rest; routines[r].slots[i].transitionSeconds = transition
        }
        if let old, !old.isEmpty { unlinkRoutineGroup(routineID: routineID, group: old) }
        cleanRoutineGroups(r)
    }
    mutating func unlinkRoutineGroup(routineID: UUID, group: String) {
        guard let r = routines.firstIndex(where: { $0.id == routineID }) else { return }
        for i in routines[r].slots.indices where routines[r].slots[i].group == group { routines[r].slots[i].group = ""; routines[r].slots[i].groupRestSeconds = nil; routines[r].slots[i].transitionSeconds = nil }
    }
    private mutating func cleanRoutineGroups(_ r: Int) {
        let counts = Dictionary(grouping: routines[r].slots.filter { !$0.group.isEmpty }, by: \.group)
        for i in routines[r].slots.indices where counts[routines[r].slots[i].group]?.count == 1 { routines[r].slots[i].group = ""; routines[r].slots[i].groupRestSeconds = nil; routines[r].slots[i].transitionSeconds = nil }
    }
    /// Links the exercises as one superset or circuit. `old` is the group being changed: its exercises left out are
    /// unlinked, in the day too when the link is saved to it. One left on its own in a group the others came from is unlinked.
    mutating func linkSessionExercises(_ ids: Set<UUID>, rest: Int, transition: Int = 0, saveFuture: Bool = false, replacing old: String? = nil) throws {
        // Two cards of one place are one exercise.
        let places = Set(activeSession?.exercises.filter { ids.contains($0.id) }.map(\.place) ?? [])
        guard let session = activeSession, places.count >= 2, ids.isSubset(of: Set(session.exercises.map(\.id))),
              (0...86400).contains(rest), (0...86400).contains(transition) else { throw TrainingError.invalid("Choose at least two exercises and valid rest times.") }
        if let old, !old.isEmpty { unlinkSessionGroup(old, saveFuture: saveFuture) }
        setSessionGroup(UUID().uuidString, rest: rest, transition: transition, places: places)
        if saveFuture, let routineID = session.routineID {
            let slots = Set(session.exercises.filter { ids.contains($0.id) }.compactMap(\.slotID))
            // One added to the day for this workout alone has a slot the saved day does not.
            let saved = Set(routine(routineID)?.slots.map(\.id) ?? [])
            guard session.exercises.filter({ ids.contains($0.id) }).allSatisfy({ $0.slotID.map(saved.contains) == true }), slots.count >= 2 else { throw TrainingError.invalid("Save added exercises to the day before linking future sessions.") }
            try linkRoutineExercises(routineID: routineID, slots: slots, rest: rest, transition: transition)
        }
    }
    mutating func unlinkSessionGroup(_ group: String, saveFuture: Bool = false) {
        guard let session = activeSession else { return }
        for i in activeSession!.exercises.indices where activeSession!.exercises[i].group == group {
            activeSession!.exercises[i].group = nil; activeSession!.exercises[i].groupRestSeconds = nil; activeSession!.exercises[i].transitionSeconds = nil
        }
        if saveFuture, let r = session.routineID {
            let slots = Set(session.exercises.filter { $0.group == group }.compactMap(\.slotID))
            if let index = routines.firstIndex(where: { $0.id == r }) {
                for i in routines[index].slots.indices where slots.contains(routines[index].slots[i].id) { routines[index].slots[i].group = ""; routines[index].slots[i].groupRestSeconds = nil; routines[index].slots[i].transitionSeconds = nil }
                // A circuit in the day longer than the workout's leaves one on its own; it is unlinked too.
                cleanRoutineGroups(index)
            }
        }
    }
    /// The rests a superset made without opening its settings starts with: 90 seconds between rounds, none between exercises.
    static let quickLinkRest = 90

    /// Links an exercise with the one above it for this workout: into that one's superset or circuit when it has
    /// one, keeping its rests, else as a new superset.
    mutating func linkSessionExerciseToAbove(_ id: UUID) throws {
        guard let session = activeSession, let item = session.exercises.first(where: { $0.id == id }), let above = session.exerciseAbove(id) else {
            throw TrainingError.invalid("There is no exercise above to link with.")
        }
        if let key = above.group, !key.isEmpty, session.linkTitle(for: above.id) != nil {
            setSessionGroup(key, rest: above.groupRestSeconds, transition: above.transitionSeconds, places: [item.place])
        } else {
            try linkSessionExercises([above.id, id], rest: Self.quickLinkRest)
        }
    }

    /// Takes one exercise, every card of its place, out of its superset or circuit for this workout. A partner left
    /// on its own is unlinked too.
    mutating func unlinkSessionExercise(_ id: UUID) {
        guard let item = activeSession?.exercises.first(where: { $0.id == id }), item.group?.isEmpty == false else { return }
        setSessionGroup(nil, rest: nil, transition: nil, places: [item.place])
    }

    /// Puts every card of `places` (`SessionExercise.place`) in `group` with its rests, or with nil in none: a superset
    /// or circuit is made of places, so the cards an exercise was swapped away from go with it. An exercise left on
    /// its own in a group the cards left is unlinked.
    private mutating func setSessionGroup(_ group: String?, rest: Int?, transition: Int?, places: Set<UUID>) {
        var left: Set<String> = []
        for i in activeSession!.exercises.indices where places.contains(activeSession!.exercises[i].place) {
            if let old = activeSession!.exercises[i].group, old != group { left.insert(old) }
            activeSession!.exercises[i].group = group; activeSession!.exercises[i].groupRestSeconds = rest; activeSession!.exercises[i].transitionSeconds = transition
        }
        unlinkLoneSessionMembers(of: left)
    }

    /// Unlinks the exercise left on its own in any of these groups, every card of its place, which would otherwise
    /// keep a group and rests no link shows.
    private mutating func unlinkLoneSessionMembers(of groups: Set<String>) {
        for group in groups where !group.isEmpty {
            let places = Set(activeSession!.exercises.filter { $0.group == group }.map(\.place))
            guard places.count == 1 else { continue }
            setSessionGroup(nil, rest: nil, transition: nil, places: places)
        }
    }

    mutating func advanceLinkedFlow(after exerciseID: UUID, setID: UUID, now: Date) {
        guard let step = linkedStep(after: exerciseID, setID: setID) else { return }
        restDeadline = settings.autoRest && step.rest > 0 ? now.addingTimeInterval(Double(step.rest)) : nil
        if let target = step.target { setExerciseExpanded(target, expanded: true, focus: true) }
    }

    /// A correction can change the rest without moving the lifter to another card.
    internal func linkedStep(after exerciseID: UUID, setID: UUID) -> (target: UUID?, rest: Int)? {
        guard let session = activeSession, let current = session.exercises.first(where: { $0.id == exerciseID }),
              let logged = current.sets.first(where: { $0.id == setID }), session.linkTitle(for: exerciseID) != nil else { return nil }
        let members = session.linkedExercises(for: exerciseID)
        guard let index = members.firstIndex(where: { $0.id == exerciseID }) else { return nil }
        // A warm-up left unchecked before a logged set was passed over, as in `nextSet`, and holds nothing up.
        // A skipped set is never waited for or moved on to.
        let pendingWarmups = members.filter { member in
            let logged = member.sets.lastIndex { $0.completedAt != nil } ?? -1
            return member.sets.indices.contains { $0 > logged && member.sets[$0].isPending && member.sets[$0].plan.kind == .warmup }
        }
        var target: SessionExercise?
        var rest = current.rest(after: logged, settings: settings)
        var chained = false
        if !pendingWarmups.isEmpty {
            target = pendingWarmups.first(where: { $0.id == exerciseID }) ?? pendingWarmups.first
        } else if logged.plan.kind == .warmup {
            target = members.first { $0.sets.contains(where: \.isPending) }
        } else if let index = current.pendingIndexAfterLastLog, current.sets[index].plan.kind.isFatigued {
            // Finish a drop/MYO chain before advancing to the next linked movement.
            target = current; chained = true
            if current.sets[index].plan.kind == .drop { rest = 0 }
        } else {
            // The members after this one, round to this one last.
            let order = Array(members.indices.dropFirst(index + 1)) + Array(members.indices.prefix(index + 1))
            // Straight sets waiting in an exercise's order before its next round, done between rounds.
            let waiting = order.first { members[$0].nextIsOutOfGroup && members[$0].hasRoundsLeft }
            if current.sets.firstIndex(where: { $0.id == setID }).map(current.isOutOfGroup) == true {
                // A set out of the rounds rests as the exercise does and starts no transition. Its exercise's
                // straight sets run on; then any other exercise's waiting ones, then the rounds where they left off.
                if current.nextIsOutOfGroup { target = current }
                else if let waiting { target = members[waiting] }
                else { target = Self.resumedRound(members) }
            } else if let next = order.first(where: { members[$0].hasRoundsLeft }) {
                if next > index {
                    target = members[next]; rest = current.transitionSeconds ?? 0
                } else {
                    // The round is over: straight sets waiting for the next round come first.
                    target = members[waiting ?? next]; rest = current.groupRestSeconds ?? current.restSeconds
                }
            } else {
                // Only straight sets are left: each exercise's in turn, after the round's rest.
                target = members.first { $0.sets.contains(where: \.isPending) }
                rest = current.groupRestSeconds ?? current.restSeconds
            }
        }
        // The rest shown under a set (`setRest`, its own or none before a drop) is the rest that runs, in place of a
        // transition or a round's rest. Otherwise, as unlinked, a miss takes the longer rest, except after a warm-up
        // and in a drop or MYO chain. A rest that gave way to a skipped chain is not the set's own.
        if let own = current.setRest(after: logged) { rest = own }
        else if logged.plan.kind != .warmup, !chained, let fail = current.failRest(after: logged, settings: settings) { rest = max(rest, fail) }
        return (target?.id, rest)
    }

    /// After straight sets, the rounds carry on from the last set done in them, with the next exercise round from it
    /// that has a round left, or from the first exercise when no round has been done. With no rounds left, the first
    /// exercise with straight sets still to do.
    private static func resumedRound(_ members: [SessionExercise]) -> SessionExercise? {
        var last: (member: Int, date: Date)?
        for (m, member) in members.enumerated() {
            for (s, set) in member.sets.enumerated() where set.plan.kind != .warmup && !member.isOutOfGroup(at: s) {
                // Sets logged together go by the order of the group.
                if let date = set.completedAt, date >= last?.date ?? .distantPast { last = (m, date) }
            }
        }
        let start = last.map { $0.member + 1 } ?? 0
        let order = Array(members.indices.dropFirst(start)) + Array(members.indices.prefix(start))
        if let next = order.first(where: { members[$0].hasRoundsLeft }) { return members[next] }
        return members.first { $0.sets.contains(where: \.isPending) }
    }

    /// Takes a set of a superset or circuit out of the rounds, to be done on its own with its exercise's rest, or puts
    /// it back in. Warm-ups, drops and MYO mini-sets keep their own rules and cannot leave.
    mutating func setSessionSetOutOfGroup(_ out: Bool, exerciseID: UUID, setID: UUID) throws {
        guard let session = activeSession, session.linkTitle(for: exerciseID) != nil,
              let e = session.exercises.firstIndex(where: { $0.id == exerciseID }),
              let s = session.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { throw TrainingError.invalid("Set unavailable.") }
        guard session.exercises[e].sets[s].plan.canLeaveGroup else {
            throw TrainingError.invalid("Warm-ups, drops and MYO mini-sets stay in their superset or circuit.")
        }
        activeSession!.exercises[e].sets[s].plan.setOutOfGroup(out)
    }
}

public extension SessionExercise {
    /// Whether the set at `index` is done on its own in a superset or circuit: one taken out of the rounds
    /// (`SetPlan.outOfGroup`), or a drop or MYO mini-set after one.
    func isOutOfGroup(at index: Int) -> Bool {
        guard sets.indices.contains(index) else { return false }
        var head = index
        while head > 0, sets[head].plan.kind.isFatigued { head -= 1 }
        return sets[head].plan.isOutOfGroup
    }
}

extension SessionExercise {
    /// The set done next, as `Session.nextSet` takes it: the first still to do after the last one logged, else the
    /// first still to do.
    var nextPendingIndex: Int? { pendingIndexAfterLastLog ?? sets.firstIndex(where: \.isPending) }
    /// The next set to do is out of the rounds.
    var nextIsOutOfGroup: Bool { nextPendingIndex.map(isOutOfGroup) ?? false }
    /// A set still to do in the rounds. Without sets out, any set still to do.
    var hasRoundsLeft: Bool { sets.indices.contains { sets[$0].isPending && !isOutOfGroup(at: $0) } }
}
