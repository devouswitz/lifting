import Foundation

/// Weeks saved to use again on any exercise.
public struct WeekPreset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var weeks: [CycleWeek]
    public var resetAfter: Int
    public var resetPercent: Double
    public var workoutsPerWeek: Int?
    /// The percentage of 1RM its percentages are of, when it is known.
    public var share: Double?
    public init(id: UUID = UUID(), name: String, weeks: [CycleWeek], resetAfter: Int = 0, resetPercent: Double = 10, workoutsPerWeek: Int? = nil, share: Double? = nil) {
        self.id = id; self.name = name; self.weeks = weeks; self.resetAfter = resetAfter; self.resetPercent = resetPercent; self.workoutsPerWeek = workoutsPerWeek; self.share = share
    }
    /// The weeks with ids of their own, their rules pointing among the copies.
    public func copiedWeeks() -> [CycleWeek] {
        var table = CycleTable(variantID: id, weeks: weeks)
        table.renumber(as: UUID())
        return table.weeks
    }
    var isValid: Bool {
        !name.isEmpty && name.count <= 200
            && Cycle(id: id, ownerID: id, exerciseID: id, tables: [CycleTable(variantID: id, weeks: weeks)], resetAfter: resetAfter, resetPercent: resetPercent, workoutsPerWeek: workoutsPerWeek).isValid
    }
}

/// A whole program with its weeks: which lifts it trains, on which days, with which sets. Added as an ordinary program,
/// it is then edited as any other.
public struct ProgramPreset: Identifiable, Sendable {
    public struct Lift: Sendable {
        /// The catalog's name for it, which can be changed as the program is made.
        public var name: String
        /// Tells apart a lift trained at two weights, as GZCLP's tiers.
        public var tier: String?
    }
    public struct Item: Sendable {
        /// Index in `lifts`.
        public var lift: Int
        /// Tells its weeks from the program's others, as GZCLP's T1.
        public var name = ""
        /// Weeks for an upper-body lift, or for a lower-body one, which goes up in bigger steps. Nil suits any.
        var upper: Bool?
        public var weeks: [CycleWeek]
    }
    public struct Day: Sendable { public var name: String; public var items: [Item] }
    public var name: String
    public var lifts: [Lift]
    public var days: [Day]
    /// The percentage of 1RM the max is. Nil for working weights.
    public var share: Double?
    public var id: String { name }
    /// How many weeks its longest lift runs for. Weeks a lift goes to on its own, as GZCLP's stages, are not counted.
    public var weeks: Int {
        days.flatMap(\.items).map(\.weeks).filter { !$0.contains { ($0.rules ?? []).contains { $0.goTo != nil } } }.map(\.count).max() ?? 1
    }
    /// Its weeks for one exercise alone, on any day: 5/3/1 with the step its muscle takes, one of GZCLP's tiers, or the
    /// whole of Smolov, a session each time the exercise is trained.
    public func blocks(for exercise: Exercise?) -> [WeekPreset] {
        if lifts.count == 1 { return [WeekPreset(name: name, weeks: sessions, workoutsPerWeek: 1, share: share)] }
        let upper = exercise.map(\.isUpperBody) ?? true
        var found: [WeekPreset] = []
        for item in days.flatMap(\.items) where item.upper ?? upper == upper {
            let title = item.name.isEmpty ? name : item.name
            if !found.contains(where: { $0.name == title }) { found.append(WeekPreset(name: title, weeks: item.weeks, share: share)) }
        }
        return found.sorted { $0.name < $1.name }
    }
    /// Every workout of a program of one lift, in order.
    private var sessions: [CycleWeek] {
        (0..<weeks).flatMap { w -> [CycleWeek] in
            let done = days.map { $0.items[0].weeks[w] }.filter { !$0.sets.isEmpty }
            return done.enumerated().map { index, day in
                var session = day
                if done.count > 1 || day.name == nil { session.name = "\(day.name ?? "Week \(w + 1)") · Day \(index + 1)" }
                return session
            }
        }
    }
}

extension Exercise {
    /// Trained with the arms, chest, shoulders or upper back.
    var isUpperBody: Bool { MuscleGroups.area(of: muscle) != "Legs" && !muscle.lowercased().contains("lower back") }
}

public extension TrainingData {
    mutating func saveWeekPreset(_ preset: WeekPreset) throws {
        var copy = preset
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.weeks = preset.copiedWeeks()
        for w in copy.weeks.indices { copy.weeks[w].sets.removeAll { $0.kind == .warmup } }
        guard copy.isValid else { throw TrainingError.invalid("Name the preset and check its sets.") }
        if let index = weekPresets.firstIndex(where: { $0.id == copy.id }) { weekPresets[index] = copy } else { weekPresets.append(copy) }
    }

