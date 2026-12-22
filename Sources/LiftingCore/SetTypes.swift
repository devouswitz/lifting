import Foundation

/// How a custom set type's sets are weighted.
public enum SetTypeWeight: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The working weight.
    case working
    /// A percentage of the working weight.
    case ofWorking
    /// A percentage lighter than the set before; each following set steps down again, as drops do.
    case lighter
    case none
    public var id: String { rawValue }
}

/// How much a custom type's set adds to a count of sets.
public enum SetShare: String, Codable, CaseIterable, Identifiable, Sendable {
    case whole, half, none
    public var id: String { rawValue }
    public var title: String {
        switch self { case .whole: return "Count as a Set"; case .half: return "Count as Half"; case .none: return "Don't Count" }
    }
    public var value: Double {
        switch self { case .whole: return 1; case .half: return 0.5; case .none: return 0 }
    }
}

/// What a custom type's sets count toward: set counts, volume, and records.
public struct SetTypeCounting: Codable, Equatable, Sendable {
    /// Muscles' sets, weekly targets, and the set totals of a workout, History, and a lift.
    public var sets: SetShare
    /// Volume, total reps, time, and distance: what adds up.
    public var volume: Bool
    /// Bests (heaviest, estimated 1RM, reps at a weight) and the charts of a lift's best sets.
    public var records: Bool
    public init(sets: SetShare, volume: Bool, records: Bool) { self.sets = sets; self.volume = volume; self.records = records }
    /// All on, as a set that counts, or all off, as a warm-up.
    public init(all on: Bool) { self.init(sets: on ? .whole : .none, volume: on, records: on) }
}

