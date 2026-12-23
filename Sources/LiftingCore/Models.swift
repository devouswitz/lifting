import Foundation

extension Date {
    // JSON can carry finite timestamps far beyond what calendars and timers can represent.
    var isTrainingDate: Bool { self >= .distantPast && self <= .distantFuture }
}

public enum WeightUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case lb, kg
    public var id: String { rawValue }
    public func kilograms(_ value: Double) -> Double { self == .kg ? value : value * 0.45359237 }
    public func display(_ kilograms: Double) -> Double { self == .kg ? kilograms : kilograms / 0.45359237 }
    /// Starting values for new plans and the bar: 2.5 lb rounding, 5 lb steps and a 45 lb bar,
    /// or 2.5 kg rounding, 2.5 kg steps and a 20 kg bar.
    public var defaultRounding: Double { self == .kg ? 2.5 : kilograms(2.5) }
    public var defaultIncrement: Double { self == .kg ? 2.5 : kilograms(5) }
    public var defaultBar: Double { self == .kg ? 20 : kilograms(45) }

    /// A rounding or progression step, in kilograms, carried from this unit to `unit` when an exercise changes unit.
    /// This unit's standard (`\.defaultRounding` or `\.defaultIncrement`) becomes the other's. A common step becomes
    /// its partner in the other unit (`stepPairs`, leaving out the pair that holds a standard), and any other step
    /// keeps its weight, so a step switched there and back is the step it was: 5 lb rounding is 2 kg, and 2 kg is
    /// 5 lb again; 25 lb stays 11.34 kg. Zero, no rounding, stays zero.
    public func step(_ kilograms: Double, standard: KeyPath<WeightUnit, Double>, to unit: WeightUnit) -> Double {
        guard unit != self, kilograms > 0, kilograms.isFinite else { return kilograms }
        if sameWeight(kilograms, self[keyPath: standard]) { return unit[keyPath: standard] }
        let pairs = Self.stepPairs.filter { !sameWeight(WeightUnit.lb.kilograms($0.lb), WeightUnit.lb[keyPath: standard]) && !sameWeight($0.kg, WeightUnit.kg[keyPath: standard]) }
        guard let pair = pairs.first(where: { sameWeight(self.kilograms(self == .lb ? $0.lb : $0.kg), kilograms) }) else { return kilograms }
        return unit.kilograms(unit == .lb ? pair.lb : pair.kg)
    }
    /// Steps lifters use in pounds and the step each pairs with in kilograms, one to one so a switch can be undone.
    private static let stepPairs: [(lb: Double, kg: Double)] = [(0.5, 0.25), (1, 0.5), (2, 1), (2.5, 1.25), (5, 2), (10, 5), (20, 10), (50, 25)]
}

public enum ExerciseMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case strength, bodyweight, cardio
    public var id: String { rawValue }
    public var title: String { rawValue.capitalized }
    public var symbol: String { self == .cardio ? "figure.run" : self == .bodyweight ? "figure.strengthtraining.functional" : "dumbbell" }
}

public struct Exercise: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var muscle: String
    public var equipment: String
    public var mode: ExerciseMode
    public var secondaryMuscles: [String]?
    /// Leaves the exercise out of the Progress overview; its own progress screen still works.
    public var hiddenFromProgress: Bool?
    /// Drop and MYO setup for this exercise. Nil uses the app-wide defaults.
    public var techniques: TechniqueDefaults?
    /// A unit of its own, from builds 27 and 28. Every lift now reads in the app's unit (`TrainingData.unit(for:)`);
    /// `clearExerciseUnits` takes this away. Kept so those builds' saves and synced records still decode.
    public var unit: WeightUnit?
    /// How the lifter sets the exercise up, on every day it is done: seat height, pin hole, grip. Nil is none.
    public var setup: String?
    /// A bar of its own, in kilograms, chosen on the weight keypad in builds 40 to 46. Plates and percentage rounding
    /// now use the bar in Settings (`TrainingData.plateSet(for:)`). Kept so those builds' saves and synced records
    /// decode and save unchanged.
    public var bar: Double?
    /// The lift's goal on Progress. Nil is none.
    public var goal: LiftGoal?
    public init(id: UUID = UUID(), name: String, muscle: String = "Other", equipment: String = "", mode: ExerciseMode = .strength) {
        self.id = id; self.name = name; self.muscle = muscle; self.equipment = equipment; self.mode = mode
    }
}

public enum SetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case warmup, working, drop, myoActivation, myoMini, failure
    public var id: String { rawValue }
    public var title: String { switch self { case .warmup: return "Warm-up"; case .working: return "Working"; case .drop: return "Drop set"; case .myoActivation: return "MYO activation"; case .myoMini: return "MYO mini-set"; case .failure: return "Failure" } }
    /// A MYO activation or mini-set.
    public var isMyo: Bool { self == .myoActivation || self == .myoMini }
    /// A drop or MYO mini-set: done straight after the set before it, already tired.
    public var isFatigued: Bool { self == .drop || self == .myoMini }
}

public enum LoadRule: String, Codable, CaseIterable, Identifiable, Sendable {
    case working, percent, fixed, none
    public var id: String { rawValue }
    public var title: String {
        switch self { case .working: return "Working weight"; case .percent: return "% of working set"; case .fixed: return "Fixed weight"; case .none: return "No weight" }
    }
}