    /// A plan's weeks taken from a preset: on the max its exercise has where the week ends alike, joined to the block the
    /// exercise runs on another day, or on a max from its history. Zero is not known.
    func weeksEdit(for variantID: UUID, taking preset: WeekPreset) -> WeeksEdit {
        let old = weeksEdit(for: variantID), had = old.weeks.hasPercentages
        guard let plan = variant(variantID) else { return old }
        var edit = old
        edit.weeks = preset.copiedWeeks(); edit.week = 0
        let others = cyclesToShare(for: variantID)
        if preset.workoutsPerWeek != nil, let running = others.first(where: { cycle in
            cycle.exerciseID == plan.exerciseID && cycle.workoutsPerWeek == preset.workoutsPerWeek && cycle.tables.contains { $0.variantID != variantID && $0.weeks.isAlike(preset.weeks) }
        }), let table = running.tables.first(where: { $0.variantID != variantID && $0.weeks.isAlike(preset.weeks) }) {
            edit.cycleID = running.id; edit.week = table.week; edit.max = running.max
            edit.resetAfter = running.resetAfter; edit.resetPercent = running.resetPercent; edit.workoutsPerWeek = running.workoutsPerWeek
            return edit
        }
        let shared = others.first { $0.id == old.cycleID }
        let shares = shared != nil, conflicts = shared.map { cycle in edit.weeks.conflicts(with: cycle.tables.filter { $0.variantID != variantID }.map(\.weeks)) } ?? false
        if shares, !conflicts, old.workoutsPerWeek == nil, preset.workoutsPerWeek == nil { return edit }
        if shares { edit.cycleID = nil }
        edit.resetAfter = preset.resetAfter; edit.resetPercent = preset.resetPercent; edit.workoutsPerWeek = preset.workoutsPerWeek
        // The same prescription again keeps its max.
        if had, old.weeks.hasSameRules(as: edit.weeks), edit.weeks.hasPercentages { return edit }
        // Without percentages it starts at the weight it was working at, and not at the max that was a share of.
        if had, !edit.weeks.hasPercentages { edit.max = old.weeks.leadWeight(from: old.week, max: old.max, rounding: plan.rounding, plates: plateSet(for: plan.exerciseID)) ?? 0 }
        guard edit.weeks.hasPercentages, !had || preset.share != nil else { return edit }
        if let best = bestEstimatedMax(plan.exerciseID) { edit.max = roundDown(best * (preset.share ?? 90) / 100, to: unit(for: plan.exerciseID).defaultRounding) }
        // What share of 1RM the old max was is not known, and the new one is entered.
        else { edit.max = 0 }
        return edit
    }

    /// The weeks a plan is in: its own, or for one swapped in for the next workout alone, those of the plan it takes the
    /// place of.
    func weeks(shownFor plan: Variant) -> CycleTable? {
        if let table = cycleTable(for: plan.id) { return table }
        guard !isOnADay(plan.id), let source = plan.substitutionSourceID.flatMap(variant), exercise(source.exerciseID)?.mode == exercise(plan.exerciseID)?.mode else { return nil }
        return cycleTable(for: source.id)
    }
    /// Whether a day has the plan as saved, and not for its next workout alone.
    func isOnADay(_ variantID: UUID) -> Bool { routines.contains { $0.slots.contains { $0.variantID == variantID } } }

    /// The exercise a preset names, as the library or the catalog has it.
    func presetExercise(_ name: String) -> Exercise? {
        exercises.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } ?? catalogExercisesNotInLibrary().first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A lift's best estimated 1RM, in kilograms, over every workout.
    func bestEstimatedMax(_ exerciseID: UUID) -> Double? {
        sessions.filter { $0.skipped != true }.flatMap { session in
            session.exercises.filter { $0.exerciseID == exerciseID }.compactMap { bestEstimate(in: $0, bodyWeight: session.bodyWeight) }
        }.max()
    }
}

public extension ProgramPreset {
    /// The built-in programs, their steps in the app's unit. Where published versions differ, each says which it follows.
    static func all(_ unit: WeightUnit) -> [ProgramPreset] {
        [fiveThreeOne(unit), gzclp(unit), smolov(unit)]
    }

    // MARK: 5/3/1

