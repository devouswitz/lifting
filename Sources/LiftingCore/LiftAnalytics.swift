import Foundation

/// Epley. Nil for a load of zero or less, or reps outside 1...cap.
public func estimatedMax(load: Double, reps: Double, cap: Int = 12) -> Double? {
    guard load > 0, reps >= 1, reps <= Double(cap) else { return nil }
    return reps == 1 ? load : load * (1 + reps / 30)
}
public func estimatedMax(load: Double, reps: Int, cap: Int = 12) -> Double? { estimatedMax(load: load, reps: Double(reps), cap: cap) }

/// A completed working set of a lift, with a rep count.
public struct LiftSet: Equatable, Sendable {
    public var setID: UUID
    /// As entered; the added weight for bodyweight lifts.
    public var weight: Double?
    /// What was moved: `SessionExercise.load(of:bodyWeight:)`.
    public var load: Double?
    public var reps: Double
    public var kind: SetKind
    /// The type the lift was logged as, which says what `weight` is after the exercise's type changes.
    public var mode: ExerciseMode
}

/// One workout's sets of a lift and the figures drawn from them.
public struct LiftSession: Identifiable, Equatable, Sendable {
    /// The session.
    public var id: UUID
    public var date: Date
    /// Completed, not warm-up, with reps, in logged order.
    public var sets: [LiftSet]
    /// Completed, not warm-up, with or without reps.
    public var setCount: Int
    public var setsWithoutReps: Int
    /// Load × reps where the load is known.
    public var volume: Double
    /// Heaviest load above zero, more reps breaking a tie, then the earlier set. This and the figures below
    /// leave out drop and MYO mini-sets.
    public var topSet: LiftSet?
    public var estimatedMax: Double?
    public var estimatedMaxSet: LiftSet?
    /// The same formula over sets of up to 30 reps, for lifts trained above 12.
    public var highRepMax: Double?
    public var highRepSet: LiftSet?
    /// Most reps in one set; 0 when no set has reps.
    public var mostReps: Double
    /// That set; of equals, the one with more entered weight.
    public var mostRepsSet: LiftSet?
}

/// What a lift's trend measures. A lift has one basis for its whole history, so a line never mixes measures.
public enum LiftBasis: Sendable {
    /// Estimated 1RM from sets of 12 reps or fewer.
    case estimatedMax
    /// The same estimate from sets of up to 30 reps: drawn as a trend, never printed as a 1RM.
    case highRep
    /// Most reps in a set, for lifts with no known load.
    case reps
}

public struct LiftPoint: Identifiable, Equatable, Sendable {
    /// The session.
    public var id: UUID
    public var date: Date
    /// Kilograms for an estimate, a rep count for `.reps`.
    public var value: Double
    public var light: Bool
    public init(id: UUID, date: Date, value: Double, light: Bool) { self.id = id; self.date = date; self.value = value; self.light = light }
}

public enum RecordKind: String, Codable, Sendable {
    case weight, estimatedMax, reps
}

/// A set that beat every earlier workout of its lift in one of three ways.
public struct LiftRecord: Identifiable, Equatable, Sendable {
    /// The set.
    public var id: UUID
    public var exerciseID: UUID
    public var sessionID: UUID
    public var date: Date
    public var kind: RecordKind
    public var set: LiftSet
    /// Weight: the record weight. Estimated 1RM: the estimate. Reps: the rep count.
    public var value: Double
    /// The figure it beat, with the same meaning as `value`.
    public var previous: Double
}

/// A lift's best of one kind, and the workout that set it: the first, when later workouts only matched it.
public struct LiftBest: Equatable, Sendable {
    /// Kilograms for a weight, estimate, or volume; a count for reps.
    public var value: Double
    public var sessionID: UUID
    public var date: Date
    /// The set, for a best set by one set; nil for a workout's volume.
    public var set: LiftSet?
    /// Sets that count toward the workout's volume, for a volume best.
    public var setCount: Int
}

/// A lift's all-time bests, judged as records are: across all its tracks, drop and MYO mini-sets left out of
/// the set bests.
public struct LiftBests: Equatable, Sendable {
    /// Highest estimated 1RM from a set of 12 reps or fewer.
    public var estimatedMax: LiftBest?
    /// Heaviest entered weight: the weight added when its set was logged as bodyweight (`LiftSet.mode`).
    public var weight: LiftBest?
    /// Most volume in one workout.
    public var volume: LiftBest?
    /// Most reps in one set, for a bodyweight lift, without assistance.
    public var reps: LiftBest?
    public init() {}
}