public struct SetPlan: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var kind: SetKind
    public var load: LoadRule
    public var fixedWeight: Double
    public var percent: Double
    /// Added to a percentage once it is worked out, as in 75% + 10 lb; below zero it is taken off. Nil adds nothing.
    /// Optional so earlier saves and backups decode.
    public var addedWeight: Double?
    public var reps: Int?
    public var repCeiling: Int?
    public var seconds: Double?
    public var meters: Double?
    public var rpe: Double?
    public var amrap: Bool
    public var restSeconds: Int?
    /// A user-named set type. Its choices decide what the set counts toward (`SetCounting`), and `kind` how it is done.
    public var customTypeID: UUID?
    /// What a done set of a custom type since deleted counts toward: the type's choices when it was deleted.
    /// Optional so earlier saves and backups decode; earlier builds count the set as its kind.
    public var countedAs: SetTypeCounting? = nil
    /// A custom "lighter" set can count as ordinary work while joining a drop
    /// chain (`isReduction`). Older plans have only the built-in drop kind to go by.
    var reducesPrevious: Bool?
    /// An explicit working-set entry. Nil inherits the preceding working-set entry.
    public var weightOverride: Double?
    /// A bodyweight load can be stored as a fixed weight or a working
    /// override. Either can follow the preceding set. Nil uses the original
    /// plan rules for files written before separate entries were recorded.
    public var bodyweightEntry: Bool?
    /// Done on its own in a superset or circuit: a straight set with the exercise's rest, which the rounds pass over.
    /// Nil is in the rounds. An exercise that is not linked ignores it. Optional so earlier saves and backups decode.
    public var outOfGroup: Bool?

    /// A set that can leave its superset or circuit. Warm-ups keep their own rules, and drops and MYO mini-sets go
    /// with the set before them.
    public var canLeaveGroup: Bool { kind != .warmup && !kind.isFatigued }
    /// Taken out of its superset or circuit (`outOfGroup`).
    public var isOutOfGroup: Bool { outOfGroup == true && canLeaveGroup }
    /// Takes the set out of its superset or circuit, or puts it back in the rounds.
    public mutating func setOutOfGroup(_ out: Bool) { outOfGroup = out && canLeaveGroup ? true : nil }

    public mutating func clearWeightEntry() {
        weightOverride = nil
        bodyweightEntry = nil
    }

    public init(id: UUID = UUID(), kind: SetKind = .working, load: LoadRule = .working, fixedWeight: Double = 0, percent: Double = 50, reps: Int? = 8, repCeiling: Int? = 12, seconds: Double? = nil, meters: Double? = nil, rpe: Double? = nil, amrap: Bool = false, restSeconds: Int? = nil) {
        self.id = id; self.kind = kind; self.load = load; self.fixedWeight = fixedWeight; self.percent = percent
        self.reps = reps; self.repCeiling = repCeiling; self.seconds = seconds; self.meters = meters; self.rpe = rpe; self.amrap = amrap; self.restSeconds = restSeconds
    }
    public var isValid: Bool {
        func number(_ value: Double, maximum: Double = 10_000_000) -> Bool { value.isFinite && (0...maximum).contains(value) }
        // Loads may be negative: assisted bodyweight sets record the assistance as a negative load.
        func load(_ value: Double) -> Bool { value.isFinite && abs(value) <= 10_000_000 }
        return load(fixedWeight) && (weightOverride.map(load) ?? true) && (addedWeight.map(load) ?? true)
            && number(percent, maximum: 1000) && (reps.map { (0...10000).contains($0) } ?? true)
            && (repCeiling.map { $0 >= (reps ?? 0) && $0 <= 10000 } ?? true)
            && (seconds.map { number($0) } ?? true) && (meters.map { number($0) } ?? true)
            && (rpe.map { number($0, maximum: 10) } ?? true) && (restSeconds.map { (0...86400).contains($0) } ?? true)
    }
    public var repRange: ClosedRange<Int>? {
        guard let reps, let repCeiling, repCeiling > reps else { return nil }
        return reps...repCeiling
    }
    /// Reps filled in before logging. Ranges and AMRAP sets start empty so nothing is assumed.
    public var initialReps: Int? { repRange == nil && !amrap ? reps : nil }
    /// "8", "8-12", "5+" for AMRAP with a goal, or "AMRAP" without one.
    public var repTarget: String? {
        if amrap { return reps.map { "\($0)+" } ?? "AMRAP" }
        guard let reps else { return nil }
        return repRange.map { "\($0.lowerBound)-\($0.upperBound)" } ?? String(reps)
    }
    public func hasSameTarget(as other: SetPlan) -> Bool { reps == other.reps && repCeiling == other.repCeiling && amrap == other.amrap }
    /// A later set like this follows a change to the other's target. A custom type is its own type, apart from the
    /// built-in kind its sets count as.
    public func hasSameTypeAndTarget(as other: SetPlan) -> Bool {
        kind == other.kind && customTypeID == other.customTypeID && hasSameTarget(as: other)
    }
    public func hasSameLoad(as other: SetPlan) -> Bool {
        load == other.load && weightOverride == other.weightOverride && fixedWeight == other.fixedWeight && percent == other.percent && addedWeight == other.addedWeight
            && isReduction == other.isReduction
    }
    mutating func takeLoad(of other: SetPlan) {
        load = other.load; weightOverride = other.weightOverride; fixedWeight = other.fixedWeight; percent = other.percent
        addedWeight = other.addedWeight; bodyweightEntry = other.bodyweightEntry
    }
    /// A zero calculated from an unset working weight is still blank. A fixed or entered zero is a real entry.
    public func initialWeight(_ resolved: Double?) -> Double? {
        if resolved == 0, load != .fixed, !(load == .working && weightOverride == 0) { return nil }
        return resolved
    }
    public mutating func takeTarget(from other: SetPlan) { reps = other.reps; repCeiling = other.repCeiling; amrap = other.amrap }
    /// A failure set aims past its target: the target's minimum becomes an AMRAP goal, so 8-12 reads "8+".
    /// The range is kept, so leaving failure restores it.
    public mutating func markToFailure() {
        kind = .failure
        if reps != nil { amrap = true }
    }
    /// Aims the set at as many reps as it can, with an optional goal. A set already aiming past a range, as a
    /// failure set does, keeps the range while the goal is within it, so leaving failure still restores it.
    public mutating func setAMRAPGoal(_ goal: Int?) {
        if amrap, let goal, let ceiling = repCeiling, goal <= ceiling { reps = goal; return }
        reps = goal; repCeiling = nil; amrap = true
    }
    /// Changes the set's type. Moving between warm-up and work trades a working load for a percentage and back,
    /// and drops the set's own rest, which was chosen for the other kind, so the kind's rest applies. A drop's
    /// percentage is a share of the set before it, so a drop that becomes a working, failure or custom set takes
    /// the working load instead; as a warm-up it keeps the percentage, now of the working weight. A set that
    /// becomes a warm-up, drop or MYO mini-set goes back in its superset or circuit.
    public mutating func changeType(to newKind: SetKind, customTypeID: UUID? = nil) {
        let reduction = isReduction
        if (newKind == .warmup) != (kind == .warmup) {
            restSeconds = nil
            if newKind == .warmup && load == .working { load = .percent }
            else if kind == .warmup && load == .percent { load = .working }
        }
        if newKind == .failure && customTypeID == nil { markToFailure() }
        else if kind == .failure && newKind != .failure && amrap { amrap = false }
        if self.customTypeID != customTypeID { reducesPrevious = nil }
        kind = newKind; self.customTypeID = customTypeID
        if reduction, !isReduction, kind != .warmup { load = .working }
        if !canLeaveGroup { outOfGroup = nil }
    }
    /// The set's load from a working weight. A percentage rounds down to the increment, and for a lift loaded on a
    /// bar, down again to a weight the lifter's plates make (`PlateSet.loadable`). A percentage under the bar keeps
    /// its own weight: rounding it up to the bar could make it heavier than the working set, and an EZ bar or a
    /// Smith machine is often lighter than the bar in Settings.
    public func resolvedWeight(working: Double, increment: Double, plates: PlateSet? = nil) -> Double? {
        switch load {
        case .none: return nil
        case .working: return weightOverride ?? working
        case .fixed: return fixedWeight
        case .percent:
            // With no working weight there is nothing to add to.
            let added = working > 0 ? addedWeight ?? 0 : 0
            let weight = roundDown(max(0, working * percent / 100 + added), to: increment)
            // An unset working weight stays unknown rather than becoming the empty bar.
            return plates?.roundedPercentage(weight) ?? weight
        }
    }
}

