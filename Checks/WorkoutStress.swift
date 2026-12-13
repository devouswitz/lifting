import Foundation

/// Reproducible mixed workout edits on disposable libraries. Run scripts/check.sh --stress [count] [first seed].
@main
enum WorkoutStress {
    /// SplitMix64 keeps a failure reproducible from the seed printed by the runner.
    private struct Generator: RandomNumberGenerator {
        var value: UInt64
        mutating func next() -> UInt64 {
            value &+= 0x9e3779b97f4a7c15
            var word = value
            word = (word ^ (word >> 30)) &* 0xbf58476d1ce4e5b9
            word = (word ^ (word >> 27)) &* 0x94d049bb133111eb
            return word ^ (word >> 31)
        }
        mutating func pick(_ count: Int) -> Int { Int.random(in: 0..<count, using: &self) }
    }

    /// A propagated load must not overwrite a manual entry or alter a set that was already logged.
    private static func checkEntries(in before: Session, after: Session?, except edited: UUID?) throws {
        guard let after else { throw TrainingError.invalid("Workout disappeared.") }
        for item in before.exercises {
            let current = after.exercises.first { $0.id == item.id }
            for set in item.sets where set.id != edited && (set.completedAt != nil || set.weightIsEdited == true || set.repSource == .entered) {
                let updated = current?.sets.first(where: { $0.id == set.id })
                if let updated, set.weightIsEdited == true, updated.weight != set.weight {
                    throw TrainingError.invalid("Manual weight changed in \(item.name).")
                }
                if let updated, set.repSource == .entered, updated.repCount != set.repCount || updated.repSource != .entered {
                    throw TrainingError.invalid("Entered reps changed in \(item.name).")
                }
                guard set.completedAt != nil else { continue }
                guard let copy = updated,
                      copy.completedAt == set.completedAt, copy.weight == set.weight, copy.repCount == set.repCount,
                      copy.rpe == set.rpe, copy.seconds == set.seconds, copy.meters == set.meters else {
                    throw TrainingError.invalid("Another logged set changed in \(item.name).")
                }
            }
        }
    }