public extension TrainingData {
    /// A lift's workouts, oldest first. Skipped workouts and workouts with no completed non-warm-up set of the
    /// lift are left out. Every type the lift was logged as counts unless `mode` names one, as records do, judging
    /// bar weights and bodyweight loads apart after the exercise's type changes.
    func liftSessions(exerciseID: UUID, variantID: UUID? = nil, mode: ExerciseMode? = nil) -> [LiftSession] {
        sessions.filter { $0.skipped != true }.sorted { $0.startedAt < $1.startedAt }.compactMap { session in
            var lift = LiftSession(id: session.id, date: session.startedAt, sets: [], setCount: 0, setsWithoutReps: 0, volume: 0, mostReps: 0)
            for item in session.exercises where item.exerciseID == exerciseID && (mode == nil || item.mode == mode)
                && (variantID == nil || item.variantID == variantID) {
                for set in item.sets where set.completedAt != nil && set.plan.kind != .warmup {
                    lift.setCount += 1
                    let load = item.load(of: set, bodyWeight: session.bodyWeight)
                    // Volume counts a half rep, as the workout's total and the volume chart do.
                    if let load, let reps = set.repCount { lift.volume += load * reps }
                    guard let reps = set.repCount, reps >= 1 else { lift.setsWithoutReps += 1; continue }
                    lift.sets.append(LiftSet(setID: set.id, weight: set.weight, load: load, reps: reps, kind: set.plan.kind, mode: item.mode))
                }
            }
            guard lift.setCount > 0 else { return nil }
            // Drop and MYO mini-sets are done fatigued; a 12-rep drop after sets of 15 would read as the estimate.
            for set in lift.sets where set.kind != .drop && set.kind != .myoMini {
                if let load = set.load, load > 0 {
                    if TrainingData.heavier(set, than: lift.topSet) { lift.topSet = set }
                    if let estimate = TrainingData.estimate(set, cap: 12), estimate > (lift.estimatedMax ?? 0) + 0.001 { lift.estimatedMax = estimate; lift.estimatedMaxSet = set }
                    if let estimate = TrainingData.estimate(set, cap: 30), estimate > (lift.highRepMax ?? 0) + 0.001 { lift.highRepMax = estimate; lift.highRepSet = set }
                }
                if set.reps > lift.mostReps || (set.reps == lift.mostReps && (set.weight ?? 0) > (lift.mostRepsSet?.weight ?? 0) + 0.001) {
                    lift.mostReps = set.reps; lift.mostRepsSet = set
                }
            }
            return lift
        }
    }

    private static func estimate(_ set: LiftSet, cap: Int) -> Double? {
        set.load.flatMap { estimatedMax(load: $0, reps: set.reps, cap: cap) }
    }

    /// A heavier load, or the same load for more reps. Of two equal sets the earlier one stays on top.
    private static func heavier(_ set: LiftSet, than held: LiftSet?) -> Bool {
        guard let held, let heldLoad = held.load else { return true }
        let load = set.load ?? 0
        return load > heldLoad + 0.001 || (sameWeight(load, heldLoad) && set.reps > held.reps)
    }

    /// Estimated 1RM when at least half the sessions have one, else the high-rep estimate when at least half
    /// have that, else most reps.
    static func liftBasis(_ sessions: [LiftSession]) -> LiftBasis {
        let n = sessions.count
        let a = sessions.filter { $0.estimatedMax != nil }.count, b = sessions.filter { $0.highRepMax != nil }.count
        if a > 0, 2 * a >= n { return .estimatedMax }
        if b > 0, 2 * b >= n { return .highRep }
        return .reps
    }

    /// The measure a lift's card opens on, of the `measures` it has values for (`sessions` from `liftSessions`):
    /// estimated 1RM when that is the lift's basis, so a lift trained above 12 reps never opens on its few
    /// lower-rep days; otherwise top weight. A bodyweight lift opens on most reps in a set when it was done without
    /// added weight, or, off the estimate, when fewer than half its workouts added or took off weight.
    static func defaultMeasure(_ sessions: [LiftSession], mode: ExerciseMode, measures: [Metric]) -> Metric {
        let preferred: Metric
        if mode == .bodyweight && !measures.contains(.weight) { preferred = .topReps }
        else if liftBasis(sessions) == .estimatedMax { preferred = .estimatedMax }
        else if mode == .bodyweight { preferred = 2 * sessions.filter { $0.sets.contains { ($0.weight ?? 0) != 0 } }.count >= sessions.count ? .weight : .topReps }
        else { preferred = .weight }
        return measures.contains(preferred) ? preferred : measures.first ?? .topReps
    }

