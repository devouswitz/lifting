import Foundation
import LiftingCore

// One way to write sets and durations everywhere outside the live workout.

// MARK: Sets

/// One set: "195 lb × 8". Bodyweight sets as entered: "BW × 12", "+25 lb × 8".
func setText(weight: Double?, reps: Double, mode: ExerciseMode, unit: WeightUnit) -> String {
    "\(recordWeightText(weight, mode: mode, unit: unit)) × \(repsText(reps))"
}

/// A logged count: "8", "8.5".
func repsText(_ count: Double) -> String { number(count, decimals: 2) }

/// A change in a reps total: "+12", "−0.5", or "same".
func repsDelta(_ value: Double) -> String {
    let change = (value * 100).rounded() / 100
    return change.rounded() == change ? delta(change) : "\(change > 0 ? "+" : "−")\(repsText(abs(change)))"
}

/// A set's weight with its unit: "190 lb", "BW", "+25 lb". A weighted set with no weight reads "0 lb".
func recordWeightText(_ weight: Double?, mode: ExerciseMode, unit: WeightUnit) -> String {
    loadTextWithUnit(weight ?? 0, mode: mode, unit: unit) ?? ""
}

/// `loadText` with its unit: "190 lb", "+25 lb", "−40 lb", or "BW", which takes none.
func loadTextWithUnit(_ kilograms: Double?, mode: ExerciseMode, unit: WeightUnit) -> String? {
    loadText(kilograms, mode: mode, unit: unit).map { $0 == "BW" ? $0 : "\($0) \(unit.rawValue)" }
}

/// An estimate, whole: estimates are not exact.
/// What a record beat: "up from 185 lb", "up from 190 × 7", or "est. 1RM 234 lb, up from 228".
func recordBeatenText(_ record: RecordSet, unit: WeightUnit) -> String {
    switch record.kind {
    case .weight: return "up from \(recordWeightText(record.previous, mode: record.mode, unit: unit))"
    case .reps: return "up from \(loadText(record.weight, mode: record.mode, unit: unit) ?? "BW") × \(repsText(record.previous))"
    case .estimatedMax: return "est. 1RM \(estimateText(record.value, unit: unit)), up from \(number(unit.display(record.previous), decimals: 0))"
    }
}

func estimateText(_ kilograms: Double, unit: WeightUnit) -> String { "\(number(unit.display(kilograms), decimals: 0)) \(unit.rawValue)" }

/// A logged set's reps as History and Progress show them: its count, else for a set still to do the range it aims
/// for ("8–12", "AMRAP"); a set done without a count shows a dash, never its target.
func loggedRepsText(_ set: LoggedSet) -> String? {
    set.repCount.map(repsText) ?? (set.completedAt == nil ? untypedTarget(set.plan) : set.plan.repTarget.map { _ in "–" })
}
/// A count of reps with its noun: "1 rep", "8 reps", "8–12 reps".
func repsCounted(_ count: String) -> String { "\(count) \(count == "1" ? "rep" : "reps")" }

/// A logged set as one set reads: "195 lb × 8", "BW × 12", "20:00 · 3.2 km", with "· RPE 8" when one was
/// entered. A set still to do shows the range it aims for ("195 lb × 6–8"). `unitLabel` false leaves the unit
/// out where a column header already names it ("195 × 8").
func setText(_ set: LoggedSet, mode: ExerciseMode, unit: WeightUnit, rpe: Bool = true, unitLabel: Bool = true) -> String {
    let load = unitLabel ? loadTextWithUnit(set.weight, mode: mode, unit: unit) : loadText(set.weight, mode: mode, unit: unit)
    let count = loggedRepsText(set)
    var parts: [String] = []
    if let count { parts.append(load.map { "\($0) × \(count)" } ?? (count == "–" ? count : repsCounted(count))) } else if let load { parts.append(load) }
    if let seconds = set.seconds { parts.append(clockText(seconds)) }
    if let meters = set.meters { parts.append(unitLabel ? distanceText(meters) : distanceNumber(meters)) }
    if rpe, let value = set.rpe { parts.append("RPE \(number(value))") }
    return parts.joined(separator: " · ")
}