    private static func run(seed: Int) throws -> Int {
        var random = Generator(value: UInt64(seed))
        var data = TrainingData.starter(unit: seed.isMultiple(of: 2) ? .lb : .kg)
        var backoff = CustomSetType(name: "Back-off", badge: "B").starting(from: .working)
        backoff.weight = .lighter
        backoff.percent = Double([10, 20, 25, 50][seed % 4])
        backoff.noRestBefore = seed.isMultiple(of: 2)
        let useBackoff = seed % 5 == 4
        if useBackoff { try data.saveSetType(backoff) }
        let start = Date(timeIntervalSince1970: 1_777_777_777)
        try data.start(routineID: data.routines[random.pick(data.routines.count)].id, now: start)
        // None of the starter days has a bodyweight slot. Add one to exercise assistance and added weight.
        if seed % 5 == 4, let exercise = data.exercises.first(where: { $0.mode == .bodyweight }) {
            try data.addExerciseToSession(exercise.id)
        }
        var undo: (before: Session, after: Session)?
        for index in 0..<100 {
            let before = data
            guard let session = before.activeSession else { throw TrainingError.invalid("Workout disappeared.") }
            let now = start.addingTimeInterval(Double(10 * index + 1))
            let e = random.pick(session.exercises.count)
            let item = session.exercises[e]
            if item.sets.isEmpty { try data.addSessionSet(to: item.id); continue }
            let s = random.pick(item.sets.count)
            let set = item.sets[s]
            let action = random.pick(20)
            do {
                switch action {
                case 0...2 where item.mode == .cardio:
                    let amount = random.pick(3600)
                    if action == 0 { data.activeSession!.exercises[e].sets[s].seconds = Double(amount) }
                    else { data.activeSession!.exercises[e].sets[s].meters = Double(amount) * 2.5 }
                case 0...2:
                    let sign = item.mode == .bodyweight && action == 1 ? -1.0 : 1.0
                    let weight = sign * Double(random.pick(1400)) / 8
                    if action == 2, set.completedAt != nil, item.requiresWeight(set) {
                        let clear: Void? = try? data.setLoggedWeight(nil, exerciseID: item.id, setID: set.id)
                        guard clear == nil, data == before else { throw TrainingError.invalid("Cleared a checked weight.") }
                    } else {
                        try data.setLoggedWeight(action == 2 ? nil : weight, exerciseID: item.id, setID: set.id)
                    }
                case 3, 4:
                    let count = Double(random.pick(50)) / 2
                    try data.setLoggedReps(action == 4 && count == 0 && set.isPending ? nil : count, exerciseID: item.id, setID: set.id, now: now)
                case 5:
                    data.activeSession!.exercises[e].sets[s].rpe = Double(random.pick(21)) / 2
                case 6...8:
                    if set.isSkipped { data.restoreSessionSet(exerciseID: item.id, setID: set.id) }
                    else if item.needsWeight(set) { try data.setLoggedWeight(50, exerciseID: item.id, setID: set.id) }
                    else {
                        var previous = set
                        previous.completedAt = start.addingTimeInterval(-86400)
                        previous.reps = 1 + index % 15
                        let last = action == 6 ? previous : nil
                        try data.toggleSet(exerciseID: item.id, setID: set.id, now: now, previous: last)
                        let expected = set.isPending
                            ? (set.repCount ?? set.filledReps(previous: last))
                            : (set.repSource == .automatic ? set.plan.initialReps.map(Double.init) : set.repCount)
                        guard let updated = data.activeSession?.exercises.first(where: { $0.id == item.id })?.sets.first(where: { $0.id == set.id }),
                              updated.repCount == expected, (updated.completedAt != nil) == set.isPending else {
                            throw TrainingError.invalid("Checking or undoing the set changed its count.")
                        }
                        undo = nil
                    }
                case 9:
                    try data.addSessionSet(to: item.id, warmup: random.pick(3) == 0)
                case 10:
                    try data.duplicateSessionSet(exerciseID: item.id, setID: set.id)
                case 11:
                    data.skipSessionSet(exerciseID: item.id, setID: set.id)
                case 12:
                    data.moveSessionSet(exerciseID: item.id, setID: set.id, offset: random.pick(2) == 0 ? -1 : 1)
                case 13:
                    if item.sets.count > 1 { data.removeSessionSet(exerciseID: item.id, setID: set.id) }
                case 14:
                    if let pair = undo { data.undoSessionChange(from: pair.before, to: pair.after); undo = nil }
                case 15:
                    data.setWorkoutPaused(session.pausedAt == nil, now: now)
                case 16:
                    data.setAppUnit(data.settings.unit == .lb ? .kg : .lb)
                case 17:
                    if item.mode != .cardio {
                        try data.convertSessionSet(exerciseID: item.id, setID: set.id, to: random.pick(2) == 0 ? .drop : .myo)
                    }
                case 18:
                    // Half the time a linked set leaves its superset or circuit, or joins it again.
                    if index.isMultiple(of: 2), session.linkTitle(for: item.id) != nil, set.plan.canLeaveGroup {
                        try data.setSessionSetOutOfGroup(!set.plan.isOutOfGroup, exerciseID: item.id, setID: set.id)
                    } else if session.exercises.count > 1 {
                        let peer = session.exercises[(e + 1) % session.exercises.count]
                        try data.linkSessionExercises([item.id, peer.id], rest: 60, transition: 10)
                    }
                default:
                    var plan = set.plan
                    let reps = random.pick(20) + 1
                    plan.reps = reps
                    plan.repCeiling = reps + random.pick(5)
                    try data.setRepTarget(plan, exerciseID: item.id, setID: set.id)
                }
                if [10, 11, 13, 18].contains(action), let after = data.activeSession, after != session { undo = (session, after) }
                if index % 17 == 0 {
                    let bar = index % 34 == 0 ? data.settings.unit.kilograms(15) : nil
                    data.setExerciseBar(bar, exerciseID: item.exerciseID)
                }
                // Repeat a quick add with the same setup. The new rows must be
                // independent when the workout or its plan is saved and reopened.
                if index % 32 == 15, item.mode != .cardio {
                    let drop = item.mode == .strength && seed.isMultiple(of: 2)
                    let plans = data.techniqueDefaults(for: item.exerciseID).plans(drop ? .drop : .myo)
                    for _ in 0..<2 {
                        try data.applyTechnique(to: item.id, plans: plans, isDrop: drop, replaceRemaining: false, saveFuture: seed % 4 < 2)
                    }
                    // Checking the first set may have moved this exercise up the workout.
                    guard let target = data.activeSession?.exercises.first(where: { $0.id == item.id }),
                          Set(target.sets.suffix(2 * plans.count).map(\.plan.id)).count == 2 * plans.count else {
                        throw TrainingError.invalid("Repeated technique reused a set.")
                    }
                }
                if index % 32 == 23, useBackoff, item.mode == .strength {
                    for _ in 0..<2 { try data.addCustomSets(backoff, to: item.id) }
                    guard let target = data.activeSession?.exercises.first(where: { $0.id == item.id }),
                          target.sets.suffix(2).allSatisfy({ $0.isPending && $0.plan.customTypeID == backoff.id && $0.plan.isReduction }) else {
                        throw TrainingError.invalid("Custom back-off lost its load rule.")
                    }
                } else if index % 32 == 23, item.mode != .cardio {
                    try data.addTypedSet(to: item.id, kind: .failure)
                    guard let added = data.activeSession?.exercises.first(where: { $0.id == item.id })?.sets.last,
                          added.isPending, added.plan.kind == .failure, added.repSource == nil, added.reps == added.plan.initialReps else {
                        throw TrainingError.invalid("Failure set carried over the previous entry.")
                    }
                }
                // Also leave some exercise timers held or running through checks, undo,
                // relaunch and Finish. Keep the same random edit sequence for each seed.
                if index % 9 == 0, data.activeSession?.pausedAt == nil,
                   let timer = data.activeSession?.exercises.firstIndex(where: { $0.id == item.id }) {
                    var exercise = data.activeSession!.exercises[timer]
                    if exercise.timerStartedAt == nil {
                        exercise.timerStartedAt = now
                    } else if index.isMultiple(of: 3 * 9) {
                        if exercise.takeTimer(at: now) != nil, exercise.takeTimer(at: now) != nil {
                            throw TrainingError.invalid("Timer logged twice.")
                        }
                    } else {
                        exercise.pauseTimer(at: now)
                    }
                    data.activeSession!.exercises[timer] = exercise
                }
                data.refreshBars(since: before)
                try checkEntries(in: session, after: data.activeSession, except: action <= 8 || action == 13 ? set.id : nil)
                try data.validateEdit(from: before)
                if let next = data.activeSession?.nextSet, !next.set.isPending || next.number < 1 || next.number > next.count {
                    throw TrainingError.invalid("Invalid next set.")
                }
                if index % 12 == 11 {
                    let reopened = try LocalRepository.decode(LocalRepository.encode(data))
                    guard reopened.activeSession == data.activeSession, reopened.currentRestID == data.currentRestID,
                          reopened.restDeadline == data.restDeadline else { throw TrainingError.invalid("Workout or rest changed on restore.") }
                    data = reopened
                }
            } catch {
                throw TrainingError.invalid("Step \(index), action \(action), \(item.name). \(error.localizedDescription)")
            }
        }
        let end = start.addingTimeInterval(1200)
        guard data.activeSession?.includingTimedSets(at: end).completedSets != 0 else { return 0 }
        if seed.isMultiple(of: 3), let session = data.activeSession {
            try data.saveSessionPlans()
            try checkEntries(in: session, after: data.activeSession, except: nil)
            _ = try data.validated()
            if let dayID = session.routineID, let day = data.routine(dayID) {
                let shared = try RoutineCSV.decode(RoutineCSV.export(data, dayID: dayID)).content
                for slot in day.slots {
                    guard let plan = data.variant(slot.variantID), let copy = shared.variant(slot.variantID),
                          plan.resolvedWeights == copy.resolvedWeights,
                          plan.sets.map(\.bodyweightEntry) == copy.sets.map(\.bodyweightEntry),
                          plan.sets.map(\.repTarget) == copy.sets.map(\.repTarget) else {
                        throw TrainingError.invalid("Saved weights or targets changed in a day CSV.")
                    }
                }
            }
        }
        let preview = data.activeSession?.includingTimedSets(at: end)
        for item in preview?.exercises ?? [] where item.mode == .strength {
            if item.sets.contains(where: { $0.completedAt != nil && $0.plan.load != .none && $0.weight == nil }) {
                throw TrainingError.invalid("A checked strength set lost its weight in \(item.name).")
            }
        }
        try data.finish(now: end)
        guard let finished = data.sessions.first, finished.completedSets == preview?.completedSets,
              !finished.exercises.contains(where: \.hasTimer) else {
            throw TrainingError.invalid("Finish changed the set count or kept a timer.")
        }
        let saved = try LocalRepository.decode(LocalRepository.encode(data))
        var replica = DeviceSyncState()
        try replica.capture(saved)
        let logged = data.sessions.flatMap(\.exercises).flatMap(\.sets).filter { $0.completedAt != nil }
        func verify(_ copy: TrainingData, via path: String) throws {
            let sets = copy.sessions.flatMap(\.exercises).flatMap(\.sets).filter { $0.completedAt != nil }
            let byID = Dictionary(sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            guard byID.count == logged.count, sets.count == logged.count else { throw TrainingError.invalid("Lost or duplicated sets in \(path).") }
            for set in logged {
                guard let read = byID[set.id], read.repCount == set.repCount, read.weight == set.weight, read.rpe == set.rpe,
                      read.seconds == set.seconds, read.meters == set.meters else {
                    throw TrainingError.invalid("Changed \(set.plan.kind.rawValue) set in \(path).")
                }
            }
        }
        try verify(saved, via: "backup")
        try verify(LocalRepository.restoring(replica.encoded(), onto: TrainingData()), via: "sync")
        try verify(HistoryCSV.decode(HistoryCSV.export(saved)).content, via: "CSV")
        return logged.count
    }

    static func main() {
        let args = CommandLine.arguments.dropFirst()
        guard args.count <= 2, let count = Int(args.first ?? "100"), count > 0,
              let first = Int(args.dropFirst().first ?? "0"), first >= 0, count <= Int.max - first else {
            print("Usage: scripts/check.sh --stress [count] [first seed]")
            exit(2)
        }
        var logged = 0
        for seed in first..<(first + count) {
            do { logged += try run(seed: seed) }
            catch {
                print("Seed \(seed) failed. \(error.localizedDescription)")
                exit(1)
            }
        }
        print("\(count) scenarios, \(logged) logged sets, 0 failures")
    }
}
