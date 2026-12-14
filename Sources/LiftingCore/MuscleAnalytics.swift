import Foundation

public struct MuscleSummary: Identifiable, Equatable, Sendable {
    public var id: String { name }
    public var name: String
    /// Fractional when drop and MYO mini-sets count as half (`ClusterCount`).
    public var directSets: Double = 0
    public var secondarySets: Double = 0
    public var volume: Double = 0
    public var reps: Double = 0
    public var sessions: Set<UUID> = []
    public func setCount(includeSecondary: Bool) -> Double { directSets + (includeSecondary ? secondarySets * 0.5 : 0) }
}

/// How drop sets and MYO mini-sets count toward a muscle's weekly sets.
public enum ClusterCount: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Each is a set.
    case each
    /// Each is half a set.
    case half
    /// Each adds nothing to the set it follows, so a top set and its drops, or a MYO activation and its minis, count once.
    case cluster
    public var id: String { rawValue }
    public var title: String {
        switch self { case .each: return "Each a Set"; case .half: return "Each Half a Set"; case .cluster: return "Once per Cluster" }
    }
}

public extension Array where Element == LoggedSet {
    /// What these work sets, in order, count as toward a muscle's weekly sets; only completed ones count. Under
    /// `cluster`, a set and the drops or mini-sets after it are one cluster, counted once if any of it was done, so
    /// a drop whose top set was skipped counts as its cluster's one.
    func countedSets(_ rule: ClusterCount) -> Double {
        var total = 0.0, counted = false
        for set in self {
            let follows = set.plan.kind == .drop || set.plan.kind == .myoMini
            if !follows { counted = false }
            guard set.completedAt != nil else { continue }
            switch rule {
            case .each: total += 1
            case .half: total += follows ? 0.5 : 1
            case .cluster: total += counted ? 0 : 1
            }
            counted = true
        }
        return total
    }
}

