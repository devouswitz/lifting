import Foundation

/// A set in a workout that set a record for its lift (`TrainingData.liftRecords`).
public struct RecordSet: Equatable, Identifiable, Sendable {
    public var exerciseID: UUID
    public var setID: UUID
    public var name: String
    public var mode: ExerciseMode
    /// As entered; the added weight for bodyweight lifts.
    public var weight: Double?
    public var reps: Double
    public var kind: RecordKind
    /// Weight: the record weight. Estimated 1RM: the estimate. Reps: the rep count.
    public var value: Double
    /// The figure it beat, with the same meaning as `value`.
    public var previous: Double
    public var id: UUID { setID }
}

/// How a lift's top set moved from an earlier workout.
public enum LiftDifference: Equatable, Sendable {
    /// A different top load, in kilograms.
    case load(Double)
    /// The same top load, and this many more (or fewer) reps in the top set.
    case reps(Double)
    case same
}

/// The set to do next in a workout, and where it falls among the exercise's sets of its kind.
public struct NextSet: Equatable, Sendable {
    public var exercise: SessionExercise
    public var set: LoggedSet
    public var number: Int
    public var count: Int
}

/// Weights are kept in kilograms, so the same pounds reached two ways can differ in the last bit.
public func sameWeight(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.001 }
/// Rounds a load down to the increment. A pound weight in kilograms can land a hair under a whole step,
/// so the small allowance keeps 135 lb at 135 rather than one step lower.
public func roundDown(_ weight: Double, to increment: Double) -> Double {
    increment > 0 ? floor((weight + 0.000001) / increment) * increment : weight
}
/// A heavier set, or the same weight for more reps.
public func outlifts(_ a: (weight: Double, reps: Double), _ b: (weight: Double, reps: Double)) -> Bool {
    sameWeight(a.weight, b.weight) ? a.reps > b.reps : a.weight > b.weight
}

public extension LoggedSet {
    /// A completed working set with a weight and reps, the kind that can be a best.
    var lifted: (weight: Double, reps: Double)? {
        guard completedAt != nil, plan.kind != .warmup, let weight, weight > 0, let reps = repCount, reps >= 1 else { return nil }
        return (weight, reps)
    }
}

extension SessionExercise {
    /// Prefer the next row after the last logged set, even when an earlier warm-up is still unchecked.
    var pendingIndexAfterLastLog: Int? {
        let logged = sets.lastIndex { $0.completedAt != nil } ?? -1
        return sets[(logged + 1)...].firstIndex(where: \.isPending)
    }
}

public extension Session {
    /// The name of a workout started without a day. Such workouts share nothing but the name.
    static let unplannedName = "Workout"

    /// The set to do next: in the open exercise, else the first exercise with a set left, the first set still to
    /// do after the last logged one, so warm-ups passed over are not offered again. Skipped sets are never
    /// offered and are left out of the count. Warm-ups count among warm-ups and the rest among the rest:
    /// "Warm-up 1 of 2", "Set 3 of 4".
    var nextSet: NextSet? {
        func pending(_ item: SessionExercise) -> Bool { item.sets.contains(where: \.isPending) }
        guard let item = exercises.first(where: { $0.collapsed == false && pending($0) }) ?? exercises.first(where: pending) else { return nil }
        guard let index = item.nextPendingIndex else { return nil }
        let warmup = item.sets[index].plan.kind == .warmup
        let alike = item.sets.indices.filter { (item.sets[$0].plan.kind == .warmup) == warmup && !item.sets[$0].isSkipped }
        return NextSet(exercise: item, set: item.sets[index], number: (alike.firstIndex(of: index) ?? 0) + 1, count: alike.count)
    }
}

public extension TrainingData {
    /// The workout before this one on the same day: the same saved day, or the same name when it has no day.
    func previousSession(before session: Session) -> Session? {
        guard session.skipped != true, session.routineID != nil || session.name != Session.unplannedName else { return nil }
        return sessions.filter {
            $0.id != session.id && $0.skipped != true && $0.startedAt < session.startedAt
                && $0.routineID == session.routineID && (session.routineID != nil || $0.name == session.name)
        }.max { $0.startedAt < $1.startedAt }
    }

    /// The workout's records, in workout order: per lift, weight, then estimated 1RM, then reps. Each is judged
    /// against earlier workouts only, so a later best does not unmake one.
    func records(in session: Session) -> [RecordSet] {
        guard session.skipped != true else { return [] }
        var records: [LiftRecord] = []
        for id in Self.liftOrder(session) {
            guard let mode = session.exercises.first(where: { $0.exerciseID == id && $0.mode != .cardio })?.mode else { continue }
            let lift = liftSessions(exerciseID: id, mode: mode)
            guard let index = lift.firstIndex(where: { $0.id == session.id }) else { continue }
            records += Self.liftRecords(Array(lift[...index]), exerciseID: id, mode: mode).filter { $0.sessionID == session.id }
        }
        return Self.recordSets(records, in: session)
    }