/// A user-named set type, built from a few rules: whether it counts, its weight, reps, and RPE, whether it
/// starts with no rest, and how many sets follow it. Those rules make every built-in type (`preset`).
/// Each set it adds is one of the built-in kinds (`kind(following:)`), so volume, records, progression,
/// drop chaining, and MYO clusters work as they do for the built-ins; the name, badge, and color are how
/// it reads in tables and history.
public struct CustomSetType: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var badge: String
    /// Hex color such as "#FF9500". Nil uses the Drop and MYO color role.
    public var color: String?
    /// Warm-up when it counts toward nothing; failure when its first set goes to failure. Kept for earlier builds,
    /// which read only this, and for the kind its sets are.
    public var countsAs: SetKind
    /// The lifter's choices of what its sets count toward. Nil, for a type that has never had them, counts all or
    /// nothing as `countsAs` says (`counting`).
    public var countsToward: SetTypeCounting? = nil
    // The rules. Types made before them have none (`weight` nil): they copy the set before and count as
    // `countsAs`, and the editor fills the rules in from that.
    public var weight: SetTypeWeight? = nil
    /// The percentage of the working weight (`ofWorking`) or taken off the set before (`lighter`).
    public var percent: Double? = nil
    /// The first set's reps; nil keeps the planned target.
    public var reps: Int? = nil
    /// The first set goes to failure, its reps a goal to beat.
    public var toFailure: Bool? = nil
    public var rpe: Double? = nil
    /// The set before it has no rest, so this type follows it straight away.
    public var noRestBefore: Bool? = nil
    /// Sets that follow the first, up to 20.
    public var more: Int? = nil
    /// Reps for each following set; nil repeats the first set's target.
    public var moreReps: Int? = nil
    /// Rest between this type's own sets, in seconds; nil is the usual rest. After its last set, the usual rest.
    public var restBetween: Int? = nil

    public init(id: UUID = UUID(), name: String, badge: String, color: String? = nil, countsAs: SetKind = .working) {
        self.id = id; self.name = name; self.badge = badge; self.color = color; self.countsAs = countsAs
    }
    public static let baseKinds: [SetKind] = [.working, .warmup, .failure]
    public static let repCounts = 1...10000
    public var hasRules: Bool { weight != nil }
    /// The type without its name, badge, and color: what its sets are and do. The rules depend on one another, so an
    /// edit of one saves them all.
    public var rules: CustomSetType {
        get { var rules = self; rules.name = ""; rules.badge = ""; rules.color = nil; return rules }
        set { let (name, badge, color) = (self.name, self.badge, self.color); self = newValue; self.name = name; self.badge = badge; self.color = color }
    }
    /// Lighter than the set before and straight after it: the engine's drop, which takes the rest off the set before.
    public var isDrop: Bool { weight == .lighter && noRestBefore == true }
    public var counts: Bool { countsAs != .warmup }
    /// What its sets count toward, as the editor shows it and every count reads it: the lifter's choices, or for a
    /// type without them, all or nothing as `countsAs` says.
    public var counting: SetTypeCounting { countsToward ?? SetTypeCounting(all: counts) }
    /// Stores the choices and what earlier builds read from them: a type whose sets count is a working set (a failure
    /// set when it goes to failure), and one whose sets do not is a warm-up, whatever its volume and records.
    public mutating func count(_ choices: SetTypeCounting) {
        countsToward = choices
        if choices.sets == .none { countsAs = .warmup } else if countsAs == .warmup { countsAs = toFailure == true ? .failure : .working }
    }
    public var isValid: Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let mark = badge.trimmingCharacters(in: .whitespacesAndNewlines)
        func within(_ value: Double?, _ range: ClosedRange<Double>) -> Bool { value.map { $0.isFinite && range.contains($0) } ?? true }
        return !clean.isEmpty && clean.count <= 40 && (1...3).contains(mark.count) && Self.baseKinds.contains(countsAs)
            && (color.map { ColorTheme.parse($0) != nil } ?? true)
            && within(percent, weight == .lighter ? 0...95 : 0...200) && (reps.map(Self.repCounts.contains) ?? true)
            && within(rpe, 1...10) && (more.map { (0...20).contains($0) } ?? true)
            && (moreReps.map(Self.repCounts.contains) ?? true) && (restBetween.map { (0...3600).contains($0) } ?? true)
    }

    /// The built-in kind a set of this type is. Not counting makes a warm-up; lighter than the set before with no
    /// rest before it, a drop (a drop has no rest before it); sets that follow the first, a MYO cluster; going to
    /// failure, a failure set. Lighter with rest before it is a back-off set, and so are the sets after it: working
    /// sets at a percentage.
    public func kind(following: Bool = false) -> SetKind {
        guard hasRules else { return countsAs }
        if !counts { return .warmup }
        if isDrop { return .drop }
        if (more ?? 0) > 0 && weight != .lighter { return following ? .myoMini : .myoActivation }
        return toFailure == true ? .failure : .working
    }

    /// The sets one tap adds, after the set they copy their targets from (`source`): the first set, then any
    /// that follow. Loads are rules: a percentage is of the working weight, and `lighter` compounds down the
    /// chain, 80% then 64% of it, as drops do.
    public func plans(after source: SetPlan) -> [SetPlan] {
        let count = 1 + max(0, min(more ?? 0, 20))
        let cut = max(0, min(percent ?? 20, 95)) / 100
        return (0..<count).map { index in
            let following = index > 0
            // A following set with its own reps is a plain set at that count; otherwise it repeats the first.
            let ownTarget = following && moreReps != nil
            var plan = source
            plan.id = UUID(); plan.clearWeightEntry()
            plan.kind = kind(following: following); plan.customTypeID = id
            plan.reducesPrevious = weight == .lighter && counts ? true : nil
            if let target = ownTarget ? moreReps : reps { plan.reps = target; plan.repCeiling = nil }
            plan.amrap = toFailure == true && !ownTarget
            plan.rpe = ownTarget ? nil : rpe ?? (reps == nil ? source.rpe : nil)
            switch weight ?? .working {
            // A fixed load, such as a bodyweight lift's added weight, or no weight stays as in the set copied.
            case .working: if plan.load == .percent { plan.load = .working }
            case .ofWorking: plan.load = .percent; plan.percent = percent ?? 50; plan.fixedWeight = 0
            case .lighter: plan.load = .percent; plan.percent = pow(1 - cut, Double(index + 1)) * 100; plan.fixedWeight = 0
            case .none: plan.load = .none; plan.fixedWeight = 0
            }
            plan.restSeconds = index < count - 1 ? restBetween : nil
            return plan
        }
    }

    /// Gives a set this type: its first set's kind, targets, and load rule. A set with a fixed load or no weight,
    /// such as a bodyweight lift's, keeps it. A type without rules changes only what the set counts as.
    public func assign(to plan: inout SetPlan, after previous: SetPlan? = nil) {
        guard hasRules, let first = SetTechniques.continuingReductions(plans(after: plan), after: previous).first else {
            plan.changeType(to: countsAs, customTypeID: id)
            return
        }
        plan.changeType(to: first.kind, customTypeID: id)
        plan.reps = first.reps; plan.repCeiling = first.repCeiling; plan.amrap = first.amrap; plan.rpe = first.rpe
        if plan.load == .working || plan.load == .percent {
            plan.load = first.load; plan.percent = first.percent; plan.reducesPrevious = first.reducesPrevious
        }
    }

    /// Rules for a type made before them, reading as it behaved: a warm-up at half the working weight for 5,
    /// otherwise the working weight and the planned reps, to failure when it counted as a failure set.
    public var withRules: CustomSetType {
        guard !hasRules else { return self }
        var type = self
        if countsAs == .warmup { type.weight = .ofWorking; type.percent = 50; type.reps = 5 } else { type.weight = .working }
        type.toFailure = countsAs == .failure
        return type
    }

    /// The built-in types made from the same rules, for starting a new type from one.
    public enum Preset: String, CaseIterable, Identifiable, Sendable {
        case warmup = "Warm-up", working = "Working", failure = "Failure", drop = "Drop", myo = "MYO"
        public var id: String { rawValue }
    }
    /// A preset's rules on this type, keeping its name, badge, and color. Drop and MYO follow the lifter's setup.
    public func starting(from preset: Preset, setup: TechniqueDefaults = TechniqueDefaults()) -> CustomSetType {
        var type = CustomSetType(id: id, name: name, badge: badge, color: color)
        switch preset {
        case .warmup: type.countsAs = .warmup; type.weight = .ofWorking; type.percent = 50; type.reps = 5
        case .working: type.weight = .working
        case .failure: type.countsAs = .failure; type.weight = .working; type.toFailure = true
        case .drop:
            // A type cuts at most 95% off the set before, as its sets do (`plans(after:)`).
            type.weight = .lighter; type.percent = min(max(setup.dropPercent, 0), 95); type.reps = setup.drop.reps; type.rpe = setup.drop.rpe
            type.toFailure = setup.drop.amrap; type.noRestBefore = true; type.more = setup.dropCount - 1; type.restBetween = 0
        case .myo:
            type.countsAs = setup.activation.amrap ? .failure : .working
            type.weight = .working; type.reps = setup.activation.reps; type.rpe = setup.activation.rpe; type.toFailure = setup.activation.amrap
            type.more = setup.miniCount; type.moreReps = setup.mini.reps; type.restBetween = setup.myoRest
        }
        if type.toFailure == true, type.countsAs == .working { type.countsAs = .failure }
        return type
    }
    /// A default badge from the name's first letter, avoiding built-in letters where possible.
    public static func suggestedBadge(for name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased()
    }
}