public enum ProgressionMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual, linear, double
    public var id: String { rawValue }
    public var title: String { self == .manual ? "None" : self == .linear ? "Linear" : "Double progression" }
}

public struct Progression: Codable, Equatable, Sendable {
    public var mode: ProgressionMode = .manual
    public var increment: Double = WeightUnit.lb.kilograms(5)
    public var deloadAfter: Int = 3
    public var deloadPercent: Double = 10
    public var failures: Int = 0
    public init() {}
}

public struct Variant: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var exerciseID: UUID
    public var label: String
    public var workingWeight: Double
    public var rounding: Double
    public var restSeconds: Int
    public var notes: String
    public var sets: [SetPlan]
    public var progression: Progression
    public var substitutionSourceID: UUID?
    /// Rest after warm-ups, and after a set logged below its target. Nil uses the app setting.
    public var warmupRestSeconds: Int?
    public var failRestSeconds: Int?
    public init(id: UUID = UUID(), exerciseID: UUID, label: String, workingWeight: Double = 0, rounding: Double = WeightUnit.lb.kilograms(2.5), restSeconds: Int = 90, notes: String = "", sets: [SetPlan] = [SetPlan(), SetPlan(), SetPlan()], progression: Progression = Progression()) {
        self.id = id; self.exerciseID = exerciseID; self.label = label; self.workingWeight = workingWeight; self.rounding = rounding
        self.restSeconds = restSeconds; self.notes = notes; self.sets = sets; self.progression = progression
    }
}

public struct RoutineSlot: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var variantID: UUID
    public var group: String
    public var groupRestSeconds: Int?
    public var transitionSeconds: Int?
    public init(id: UUID = UUID(), variantID: UUID, group: String = "") { self.id = id; self.variantID = variantID; self.group = group }
}

public struct Routine: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var notes: String
    public var slots: [RoutineSlot]
    public init(id: UUID = UUID(), name: String, notes: String = "", slots: [RoutineSlot] = []) {
        self.id = id; self.name = name; self.notes = notes; self.slots = slots
    }
}

public struct LoggedSet: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var plan: SetPlan
    public var weight: Double?
    /// The count's whole part, which builds before decimal counts read. Setting it clears any fraction; `repCount`
    /// is the exact count.
    public var reps: Int? { didSet { exactReps = nil } }
    /// The exact count when it is not whole, such as 8.5. Nil for a whole count, which is stored as before.
    private var exactReps: Double?
    /// The logged count, fraction included. A fraction that does not match `reps` is ignored.
    public var repCount: Double? {
        get {
            guard let reps else { return nil }
            if let exactReps, exactReps.rounded(.down) == Double(reps) { return exactReps }
            return Double(reps)
        }
        set {
            guard let value = newValue else { reps = nil; return }
            // Two decimal places, as the keypad takes them.
            let count = (value * 100).rounded() / 100
            // A value too large for a count becomes one that validation refuses.
            reps = count.isFinite && abs(count) < 1_000_000_000 ? Int(count.rounded(.down)) : count < 0 ? -1 : 10_001
            if count.rounded(.down) != count { exactReps = count }
        }
    }
    public var seconds: Double?
    public var meters: Double?
    public var rpe: Double?
    public var completedAt: Date?
    /// Passed over on purpose, in the workout or because it was still unchecked when the workout was saved.
    /// Never set on a logged set. Optional so earlier saves and backups decode.
    public var skipped: Bool?
    public var sourceFields: [String: String]?
    /// Skipped and not logged. A logged set is never read as skipped, whatever a merged record carries.
    public var isSkipped: Bool { skipped == true && completedAt == nil }
    /// Still to do: neither logged nor skipped.
    public var isPending: Bool { completedAt == nil && skipped != true }
    /// A logged count below the set's target: its minimum, exact count, or AMRAP goal.
    public var missedTarget: Bool {
        guard let reps, let goal = plan.amrap ? plan.reps : plan.repRange?.lowerBound ?? plan.reps else { return false }
        return reps < goal
    }
    /// Explicit entries survive later changes to the exercise's suggested load.
    public var weightIsEdited: Bool?
    /// A check can take last time's count. Remember where it came from even across a relaunch.
    /// A cleared count and a typed count matching the target are both explicit entries.
    /// A plan default or an older workout has no source and follows its target only while equal to it.
    enum RepSource: String, Codable, Sendable { case entered, automatic }
    var repSource: RepSource?
    var followsRepTarget: Bool { repSource == nil && repCount == plan.initialReps.map(Double.init) }
    public mutating func enterReps(_ count: Double?) {
        repCount = count
        repSource = .entered
    }
    mutating func fillRepsOnCheck(previous: LoggedSet?) {
        guard let count = filledReps(previous: previous) else { return }
        repCount = count
        repSource = .automatic
    }
    mutating func undoFilledReps() {
        guard repSource == .automatic else { return }
        reps = plan.initialReps
        repSource = nil
    }
    /// RPE starts empty: the plan's RPE is a target, and only an entered RPE is logged.
    public init(plan: SetPlan, variant: Variant, plates: PlateSet? = nil) {
        id = UUID(); self.plan = plan; weightIsEdited = plan.load == .working && plan.weightOverride != nil
        weight = plan.initialWeight(plan.resolvedWeight(working: variant.workingWeight, increment: variant.rounding, plates: plates))
        reps = plan.initialReps; seconds = plan.seconds; meters = plan.meters
    }
    /// The count a range or AMRAP set is logged with when it is checked without one: last time's reps for
    /// this set when today's weight is the same or lighter. Nil when the set has a count or another target, or
    /// there is no such count to go on; the bottom of a range or an AMRAP goal is never assumed, so the set is
    /// then logged without a count, as it was before counts were filled.
    public func filledReps(previous: LoggedSet?) -> Double? {
        guard repSource == nil, reps == nil, plan.repRange != nil || plan.amrap else { return nil }
        if let previous, let count = previous.repCount, (weight ?? 0) <= (previous.weight ?? 0) + 0.0001 { return count }
        return nil
    }
}