public enum MuscleGroups {
    /// Broad groups and the muscles inside them.
    public static let parents: [String: [String]] = [
        "Legs": ["Quadriceps", "Hamstrings", "Glutes", "Calves", "Adductors", "Abductors"],
        "Arms": ["Biceps", "Triceps", "Forearms"],
        "Back": ["Lats", "Upper Back", "Rear Delts", "Traps", "Lower Back"],
        "Shoulders": ["Front Delts", "Side Delts"]]
    /// Row order. Anything else follows, A to Z.
    public static let order = ["Chest", "Back", "Lats", "Upper Back", "Rear Delts", "Traps", "Lower Back", "Shoulders", "Front Delts", "Side Delts",
                               "Biceps", "Triceps", "Forearms", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Core"]
    /// Muscles that have a target unless the lifter clears it. Traps, Lower Back, and Front Delts are left out: rows,
    /// hinges, and presses work them plenty.
    public static let targeted = ["Chest", "Back", "Lats", "Upper Back", "Shoulders", "Side Delts", "Rear Delts", "Biceps", "Triceps",
                                  "Quadriceps", "Hamstrings", "Glutes", "Calves"]
    public static func parent(of muscle: String) -> String? {
        parents.first { $0.value.contains(muscle) }?.key
    }
    /// The broad areas, each muscle counted in one.
    public static let areas = ["Chest", "Back", "Shoulders", "Arms", "Legs", "Core"]
    /// The area a muscle belongs to, read from its words so Bicep, Side delts, Quads or Lower back land in theirs.
    /// Rear delts count with the back, as the rows, face pulls, and reverse flys of a pull day train them. A muscle
    /// that names none of them is Other.
    public static func area(of muscle: String) -> String {
        let words = muscle.lowercased().split { !$0.isLetter }.map(String.init)
        func has(_ whole: Set<String>, _ stems: [String]) -> Bool {
            words.contains { word in whole.contains(word) || stems.contains { word.hasPrefix($0) } }
        }
        if has(["pec", "pecs"], ["chest", "pectoral"]) { return "Chest" }
        if has(["rear", "posterior"], []) && has([], ["delt", "shoulder"]) { return "Back" }
        if has([], ["delt", "shoulder"]) { return "Shoulders" }
        if has(["arm", "arms", "bi", "bis", "tri", "tris"], ["bicep", "tricep", "forearm", "brachi", "wrist", "grip"]) { return "Arms" }
        if has(["leg", "legs", "quad", "quads", "ham", "hams", "hip", "hips", "calf"],
               ["quadricep", "hamstring", "glute", "calves", "adduct", "abduct", "thigh", "tibialis", "shin"]) { return "Legs" }
        if has(["lat", "lats", "trap", "traps"], ["back", "trapez", "rhomboid", "erector", "latissim"]) { return "Back" }
        if has(["ab", "abs", "core"], ["abdomin", "oblique"]) { return "Core" }
        return "Other"
    }
    /// Every area a muscle can be put in: the broad areas, then Other.
    public static let placements = areas + ["Other"]
    /// One spelling for a muscle named in the singular or by its short name, so Bicep and Biceps count as one.
    private static let spellings: [String: String] = [
        "bicep": "Biceps", "tricep": "Triceps", "forearm": "Forearms", "shoulder": "Shoulders",
        "quad": "Quadriceps", "quads": "Quadriceps", "quadricep": "Quadriceps", "hamstring": "Hamstrings", "hams": "Hamstrings",
        "glute": "Glutes", "calf": "Calves", "adductor": "Adductors", "abductor": "Abductors", "trap": "Traps",
        "lat": "Lats", "latissimus": "Lats", "latissimus dorsi": "Lats",
        "front delt": "Front Delts", "front deltoid": "Front Delts", "front deltoids": "Front Delts",
        "anterior delt": "Front Delts", "anterior delts": "Front Delts", "anterior deltoid": "Front Delts", "anterior deltoids": "Front Delts",
        "side delt": "Side Delts", "side deltoid": "Side Delts", "side deltoids": "Side Delts",
        "lateral delt": "Side Delts", "lateral delts": "Side Delts", "lateral deltoid": "Side Delts", "lateral deltoids": "Side Delts",
        "rear delt": "Rear Delts", "rear deltoid": "Rear Delts", "rear deltoids": "Rear Delts",
        "posterior delt": "Rear Delts", "posterior delts": "Rear Delts", "posterior deltoid": "Rear Delts", "posterior deltoids": "Rear Delts"]
    /// Trimmed, with runs of spaces made one, and capitalized, singular names made plural; empty is Other.
    public static func clean(_ value: String) -> String {
        let cleaned = ExerciseCategory.clean(value)
        guard !cleaned.isEmpty else { return "Other" }
        return spellings[cleaned.lowercased()] ?? cleaned.localizedCapitalized
    }
    /// The key a target or move saved under `key` belongs to now: the one spelling's, for a name such as Rear Delt
    /// that is read as another.
    static func respelled(key: String) -> String { spellings[key].map(ExerciseCategory.key) ?? key }
    /// `order` first, then A to Z.
    public static func sorted(_ names: [String]) -> [String] {
        names.sorted { a, b in
            let left = order.firstIndex(of: a) ?? order.count, right = order.firstIndex(of: b) ?? order.count
            return left != right ? left < right : a.localizedStandardCompare(b) == .orderedAscending
        }
    }
}

/// Which area each muscle is counted in: the one its name gives, unless the lifter moved it (`Settings.muscleAreas`).
public struct MuscleAreas: Equatable, Sendable {
    public var moved: [String: String]
    public init(_ moved: [String: String]? = nil) { self.moved = moved ?? [:] }
    public func area(of muscle: String) -> String { moved[ExerciseCategory.key(muscle)] ?? MuscleGroups.area(of: muscle) }
    /// Whether the lifter put this muscle somewhere other than its name gives.
    public func isMoved(_ muscle: String) -> Bool { moved[ExerciseCategory.key(muscle)] != nil }
}

/// Weekly sets a muscle aims for, or its weekly volume in kilograms. Low and high both zero is no target.
public struct MuscleTarget: Codable, Equatable, Sendable {
    public var low: Double
    public var high: Double
    public init(low: Double, high: Double) { self.low = low; self.high = high }
    public static let standard = MuscleTarget(low: 10, high: 20)
    public static let noTarget = MuscleTarget(low: 0, high: 0)
    /// The most sets a week a target can reach.
    public static let setLimit: Double = 100
    /// The most volume a week a target can reach, in kilograms.
    public static let volumeLimit: Double = 1_000_000
    public var isNone: Bool { low == 0 && high == 0 }
    public var isValid: Bool { isValid(upTo: Self.setLimit) }
    public func isValid(upTo limit: Double) -> Bool { low.isFinite && high.isFinite && 0 <= low && low <= high && high <= limit }
    /// A target from two typed ends, each within 0 to `limit` and put in order. Only a low end is that many sets; only a
    /// high end is up to that many. Nil when both are empty or zero.
    public init?(typedLow low: Double?, typedHigh high: Double?, limit: Double = MuscleTarget.setLimit) {
        let ends = [low, high].map { $0.map { Swift.min(limit, Swift.max(0, $0)) } }
        switch (ends[0], ends[1]) {
        case (nil, nil): return nil
        case let (low?, nil): self.init(low: low, high: low)
        case let (nil, high?): self.init(low: 0, high: high)
        case let (low?, high?): self.init(low: Swift.min(low, high), high: Swift.max(low, high))
        }
        if isNone { return nil }
    }
    /// A volume target typed in `unit`, as it is kept: in kilograms, never past `volumeLimit`. An end still typed as
    /// `kept` shows it stays as kept, so changing one end does not round the other to the unit shown.
    public func kilograms(from unit: WeightUnit, keeping kept: MuscleTarget? = nil) -> MuscleTarget {
        let shown = kept?.shown(in: unit)
        func end(_ typed: Double, shown: Double?, kept: Double?) -> Double {
            if let shown, let kept, typed == shown { return kept }
            return Swift.min(Self.volumeLimit, unit.kilograms(typed))
        }
        let high = end(high, shown: shown?.high, kept: kept?.high)
        return MuscleTarget(low: Swift.min(high, end(low, shown: shown?.low, kept: kept?.low)), high: high)
    }
    /// A volume target kept in kilograms, in `unit` to the whole number, as it is typed and drawn.
    public func shown(in unit: WeightUnit) -> MuscleTarget {
        MuscleTarget(low: unit.display(low).rounded(), high: unit.display(high).rounded())
    }
    /// Under below the range, over above it, with 0.05 of slack for a value shown to one decimal.
    public func status(_ value: Double) -> MuscleStatus {
        value < low - 0.05 ? .under : value > high + 0.05 ? .over : .within
    }
}

/// What renaming a muscle changed, so it can be put back.
public struct MuscleRename: Sendable {
    public struct Muscles: Equatable, Sendable { public var primary: String; public var secondary: [String]? }
    /// A value as it was, and as the rename left it.
    struct Change<Value: Equatable & Sendable>: Sendable { var before: Value; var after: Value }
    public let old: String
    public let new: String
    /// The new name was already in use, so two muscles became one.
    public let merged: Bool
    /// The exercises that named the muscle, by id.
    let exercises: [UUID: Change<Muscles>]
    /// The old and new names' own targets, volume targets, and areas, by key.
    let targets: [String: Change<MuscleTarget?>]
    let volumeTargets: [String: Change<MuscleTarget?>]
    let areas: [String: Change<String?>]
}

public enum MuscleStatus: Sendable { case under, within, over }

public extension Settings {
    /// The target the targeted muscles use unless they have their own. Nil is 10 to 20.
    var defaultMuscleTarget: MuscleTarget { muscleTargetDefault ?? .standard }
    /// A muscle's own target, else the default for the muscles that have one; nil when it has none.
    func muscleTarget(for muscle: String) -> MuscleTarget? {
        if let own = muscleTargets?[ExerciseCategory.key(muscle)] { return own.isNone ? nil : own }
        guard MuscleGroups.targeted.contains(muscle), !defaultMuscleTarget.isNone else { return nil }
        return defaultMuscleTarget
    }
    /// Gives a muscle its own weekly target, or none. A muscle that would otherwise take the default keeps an
    /// explicit none, so clearing it sticks.
    mutating func setMuscleTarget(_ target: MuscleTarget?, for muscle: String) {
        var targets = muscleTargets ?? [:]
        let key = ExerciseCategory.key(muscle)
        if let target, !target.isNone { targets[key] = target }
        else if MuscleGroups.targeted.contains(muscle) && !defaultMuscleTarget.isNone { targets[key] = .noTarget }
        else { targets[key] = nil }
        muscleTargets = targets.isEmpty ? nil : targets
    }
    /// A muscle's own target, if it has one, so it takes the default again.
    mutating func useDefaultMuscleTarget(for muscle: String) {
        muscleTargets?[ExerciseCategory.key(muscle)] = nil
        if muscleTargets?.isEmpty == true { muscleTargets = nil }
    }
    /// True when the muscle has a target of its own, a none included.
    func hasOwnMuscleTarget(_ muscle: String) -> Bool { muscleTargets?[ExerciseCategory.key(muscle)] != nil }
    /// An area's weekly target, nil when the lifter has set none. It is the area's own, apart from any muscle's of the
    /// same name, so the Chest area and the Chest muscle each keep theirs.
    func areaTarget(for area: String) -> MuscleTarget? { areaTargets?[area].flatMap { $0.isNone ? nil : $0 } }
    /// Gives an area its own weekly target, or none.
    mutating func setAreaTarget(_ target: MuscleTarget?, for area: String) {
        guard MuscleGroups.placements.contains(area) else { return }
        var targets = areaTargets ?? [:]
        targets[area] = target.flatMap { $0.isNone ? nil : $0 }
        areaTargets = targets.isEmpty ? nil : targets
    }
    var areaTargetsAreValid: Bool {
        (areaTargets ?? [:]).allSatisfy { MuscleGroups.placements.contains($0.key) && $0.value.isValid }
    }
    /// A muscle's weekly volume target in kilograms; nil when the lifter has set none.
    func muscleVolumeTarget(for muscle: String) -> MuscleTarget? {
        muscleVolumeTargets?[ExerciseCategory.key(muscle)].flatMap { $0.isNone ? nil : $0 }
    }
    /// Gives a muscle its own weekly volume target in kilograms, or none.
    mutating func setMuscleVolumeTarget(_ target: MuscleTarget?, for muscle: String) {
        var targets = muscleVolumeTargets ?? [:]
        targets[ExerciseCategory.key(muscle)] = target.flatMap { $0.isNone ? nil : $0 }
        muscleVolumeTargets = targets.isEmpty ? nil : targets
    }
    /// An area's weekly volume target in kilograms, apart from a muscle of the same name; nil when the lifter has set none.
    func areaVolumeTarget(for area: String) -> MuscleTarget? { areaVolumeTargets?[area].flatMap { $0.isNone ? nil : $0 } }
    /// Gives an area its own weekly volume target in kilograms, or none.
    mutating func setAreaVolumeTarget(_ target: MuscleTarget?, for area: String) {
        guard MuscleGroups.placements.contains(area) else { return }
        var targets = areaVolumeTargets ?? [:]
        targets[area] = target.flatMap { $0.isNone ? nil : $0 }
        areaVolumeTargets = targets.isEmpty ? nil : targets
    }
    var volumeTargetsAreValid: Bool {
        let muscles = muscleVolumeTargets ?? [:], areas = areaVolumeTargets ?? [:]
        return muscles.count <= 200 && muscles.values.allSatisfy { $0.isValid(upTo: MuscleTarget.volumeLimit) }
            && areas.allSatisfy { MuscleGroups.placements.contains($0.key) && $0.value.isValid(upTo: MuscleTarget.volumeLimit) }
    }
    /// Secondary muscles get half a set. On unless turned off.
    var countsSecondaryMuscles: Bool { get { countsSecondary ?? true } set { countsSecondary = newValue ? nil : false } }
    var muscleTargetsAreValid: Bool {
        (muscleTargets ?? [:]).count <= 200 && (muscleTargets ?? [:]).values.allSatisfy(\.isValid) && (muscleTargetDefault?.isValid ?? true)
    }
    /// Where the Muscles screen counts each muscle, with the lifter's moves.
    var muscleAreaMap: MuscleAreas { MuscleAreas(muscleAreas) }
    var muscleAreasAreValid: Bool {
        let moved = muscleAreas ?? [:]
        return moved.count <= 500 && moved.allSatisfy { $0.key.count <= 200 && MuscleGroups.placements.contains($0.value) }
    }
}

/// One logged strength or bodyweight exercise in one workout, as the muscle views count it.
public struct MuscleCredit: Equatable, Sendable {
    /// Session start.
    public var date: Date
    public var sessionID: UUID
    public var exerciseID: UUID
    public var primary: String
    public var secondary: [String]
    /// Completed, not warm-up, as `Settings.clusterSets` counts them.
    public var sets: Double
    public var reps: Double
    /// Known loads only.
    public var volume: Double
}

/// The weeks a muscle's sets a week are averaged over, `[start, end)`.
public struct MuscleSpan: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var weeks: Int
    /// The week so far, used before there is a whole week of history.
    public var inProgress: Bool
}