/// What each set counts toward, one rule per question: a custom type's choices (`CustomSetType.counting`), those of
/// a deleted type it was logged as (`SetPlan.countedAs`), and otherwise the set's kind, a warm-up counting toward
/// nothing. A type's choices apply to all its sets, logged before them too.
public struct SetCounting: Equatable, Sendable {
    private var choices: [UUID: SetTypeCounting] = [:]
    public init(_ types: [CustomSetType] = []) {
        for type in types where choices[type.id] == nil { choices[type.id] = type.counting }
    }
    private func choice(_ plan: SetPlan) -> SetTypeCounting? { plan.customTypeID.flatMap { choices[$0] } ?? plan.countedAs }

    /// A set's share of a count of sets: Muscles' sets, weekly targets, a lift's sets. A drop or MYO mini-set's share
    /// then follows `Settings.clusterSets` (`countedSets`).
    public func sets(_ plan: SetPlan) -> Double { choice(plan)?.sets.value ?? (plan.kind == .warmup ? 0 : 1) }
    /// Whether a set adds to what adds up: volume, total reps, time, and distance.
    public func volume(_ plan: SetPlan) -> Bool { choice(plan)?.volume ?? (plan.kind != .warmup) }
    /// Whether a set can be a best (heaviest, estimated 1RM, reps at a weight) and is drawn on a lift's charts of them.
    public func records(_ plan: SetPlan) -> Bool { choice(plan)?.records ?? (plan.kind != .warmup) }
    /// A set's share of a workout's set total, which counts every set done, built-in warm-ups too, and a custom
    /// type's sets by its Sets choice.
    public func total(_ plan: SetPlan) -> Double { choice(plan)?.sets.value ?? 1 }
    /// Whether a set has a place on its lift's charts, by its volume or as a best, so its lift has logged work.
    public func charted(_ plan: SetPlan) -> Bool { volume(plan) || records(plan) }
}