public struct SessionExercise: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var slotID: UUID?
    /// The id of the card an exercise added today was added on, kept by each card a swap makes from it (`place`).
    public var addedCardID: UUID?
    /// True on the card its place's last swap went to (`Session.currentCard(inPlaceOf:)`), nil on the place's other
    /// cards and in workouts saved before Build 47 recorded it. A finished workout keeps it only in places of more than
    /// one card (`Session.keepEndedCards`).
    var lastSwappedTo: Bool?
    public var variantID: UUID
    public var exerciseID: UUID
    public var name: String
    public var label: String
    public var mode: ExerciseMode
    public var muscle: String?
    public var secondaryMuscles: [String]?
    public var group: String?
    public var groupRestSeconds: Int?
    public var transitionSeconds: Int?
    public var recurringNotes: String
    public var notes: String
    public var restSeconds: Int
    public var warmupRestSeconds: Int?
    public var failRestSeconds: Int?
    public var substitutedFrom: String?
    public var progressionEligible: Bool
    public var timerStartedAt: Date?
    /// Beginning of the first stretch, retained through pauses until this time is logged.
    var timerOrigin: Date?
    public var timerElapsed: Double
    public var workingWeight: Double?
    /// The plan's working weight as the exercise started, whatever is typed since, so a weight done as planned is told
    /// from one moved to. Kept only while the workout runs.
    var startingWeight: Double?
    /// The plan's sets then, kept with it.
    var startingSets: [SetPlan]?
    public var roundingIncrement: Double?
    public var collapsed: Bool?
    public var keepExpanded: Bool?
    /// Mini-sets a missed mini-set took out of its MYO cluster, by that set's id, so unchecking it puts back
    /// exactly those. Kept only while the workout runs.
    public var removedMiniSets: [String: Int]?
    /// Keep the actual rows as well as the count understood by older versions.
    struct EndedCluster: Codable, Equatable, Sendable {
        var restSeconds: Int?
        var following: [LoggedSet]
    }
    var endedClusters: [String: EndedCluster]?
    public var sets: [LoggedSet]
    /// `plates` rounds percentage loads for a lift loaded on a bar (`TrainingData.plateSet(for:)`).
    public init(variant: Variant, exercise: Exercise, slotID: UUID? = nil, plates: PlateSet? = nil) {
        var variant = variant
        if exercise.mode == .strength { variant.removeAssistance() }
        // Warm-ups first, as the workout's tables show them, even from a day saved with one among its work.
        variant.sets = variant.sets.warmupsFirst { $0.kind == .warmup }
        id = UUID(); self.slotID = slotID; variantID = variant.id; exerciseID = exercise.id
        name = exercise.name; label = variant.label; mode = exercise.mode; recurringNotes = variant.notes
        muscle = exercise.muscle; secondaryMuscles = exercise.secondaryMuscles
        notes = ""; restSeconds = variant.restSeconds; progressionEligible = true; timerElapsed = 0
        warmupRestSeconds = variant.warmupRestSeconds; failRestSeconds = variant.failRestSeconds
        workingWeight = variant.workingWeight; roundingIncrement = variant.rounding
        let weights = variant.resolvedWeights(plates: plates)
        var previousLoad: Double?
        sets = variant.sets.enumerated().map { index, plan in
            var set = LoggedSet(plan: plan, variant: variant)
            set.weight = plan.initialWeight(weights[index])
            if exercise.mode == .bodyweight, plan.load != .percent {
                // In older plans there is no marker. Preserve a different
                // fixed load, while repeated equal loads still follow.
                let distinct = plan.load == .fixed && previousLoad.map { !sameWeight(plan.fixedWeight, $0) } == true
                set.weightIsEdited = plan.bodyweightEntry ?? (distinct || set.weightIsEdited == true)
            }
            if plan.kind != .warmup { previousLoad = set.weight ?? 0 }
            return set
        }
    }
    /// Keeps the plan's weights as the exercise starts in a workout.
    mutating func rememberStart(of plan: Variant) { startingWeight = plan.workingSetWeight; startingSets = plan.sets }
    /// The place in the workout the card stands in: its slot in the day, or for an exercise added today, the card it
    /// was added on. A swap keeps the place, so the cards of one place are one exercise of the workout.
    var place: UUID { slotID ?? addedCardID ?? id }
    /// Every set is done or skipped, so nothing is left to do. False for an exercise with no sets.
    public var isSettled: Bool { !sets.isEmpty && sets.allSatisfy { !$0.isPending } }
    /// Nothing was logged and every set was skipped.
    public var isSkipped: Bool { !sets.isEmpty && sets.allSatisfy(\.isSkipped) }
    /// The load working sets are built from. A bodyweight exercise's entries are added or assisted weight,
    /// not a working weight, so its working weight stays as planned.
    public func workingLoad(fallback: Double) -> Double {
        guard mode != .bodyweight, let lead = sets.first(where: { $0.plan.kind != .warmup && $0.plan.load != .none }) else {
            return workingWeight ?? fallback
        }
        // A set whose weight was cleared has no load to take a percentage of.
        return lead.weight ?? 0
    }
    /// A percentage, a drop's included, is of the nearest working set before it. Only use the plan's base if
    /// there is no preceding working set. A blank one means the load is unknown, including after a bar change
    /// or a percentage edit.
    func loadBase(for plan: SetPlan, at index: Int, fallback: Double) -> Double {
        if plan.kind == .warmup { return workingLoad(fallback: fallback) }
        if plan.isReduction {
            // A drop passes over a percentage or fixed back-off to the working sets before it, and takes
            // the load actually lifted or entered in that run of working sets.
            var nearest: Double?
            for set in sets.prefix(index).reversed() where set.plan.kind != .warmup && !set.isSkipped {
                if let nearest, set.plan.load != .working { return nearest }
                guard set.plan.load == .working else { continue }
                if set.completedAt != nil || set.weightIsEdited == true { return set.weight ?? 0 }
                if nearest == nil { nearest = set.weight ?? 0 }
            }
            return nearest ?? fallback
        }
        let prior = sets.prefix(index).last { $0.plan.kind != .warmup && $0.plan.load == .working }
        guard let prior else { return fallback }
        return prior.weight ?? 0
    }
    /// Rest after a logged set: its own rest or none before a drop (`setRest`), else warm-up rest, else the longer
    /// rest after a missed target when one is set, else the exercise's rest.
    public func rest(after set: LoggedSet, settings: Settings) -> Int {
        if let own = setRest(after: set) { return own }
        if set.plan.kind == .warmup { return warmupRestSeconds ?? settings.warmupRestDefault }
        return max(restSeconds, failRest(after: set, settings: settings) ?? 0)
    }
    /// The rest a set has of its own, shown under it, or none before a drop. A rest that only leads into drops
    /// (none) or MYO mini-sets (the cluster's rest) gives way when every one of them was skipped. Nil is the
    /// exercise's rest.
    public func setRest(after set: LoggedSet) -> Int? {
        let myo = set.plan.kind.isMyo
        if let own = set.plan.restSeconds, !((own == 0 || myo) && onlySkipped(myo ? .myoMini : .drop, after: set)) { return own }
        return dropFollows(set) ? 0 : nil
    }
    /// The rest a set was given of its own that still holds: none when it only led into drops or MYO mini-sets
    /// that were all skipped (`setRest`).
    public func ownRest(after set: LoggedSet) -> Int? {
        set.plan.restSeconds.flatMap { own in setRest(after: set) == own ? own : nil }
    }
    /// A drop comes straight after the set before it, so that set has no rest unless it was given its own.
    /// Drops skipped today do not follow it.
    public func dropFollows(_ set: LoggedSet) -> Bool {
        guard set.plan.restSeconds == nil, set.plan.kind != .warmup, let index = sets.firstIndex(where: { $0.id == set.id }) else { return false }
        return sets[(index + 1)...].prefix { $0.plan.kind == .drop }.contains { !$0.isSkipped }
    }
    /// The sets of a kind straight after a set were all skipped. False when none follow it.
    private func onlySkipped(_ kind: SetKind, after set: LoggedSet) -> Bool {
        guard let index = sets.firstIndex(where: { $0.id == set.id }) else { return false }
        let run = sets[(index + 1)...].prefix { $0.plan.kind == kind }
        return !run.isEmpty && run.allSatisfy(\.isSkipped)
    }
    /// The longer rest after a set logged below its target. A MYO mini-set that falls short ends its cluster
    /// as planned, and drops chain without rest, so neither counts as a miss here.
    public func failRest(after set: LoggedSet, settings: Settings) -> Int? {
        guard set.missedTarget, !set.plan.kind.isFatigued else { return nil }
        return failRestSeconds ?? settings.failRest
    }
    /// The load a set moved: for bodyweight exercises, body weight plus any added (or minus assisted) weight.
    /// Nil when the load is unknown, so it adds no invented volume. Assistance is a bodyweight lift's alone: a
    /// negative weight on another lift, as an import can bring, says nothing of what was moved.
    public func load(of set: LoggedSet, bodyWeight: Double?) -> Double? {
        guard mode == .bodyweight else { return set.weight.flatMap { $0 < 0 ? nil : $0 } }
        return bodyWeight.map { max(0, $0 + (set.weight ?? 0)) }
    }
}

