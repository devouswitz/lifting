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

/// A set total, which a type counted as half can make fractional: "12", "12.5".
func setTotal(_ value: Double) -> String { number(value, decimals: 2) }
/// "12.5 sets", "1 set".
func countedSets(_ value: Double) -> String { "\(setTotal(value)) \(setTotal(value) == "1" ? "set" : "sets")" }

/// A change in a reps or sets total: "+12", "−0.5", or "same".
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

/// What a record beat: "up from 185 lb", "up from 190 × 7", or "est. 1RM 234 lb, up from 228".
func recordBeatenText(_ record: RecordSet, unit: WeightUnit) -> String {
    switch record.kind {
    case .weight: return "up from \(recordWeightText(record.previous, mode: record.mode, unit: unit))"
    case .reps: return "up from \(loadText(record.weight, mode: record.mode, unit: unit) ?? "BW") × \(repsText(record.previous))"
    case .estimatedMax: return "est. 1RM \(estimateText(record.value, unit: unit)), up from \(number(unit.display(record.previous), decimals: 0))"
    }
}

/// An estimate, whole: estimates are not exact.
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

// MARK: Numbers, distances, weights and prescriptions

func number(_ value: Double, decimals: Int = 1) -> String {
    value.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
}
/// The unit distances are shown and typed in, kept in step with Settings. Distances are stored in meters.
enum DistanceDisplay {
    nonisolated(unsafe) static var unit: DistanceUnit = .km
    /// A stored distance in the display unit, e.g. 5000 m as 5 (km) or 3.11 (mi).
    static func value(_ meters: Double) -> Double { meters / unit.meters }
    static func meters(_ value: Double) -> Double { value * unit.meters }
}
/// "5.2 km" or "3.11 mi".
func distanceText(_ meters: Double) -> String { "\(distanceNumber(meters)) \(DistanceDisplay.unit.rawValue)" }
/// The distance without its unit, under a column header that names it: "1.24".
func distanceNumber(_ meters: Double) -> String {
    let value = DistanceDisplay.value(meters)
    return number(value, decimals: value < 10 ? 2 : 1)
}
/// Minutes and seconds per display unit, from seconds per kilometer: "5:24 /km".
func paceText(_ secondsPerKilometer: Double) -> String { "\(clockText(secondsPerKilometer * DistanceDisplay.unit.meters / 1000)) /\(DistanceDisplay.unit.rawValue)" }

extension LiftingCore.Settings {
    var distance: DistanceUnit { distanceUnit ?? (Locale.current.measurementSystem == .us ? .mi : .km) }
}

