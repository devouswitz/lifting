import Foundation
import LiftingCore

// One way to write sets, durations, and records everywhere outside the live workout.

// MARK: Sets

/// One set: "195 lb × 8". Bodyweight sets as entered: "BW × 12", "+25 lb × 8".
func setText(weight: Double?, reps: Int, mode: ExerciseMode, unit: WeightUnit) -> String {
    "\(recordWeightText(weight, mode: mode, unit: unit)) × \(reps)"
}

/// A logged set as one set reads: "195 lb × 8", "BW × 12", "20:00 · 3.2 km", with "· RPE 8" when one was
/// entered. A set still to do shows the range it aims for ("195 lb × 6–8"). `unitLabel` false leaves the unit
/// out where a column header already names it ("195 × 8").
func setText(_ set: LoggedSet, mode: ExerciseMode, unit: WeightUnit, rpe: Bool = true, unitLabel: Bool = true) -> String {
    let load = loadText(set.weight, mode: mode, unit: unit).map { !unitLabel || (mode == .bodyweight && $0 == "BW") ? $0 : "\($0) \(unit.rawValue)" }
    // A count, else for a set still to do the range it aims for; a set done without a count shows a dash.
    let count = set.reps.map(String.init) ?? (set.completedAt == nil ? untypedTarget(set.plan) : set.plan.repTarget.map { _ in "–" })
    var parts: [String] = []
    if let count { parts.append(load.map { "\($0) × \(count)" } ?? (count == "–" ? count : "\(count) reps")) } else if let load { parts.append(load) }
    if let seconds = set.seconds { parts.append(clockText(seconds)) }
    if let meters = set.meters { parts.append(distanceText(meters)) }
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
        if let reps = set.reps { count = String(reps) }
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
    if seconds < 59.5 { return "\(Int(seconds.rounded())) s" }
    let minutes = Int((seconds / 60).rounded())
    guard minutes >= 60 else { return "\(minutes) min" }
    return minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min"
}

/// A change in a total time: "+12 min", "−1 h 5 min", "+30 s", or "same" when it rounds to nothing.
func durationChange(_ seconds: Double) -> String {
    let text = durationText(abs(seconds))
    return text == "0 s" ? "same" : "\(seconds > 0 ? "+" : "−")\(text)"
}

// MARK: Records

/// What a record beat, by kind, with units: "Heaviest, up 5 lb", "Est. 1RM 287 lb, up 7 lb",
/// "Most reps at 190 lb, up 1 rep".
func recordText(_ kind: RecordKind, value: Double, previous: Double, weight: Double?, mode: ExerciseMode, unit: WeightUnit) -> String {
    switch kind {
    case .weight: return "Heaviest, up \(riseText(unit.display(value) - unit.display(previous))) \(unit.rawValue)"
    case .estimatedMax: return "Est. 1RM \(estimateText(value, unit: unit)), up \(riseText(unit.display(value) - unit.display(previous))) \(unit.rawValue)"
    case .reps: return "Most reps at \(recordWeightText(weight, mode: mode, unit: unit)), up \(counted(Int(value - previous), "rep"))"
    }
}

/// The size of a rise: whole from 1 up, one decimal below.
private func riseText(_ value: Double) -> String { number(value, decimals: abs(value) < 1 ? 1 : 0) }