public struct Session: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var routineID: UUID?
    public var programID: UUID?
    public var programName: String?
    public var advancesProgram: Bool?
    /// A program day that was skipped: saved with every set unchecked, so history shows the gap.
    public var skipped: Bool?
    /// Calories and heart rate from the Apple Health workout recorded at the same time.
    public var health: HealthLink?
    /// Body weight logged on or before the workout, used for bodyweight exercise volume.
    public var bodyWeight: Double?
    /// Where it was done (`TrainingData.gym(of:)`).
    public var gymID: UUID?
    public var name: String
    public var startedAt: Date
    public var endedAt: Date?
    public var pausedAt: Date?
    /// Read through `PauseInterval`, so a negative duration in an edited file is refused instead of stopping the app.
    public var pauses: [DateInterval]?
    /// The latest moment the workout's times hold: its start, the end of its last pause, or the start of the pause it
    /// is in. A pause, a resume or the finish is never put before it, even when the device's clock was set back.
    var lastTimedMoment: Date { max(startedAt, pauses?.last?.end ?? startedAt, pausedAt ?? startedAt) }
    public var lastActivityAt: Date?
    /// A second check can interrupt a live countdown. Keep just that one rest for an undo,
    /// including when the phone has since relaunched the app.
    struct InterruptedRest: Codable, Equatable, Sendable {
        let owner: UUID
        let interruptedBy: UUID
        let deadline: Date
        let startedAt: Date?
    }
    var interruptedRest: InterruptedRest?
    public var interruptedRestStart: Date? { interruptedRest?.startedAt }
    var latestCompletion: (id: UUID, date: Date)? {
        exercises.lazy.flatMap(\.sets).compactMap { set in
            set.completedAt.map { (set.id, $0) }
        }.max { $0.1 < $1.1 }
    }
    public var notes: String
    public var exercises: [SessionExercise]
    /// Planned exercises taken out during the workout, by name, so History can show what changed.
    public var removedExercises: [String]?
    /// The plans made for this workout, for exercises added or swapped in, that it has not saved. Cancel Workout
    /// removes the ones nothing else uses. Kept only while the workout runs.
    var createdPlans: [UUID]?
    /// The changes made to its day for this workout alone, which it started with. Cancel Workout gives them back to
    /// the day. Kept only while the workout runs.
    var dayChanges: DayChanges?
    public init(id: UUID = UUID(), routineID: UUID? = nil, name: String, startedAt: Date = Date(), endedAt: Date? = nil, exercises: [SessionExercise] = []) {
        self.id = id; self.routineID = routineID; self.name = name; self.startedAt = startedAt; self.endedAt = endedAt; self.exercises = exercises; notes = ""
    }
    public var completedSets: Int { exercises.flatMap(\.sets).filter { $0.completedAt != nil }.count }
    /// The sets done or still to do. A skipped set leaves the total, so three done and one skipped is 3 of 3.
    public var totalSets: Int { exercises.flatMap(\.sets).filter { !$0.isSkipped }.count }
    public func duration(at now: Date = Date()) -> TimeInterval {
        let pausedSeconds = (pauses ?? []).reduce(0) { $0 + $1.duration }
        return max(0, (endedAt ?? pausedAt ?? now).timeIntervalSince(startedAt) - pausedSeconds)
    }
    /// How the workout departed from its day: exercises added, swapped in for another, and left out, whether taken
    /// out or, once the workout is over, planned and left with no set done. One swapped and then not done is listed as
    /// swapped, so each place is one change. A skipped workout leaves out nothing: it was skipped whole. A workout that was not started from a day has no plan to depart from. Each place
    /// (`SessionExercise.place`) counts once, as the exercise it ended as: an added one is listed as added whatever it
    /// was swapped to, and a planned one swapped more than once is listed with the exercise it ended as.
    public var planChanges: (added: [String], swapped: [(name: String, from: String)], removed: [String]) {
        guard routineID != nil else { return ([], [], []) }
        let places = exercises.indices.filter { placeParts(of: $0).first == $0 }
        let ended = places.map { exercises[currentCard(inPlaceOf: $0)] }
        let undone = endedAt == nil || skipped == true ? [] : places.filter { place in
            let sets = placeParts(of: place).flatMap { exercises[$0].sets }
            let item = exercises[currentCard(inPlaceOf: place)]
            return item.slotID != nil && item.substitutedFrom == nil && !sets.isEmpty && !sets.contains { $0.completedAt != nil }
        }.map { exercises[currentCard(inPlaceOf: $0)].name }
        return (ended.filter { $0.slotID == nil }.map(\.name),
                ended.compactMap { item in item.slotID == nil ? nil : item.substitutedFrom.map { (item.name, $0) } },
                (removedExercises ?? []) + undone)
    }
    /// The volume of the sets done that count toward it (`SetCounting.volume`).
    public func volume(_ counting: SetCounting = SetCounting()) -> Double { volume { counting.volume($0) } }
    /// The volume of the warm-ups done that do not count toward it.
    public func warmupVolume(_ counting: SetCounting = SetCounting()) -> Double { volume { $0.kind == .warmup && !counting.volume($0) } }
    private func volume(of included: (SetPlan) -> Bool) -> Double {
        exercises.reduce(0) { total, exercise in
            exercise.sets.filter { $0.completedAt != nil && included($0.plan) }
                .reduce(total) { $0 + (exercise.load(of: $1, bodyWeight: bodyWeight) ?? 0) * ($1.repCount ?? 0) }
        }
    }
    /// The workout's set total: the sets done, each by its share (`SetCounting.total`).
    public func countedSets(_ counting: SetCounting = SetCounting()) -> Double {
        exercises.flatMap(\.sets).filter { $0.completedAt != nil }.reduce(0) { $0 + counting.total($1.plan) }
    }
}