public extension TrainingData {
    /// How this library's sets count (`SetCounting`).
    var counting: SetCounting { SetCounting(customSetTypes) }

    func setType(_ id: UUID?) -> CustomSetType? { id.flatMap { id in customSetTypes.first { $0.id == id } } }
    func setType(named name: String) -> CustomSetType? { customSetTypes.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }

    /// Saves a custom type. Changing what it counts as also updates saved prescriptions and pending
    /// sets in the active workout that use it; finished history keeps what it recorded.
    mutating func saveSetType(_ value: CustomSetType) throws {
        var type = value
        type.name = type.name.trimmingCharacters(in: .whitespacesAndNewlines)
        type.badge = type.badge.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if let choices = type.countsToward { type.count(choices) }
        guard type.isValid else { throw TrainingError.invalid("Name the set type, give it a 1-3 character badge, and choose what it counts as.") }
        guard !customSetTypes.contains(where: { $0.id != type.id && $0.name.caseInsensitiveCompare(type.name) == .orderedSame }),
              !SetKind.allCases.contains(where: { $0.title.caseInsensitiveCompare(type.name) == .orderedSame }) else { throw TrainingError.invalid("A set type with that name already exists.") }
        if let index = customSetTypes.firstIndex(where: { $0.id == type.id }) { customSetTypes[index] = type } else { customSetTypes.append(type) }
        // A set right after another of the type is one of its following sets, unless it leads a cluster of its own.
        func following(_ plans: [SetPlan], _ s: Int) -> Bool { s > 0 && plans[s - 1].customTypeID == type.id && plans[s].kind != .myoActivation }
        // A set that now counts as a warm-up, or no longer does, moves to where the set tables show it.
        updatePlans { plan in
            guard plan.sets.contains(where: { $0.customTypeID == type.id }) else { return }
            let plans = plan.sets
            for s in plans.indices where plans[s].customTypeID == type.id { plan.sets[s].kind = type.kind(following: following(plans, s)) }
            plan.sets = plan.sets.settled(since: plans, plan: \.self)
        }
        for e in (activeSession?.exercises.indices ?? 0..<0) {
            let sets = activeSession!.exercises[e].sets, plans = sets.map(\.plan)
            guard sets.contains(where: { $0.plan.customTypeID == type.id && $0.completedAt == nil }) else { continue }
            for s in sets.indices where plans[s].customTypeID == type.id && sets[s].completedAt == nil {
                activeSession!.exercises[e].sets[s].plan.kind = type.kind(following: following(plans, s))
            }
            settleSets(e, since: sets)
        }
        _ = try validated()
    }