/// One week or month of sets for a muscle, or for every muscle.
public struct MuscleBucket: Equatable, Sendable {
    public var start: Date
    /// Length of the period.
    public var days: Int
    /// Sets as the primary muscle.
    public var direct: Double
    /// Sets as a secondary muscle, before the half.
    public var secondary: Double
    public var volume: Double
    public func sets(includeSecondary: Bool) -> Double { direct + (includeSecondary ? secondary * 0.5 : 0) }
}

/// What the Muscles screen counts: hard sets, a secondary muscle at half a set when included, or volume.
public enum MuscleMeasure: Equatable, Sendable { case sets(includeSecondary: Bool), volume }

/// A muscle's work in one period, or a lift's toward a muscle.
public struct MuscleAmount: Equatable, Sendable {
    /// Sets as the primary muscle.
    public var direct: Double
    /// Sets as a secondary muscle, before the half.
    public var secondary: Double
    public var volume: Double
    public init(direct: Double = 0, secondary: Double = 0, volume: Double = 0) { self.direct = direct; self.secondary = secondary; self.volume = volume }
    public func value(_ measure: MuscleMeasure) -> Double {
        switch measure {
        case .sets(let includeSecondary): return direct + (includeSecondary ? secondary * 0.5 : 0)
        case .volume: return volume
        }
    }
}