/// A workout pause as `DateInterval` codes it, by its start and duration. `DateInterval` can stop the app on a
/// negative duration, which only an edited file holds, so one is refused here as invalid.
struct PauseInterval: Decodable {
    let interval: DateInterval
    private enum CodingKeys: String, CodingKey { case start, duration }
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let start = try container.decode(Date.self, forKey: .start), duration = try container.decode(TimeInterval.self, forKey: .duration)
        guard duration >= 0 else { throw TrainingError.invalid("Invalid workout pauses.") }
        interval = DateInterval(start: start, duration: duration)
    }
}

fileprivate extension KeyedDecodingContainer {
    /// The decoding Swift writes for `Session.pauses` calls this rather than the generic method.
    func decodeIfPresent(_ type: [DateInterval].Type, forKey key: Key) throws -> [DateInterval]? {
        try decodeIfPresent([PauseInterval].self, forKey: key)?.map(\.interval)
    }
}

public struct Settings: Codable, Equatable, Sendable {
    public var unit: WeightUnit = .lb {
        // A bar still at the other unit's standard follows the switch; a bar someone set stays.
        didSet { if unit != oldValue, sameWeight(barWeight, oldValue.defaultBar) { barWeight = unit.defaultBar } }
    }
    /// Nil follows the region: miles in the US, kilometers elsewhere.
    public var distanceUnit: DistanceUnit?
    public var theme: String = "system"
    public var autoRest: Bool = true
    public var haptics: Bool = true
    public var keepAwake: Bool = true
    public var barWeight: Double = WeightUnit.lb.defaultBar
    public var platesLB: [Double] = [45, 35, 25, 10, 5, 2.5]
    public var platesKG: [Double] = [25, 20, 15, 10, 5, 2.5, 1.25]
    public var lastBackupAt: Date?
    public var autoCollapseCompleted: Bool?
    public var workoutReminders: Bool?
    public var collapsesCompletedExercises: Bool { autoCollapseCompleted ?? true }
    public var remindsAboutUnfinishedWorkouts: Bool { workoutReminders ?? true }
    public var colors: ColorTheme?
    /// The two quick-add buttons under each live exercise: "drop", "myo", "warmup", "failure", or "type:<uuid>".
    public var quickAdd: [String]?
    /// Seconds the rest timer's − and + buttons change.
    public var restStep: Int?
    public var restAdjustment: Int { restStep ?? 15 }
    /// App-wide Drop and MYO setup; an exercise can override it.
    public var techniques: TechniqueDefaults?
    /// Rest after warm-up sets. Exercises can override it.
    public var warmupRest: Int?
    public var warmupRestDefault: Int { get { warmupRest ?? 60 } set { warmupRest = newValue } }
    /// Rest after a set logged below its target. Nil is off; exercises can override it.
    public var failRest: Int?
    /// An exercise with no weights yet on a day takes them from any other day it was done on. Nil keeps each day of each
    /// program to its own.
    public var weightsFromAnyDay: Bool?
    public var sharesWeightsBetweenDays: Bool { get { weightsFromAnyDay ?? false } set { weightsFromAnyDay = newValue ? true : nil } }
    /// Lifts done with free weights or body weight have one history for every gym (`TrainingData.separatesGyms`).
    public var gymsShareFreeWeights: Bool?
    public var sharesFreeWeightsBetweenGyms: Bool { get { gymsShareFreeWeights ?? false } set { gymsShareFreeWeights = newValue ? true : nil } }
    /// Moves an exercise up to follow the ones already worked on when its first set is logged.
    public var autoOrder: Bool?
    public var ordersExercisesAsLogged: Bool { get { autoOrder ?? true } set { autoOrder = newValue } }
    /// Shows warm-up volume next to total volume. Warm-ups never count toward volume.
    public var showsWarmupVolume: Bool?
    /// The warm-ups applied most recently, which the Warm-ups sheet opens on so they can be applied again in one tap.
    public var lastWarmups: WarmupPreset?
    public var health: HealthSettings?
    /// Confirming a rep count on the keypad also completes the set. Nil is on.
    public var completeOnReps: Bool?
    public var completesSetOnReps: Bool { get { completeOnReps ?? true } set { completeOnReps = newValue } }
    /// A range or AMRAP set checked without a count takes one (`LoggedSet.filledReps`). Nil is on.
    public var fillReps: Bool?
    public var fillsRepsOnCheck: Bool { get { fillReps ?? true } set { fillReps = newValue } }
    /// What the card at the top of Train shows. Nil is this week's training days.
    public var trainSummary: TrainSummary?
    /// Gestures the lifter has used, or whose hint they closed. A hint shows only until its gesture is here.
    public var learnedGestures: [String]?
    /// Nil is on.
    public var gestureHints: Bool?
    public var showsGestureHints: Bool { gestureHints ?? true }
    /// Weekly set targets by muscle, keyed by `ExerciseCategory.key`. A target of 0 to 0 is none.
    public var muscleTargets: [String: MuscleTarget]?
    /// The targeted muscles' target. Nil is 10 to 20 sets a week.
    public var muscleTargetDefault: MuscleTarget?
    /// Weekly set targets by area on the Muscles screen, keyed by the area's name (`MuscleGroups.placements`). An area
    /// has no default: it has a target only when the lifter sets one.
    public var areaTargets: [String: MuscleTarget]?
    /// Weekly volume targets by muscle, in kilograms, keyed by `ExerciseCategory.key`. Volume has no default: a muscle
    /// has one only when the lifter sets it.
    public var muscleVolumeTargets: [String: MuscleTarget]?
    /// Weekly volume targets by area, in kilograms, keyed as `areaTargets` are.
    public var areaVolumeTargets: [String: MuscleTarget]?
    /// Muscles the lifter moved to another area on the Muscles screen, keyed by `ExerciseCategory.key`: the area's
    /// name. A muscle not here is in the area its name gives (`MuscleGroups.area(of:)`).
    public var muscleAreas: [String: String]?
    /// Unused: kept so settings older builds wrote still decode and save back. The Muscles and Plan Summary screens
    /// keep their own secondary-muscle switch on the device (`muscles.secondary`).
    public var countsSecondary: Bool?
    /// The set table's RPE column shows only on an exercise with a planned or logged RPE. Nil shows it always.
    public var rpeOnlyWhenUsed: Bool?
    /// How drop sets and MYO mini-sets count toward a muscle's weekly sets. Nil counts each as a set.
    public var clusterSets: ClusterCount?
    /// 1 once the starter exercises have their specific muscles, 2 once catalog exercises on Back or Shoulders have
    /// their parts (`TrainingData.refineMuscles`).
    public var muscleRevision: Int?
    /// The body weight to reach, on Progress > Body. Nil is none.
    public var bodyWeightGoal: BodyWeightGoal?
    public init() {}
}

