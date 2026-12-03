import SwiftUI
import LiftingCore

/// Pieces of a finished workout's summary (`SessionDetail`): records by kind, sets by muscle, and each
/// exercise against last time.
enum WorkoutSummaryText {
    /// Non-warm-up sets completed, the measure two workouts' totals are compared on.
    static func workSets(_ session: Session) -> Int {
        session.exercises.flatMap(\.sets).filter { $0.completedAt != nil && $0.plan.kind != .warmup }.count
    }

    /// Totals are compared only when this workout did at least three quarters of the other's work, so a short
    /// workout is not measured against a long one.
    static func comparable(_ session: Session, with earlier: Session) -> Bool {
        Double(workSets(session)) >= 0.75 * Double(workSets(earlier))
    }

    /// "2 sets have no reps and are not in volume."
    static func setsWithoutReps(_ session: Session) -> String? {
        let count = session.exercises.filter { $0.mode != .cardio }.flatMap(\.sets)
            // Timed sets, such as a plank, are measured in time instead.
            .filter { $0.completedAt != nil && $0.plan.kind != .warmup && $0.reps == nil && $0.seconds == nil && $0.meters == nil }.count
        guard count > 0 else { return nil }
        return count == 1 ? "1 set has no reps and is not in volume." : "\(count) sets have no reps and are not in volume."
    }

    /// "Chest 7 · Shoulders 5 · Triceps 5", the most sets first, secondary muscles at half when that is on.
    static func setsByMuscle(_ session: Session, data: TrainingData) -> String? {
        var sets: [String: Double] = [:]
        for item in session.exercises where item.mode != .cardio {
            let count = Double(item.sets.filter { $0.completedAt != nil && $0.plan.kind != .warmup }.count)
            guard count > 0 else { continue }
            let muscles = data.muscles(of: item)
            sets[muscles.primary, default: 0] += count
            if data.settings.countsSecondaryMuscles { for name in muscles.secondary { sets[name, default: 0] += count / 2 } }
        }
        guard !sets.isEmpty else { return nil }
        let order = MuscleGroups.sorted(Array(sets.keys))
        return order.enumerated().sorted { sets[$0.element]! != sets[$1.element]! ? sets[$0.element]! > sets[$1.element]! : $0.offset < $1.offset }
            .map { "\($0.element) \(number(sets[$0.element]!, decimals: 1))" }.joined(separator: " · ")
    }

    /// A record as the summary lists it: "Bench press 190 lb × 7 · heaviest, up from 185".
    static func record(_ record: RecordSet, unit: WeightUnit) -> (set: String, kind: String) {
        let set = "\(record.name) \(recordWeightText(record.weight, mode: record.mode, unit: unit)) × \(record.reps)"
        switch record.kind {
        case .weight: return (set, "heaviest, up from \(number(unit.display(record.previous)))")
        case .estimatedMax: return (set, "est. 1RM \(number(unit.display(record.value), decimals: 0)), up from \(number(unit.display(record.previous), decimals: 0))")
        case .reps: return (set, "most reps at \(recordWeightText(record.weight, mode: record.mode, unit: unit)), up from \(Int(record.previous))")
        }
    }

    /// Working sets with repeated weights folded: "190 × 7, 7, 6, 6", "185 × 8, 190 × 6", "BW × 12, 10".
    static func folded(_ sets: [LoggedSet], mode: ExerciseMode, unit: WeightUnit) -> String {
        var groups: [(weight: Double?, reps: [Int])] = []
        for set in sets {
            if let last = groups.last, sameWeight(last.weight ?? 0, set.weight ?? 0) { groups[groups.count - 1].reps.append(set.reps ?? 0) }
            else { groups.append((set.weight, [set.reps ?? 0])) }
        }
        return groups.map { group in
            let reps = group.reps.map(String.init).joined(separator: ", ")
            if mode == .bodyweight { return "\(loadText(group.weight, mode: .bodyweight, unit: unit) ?? "BW") × \(reps)" }
            guard let weight = group.weight, weight > 0 else { return reps }
            return "\(number(unit.display(weight))) × \(reps)"
        }.joined(separator: ", ")
    }

    /// "+5 lb", "−2 reps", "Same".
    static func difference(_ difference: LiftDifference, unit: WeightUnit) -> String {
        switch difference {
        case .same: return "Same"
        case .load(let change): return "\(change > 0 ? "+" : "−")\(number(unit.display(abs(change)))) \(unit.rawValue)"
        case .reps(let change): return "\(change > 0 ? "+" : "−")\(counted(abs(change), "rep"))"
        }
    }
}

/// Under an exercise in a workout's summary: what the same lift did last time, and how the top set moved.
struct LastTimeLine: View {
    let item: SessionExercise
    let earlier: Session
    let unit: WeightUnit
    var body: some View {
        if let before = TrainingData.sameLift(as: item, in: earlier), !before.comparableSets.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Last time, \(shortDate(earlier.startedAt)) · \(WorkoutSummaryText.folded(before.comparableSets, mode: item.mode, unit: unit))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if let difference = TrainingData.difference(item, from: before) {
                    Text(WorkoutSummaryText.difference(difference, unit: unit)).font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("history.lastTime")
        }
    }
}