    /// The first two sets and an AMRAP top set, of a training max of 90% of 1RM.
    private static func wave(_ percents: [Double], _ reps: [Int], amrap: Bool = true) -> [SetPlan] {
        zip(percents, reps).enumerated().map { index, set in share(set.0, set.1, amrap: amrap && index == percents.count - 1) }
    }
    private static let waves = [wave([65, 75, 85], [5, 5, 5]), wave([70, 80, 90], [3, 3, 3]), wave([75, 85, 95], [5, 3, 1])]
    /// The max goes up as the third week ends, by 5 lb on the presses and 10 lb on the squat and deadlift (2.5 and 5 kg),
    /// when the 1+ set got its rep.
    private static func raise(upper: Bool, _ unit: WeightUnit) -> CycleRule {
        CycleRule(reps: 1, weight: unit.kilograms(unit == .kg ? (upper ? 2.5 : 5) : (upper ? 5 : 10)))
    }
    private static func fiveThreeOne(_ unit: WeightUnit) -> ProgramPreset {
        func weeks(upper: Bool) -> [CycleWeek] {
            var weeks = waves.map { CycleWeek(sets: $0) }
            weeks[2].rules = [raise(upper: upper, unit)]
            return weeks + [CycleWeek(name: "Deload", sets: wave([40, 50, 60], [5, 5, 5], amrap: false))]
        }
        let lifts = [("Overhead press", true), ("Deadlift", false), ("Bench press", true), ("Squat", false)]
        return ProgramPreset(name: "5/3/1", lifts: lifts.map { Lift(name: $0.0) }, days: lifts.enumerated().map { index, lift in
            Day(name: lift.0, items: [Item(lift: index, upper: lift.1, weeks: weeks(upper: lift.1))])
        }, share: 90)
    }

    // MARK: GZCLP

    /// Each lift moves through its stages on its own: reaching the count adds weight and stays, missing it keeps the
    /// weight and goes to the next stage, and missing the last starts over 10% lighter. A lift's first and second tier
    /// have weights of their own.
    private static func gzclp(_ unit: WeightUnit) -> ProgramPreset {
        func stages(_ stages: [(sets: Int, reps: Int)], amrap: Bool, upper: Bool) -> [CycleWeek] {
            var weeks = stages.map { stage in
                CycleWeek(name: "\(stage.sets) × \(stage.reps)", sets: (0..<stage.sets).map { working(stage.reps, amrap: amrap && $0 == stage.sets - 1) })
            }
            for w in weeks.indices {
                let last = w == weeks.count - 1
                weeks[w].rules = [CycleRule(reps: stages[w].reps, weight: raise(upper: upper, unit).weight, goTo: weeks[w].id),
                                  CycleRule(percent: last ? -10 : 0, goTo: weeks[last ? 0 : w + 1].id)]
            }
            return weeks
        }
        let names = [("Squat", false), ("Bench press", true), ("Overhead press", true), ("Deadlift", false)]
        let third = { () -> [CycleWeek] in
            var week = CycleWeek(sets: (0..<3).map { working(15, amrap: $0 == 2) })
            week.rules = [CycleRule(reps: 25, weight: unit.kilograms(unit == .kg ? 2.5 : 5))]
            return [week]
        }()
        func first(_ lift: Int) -> Item { Item(lift: lift, name: "T1", upper: names[lift].1, weeks: stages([(5, 3), (6, 2), (10, 1)], amrap: true, upper: names[lift].1)) }
        func second(_ lift: Int) -> Item { Item(lift: lift + 4, name: "T2", upper: names[lift].1, weeks: stages([(3, 10), (3, 8), (3, 6)], amrap: false, upper: names[lift].1)) }
        func last(_ lift: Int) -> Item { Item(lift: lift + 8, name: "T3", weeks: third) }
        return ProgramPreset(name: "GZCLP", lifts: names.map { Lift(name: $0.0, tier: "T1") } + names.map { Lift(name: $0.0, tier: "T2") } + [Lift(name: "Lat pulldown", tier: "T3"), Lift(name: "Dumbbell row", tier: "T3")],
                             days: [Day(name: "Day 1", items: [first(0), second(1), last(0)]), Day(name: "Day 2", items: [first(2), second(3), last(1)]),
                                    Day(name: "Day 3", items: [first(1), second(0), last(0)]), Day(name: "Day 4", items: [first(3), second(2), last(1)])], share: nil)
    }

    // MARK: Smolov