/// The card at the top of Train: this week's training days, this week's volume by day, or nothing.
public enum TrainSummary: String, Codable, CaseIterable, Identifiable, Sendable {
    case days, volume, off
    public var id: String { rawValue }
    public var title: String { self == .days ? "Training Days" : self == .volume ? "Volume" : "Off" }
}

public struct HistoryImportLink: Codable, Equatable, Sendable {
    public var sourceVariantID: UUID
    public var variantID: UUID
    public var sourceExerciseID: UUID
    public var exerciseID: UUID
    public init(sourceVariantID: UUID, variantID: UUID, sourceExerciseID: UUID, exerciseID: UUID) {
        self.sourceVariantID = sourceVariantID; self.variantID = variantID
        self.sourceExerciseID = sourceExerciseID; self.exerciseID = exerciseID
    }
}

public struct TrainingData: Codable, Equatable, Sendable {
    public var schemaVersion: Int = 1
    /// True for a library loaded from an older copy while device sync is on, which may predate this device's synced
    /// copy. It stays through edits and relaunches until the pull that reconciles it, a restore, or device sync being
    /// turned off.
    public var needsSyncRecovery: Bool?
    /// A digest of each synced record as the recovered library held it, by sync key, so the reconciling pull tells
    /// records changed since then from the older copy's own.
    public var syncRecoveryBaseline: [String: String]?
    public var exercises: [Exercise] = []
    public var variants: [Variant] = []
    public var routines: [Routine] = []
    public var programs: [TrainingProgram] = []
    public var warmupPresets: [WarmupPreset] = []
    public var customSetTypes: [CustomSetType] = []
    public var bodyWeights: [BodyWeightEntry] = []
    /// Exercises whose sets change by the week (`Cycle`).
    public var cycles: [Cycle] = []
    /// The lifter's own sets of weeks (`WeekPreset`).
    public var weekPresets: [WeekPreset] = []
    public var gyms: [Gym] = []
    var gymWeights: [GymWeights] = []
    public var activeProgramID: UUID?
    public var sessions: [Session] = []
    public var historyImports: [HistoryImportLink] = []
    public var activeSession: Session?
    public var restDeadline: Date?
    public var settings: Settings = Settings()
    /// Apple Health workouts this device saved for sessions another device deleted. The next Health check
    /// deletes them. Local to this device, like the Health values themselves.
    public var healthCopiesToDelete: [UUID]?
    /// Changes made to program days for their next workout only (`DayChanges`). Local to this device.
    public var dayChanges: [DayChanges]?
    public init() {}
    enum CodingKeys: String, CodingKey { case schemaVersion, needsSyncRecovery, syncRecoveryBaseline, exercises, variants, routines, programs, warmupPresets, customSetTypes, bodyWeights, cycles, weekPresets, gyms, gymWeights, activeProgramID, sessions, historyImports, activeSession, restDeadline, settings, healthCopiesToDelete, dayChanges }
    private enum EarlierKeys: String, CodingKey { case heldDays }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        needsSyncRecovery = try c.decodeIfPresent(Bool.self, forKey: .needsSyncRecovery)
        syncRecoveryBaseline = try c.decodeIfPresent([String: String].self, forKey: .syncRecoveryBaseline)
        exercises = try c.decode([Exercise].self, forKey: .exercises)
        variants = try c.decode([Variant].self, forKey: .variants)
        routines = try c.decode([Routine].self, forKey: .routines)
        programs = try c.decodeIfPresent([TrainingProgram].self, forKey: .programs) ?? []
        warmupPresets = try c.decodeIfPresent([WarmupPreset].self, forKey: .warmupPresets) ?? []
        customSetTypes = try c.decodeIfPresent([CustomSetType].self, forKey: .customSetTypes) ?? []
        bodyWeights = try c.decodeIfPresent([BodyWeightEntry].self, forKey: .bodyWeights) ?? []
        cycles = try c.decodeIfPresent([Cycle].self, forKey: .cycles) ?? []
        weekPresets = try c.decodeIfPresent([WeekPreset].self, forKey: .weekPresets) ?? []
        gyms = try c.decodeIfPresent([Gym].self, forKey: .gyms) ?? []
        gymWeights = try c.decodeIfPresent([GymWeights].self, forKey: .gymWeights) ?? []
        activeProgramID = try c.decodeIfPresent(UUID.self, forKey: .activeProgramID)
        sessions = try c.decode([Session].self, forKey: .sessions)
        historyImports = try c.decodeIfPresent([HistoryImportLink].self, forKey: .historyImports) ?? []
        activeSession = try c.decodeIfPresent(Session.self, forKey: .activeSession)
        restDeadline = try c.decodeIfPresent(Date.self, forKey: .restDeadline)
        settings = try c.decode(Settings.self, forKey: .settings)
        healthCopiesToDelete = try c.decodeIfPresent([UUID].self, forKey: .healthCopiesToDelete)
        // Changes that can't be read are dropped rather than refuse the library: the day is as saved.
        dayChanges = (try? c.decodeIfPresent([DayChanges].self, forKey: .dayChanges)) ?? nil
        if let held = try? decoder.container(keyedBy: EarlierKeys.self).decodeIfPresent([HeldDay].self, forKey: .heldDays) { readHeldDays(held) }
    }
    public func exercise(_ id: UUID) -> Exercise? { exercises.first { $0.id == id } }
    public func variant(_ id: UUID) -> Variant? { variants.first { $0.id == id } }
}

