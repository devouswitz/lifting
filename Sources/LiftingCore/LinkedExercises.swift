import Foundation

public extension Session {
    func linkedExercises(for id: UUID) -> [SessionExercise] {
        guard let key = exercises.first(where: { $0.id == id })?.group, !key.isEmpty else { return [] }
        let members = exercises.filter { $0.group == key }
        return Set(members.map { $0.slotID ?? $0.id }).count > 1 ? members : []
    }
    func linkTitle(for id: UUID) -> String? {
        let members = linkedExercises(for: id)
        guard !members.isEmpty else { return nil }
        let count = Set(members.map { $0.slotID ?? $0.id }).count
        return count > 2 ? "Circuit" : "Superset"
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
        guard let session = activeSession, ids.count >= 2, ids.isSubset(of: Set(session.exercises.map(\.id))),
              (0...86400).contains(rest), (0...86400).contains(transition) else { throw TrainingError.invalid("Choose at least two exercises and valid rest times.") }
        if let old, !old.isEmpty { unlinkSessionGroup(old, saveFuture: saveFuture) }
        let key = UUID().uuidString
        for i in activeSession!.exercises.indices where ids.contains(activeSession!.exercises[i].id) {
            activeSession!.exercises[i].group = key; activeSession!.exercises[i].groupRestSeconds = rest; activeSession!.exercises[i].transitionSeconds = transition
        }
        unlinkLoneSessionMembers(of: Set(session.exercises.filter { ids.contains($0.id) }.compactMap(\.group)))
        if saveFuture, let routineID = session.routineID {
            let slots = Set(session.exercises.filter { ids.contains($0.id) }.compactMap(\.slotID))
            guard session.exercises.filter({ ids.contains($0.id) }).allSatisfy({ $0.slotID != nil }), slots.count >= 2 else { throw TrainingError.invalid("Save added exercises to the day before linking future sessions.") }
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
            }
        }
    }
    /// The rests a superset made without opening its settings starts with: 90 seconds between rounds, none between exercises.
    static let quickLinkRest = 90

    /// Links an exercise with the one above it for this workout: into that one's superset or circuit when it has
    /// one, keeping its rests, else as a new superset.
    mutating func linkSessionExerciseToAbove(_ id: UUID) throws {
        guard let session = activeSession, let index = session.exercises.firstIndex(where: { $0.id == id }), index > 0 else {
            throw TrainingError.invalid("There is no exercise above to link with.")
        }
        let above = session.exercises[index - 1]
        if let key = above.group, !key.isEmpty, session.linkTitle(for: above.id) != nil {
            activeSession!.exercises[index].group = key
            activeSession!.exercises[index].groupRestSeconds = above.groupRestSeconds
            activeSession!.exercises[index].transitionSeconds = above.transitionSeconds
            if let left = session.exercises[index].group { unlinkLoneSessionMembers(of: [left]) }
        } else {
            try linkSessionExercises([above.id, id], rest: Self.quickLinkRest)
        }
    }

    /// Takes one exercise out of its superset or circuit for this workout. A partner left on its own is unlinked too.
    mutating func unlinkSessionExercise(_ id: UUID) {
        guard let index = activeSession?.exercises.firstIndex(where: { $0.id == id }), let key = activeSession!.exercises[index].group, !key.isEmpty else { return }
        let left = activeSession!.exercises.indices.filter { $0 != index && activeSession!.exercises[$0].group == key }
        for i in [index] + (left.count == 1 ? left : []) {
            activeSession!.exercises[i].group = nil; activeSession!.exercises[i].groupRestSeconds = nil; activeSession!.exercises[i].transitionSeconds = nil
        }
    }

    /// Unlinks an exercise left on its own in one of these groups, which would otherwise keep a group and rests no link shows.
    private mutating func unlinkLoneSessionMembers(of groups: Set<String>) {
        for group in groups where !group.isEmpty {
            let left = activeSession!.exercises.indices.filter { activeSession!.exercises[$0].group == group }
            guard left.count == 1, let i = left.first else { continue }
            activeSession!.exercises[i].group = nil; activeSession!.exercises[i].groupRestSeconds = nil; activeSession!.exercises[i].transitionSeconds = nil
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
        } else if let index = current.pendingIndexAfterLastLog, [.drop, .myoMini].contains(current.sets[index].plan.kind) {
            // Finish a drop/MYO chain before advancing to the next linked movement.
            target = current; chained = true
            if current.sets[index].plan.kind == .drop { rest = current.setRest(after: logged) ?? 0 }
        } else {
            let order = Array(members.indices.dropFirst(index + 1)) + Array(members.indices.prefix(index + 1))
            if let next = order.first(where: { i in members[i].sets.contains(where: \.isPending) }) {
                target = members[next]
                rest = next <= index ? (current.groupRestSeconds ?? current.restSeconds) : (current.transitionSeconds ?? 0)
            } else { rest = current.groupRestSeconds ?? current.restSeconds }
        }
        // As unlinked: a set's own rest, warm-up rest, and the step into a drop or mini-set are kept after a miss.
        // A rest that gave way to a skipped chain is not the set's own (`setRest`).
        if current.setRest(after: logged) == nil, logged.plan.kind != .warmup, !chained, let fail = current.failRest(after: logged, settings: settings) { rest = max(rest, fail) }
        return (target?.id, rest)
    }
}