func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String { "\(count) \(count == 1 ? noun : plural ?? noun + "s")" }
/// The summary of an exercise with no work: its warm-ups, or no sets at all.
func warmupsOnly(_ count: Int) -> String { count == 0 ? "No sets" : counted(count, "warm-up") }
/// A whole number with thousands grouping, for totals such as volume: "39,360".
func grouped(_ value: Double) -> String { value.rounded().formatted(.number.precision(.fractionLength(0))) }
/// A change from an earlier period or workout: "+320", "−2", or "same".
func delta(_ value: Double) -> String {
    let rounded = value.rounded()
    return rounded == 0 ? "same" : "\(rounded > 0 ? "+" : "−")\(grouped(abs(rounded)))"
}
func clockText(_ seconds: Double) -> String {
    guard let value = Int(exactly: max(0, seconds.rounded(.up))) else { return "–" }
    return value >= 3600 ? String(format: "%lld:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
}
/// The sets counted in "sets × reps": working and failure sets, so drop and MYO follow-ups are not
/// read as extra work sets. Falls back to every non-warm-up set, for example a MYO-only prescription.
func prescribedWork(_ plans: [SetPlan]) -> [SetPlan] {
    let main = plans.filter { $0.kind == .working || $0.kind == .failure }
    return main.isEmpty ? plans.filter { $0.kind != .warmup } : main
}

/// The sets × target part of a prescription: "3 × 8–12", "3 × 5+", "3 × AMRAP", "3 × 1:00", or "3 sets". Sets with
/// targets of their own are given in order, "5, 3, 1+" or "3 × 8, 8+", up to five steps.
func workTarget(_ work: [SetPlan]) -> String? {
    guard let first = work.first else { return nil }
    var runs: [(target: String, count: Int)] = []
    for target in work.compactMap(\.repTarget) {
        if runs.last?.target == target { runs[runs.count - 1].count += 1 } else { runs.append((target, 1)) }
    }
    if runs.count > 1, runs.map(\.count).reduce(0, +) == work.count {
        guard runs.count <= 5 else { return counted(work.count, "set") }
        return runs.map { $0.count > 1 ? "\($0.count) × \(displayTarget($0.target))" : displayTarget($0.target) }.joined(separator: ", ")
    }
    if let target = first.repTarget { return "\(work.count) × \(displayTarget(target))" }
    if let seconds = first.seconds { return work.count > 1 ? "\(work.count) × \(clockText(seconds))" : clockText(seconds) }
    return counted(work.count, "set")
}

/// One-line prescription in the app's standard form, for example "3 × 5 · 95 lb · RPE 8".
func planSummary(_ variant: Variant, mode: ExerciseMode, unit: WeightUnit, plates: PlateSet? = nil) -> String {
    let work = prescribedWork(variant.sets)
    guard let first = work.first, let target = workTarget(work) else { return warmupsOnly(variant.sets.count) }
    var parts = [target]
    // The working sets' weight, as the exercise's other summaries give it. An unset working weight resolves to zero;
    // that is unknown, so it is left out.
    if let load = workingLoadSummary(variant.sets, weights: variant.resolvedWeights(plates: plates), mode: mode, unit: unit) { parts.append(load) }
    if first.repTarget != nil, let seconds = first.seconds { parts.append(clockText(seconds)) }
    if let rpe = first.rpe { parts.append("RPE \(number(rpe))") }
    return parts.joined(separator: " · ")
}

/// A workout's headline amount: volume, distance or, for a timed effort, time in the sets.
/// The note is the warm-up volume when Settings asks for it: "6,240 lb", "+1,940 lb warm-up".
struct WorkTotal {
    private enum Measure: String { case volume = "Volume", distance = "Distance", time = "Set time" }
    private let measure: Measure
    var title: String { measure.rawValue }
    let value: String
    var note: String? = nil
    /// The compact history row already shows duration, so avoid a second unlabeled time.
    var listValue: String? { measure != .time && amount > 0 ? value : nil }
    /// The total in the unit it is shown in, for comparing two workouts.
    private let amount: Double
    private let unit: String
    /// The running workout has no saved weigh-in yet. Resolve it at the same moment
    /// Finish will use, including for added and assisted loads.
    init(running session: Session, data: TrainingData, at date: Date = Date()) {
        var current = session
        if session.exercises.contains(where: { $0.mode == .bodyweight }) {
            current.bodyWeight = data.sessionBodyWeight(at: date)
        }
        self.init(current, settings: data.settings, counting: data.counting)
    }

    init(_ session: Session, settings: LiftingCore.Settings, counting: SetCounting) {
        let unit = settings.unit, volume = session.volume(counting)
        if volume <= 0 {
            var meters = 0.0, seconds = 0.0
            for item in session.exercises {
                for set in item.sets where set.completedAt != nil && counting.volume(set.plan) {
                    meters += set.meters ?? 0
                    seconds += set.seconds ?? 0
                }
            }
            if meters > 0 {
                measure = .distance; value = distanceText(meters)
                amount = DistanceDisplay.value(meters); self.unit = DistanceDisplay.unit.rawValue
                return
            }
            if seconds > 0 {
                measure = .time; value = clockText(seconds)
                amount = seconds; self.unit = ""
                return
            }
        }
        measure = .volume; amount = unit.display(volume); self.unit = unit.rawValue
        value = "\(grouped(amount)) \(unit.rawValue)"
        if settings.showsWarmupVolume == true {
            let warmup = session.warmupVolume(counting)
            if warmup > 0 { note = "+\(grouped(unit.display(warmup))) \(unit.rawValue) warm-up" }
        }
    }
    /// The title with the warm-up note folded in, for a tile with one caption line.
    var caption: String { note.map { "\(title), \($0)" } ?? title }
    /// Compare only like amounts, such as two distances or two times.
    func change(from earlier: WorkTotal) -> String? {
        guard measure == earlier.measure, unit == earlier.unit else { return nil }
        let difference = amount - earlier.amount
        switch measure {
        case .time: return timeDelta(difference)
        case .volume: return difference.rounded() == 0 ? "same" : "\(delta(difference)) \(unit)"
        case .distance: return abs(difference) < 0.005 ? "same" : "\(difference > 0 ? "+" : "−")\(number(abs(difference), decimals: 2)) \(unit)"
        }
    }
}

/// "8–12" for display; stored targets use a plain hyphen.
func displayTarget(_ target: String) -> String { target.replacingOccurrences(of: "-", with: "–") }

/// Match the keypad's precision for fractional plates and converted weights.
func weightNumber(_ value: Double) -> String {
    number(value, decimals: NumericEntry.decimalPlaces(for: value))
}

/// A set's load as entered. Bodyweight sets show what was added or assisted: "BW", "+25", "−40".
func loadText(_ kilograms: Double?, mode: ExerciseMode, unit: WeightUnit) -> String? {
    guard mode == .bodyweight else { return kilograms.map { weightNumber(unit.display($0)) } }
    guard let kilograms, abs(kilograms) > 0.00001 else { return "BW" }
    return (kilograms > 0 ? "+" : "−") + weightNumber(unit.display(abs(kilograms)))
}

/// The working load line under an exercise: a weight or range, or the added load for bodyweight work.
func loadSummary(_ weights: [Double?], mode: ExerciseMode, unit: WeightUnit) -> String? {
    // A bodyweight set without an entry is bodyweight only.
    let values = mode == .bodyweight ? weights.map { $0 ?? 0 } : weights.compactMap { $0 }
    switch mode {
    case .cardio: return nil
    case .strength:
        // An unset working weight resolves to zero; that is unknown, not an empty bar.
        let known = values.filter { $0 > 0 }
        return known.isEmpty ? nil : weightSummary(known, unit: unit)
    case .bodyweight:
        guard let low = values.min(), let high = values.max(), abs(low) > 0.00001 || abs(high) > 0.00001 else { return nil }
        let lower = loadText(low, mode: mode, unit: unit) ?? "", upper = loadText(high, mode: mode, unit: unit) ?? ""
        if abs(high - low) < 0.00001 { return "\(lower) \(unit.rawValue)" }
        // The unit goes on the number, not on BW: "−20 lb to BW", "BW to +25 lb".
        if lower == "BW" || upper == "BW" { return [lower, upper].map { $0 == "BW" ? $0 : "\($0) \(unit.rawValue)" }.joined(separator: " to ") }
        return "\(lower) to \(upper) \(unit.rawValue)"
    }
}

/// A range avoids implying that independent sets share an editable base weight.
func weightSummary(_ weights: [Double], unit: WeightUnit) -> String {
    guard let low = weights.min(), let high = weights.max() else { return "–" }
    let lower = weightNumber(unit.display(low))
    return "\(lower)\(abs(high - low) < 0.00001 ? "" : "–" + weightNumber(unit.display(high))) \(unit.rawValue)"
}