public enum TrainingError: LocalizedError, Equatable {
    case invalid(String)
    public var errorDescription: String? { if case .invalid(let message) = self { return message }; return nil }
}

public enum Metric: String, CaseIterable, Identifiable, Sendable {
    case weight, volume, estimatedMax, topReps, reps, duration, distance, pace, rpe
    /// Estimated 1RM over body weight at the workout.
    case bodyWeightRatio
    public var id: String { rawValue }
    public var title: String {
        switch self { case .weight: return "Top weight"; case .volume: return "Volume"; case .estimatedMax: return "Estimated 1RM"; case .topReps: return "Most reps"; case .reps: return "Total reps"; case .duration: return "Time"; case .distance: return "Distance"; case .pace: return "Pace"; case .rpe: return "RPE"; case .bodyWeightRatio: return "Body weight ratio" }
    }
    /// Pace improves as it falls.
    public var lowerIsBetter: Bool { self == .pace }
    /// Top weight, estimated 1RM, and volume: stored in kilograms and shown in the lifter's unit.
    public var isLoad: Bool { self == .weight || self == .estimatedMax || self == .volume }
}

/// How distances are shown and entered. They are always stored in meters.
public enum DistanceUnit: String, Codable, CaseIterable, Identifiable, Sendable {
    case km, mi
    public var id: String { rawValue }
    public var meters: Double { self == .km ? 1000 : 1609.344 }
}

public struct ProgressPoint: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var value: Double
}