    /// The trend's points. Sessions with no value for the basis are left off. Light days are judged on the
    /// estimates, so a deload reads light and a higher-rep day at a lighter weight does not.
    static func liftPoints(_ sessions: [LiftSession], basis: LiftBasis) -> [LiftPoint] {
        let values: [(id: UUID, date: Date, value: Double)] = sessions.compactMap { session in
            let value: Double?
            switch basis {
            case .estimatedMax: value = session.estimatedMax
            case .highRep: value = session.highRepMax
            case .reps: value = session.mostReps > 0 ? session.mostReps : nil
            }
            return value.map { (session.id, session.date, $0) }
        }
        let light = basis == .reps ? [] : lightSessions(values: values)
        return values.map { LiftPoint(id: $0.id, date: $0.date, value: $0.value, light: light.contains($0.id)) }
    }

    /// Deloads and light days: values under `threshold` of the highest of the three sessions before them,
    /// light or not, within six weeks. Three light sessions in a row make the next one the baseline, and a
    /// return from a long break reads as the drop it is rather than as weeks of light days.
    static func lightSessions(values: [(id: UUID, date: Date, value: Double)], threshold: Double = 0.85) -> Set<UUID> {
        var light: Set<UUID> = []
        for index in values.indices {
            let window = values[max(0, index - 3)..<index].filter { values[index].date.timeIntervalSince($0.date) <= 42 * 86_400 }
            if let reference = window.map(\.value).max(), values[index].value < reference * threshold { light.insert(values[index].id) }
        }
        return light
    }

    /// The change over the regular points from `since`: a fraction for an estimate, a rep difference for `.reps`.
    /// Nil with fewer than two regular points.
    static func liftChange(_ points: [LiftPoint], basis: LiftBasis, since: Date = .distantPast) -> Double? {
        let regular = points.filter { !$0.light && $0.date >= since }
        guard regular.count >= 2, let first = regular.first, let last = regular.last else { return nil }
        if basis == .reps { return last.value - first.value }
        return first.value > 0 ? (last.value - first.value) / first.value : nil
    }

    /// Regular points after the best one, so 0 means the latest is the best. A lift trained five times since
    /// its best is stuck, whatever range is on screen. Nil with no regular points.
    static func sessionsSinceBest(_ points: [LiftPoint], lowerIsBetter: Bool = false) -> Int? {
        let regular = points.filter { !$0.light }
        guard var best = regular.first else { return nil }
        var since = 0
        for point in regular.dropFirst() {
            let better = lowerIsBetter ? point.value <= best.value + 0.001 : point.value >= best.value - 0.001
            if better { best = point; since = 0 } else { since += 1 }
        }
        return since
    }

    /// The lift's bests over `sessions` (`liftSessions`), each kept by the first workout that reached it.
    static func liftBests(_ sessions: [LiftSession], mode: ExerciseMode) -> LiftBests {
        var bests = LiftBests()
        func better(_ value: Double, than held: LiftBest?) -> Bool { value > (held?.value ?? 0) + 0.001 }
        for session in sessions {
            for set in session.sets where set.kind != .drop && set.kind != .myoMini {
                if let estimate = estimate(set, cap: 12), better(estimate, than: bests.estimatedMax) {
                    bests.estimatedMax = LiftBest(value: estimate, sessionID: session.id, date: session.date, set: set, setCount: 0)
                }
                if let weight = set.weight, weight > 0, better(weight, than: bests.weight)
                    || (bests.weight.map { sameWeight($0.value, weight) && session.id == $0.sessionID && set.reps > ($0.set?.reps ?? 0) } ?? false) {
                    bests.weight = LiftBest(value: weight, sessionID: session.id, date: session.date, set: set, setCount: 0)
                }
                if mode == .bodyweight, (set.weight ?? 0) >= 0, better(set.reps, than: bests.reps) {
                    bests.reps = LiftBest(value: set.reps, sessionID: session.id, date: session.date, set: set, setCount: 0)
                }
            }
            if session.volume > 0, better(session.volume, than: bests.volume) {
                bests.volume = LiftBest(value: session.volume, sessionID: session.id, date: session.date, set: nil, setCount: session.setCount)
            }
        }
        return bests
    }