    /// The running workout's records so far, judged as `records(in:)` will judge them once it is saved, so the star
    /// on a set while lifting is the one History shows. `history` gives a lift's saved workouts logged as the type
    /// the workout judges it as, oldest first (`liftSessions(exerciseID:mode:)`), which a caller can keep from one
    /// logged set to the next.
    func records(inRunning session: Session, now: Date = Date(), history: (UUID, ExerciseMode) -> [LiftSession]) -> [RecordSet] {
        var running = session
        // Saved, it takes the weigh-in in effect when it ends, as `sessionBodyWeight` gives it.
        running.bodyWeight = running.bodyWeight ?? sessionBodyWeight(at: now)
        // The workout on its own, so its sets are gathered exactly as a saved workout's are.
        var alone = TrainingData(); alone.sessions = [running]
        var records: [LiftRecord] = []
        for id in Self.liftOrder(session) {
            guard let mode = session.exercises.first(where: { $0.exerciseID == id && $0.mode != .cardio })?.mode,
                  let now = alone.liftSessions(exerciseID: id, mode: mode).first else { continue }
            let earlier = history(id, mode).filter { $0.id != session.id && $0.date < session.startedAt }
            records += Self.liftRecords(earlier + [now], exerciseID: id, mode: mode).filter { $0.sessionID == session.id }
        }
        return Self.recordSets(records, in: session)
    }

    /// Strength and bodyweight lifts in the order the workout first has them.
    static func liftOrder(_ session: Session) -> [UUID] {
        var seen: Set<UUID> = []
        return session.exercises.filter { $0.mode != .cardio && seen.insert($0.exerciseID).inserted }.map(\.exerciseID)
    }

    /// A workout's records as its summary lists them, in workout order.
    static func recordSets(_ records: [LiftRecord], in session: Session) -> [RecordSet] {
        let order = liftOrder(session), kinds: [RecordKind] = [.weight, .estimatedMax, .reps]
        return records.filter { $0.sessionID == session.id }.sorted {
            let left = order.firstIndex(of: $0.exerciseID) ?? 0, right = order.firstIndex(of: $1.exerciseID) ?? 0
            return left != right ? left < right : (kinds.firstIndex(of: $0.kind) ?? 0) < (kinds.firstIndex(of: $1.kind) ?? 0)
        }.compactMap { record in
            guard let item = session.exercises.first(where: { $0.exerciseID == record.exerciseID && $0.sets.contains { $0.id == record.id } }) else { return nil }
            return RecordSet(exerciseID: record.exerciseID, setID: record.id, name: item.name, mode: item.mode, weight: record.set.weight, reps: record.set.reps,
                             kind: record.kind, value: record.value, previous: record.previous)
        }
    }

    /// The same lift in an earlier workout: the same track, else the same exercise.
    static func sameLift(as item: SessionExercise, in session: Session) -> SessionExercise? {
        let logged = session.exercises.filter { $0.mode == item.mode && $0.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup } }
        return logged.first { $0.variantID == item.variantID } ?? logged.first { $0.exerciseID == item.exerciseID }
    }

    /// The difference between two workouts' top sets. A different load is the change in load; the same load
    /// is the change in the top set's reps, so a workout cut short reads as the best set it did, not as fewer
    /// total reps. A lift with no load compares its set with the most reps. Nil when either has no working set
    /// with reps.
    static func difference(_ item: SessionExercise, from earlier: SessionExercise) -> LiftDifference? {
        guard item.mode == earlier.mode, let top = topSet(item.comparableSets), let previous = topSet(earlier.comparableSets) else { return nil }
        let load = (top.weight ?? 0) - (previous.weight ?? 0)
        if !sameWeight(top.weight ?? 0, previous.weight ?? 0) { return .load(load) }
        let reps = (top.repCount ?? 0) - (previous.repCount ?? 0)
        return reps == 0 ? .same : .reps(reps)
    }

    private static func topSet(_ sets: [LoggedSet]) -> LoggedSet? {
        var top: LoggedSet?
        for set in sets {
            guard let held = top else { top = set; continue }
            let weight = set.weight ?? 0, heldWeight = held.weight ?? 0
            if weight > heldWeight + 0.001 || (sameWeight(weight, heldWeight) && (set.repCount ?? 0) > (held.repCount ?? 0)) { top = set }
        }
        return top
    }
}

public extension SessionExercise {
    /// Completed working sets with a rep count. Drops and MYO mini-sets are done fatigued and left out.
    var comparableSets: [LoggedSet] {
        sets.filter { $0.completedAt != nil && ![.warmup, .drop, .myoMini].contains($0.plan.kind) && ($0.reps ?? 0) > 0 }
    }
}