    /// Removes a custom type. Sets that used it keep what they counted as and show that built-in name: the sets done
    /// keep its choices (`SetPlan.countedAs`), and the ones still to do count as their kinds.
    mutating func removeSetType(_ id: UUID) {
        if let counting = setType(id)?.counting {
            for i in sessions.indices { for e in sessions[i].exercises.indices { for s in sessions[i].exercises[e].sets.indices
                where sessions[i].exercises[e].sets[s].plan.customTypeID == id { sessions[i].exercises[e].sets[s].plan.countedAs = counting } } }
            for e in (activeSession?.exercises.indices ?? 0..<0) {
                for s in activeSession!.exercises[e].sets.indices where activeSession!.exercises[e].sets[s].plan.customTypeID == id
                    && activeSession!.exercises[e].sets[s].completedAt != nil { activeSession!.exercises[e].sets[s].plan.countedAs = counting }
            }
        }
        customSetTypes.removeAll { $0.id == id }
        updatePlans { plan in for s in plan.sets.indices where plan.sets[s].customTypeID == id { plan.sets[s].customTypeID = nil } }
        for e in (activeSession?.exercises.indices ?? 0..<0) {
            for s in activeSession!.exercises[e].sets.indices where activeSession!.exercises[e].sets[s].plan.customTypeID == id { activeSession!.exercises[e].sets[s].plan.customTypeID = nil }
        }
    }

    /// Adds a set of a given kind or custom type to a live exercise, copying the last work set's targets.
    /// A custom type with rules adds its sets (`addCustomSets`).
    mutating func addTypedSet(to exerciseID: UUID, kind: SetKind, customTypeID: UUID? = nil) throws {
        if let type = setType(customTypeID), type.hasRules { return try addCustomSets(type, to: exerciseID) }
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { throw TrainingError.invalid("Exercise unavailable.") }
        let resolved = setType(customTypeID)?.countsAs ?? kind
        if resolved == .warmup {
            let id = try addSessionSet(to: exerciseID, warmup: true)
            if let s = activeSession!.exercises[e].sets.firstIndex(where: { $0.id == id }) { activeSession!.exercises[e].sets[s].plan.customTypeID = customTypeID }
            return
        }
        guard let variant = variant(activeSession!.exercises[e].variantID) else { throw TrainingError.invalid("Exercise unavailable.") }
        let item = activeSession!.exercises[e]
        let source = item.sets.last(where: { [.working, .failure].contains($0.plan.kind) })
        var set = source ?? item.sets.last ?? LoggedSet(plan: SetPlan(), variant: variant)
        let fromTechnique = source == nil && [.drop, .myoActivation, .myoMini, .warmup].contains(set.plan.kind)
        set.id = UUID(); set.plan.id = UUID(); set.completedAt = nil; set.skipped = nil
        set.weightIsEdited = false; set.plan.clearWeightEntry()
        set.rpe = nil; set.repSource = nil; set.sourceFields = nil
        // Changing the type, not just the kind, so a copy of a Failure set leaves its AMRAP goal behind.
        set.plan.changeType(to: resolved, customTypeID: customTypeID)
        if fromTechnique {
            set.plan.load = item.mode == .strength ? .working : .none
            let weight = set.plan.resolvedWeight(working: item.workingLoad(fallback: variant.workingWeight), increment: item.roundingIncrement ?? variant.rounding, plates: plateSet(for: item.exerciseID))
            set.weight = set.plan.initialWeight(weight)
        }
        set.plan.restSeconds = nil
        set.reps = set.plan.initialReps; set.seconds = set.plan.seconds; set.meters = set.plan.meters
        activeSession!.exercises[e].sets.append(set)
    }