    /// Records in date order, judged per lift across all its tracks against earlier sessions only.
    /// - Weight: the session's heaviest set, above every earlier one.
    /// - Estimated 1RM: the session's highest estimate (sets of 12 or fewer), above every earlier one.
    /// - Reps: more reps than any earlier set at that weight or heavier, at a weight used before.
    /// Drop and MYO mini-sets are done fatigued and never count. A set holds only the strongest kind it
    /// qualifies for, and the first session is the baseline.
    static func liftRecords(_ sessions: [LiftSession], exerciseID: UUID, mode: ExerciseMode) -> [LiftRecord] {
        // The weight that identifies a set: entered weight, which strength lifts need above zero. For
        // bodyweight lifts an empty entry is body weight, so more reps at body weight works without a weigh-in.
        func recordWeight(_ set: LiftSet) -> Double? {
            if mode == .bodyweight { return set.weight ?? 0 }
            guard let weight = set.weight, weight > 0 else { return nil }
            return weight
        }
        var heaviest: Double?, bestEstimate: Double?
        // Each weight used before, once, with the most reps done at it: all the rep check needs, and it stays as
        // short as the weights a lift has seen however many sets are logged.
        var earlier: [(weight: Double, reps: Double)] = []
        var records: [LiftRecord] = []
        for (index, session) in sessions.enumerated() {
            let eligible = session.sets.filter { $0.kind != .drop && $0.kind != .myoMini }
            let weighted = eligible.compactMap { set in recordWeight(set).map { (set: set, weight: $0) } }
            if index > 0 {
                var taken: Set<UUID> = []
                func record(_ kind: RecordKind, _ set: LiftSet, value: Double, previous: Double) {
                    guard taken.insert(set.setID).inserted else { return }
                    records.append(LiftRecord(id: set.setID, exerciseID: exerciseID, sessionID: session.id, date: session.date, kind: kind, set: set, value: value, previous: previous))
                }
                // Heaviest first, more reps breaking a tie, then the earlier set.
                var top: (set: LiftSet, weight: Double)?
                for entry in weighted {
                    guard let held = top else { top = entry; continue }
                    if entry.weight > held.weight + 0.001 || (sameWeight(entry.weight, held.weight) && entry.set.reps > held.set.reps) { top = entry }
                }
                if let top, let heaviest, top.weight > 0, top.weight > heaviest + 0.001 {
                    record(.weight, top.set, value: top.weight, previous: heaviest)
                }
                var highest: (set: LiftSet, value: Double)?
                for set in eligible {
                    guard let value = estimate(set, cap: 12) else { continue }
                    if value > (highest?.value ?? 0) + 0.001 { highest = (set, value) }
                }
                if let highest, let bestEstimate, highest.value > bestEstimate + 0.001, !taken.contains(highest.set.setID) {
                    record(.estimatedMax, highest.set, value: highest.value, previous: bestEstimate)
                }
                let repCandidates = weighted.compactMap { entry -> (set: LiftSet, weight: Double, previous: Double)? in
                    guard earlier.contains(where: { sameWeight($0.weight, entry.weight) }) else { return nil }
                    let previous = earlier.filter { $0.weight > entry.weight - 0.001 }.map(\.reps).max() ?? 0
                    return entry.set.reps > previous ? (entry.set, entry.weight, previous) : nil
                }
                if let best = repCandidates.max(by: { sameWeight($0.weight, $1.weight) ? $0.set.reps < $1.set.reps : $0.weight < $1.weight }),
                   !taken.contains(best.set.setID) {
                    record(.reps, best.set, value: best.set.reps, previous: best.previous)
                }
            }
            for entry in weighted {
                heaviest = max(heaviest ?? entry.weight, entry.weight)
                if let held = earlier.firstIndex(where: { sameWeight($0.weight, entry.weight) }) {
                    earlier[held].reps = max(earlier[held].reps, entry.set.reps)
                } else {
                    earlier.append((entry.weight, entry.set.reps))
                }
            }
            for set in eligible { if let value = estimate(set, cap: 12) { bestEstimate = max(bestEstimate ?? value, value) } }
        }
        return records
    }
}