/// Sets in order, the weight written once for each run of sets at it: "195 × 8, 8, 7", "185 × 8, 190 × 6",
/// "BW × 12, 10". A single set reads as one set, with its unit: "195 lb × 8". A drop or MYO set and an
/// entered RPE follow their count: "155 × 10 (drop)", "190 × 7 (RPE 8.5)". Timed and distance sets list their
/// time and distance: "20:00 · 3.2 km". `rpe` false leaves entered RPEs out.
func setsText(_ sets: [LoggedSet], mode: ExerciseMode, unit: WeightUnit, rpe: Bool = true) -> String {
    if sets.count == 1, let set = sets.first, set.reps != nil, set.plan.kind == .working || set.plan.kind == .failure, set.seconds == nil, set.meters == nil {
        return setText(set, mode: mode, unit: unit, rpe: rpe)
    }
    var runs: [(load: String?, counts: [String])] = []
    for set in sets {
        let load = loadText(set.weight, mode: mode, unit: unit)
        var count: String
        if let reps = set.repCount { count = repsText(reps) }
        else if set.seconds != nil || set.meters != nil { count = [set.seconds.map(clockText), set.meters.map(distanceText)].compactMap { $0 }.joined(separator: " · ") }
        else { count = "–" }
        let notes = [kindNote(set.plan.kind), rpe ? set.rpe.map { "RPE \(number($0))" } : nil].compactMap { $0 }
        if !notes.isEmpty { count += " (\(notes.joined(separator: ", ")))" }
        // A set with no load, such as a run, stands on its own.
        if let last = runs.last, last.load == load, load != nil { runs[runs.count - 1].counts.append(count) }
        else { runs.append((load, [count])) }
    }
    return runs.map { run in
        let counts = run.counts.joined(separator: ", ")
        guard let load = run.load, load != "0" else { return counts }
        return "\(load) × \(counts)"
    }.joined(separator: ", ")
}

/// A logged exercise's completed sets past the warm-ups (or the warm-ups, when nothing else was done).
func setsText(_ item: SessionExercise, unit: WeightUnit) -> String {
    let completed = item.sets.filter { $0.completedAt != nil }
    let working = completed.filter { $0.plan.kind != .warmup }
    let sets = working.isEmpty ? completed : working
    return sets.isEmpty ? "No sets" : setsText(sets, mode: item.mode, unit: unit)
}

private func kindNote(_ kind: SetKind) -> String? {
    switch kind {
    case .working, .failure: return nil
    case .warmup: return "warm-up"
    case .drop: return "drop"
    case .myoActivation: return "MYO"
    case .myoMini: return "mini-set"
    }
}

// MARK: Durations

/// A total time: "1 h 10 min", "2 h", "52 min", or "45 s" under a minute. A clock that is running stays a clock.
func durationText(_ seconds: Double) -> String {
    let seconds = max(0, seconds)
    // Finish and the history clock agree when both show individual seconds.
    if seconds <= 59 { return "\(Int(seconds.rounded(.up))) s" }
    guard let minutes = Int(exactly: (seconds / 60).rounded()) else { return "–" }
    guard minutes >= 60 else { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

/// A logged exercise's completed sets past the warm-ups (or the warm-ups, when nothing else was done), with
/// matching sets grouped: "3 × 8 · 190 lb".
func loggedExerciseSummary(_ exercise: SessionExercise, unit: WeightUnit) -> String {
    let completed = exercise.sets.filter { $0.completedAt != nil }
    let working = completed.filter { $0.plan.kind != .warmup }
    let sets = working.isEmpty ? completed : working
    guard !sets.isEmpty else { return "0 sets" }
    var groups: [[LoggedSet]] = []
    for set in sets {
        if let last = groups.last?.last,
           last.weight == set.weight, last.repCount == set.repCount, last.seconds == set.seconds,
           last.meters == set.meters, last.rpe == set.rpe, last.plan.kind == set.plan.kind,
           (set.reps != nil || last.plan.repTarget == set.plan.repTarget) {
            groups[groups.count - 1].append(set)
        } else { groups.append([set]) }
    }
    return groups.map { group in
        guard let set = group.first else { return "" }
        var parts: [String] = []
        // Sets done without a count read as sets: "2 sets · 135 lb".
        if let count = loggedRepsText(set), count != "–" { parts.append("\(group.count) × \(count)") }
        else if group.count > 1 || (set.seconds == nil && set.meters == nil && set.weight == nil) { parts.append(counted(group.count, "set")) }
        if let weight = set.weight, let load = loadText(weight, mode: exercise.mode, unit: unit), load != "BW" { parts.append("\(load) \(unit.rawValue)") }
        if let seconds = set.seconds { parts.append(clockText(seconds)) }
        if let meters = set.meters { parts.append(distanceText(meters)) }
        if let rpe = set.rpe { parts.append("RPE \(number(rpe))") }
        switch set.plan.kind {
        case .working: break
        case .warmup: parts.append("Warm-up")
        case .drop: parts.append("Drop")
        case .myoActivation: parts.append("Activation")
        case .myoMini: parts.append("Mini-set")
        case .failure: parts.append("Failure")
        }
        return parts.joined(separator: " · ")
    }.joined(separator: "\n")
}