/// What the Muscles chart is narrowed to: one muscle, or an area and every muscle in it.
public enum MuscleSelection: Equatable, Sendable {
    case muscle(String), area(String)
    private static let areaMark = "area:"
    /// As kept on the device: a muscle by its name, an area as "area:Legs", since Chest or Back names both an area
    /// and a muscle in it. Empty is no selection.
    public init?(saved: String) {
        guard !saved.isEmpty else { return nil }
        self = saved.hasPrefix(Self.areaMark) ? .area(String(saved.dropFirst(Self.areaMark.count))) : .muscle(saved)
    }
    public var saved: String {
        switch self { case .muscle(let name): return name; case .area(let name): return Self.areaMark + name }
    }
    public var name: String {
        switch self { case .muscle(let name), .area(let name): return name }
    }
    /// The area it belongs to, whose colour it is drawn in.
    public var area: String { area(in: MuscleAreas()) }
    public func area(in areas: MuscleAreas) -> String {
        switch self { case .muscle(let name): return areas.area(of: name); case .area(let name): return name }
    }
    public func contains(_ muscle: String) -> Bool { contains(muscle, in: MuscleAreas()) }
    public func contains(_ muscle: String, in areas: MuscleAreas) -> Bool {
        switch self { case .muscle(let name): return name == muscle; case .area(let name): return areas.area(of: muscle) == name }
    }
}

/// One week or month of the Muscles chart, `[start, end)`, with every muscle's work in it.
public struct MusclePeriod: Equatable, Sendable {
    public var start: Date
    public var end: Date
    /// The days of the period with history, a week at least: its whole length, but for a first month from the
    /// first workout's day and for the one in progress up to now.
    public var days: Int
    /// The week or month still running: drawn, never averaged.
    public var inProgress: Bool
    public var muscles: [String: MuscleAmount]
    public var weeks: Double { Double(Swift.max(days, 1)) / 7 }
    /// A muscle's amount a week here: a week's total, or a month's total over its weeks.
    public func weekly(_ measure: MuscleMeasure, muscle: String) -> Double { (muscles[muscle]?.value(measure) ?? 0) / weeks }
    /// The same for every muscle in `selection` added up; nil is every muscle.
    public func weekly(_ measure: MuscleMeasure, in selection: MuscleSelection? = nil) -> Double {
        muscles.reduce(0) { $0 + (selection?.contains($1.key) ?? true ? $1.value.value(measure) : 0) } / weeks
    }
}

public extension Array where Element == MusclePeriod {
    /// The periods every "a week" figure is the mean of: each complete one, so the week or month in progress is
    /// left out and a week off counts as zero. Before any is complete, the one in progress, over its days so far.
    var averaged: [MusclePeriod] {
        let complete = filter { !$0.inProgress }
        return complete.isEmpty ? self : complete
    }

    /// Each muscle's amount a week over `averaged`. Every muscle is divided by the same weeks, so the muscles add
    /// up to the figure for all of them.
    func weeklyAverage(_ measure: MuscleMeasure) -> [String: Double] {
        let periods = averaged
        let weeks = periods.reduce(0) { $0 + $1.weeks }
        guard weeks > 0 else { return [:] }
        var totals: [String: Double] = [:]
        for period in periods { for (name, amount) in period.muscles { totals[name, default: 0] += amount.value(measure) } }
        return totals.mapValues { $0 / weeks }
    }

    /// The amount a week of every muscle in `selection` (nil is every muscle) over `averaged`.
    func weeklyAverage(_ measure: MuscleMeasure, in selection: MuscleSelection?) -> Double {
        weeklyAverage(measure).reduce(0) { $0 + (selection?.contains($1.key) ?? true ? $1.value : 0) }
    }
}

public extension TrainingData {
    /// Puts a muscle in an area on the Muscles screen. Putting it back in the area its name gives clears the move.
    mutating func moveMuscle(_ muscle: String, to area: String) {
        guard MuscleGroups.placements.contains(area) else { return }
        var moved = settings.muscleAreas ?? [:]
        moved[ExerciseCategory.key(muscle)] = MuscleGroups.area(of: muscle) == area ? nil : area
        settings.muscleAreas = moved.isEmpty ? nil : moved
    }