    /// Adds a custom type's sets to a live exercise. A warm-up type goes after the other warm-ups, the rest at the
    /// end. A lighter set is a percentage of the working set, as drops are, and one that starts
    /// with no rest takes the rest off the set before it.
    mutating func addCustomSets(_ type: CustomSetType, to exerciseID: UUID) throws {
        guard let e = activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }), let variant = variant(activeSession!.exercises[e].variantID) else {
            throw TrainingError.invalid("Exercise unavailable.")
        }
        let item = activeSession!.exercises[e]
        let last = item.sets.last(where: { [.working, .failure].contains($0.plan.kind) })
        var plans = type.plans(after: last?.plan ?? variant.sets.first { $0.kind == .working } ?? SetPlan())
        plans = plans.map { plan in var copy = plan; copy.dropLoad(for: item.mode); return copy }
        let working = item.workingLoad(fallback: variant.workingWeight)
        let base = type.counts ? last?.weight ?? working : working
        var added = item.setsToAppend(plans, variant: variant, base: base, plates: plateSet(for: item.exerciseID))
        // On the working weight, a counted type repeats the last work set's weight as entered, added weight included.
        if type.weight == .working, type.counts, let last { for a in added.indices { added[a].weight = last.weight } }
        let position = plans.first?.kind == .warmup ? item.sets.lastIndex { $0.plan.kind == .warmup }.map { $0 + 1 } ?? 0 : item.sets.count
        if type.noRestBefore == true, position > 0 { activeSession!.exercises[e].sets[position - 1].plan.restSeconds = 0 }
        activeSession!.exercises[e].sets.insert(contentsOf: added, at: position)
        settleSets(e, since: item.sets)
    }

    /// Copies custom types referenced by imported records, matching existing types by name,
    /// and points the newly added prescriptions and sessions at the local types.
    mutating func adoptSetTypes(from source: TrainingData, existingVariants: Set<UUID>, existingSessions: Set<UUID>) {
        for type in source.customSetTypes where setType(named: type.name) == nil { var copy = type; copy.id = UUID(); customSetTypes.append(copy) }
        let map = localSetTypes(for: source)
        guard !map.isEmpty else { return }
        for v in variants.indices where !existingVariants.contains(variants[v].id) {
            for s in variants[v].sets.indices { if let id = variants[v].sets[s].customTypeID { variants[v].sets[s].customTypeID = map[id] } }
        }
        for i in sessions.indices where !existingSessions.contains(sessions[i].id) {
            for e in sessions[i].exercises.indices { for s in sessions[i].exercises[e].sets.indices {
                if let id = sessions[i].exercises[e].sets[s].plan.customTypeID { sessions[i].exercises[e].sets[s].plan.customTypeID = map[id] }
            } }
        }
    }

    /// This library's type for each of `source`'s custom types, matched by name as imports match them.
    func localSetTypes(for source: TrainingData) -> [UUID: UUID] {
        Dictionary(source.customSetTypes.compactMap { type in setType(named: type.name).map { (type.id, $0.id) } }, uniquingKeysWith: { first, _ in first })
    }

    /// Finds or creates a custom type for a CSV row's set type name.
    mutating func csvSetType(name: String, badge: String, color: String, countsAs kind: SetKind) -> UUID? {
        // A type's name is kept to 40 characters, so a longer one is matched as it is kept.
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        // A built-in name is that kind, never a custom type, as when a type is saved.
        guard !clean.isEmpty, !SetKind.allCases.contains(where: { $0.title.caseInsensitiveCompare(clean) == .orderedSame }) else { return nil }
        if let match = setType(named: clean) { return match.id }
        let mark = badge.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = CustomSetType(name: clean, badge: mark.isEmpty ? CustomSetType.suggestedBadge(for: clean) : String(mark.prefix(3)).uppercased(),
                                 color: ColorTheme.parse(color) == nil ? nil : color, countsAs: CustomSetType.baseKinds.contains(kind) ? kind : .working)
        customSetTypes.append(type)
        return type.id
    }
}


public extension Variant {
    /// Adds a custom type's sets to a saved plan, as the workout does: a warm-up type after the other warm-ups,
    /// the rest at the end, and no rest before one that starts straight from the set before.
    mutating func addCustomSets(_ type: CustomSetType, mode: ExerciseMode) {
        let source = sets.last(where: { [.working, .failure].contains($0.kind) }) ?? sets.last ?? SetPlan()
        let plans = type.plans(after: source).map { plan in var copy = plan; copy.dropLoad(for: mode); return copy }
        let position = plans.first?.kind == .warmup ? sets.lastIndex { $0.kind == .warmup }.map { $0 + 1 } ?? 0 : sets.count
        if type.noRestBefore == true, position > 0 { sets[position - 1].restSeconds = 0 }
        let added = SetTechniques.continuingReductions(plans, after: sets.last)
        sets.insert(contentsOf: added, at: position)
    }
}

extension SetPlan {
    /// Cardio carries no load; a bodyweight lift has no working weight to take a percentage of, so a percentage
    /// is bodyweight only, as built-in drops are.
    mutating func dropLoad(for mode: ExerciseMode) {
        if mode == .cardio || (mode == .bodyweight && load == .percent) { load = .none; fixedWeight = 0 }
    }
}