    /// Thirteen weeks of percentages of 1RM. The base weeks add 20 and 30 lb (10 and 15 kg), the sixth tests a new 1RM the rest
    /// are of, and the last tests again. No table is agreed on for the two switching weeks; these are light and fast, at
    /// 50 to 60% for no more than 3 reps, as the published descriptions ask.
    private static func smolov(_ unit: WeightUnit) -> ProgramPreset {
        func base(_ added: Double) -> [[SetPlan]] {
            [repeated(4, 9, 70, plus: added), repeated(5, 7, 75, plus: added), repeated(7, 5, 80, plus: added), repeated(10, 3, 85, plus: added)]
        }
        func sets(_ groups: (Int, Int, Double)...) -> [SetPlan] { groups.flatMap { repeated($0.0, $0.1, $0.2) } }
        let intro = sets((3, 8, 65), (1, 5, 70), (2, 2, 75), (1, 1, 80))
        let table: [(name: String?, days: [[SetPlan]])] = [
            (nil, [intro, intro, sets((4, 5, 70), (1, 3, 75), (2, 2, 80), (1, 1, 90)), []]),
            (nil, [sets((1, 5, 80)), sets((1, 5, 82.5)), sets((1, 5, 85)), []]),
            (nil, base(0)), (nil, base(unit.kilograms(unit == .kg ? 10 : 20))), (nil, base(unit.kilograms(unit == .kg ? 15 : 30))),
            ("Test", [[], [], [], [share(100, 1, amrap: true)]]),
            ("Switching 1", [sets((6, 2, 50)), sets((6, 2, 55)), sets((5, 3, 55)), []]),
            ("Switching 2", [sets((5, 3, 55)), sets((5, 2, 60)), sets((4, 2, 60)), []]),
            (nil, [sets((1, 3, 65), (1, 4, 75), (3, 4, 85), (1, 5, 90)), sets((1, 3, 60), (1, 3, 70), (1, 4, 80), (1, 3, 90), (2, 5, 85)), sets((1, 4, 65), (1, 4, 70), (5, 4, 80)), []]),
            (nil, [sets((1, 4, 60), (1, 4, 70), (1, 4, 80), (1, 3, 90), (2, 4, 90)), sets((1, 3, 65), (1, 3, 75), (1, 3, 85), (3, 3, 90), (1, 3, 95)), sets((1, 3, 65), (1, 3, 75), (1, 4, 85), (4, 5, 90)), []]),
            (nil, [sets((1, 3, 60), (1, 3, 70), (1, 3, 80), (5, 5, 90)), sets((1, 3, 60), (1, 3, 70), (1, 3, 80), (2, 3, 95)), sets((1, 3, 65), (1, 3, 75), (1, 3, 85), (4, 3, 95)), []]),
            (nil, [sets((1, 3, 70), (1, 4, 80), (5, 5, 90)), sets((1, 3, 70), (1, 3, 80), (4, 3, 95)), sets((1, 3, 75), (1, 4, 90), (3, 4, 80)), []]),
            ("Final Test", [sets((1, 3, 70), (1, 3, 80), (2, 5, 90), (3, 4, 95)), sets((1, 4, 75), (4, 4, 85)), [share(100, 1, amrap: true)], []]),
        ]
        return block(name: "Smolov", table)
    }
    /// One lift on four days a week, all of one max. A week that tests sets the max to the best it lifts.
    private static func block(name: String, _ table: [(name: String?, days: [[SetPlan]])]) -> ProgramPreset {
        ProgramPreset(name: name, lifts: [Lift(name: "Squat")], days: (0..<4).map { day in
            Day(name: "Day \(day + 1)", items: [Item(lift: 0, weeks: table.map { week in
                CycleWeek(name: week.name, sets: week.days[day], rules: week.days[day].contains { $0.amrap } ? [CycleRule(ofBest: 100)] : nil)
            })])
        }, share: 100)
    }

    // MARK: Sets

    private static func share(_ percent: Double, _ reps: Int, amrap: Bool = false, plus: Double = 0) -> SetPlan {
        var set = SetPlan(load: .percent, percent: percent, reps: reps, repCeiling: nil, amrap: amrap)
        if plus != 0 { set.addedWeight = plus }
        return set
    }
    private static func repeated(_ sets: Int, _ reps: Int, _ percent: Double, plus: Double = 0) -> [SetPlan] { (0..<sets).map { _ in share(percent, reps, plus: plus) } }
    private static func working(_ reps: Int, amrap: Bool) -> SetPlan { SetPlan(reps: reps, repCeiling: nil, amrap: amrap) }
}