    /// Renames a muscle on every exercise that names it, primary or secondary; logged workouts follow, as they count
    /// toward their exercise's muscles as they are now. A name already in use merges the two, keeping that muscle's
    /// area and targets; a new name takes the old one's area and targets, sets and volume. Returns what changed, for `undoRename`, or nil
    /// when nothing would.
    mutating func renameMuscle(_ old: String, to typed: String) -> MuscleRename? {
        let name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let from = MuscleGroups.clean(old), to = MuscleGroups.clean(name)
        guard !name.isEmpty, name.count <= 200, from != to else { return nil }
        func names(_ value: String?) -> Bool { value.map { MuscleGroups.clean($0) == from } ?? false }
        // A blank secondary entry, as a file's "Triceps|" left in earlier builds, names no muscle, so renaming Other
        // never turns it into one; a blank primary is Other.
        func namesSecondary(_ value: String) -> Bool { !ExerciseCategory.clean(value).isEmpty && names(value) }
        func renamed(_ list: [String]?) -> [String]? {
            guard let list else { return nil }
            var seen = Set<String>()
            return list.map { namesSecondary($0) ? to : $0 }.filter { seen.insert(MuscleGroups.clean($0)).inserted }
        }
        let named = Dictionary(exercises.filter { names($0.muscle) || ($0.secondaryMuscles ?? []).contains(where: namesSecondary) }
            .map { ($0.id, MuscleRename.Muscles(primary: $0.muscle, secondary: $0.secondaryMuscles)) }, uniquingKeysWith: { first, _ in first })
        guard !named.isEmpty else { return nil }
        let merged = musclesInUse().contains(to)
        let keys = [ExerciseCategory.key(from), ExerciseCategory.key(to)], targets = settings.muscleTargets ?? [:], areas = settings.muscleAreas ?? [:]
        let volumeTargets = settings.muscleVolumeTargets ?? [:]
        let area = settings.muscleAreaMap.area(of: from), target = settings.muscleTarget(for: from), volumeTarget = settings.muscleVolumeTarget(for: from)
        for e in exercises.indices where named[exercises[e].id] != nil {
            if names(exercises[e].muscle) { exercises[e].muscle = to }
            exercises[e].secondaryMuscles = renamed(exercises[e].secondaryMuscles)?.filter { MuscleGroups.clean($0) != MuscleGroups.clean(exercises[e].muscle) }
        }
        // The old name's area and targets go with it, unless the name it joins has its own.
        settings.muscleAreas?[ExerciseCategory.key(from)] = nil
        if !merged { moveMuscle(to, to: area) }
        if !merged, settings.muscleTarget(for: to) != target { settings.setMuscleTarget(target, for: to) }
        if !merged { settings.setMuscleVolumeTarget(volumeTarget, for: to) }
        settings.muscleTargets?[ExerciseCategory.key(from)] = nil
        settings.muscleVolumeTargets?[ExerciseCategory.key(from)] = nil
        if settings.muscleAreas?.isEmpty == true { settings.muscleAreas = nil }
        if settings.muscleTargets?.isEmpty == true { settings.muscleTargets = nil }
        if settings.muscleVolumeTargets?.isEmpty == true { settings.muscleVolumeTargets = nil }
        var changed: [UUID: MuscleRename.Change<MuscleRename.Muscles>] = [:]
        for exercise in exercises {
            guard let before = named[exercise.id] else { continue }
            changed[exercise.id] = .init(before: before, after: MuscleRename.Muscles(primary: exercise.muscle, secondary: exercise.secondaryMuscles))
        }
        let targetsNow = settings.muscleTargets ?? [:], volumeTargetsNow = settings.muscleVolumeTargets ?? [:], areasNow = settings.muscleAreas ?? [:]
        return MuscleRename(old: from, new: to, merged: merged, exercises: changed,
                            targets: Dictionary(keys.map { ($0, .init(before: targets[$0], after: targetsNow[$0])) }, uniquingKeysWith: { first, _ in first }),
                            volumeTargets: Dictionary(keys.map { ($0, .init(before: volumeTargets[$0], after: volumeTargetsNow[$0])) }, uniquingKeysWith: { first, _ in first }),
                            areas: Dictionary(keys.map { ($0, .init(before: areas[$0], after: areasNow[$0])) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Puts back what a rename changed. A muscle, target, or area changed since keeps that change, and so does every
    /// other muscle's target and area.
    mutating func undoRename(_ rename: MuscleRename) {
        for e in exercises.indices {
            guard let change = rename.exercises[exercises[e].id] else { continue }
            if exercises[e].muscle == change.after.primary { exercises[e].muscle = change.before.primary }
            if exercises[e].secondaryMuscles == change.after.secondary { exercises[e].secondaryMuscles = change.before.secondary }
        }
        var targets = settings.muscleTargets ?? [:], volumeTargets = settings.muscleVolumeTargets ?? [:], areas = settings.muscleAreas ?? [:]
        for (key, change) in rename.targets where targets[key] == change.after { targets[key] = change.before }
        for (key, change) in rename.volumeTargets where volumeTargets[key] == change.after { volumeTargets[key] = change.before }
        for (key, change) in rename.areas where areas[key] == change.after { areas[key] = change.before }
        settings.muscleTargets = targets.isEmpty ? nil : targets
        settings.muscleVolumeTargets = volumeTargets.isEmpty ? nil : volumeTargets
        settings.muscleAreas = areas.isEmpty ? nil : areas
    }

    /// Every muscle the library's exercises name, as rows name them.
    func musclesInUse() -> Set<String> {
        var names = Set<String>()
        for exercise in exercises {
            names.insert(MuscleGroups.clean(exercise.muscle))
            (exercise.secondaryMuscles ?? []).filter { !ExerciseCategory.clean($0).isEmpty }.forEach { names.insert(MuscleGroups.clean($0)) }
        }
        return names
    }

    /// The muscles a logged exercise counts toward: the exercise's muscles as they are now, so relabeling an exercise
    /// relabels its history and one muscle never splits into two rows. An exercise no longer in the library keeps the
    /// muscles recorded with the workout.
    func muscles(of item: SessionExercise) -> (primary: String, secondary: [String]) {
        muscles(of: item, exercise: exercise(item.exerciseID))
    }

    func muscles(of item: SessionExercise, exercise: Exercise?) -> (primary: String, secondary: [String]) {
        let primary = MuscleGroups.clean(exercise?.muscle ?? item.muscle ?? "Other")
        var seen: Set<String> = [primary]
        let recorded = exercise.map { $0.secondaryMuscles ?? [] } ?? item.secondaryMuscles ?? []
        // A blank entry, as a file's "Triceps|" leaves, names no muscle rather than Other.
        let secondary = recorded.filter { !ExerciseCategory.clean($0).isEmpty }.map(MuscleGroups.clean).filter { seen.insert($0).inserted }
        return (primary, secondary)
    }

    /// One entry per logged strength or bodyweight exercise per workout, oldest first.
    func muscleCredits(programID: UUID? = nil) -> [MuscleCredit] {
        let library = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var credits: [MuscleCredit] = []
        for session in sessions(inProgram: programID).sorted(by: { $0.startedAt < $1.startedAt }) where session.skipped != true {
            for item in session.exercises where item.mode != .cardio {
                let sets = item.sets.filter { $0.completedAt != nil && $0.plan.kind != .warmup }
                guard !sets.isEmpty else { continue }
                let muscles = muscles(of: item, exercise: library[item.exerciseID])
                // A bodyweight lift logged before any weigh-in is weighed at the first one, as the body weight ratio is,
                // so its volume does not start from nothing at the first weigh-in.
                let body = item.mode == .bodyweight ? ratioBodyWeight(session) : session.bodyWeight
                let volume = sets.reduce(0.0) { $0 + (item.load(of: $1, bodyWeight: body) ?? 0) * ($1.repCount ?? 0) }
                // Counted from the whole plan, so a skipped top set still ends the cluster before it.
                let counted = item.sets.filter { $0.plan.kind != .warmup }.countedSets(settings.clusterSets ?? .each)
                credits.append(MuscleCredit(date: session.startedAt, sessionID: session.id, exerciseID: item.exerciseID, primary: muscles.primary,
                                            secondary: muscles.secondary, sets: counted, reps: sets.compactMap(\.repCount).reduce(0, +), volume: volume))
            }
        }
        return credits
    }

    func muscleSummary(programID: UUID? = nil, since: Date = .distantPast, until: Date = .distantFuture) -> [MuscleSummary] {
        muscleCredits(programID: programID).summary(since: since, until: until)
    }

    /// Working-set volume per week (or month), credited to primary muscles like `muscleSummary`, each period
    /// counted whole. Empty weeks are kept so gaps show. `muscle` limits it to one primary muscle.
    func volumeBuckets(programID: UUID? = nil, since: Date, until: Date = .now, muscle: String? = nil, monthly: Bool, calendar: Calendar = .current) -> [VolumeBucket] {
        muscleCredits(programID: programID).buckets(muscle: muscle, since: since, until: until, monthly: monthly, calendar: calendar)
            .map { VolumeBucket(start: $0.start, volume: $0.volume) }
    }

    /// Gives starter exercises still on their original broad muscle a specific one and their secondary
    /// muscles. Only exercises with the starter id, the original muscle, and no secondary muscles change,
    /// so a lifter's own choice is never overridden, and two synced devices make the same change.
    mutating func refineStarterMuscles() {
        for entry in StarterMuscles.table {
            let id = ExternalHistoryCSV.stableID("starter|exercise|\(entry.name)")
            guard let index = exercises.firstIndex(where: { $0.id == id }), exercises[index].muscle == entry.original,
                  (exercises[index].secondaryMuscles ?? []).isEmpty else { continue }
            exercises[index].muscle = entry.primary
            if !entry.secondary.isEmpty { exercises[index].secondaryMuscles = entry.secondary }
        }
        settings.muscleRevision = Swift.max(settings.muscleRevision ?? 0, 1)
    }

    /// The muscles revision this build brings a library to (`refineMuscles`).
    static let currentMuscleRevision = 2

    /// Brings a library's catalog exercises to this build's muscles, one revision at a time: 1 gives the starter
    /// exercises their specific muscles, 2 splits Back and Shoulders into their parts. Each changes only exercises
    /// still as the catalog made them, and running it again changes nothing.
    mutating func refineMuscles() {
        if settings.muscleRevision == nil { refineStarterMuscles() }
        if (settings.muscleRevision ?? 0) < 2 { splitBackAndShoulders() }
    }

    /// Gives exercises still on the muscles the catalog gave them through Build 44 the catalog's parts of the back and
    /// shoulders: Lats, Upper Back, Lower Back, and Front, Side, and Rear Delts. An exercise is matched by the catalog's
    /// id or name and changes only when its muscles are exactly those, so a lifter's own choice stays, and two synced
    /// devices make the same change. Logged workouts are left as they are and count toward the exercise's new muscles.
    /// A muscle's own weekly target goes to its area when nothing names that muscle any longer and the area has none;
    /// targets and moves saved under a spelling now read as another name, such as Rear Delt, follow it.
    mutating func splitBackAndShoulders() {
        let before = namedMuscles()
        for index in exercises.indices {
            let exercise = exercises[index]
            guard let entry = ExerciseCatalog.exercise(exercise.id) ?? ExerciseCatalog.exercise(named: exercise.name),
                  let earlier = ExerciseCatalog.beforeSplit[entry.name],
                  exercise.muscle == earlier.muscle, (exercise.secondaryMuscles ?? []) == earlier.secondary else { continue }
            exercises[index].muscle = entry.muscle
            exercises[index].secondaryMuscles = entry.secondaryMuscles
        }
        func respelled<Value>(_ saved: [String: Value]?) -> [String: Value]? {
            guard var saved else { return nil }
            for key in saved.keys.sorted() where MuscleGroups.respelled(key: key) != key {
                let now = MuscleGroups.respelled(key: key)
                if saved[now] == nil { saved[now] = saved[key] }
                saved[key] = nil
            }
            return saved.isEmpty ? nil : saved
        }
        settings.muscleTargets = respelled(settings.muscleTargets)
        settings.muscleAreas = respelled(settings.muscleAreas)
        for muscle in before.subtracting(namedMuscles()).sorted() {
            let key = ExerciseCategory.key(muscle), area = settings.muscleAreaMap.area(of: muscle)
            guard let own = settings.muscleTargets?[key], !own.isNone, settings.areaTarget(for: area) == nil else { continue }
            settings.setAreaTarget(own, for: area)
            settings.muscleTargets?[key] = nil
        }
        if settings.muscleTargets?.isEmpty == true { settings.muscleTargets = nil }
        settings.muscleRevision = Swift.max(settings.muscleRevision ?? 0, 2)
    }

    /// The muscles strength lifts name, the library's and those logged with an exercise no longer in it, that count
    /// in an area other than `area`, grouped by the area each counts in now. Areas come in `placements` order and
    /// muscles in `MuscleGroups.sorted` order. Add Muscle on an area's hold offers these.
    func muscles(outside area: String) -> [(area: String, muscles: [String])] {
        let placement = settings.muscleAreaMap
        var names = Set<String>()
        for exercise in exercises where exercise.mode != .cardio {
            names.insert(MuscleGroups.clean(exercise.muscle))
            (exercise.secondaryMuscles ?? []).filter { !ExerciseCategory.clean($0).isEmpty }.forEach { names.insert(MuscleGroups.clean($0)) }
        }
        names.formUnion(loggedMuscles())
        let grouped = Dictionary(grouping: names.filter { placement.area(of: $0) != area }) { placement.area(of: $0) }
        return MuscleGroups.placements.compactMap { place in grouped[place].map { (place, MuscleGroups.sorted($0)) } }
    }

    /// Every muscle a row on the Muscles screen can name: the library's, and those recorded with workouts whose
    /// exercise is no longer in it.
    private func namedMuscles() -> Set<String> { musclesInUse().union(loggedMuscles()) }

    /// The muscles of strength work logged with an exercise no longer in the library.
    private func loggedMuscles() -> Set<String> {
        var names = Set<String>()
        let library = Set(exercises.map(\.id))
        for item in (sessions + [activeSession].compactMap { $0 }).flatMap(\.exercises) where item.mode != .cardio && !library.contains(item.exerciseID) {
            let muscles = muscles(of: item, exercise: nil)
            names.insert(muscles.primary); names.formUnion(muscles.secondary)
        }
        return names
    }
}

/// The starter catalog's muscles as first shipped, and the specific muscle and secondary muscles each gets.
enum StarterMuscles {
    static let table: [(name: String, original: String, primary: String, secondary: [String])] = [
        ("Bench press", "Chest", "Chest", ["Triceps", "Front Delts"]), ("Push-up", "Chest", "Chest", ["Triceps", "Front Delts"]),
        ("Dip", "Chest", "Chest", ["Triceps", "Front Delts"]), ("Incline dumbbell press", "Chest", "Chest", ["Front Delts", "Triceps"]),
        ("Cable lateral raise", "Shoulders", "Side Delts", []), ("Dumbbell lateral raise", "Shoulders", "Side Delts", []),
        ("Overhead press", "Shoulders", "Front Delts", ["Triceps"]), ("Seated dumbbell press", "Shoulders", "Front Delts", ["Triceps"]),
        ("Face pull", "Shoulders", "Rear Delts", ["Upper Back"]),
        ("Barbell row", "Back", "Upper Back", ["Lats", "Biceps"]), ("Chest-supported row", "Back", "Upper Back", ["Lats", "Biceps"]),
        ("Lat pulldown", "Back", "Lats", ["Upper Back", "Biceps"]), ("Seated cable row", "Back", "Upper Back", ["Lats", "Biceps"]),
        ("Pull-up", "Back", "Lats", ["Upper Back", "Biceps"]), ("Chin-up", "Back", "Lats", ["Biceps", "Upper Back"]),
        ("Squat", "Legs", "Quadriceps", ["Glutes"]), ("Front squat", "Legs", "Quadriceps", ["Glutes"]), ("Leg press", "Legs", "Quadriceps", ["Glutes"]),
        ("Bulgarian split squat", "Legs", "Quadriceps", ["Glutes"]), ("Leg extension", "Legs", "Quadriceps", []),
        ("Deadlift", "Legs", "Hamstrings", ["Glutes", "Lower Back"]), ("Romanian deadlift", "Legs", "Hamstrings", ["Glutes"]), ("Leg curl", "Legs", "Hamstrings", []),
        ("Hip thrust", "Glutes", "Glutes", ["Hamstrings"]), ("Calf raise", "Legs", "Calves", []),
        ("Cable curl", "Arms", "Biceps", []), ("Dumbbell curl", "Arms", "Biceps", []), ("Hammer curl", "Arms", "Biceps", ["Forearms"]),
        ("Triceps pressdown", "Arms", "Triceps", []), ("Overhead triceps extension", "Arms", "Triceps", []),
    ]
}

public extension Array where Element == MuscleCredit {
    /// The first credit on or after `date`. The array is in date order.
    private func firstIndex(onOrAfter date: Date) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if self[middle].date < date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func slice(since: Date, until: Date) -> ArraySlice<MuscleCredit> {
        let start = firstIndex(onOrAfter: since)
        return self[start..<Swift.max(start, firstIndex(onOrAfter: until))]
    }

    /// Sets, reps, and volume per muscle in `[since, until)`, most direct sets first.
    func summary(since: Date, until: Date) -> [MuscleSummary] {
        var result: [String: MuscleSummary] = [:]
        for credit in slice(since: since, until: until) {
            var entry = result[credit.primary] ?? MuscleSummary(name: credit.primary)
            entry.directSets += credit.sets; entry.reps += credit.reps; entry.volume += credit.volume; entry.sessions.insert(credit.sessionID)
            result[credit.primary] = entry
            for name in credit.secondary {
                var other = result[name] ?? MuscleSummary(name: name)
                other.secondarySets += credit.sets; other.sessions.insert(credit.sessionID)
                result[name] = other
            }
        }
        return result.values.sorted { $0.directSets == $1.directSets ? $0.name < $1.name : $0.directSets > $1.directSets }
    }

    /// Calendar weeks, or months when `monthly`, from the one holding `since` or the first credit, whichever is
    /// later, to the one in progress at `until`. Each counts its whole length, so the first bar is never a partial
    /// week. Empty periods between workouts are kept so gaps show; none come before the first workout, so a year's
    /// range for a lifter who started in October holds no empty months to pull the average down. `muscle` nil is
    /// every muscle.
    func buckets(muscle: String?, since: Date, until: Date, monthly: Bool, calendar: Calendar) -> [MuscleBucket] {
        let first = Swift.max(since, self.first?.date ?? until)
        let unit: Calendar.Component = monthly ? .month : .weekOfYear
        guard var start = calendar.dateInterval(of: unit, for: first)?.start else { return [] }
        var buckets: [MuscleBucket] = []
        while start < until, buckets.count < 520 {
            guard let end = calendar.date(byAdding: unit, value: 1, to: start) else { break }
            var bucket = MuscleBucket(start: start, days: calendar.dateComponents([.day], from: start, to: end).day ?? 7, direct: 0, secondary: 0, volume: 0)
            for credit in slice(since: start, until: end) {
                if muscle == nil || credit.primary == muscle { bucket.direct += credit.sets; bucket.volume += credit.volume }
                if let muscle, credit.secondary.contains(muscle) { bucket.secondary += credit.sets }
            }
            buckets.append(bucket)
            start = end
        }
        return buckets
    }

    /// The Muscles chart: calendar weeks, or months when `monthly`, as `buckets` lays them out (from the one holding
    /// `since` or the first credit, whichever is later, empty ones kept), with every muscle's sets and volume in
    /// each. The one holding `until` is in progress. Each counts its days with history, never under a week: a month
    /// the first workout came partway through counts from that day, and the one in progress up to `until`.
    func periods(since: Date, until: Date, monthly: Bool, calendar: Calendar) -> [MusclePeriod] {
        let first = Swift.max(since, self.first?.date ?? until)
        let origin = calendar.startOfDay(for: self.first?.date ?? until)
        let unit: Calendar.Component = monthly ? .month : .weekOfYear
        guard var start = calendar.dateInterval(of: unit, for: first)?.start else { return [] }
        var periods: [MusclePeriod] = []
        while start < until, periods.count < 520 {
            guard let end = calendar.date(byAdding: unit, value: 1, to: start) else { break }
            var muscles: [String: MuscleAmount] = [:]
            for credit in slice(since: start, until: end) {
                muscles[credit.primary, default: MuscleAmount()].direct += credit.sets
                muscles[credit.primary, default: MuscleAmount()].volume += credit.volume
                for name in credit.secondary { muscles[name, default: MuscleAmount()].secondary += credit.sets }
            }
            let days = calendar.dateComponents([.day], from: Swift.max(start, origin), to: Swift.min(end, until)).day ?? 7
            periods.append(MusclePeriod(start: start, end: end, days: Swift.max(7, days), inProgress: end > until, muscles: muscles))
            start = end
        }
        return periods
    }

    /// Each muscle's amount a week over the `days` just before `start`, divided by the weeks of them that have
    /// history. Nil with under two such weeks, or for all of history (`days` 0), which has nothing before it.
    func weeklyBefore(_ start: Date, days: Int, measure: MuscleMeasure) -> [String: Double]? {
        guard days > 0, let firstDate = first?.date else { return nil }
        let from = start.addingTimeInterval(-Double(days) * 86_400)
        let weeks = start.timeIntervalSince(Swift.max(from, firstDate)) / (7 * 86_400)
        guard weeks >= 2 else { return nil }
        var result: [String: Double] = [:]
        for row in summary(since: from, until: start) {
            let amount = MuscleAmount(direct: row.directSets, secondary: row.secondarySets, volume: row.volume)
            result[row.name] = amount.value(measure) / weeks
        }
        return result
    }

    /// The lifts behind a muscle or an area in `[since, until)`, the most of `measure` first; a lift with none of
    /// it is left out. A lift counts once for each muscle of the selection it trains, as the muscles' own rows do,
    /// so the lifts add up to the selection's figure.
    func lifts(in selection: MuscleSelection, since: Date, until: Date, measure: MuscleMeasure,
               areas: MuscleAreas = MuscleAreas()) -> [(exerciseID: UUID, amount: MuscleAmount)] {
        var totals: [UUID: MuscleAmount] = [:]
        for credit in slice(since: since, until: until) {
            let secondary = credit.secondary.filter { selection.contains($0, in: areas) }.count
            let primary = selection.contains(credit.primary, in: areas)
            guard primary || secondary > 0 else { continue }
            var amount = totals[credit.exerciseID] ?? MuscleAmount()
            if primary { amount.direct += credit.sets; amount.volume += credit.volume }
            amount.secondary += credit.sets * Double(secondary)
            totals[credit.exerciseID] = amount
        }
        return totals.filter { $0.value.value(measure) > 0 }
            .sorted { a, b in
                let left = a.value.value(measure), right = b.value.value(measure)
                return left != right ? left > right : a.key.uuidString < b.key.uuidString
            }
            .map { (exerciseID: $0.key, amount: $0.value) }
    }

    /// Exercises behind a muscle in `[since, until)`, the most sets first (secondary at half).
    func exercises(for muscle: String, since: Date, until: Date) -> [(exerciseID: UUID, direct: Double, secondary: Double)] {
        var totals: [UUID: (direct: Double, secondary: Double)] = [:]
        for credit in slice(since: since, until: until) {
            if credit.primary == muscle { totals[credit.exerciseID, default: (0, 0)].direct += credit.sets }
            else if credit.secondary.contains(muscle) { totals[credit.exerciseID, default: (0, 0)].secondary += credit.sets }
        }
        func weight(_ entry: (direct: Double, secondary: Double)) -> Double { entry.direct + entry.secondary / 2 }
        return totals.sorted { weight($0.value) != weight($1.value) ? weight($0.value) > weight($1.value) : $0.key.uuidString < $1.key.uuidString }
            .map { (exerciseID: $0.key, direct: $0.value.direct, secondary: $0.value.secondary) }
    }

    /// The whole calendar weeks a muscle average covers: the `weeks` before the week in progress (0 is every week
    /// since the first workout), starting no earlier than the week of the first workout. The week in progress is
    /// never part of it. With no whole week of history yet, it is the week so far, counted as one week.
    func fullWeeks(_ weeks: Int, now: Date, calendar: Calendar) -> MuscleSpan {
        let current = calendar.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let first = self.first.flatMap { calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start } ?? current
        let wanted = weeks == 0 ? first : calendar.date(byAdding: .weekOfYear, value: -weeks, to: current) ?? first
        let start = Swift.max(wanted, first)
        let count = calendar.dateComponents([.weekOfYear], from: start, to: current).weekOfYear ?? 0
        guard count > 0 else { return MuscleSpan(start: current, end: now.addingTimeInterval(1), weeks: 1, inProgress: true) }
        return MuscleSpan(start: start, end: current, weeks: count, inProgress: false)
    }

    /// Sets a week per muscle over whole weeks (`fullWeeks`), and the same number of weeks just before when at
    /// least two whole weeks of history come before them.
    func weeklySets(weeks: Int, now: Date, includeSecondary: Bool, calendar: Calendar) -> (current: [String: Double], previous: [String: Double]?, span: MuscleSpan) {
        let span = fullWeeks(weeks, now: now, calendar: calendar)
        func sets(_ start: Date, _ end: Date, weeks: Int) -> [String: Double] {
            var result: [String: Double] = [:]
            for row in summary(since: start, until: end) where row.setCount(includeSecondary: includeSecondary) > 0 {
                result[row.name] = row.setCount(includeSecondary: includeSecondary) / Double(Swift.max(1, weeks))
            }
            return result
        }
        let current = sets(span.start, span.end, weeks: span.weeks)
        guard !span.inProgress, let first = self.first.flatMap({ calendar.dateInterval(of: .weekOfYear, for: $0.date)?.start }),
              let wanted = calendar.date(byAdding: .weekOfYear, value: -span.weeks, to: span.start) else { return (current, nil, span) }
        let start = Swift.max(wanted, first)
        let before = calendar.dateComponents([.weekOfYear], from: start, to: span.start).weekOfYear ?? 0
        guard before >= Swift.min(2, span.weeks) else { return (current, nil, span) }
        return (current, sets(start, span.start, weeks: before), span)
    }

    /// Sets per muscle over the `days` before `now` (0 is all of history): the total for a week, else the
    /// average a week. A window reaching back past the first workout is divided by the weeks trained, never
    /// fewer than one. The same length just before comes back too, when at least two weeks of history come
    /// before the window.
    func weeklySets(days: Int, now: Date, includeSecondary: Bool) -> (current: [String: Double], previous: [String: Double]?) {
        guard let firstDate = first?.date else { return ([:], nil) }
        let day = 86_400.0
        let since = days == 0 ? firstDate : now.addingTimeInterval(-Double(days) * day)
        func weeks(_ start: Date, _ end: Date) -> Double {
            days == 7 ? 1 : Swift.max(7, Swift.min(end.timeIntervalSince(start), end.timeIntervalSince(firstDate)) / day) / 7
        }
        func sets(_ start: Date, _ end: Date) -> [String: Double] {
            let divisor = weeks(start, end)
            var result: [String: Double] = [:]
            for row in summary(since: start, until: end.addingTimeInterval(1)) where row.setCount(includeSecondary: includeSecondary) > 0 {
                result[row.name] = row.setCount(includeSecondary: includeSecondary) / divisor
            }
            return result
        }
        let current = sets(since, now)
        guard days > 0, since.timeIntervalSince(firstDate) >= 14 * day else { return (current, nil) }
        return (current, sets(since.addingTimeInterval(-Double(days) * day), since.addingTimeInterval(-1)))
    }
}
