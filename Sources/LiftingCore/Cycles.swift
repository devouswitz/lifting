import Foundation

/// Weeks of sets for one or more plans, and the max their percentages are of: 5/3/1, Smolov, a peaking block, a rep
/// wave with no percentages at all.
///
/// The plan in the day is always the week in progress, written out as ordinary sets, so the workout, History and the
/// charts read it as any other plan. The cycle holds the weeks and which one is in progress. A week ends when the
/// program comes back round to its first day, or after `workoutsPerWeek` workouts. A plan's warm-ups are its own and
/// stay from week to week.
///
/// Cycles are records of their own, beside the plans: a build that does not know them keeps them and sees each plan as
/// this week's sets. Fields added later must be optional, and nothing here may be an enum, or a device on an earlier
/// build could no longer merge.
public struct Cycle: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// The program the exercise is trained in, or the day itself for a day in no program.
    public var ownerID: UUID
    /// The exercise whose max this is.
    public var exerciseID: UUID
    /// What the percentages are of, in kilograms, or the working weight for weeks without percentages. Zero is not
    /// entered. It is not rounded; the loads worked out from it are.
    public var max: Double
    /// One for each plan whose sets change by the week. They share the max.
    public var tables: [CycleTable]
    /// Weeks in a row whose rules read a result that reached none of them.
    public var misses: Int
    /// Misses before the max goes down by `resetPercent`. Zero never does.
    public var resetAfter: Int
    public var resetPercent: Double
    /// What the next rule reads: the hardest set logged since the last one ran.
    public var result: CycleResult?
    /// Ends the week after this many workouts of its plans. Nil ends it with the program's last day.
    public var workoutsPerWeek: Int?
    var workoutsDone: Int?
    public init(id: UUID = UUID(), ownerID: UUID, exerciseID: UUID, max: Double = 0, tables: [CycleTable] = [], resetAfter: Int = 0, resetPercent: Double = 10, workoutsPerWeek: Int? = nil) {
        self.id = id; self.ownerID = ownerID; self.exerciseID = exerciseID; self.max = max; self.tables = tables
        misses = 0; self.resetAfter = resetAfter; self.resetPercent = resetPercent; self.workoutsPerWeek = workoutsPerWeek
    }
    /// The max is a training max. Without a percentage in any week it is the working weight.
    public var hasPercentages: Bool { tables.contains { $0.weeks.hasPercentages } }
}

public struct CycleTable: Codable, Equatable, Sendable {
    public var variantID: UUID
    public var weeks: [CycleWeek]
    /// Index of the week in progress.
    public var week: Int
    public init(variantID: UUID, weeks: [CycleWeek], week: Int = 0) { self.variantID = variantID; self.weeks = weeks; self.week = week }
    public var current: CycleWeek { weeks[week] }
}

public struct CycleWeek: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    /// The lifter's name for the week, such as Deload or Test. Nil is "Week 3".
    public var name: String?
    /// The week's sets, warm-ups left out. With none, the exercise is left out of the workout that week.
    public var sets: [SetPlan]
    /// What the end of the week does. Nil goes on to the next week.
    public var rules: [CycleRule]?
    public init(id: UUID = UUID(), name: String? = nil, sets: [SetPlan] = [], rules: [CycleRule]? = nil) {
        self.id = id; self.name = name; self.sets = sets; self.rules = rules
    }
    /// The week with ids of its own.
    public func copied() -> CycleWeek {
        var copy = self
        copy.id = UUID()
        for index in copy.sets.indices { copy.sets[index].id = UUID() }
        return copy
    }
}

/// "At `reps` or more, change the max, and go to a week." Of the rules a result reaches, the one asking for the most
/// reps applies. Zero reps always applies.
public struct CycleRule: Codable, Equatable, Sendable {
    public var reps: Int
    /// Added to the max, in kilograms.
    public var weight: Double
    /// Added to the max as a percentage of itself.
    public var percent: Double
    /// Added to every rep target of every week.
    public var addReps: Int?
    /// Sets the max to this percentage of the estimated 1RM of the set read, before the changes above.
    public var ofBest: Double?
    /// The week that follows, by its id. Nil is the next one, and after the last, the first.
    public var goTo: UUID?
    public init(reps: Int = 0, weight: Double = 0, percent: Double = 0, addReps: Int? = nil, ofBest: Double? = nil, goTo: UUID? = nil) {
        self.reps = reps; self.weight = weight; self.percent = percent; self.addReps = addReps; self.ofBest = ofBest; self.goTo = goTo
    }
}

public struct CycleResult: Codable, Equatable, Sendable {
    public var amrap: Bool
    /// The set's percentage of the max; 100 for a set at the working weight.
    public var percent: Double
    /// The count rules are held to: zero when a set was missed or done lighter than planned.
    public var reps: Int
    /// Estimated 1RM from the weight and count logged, when there is one.
    public var best: Double?
    /// From a week before the one in progress.
    public var stale: Bool
}

public extension Array where Element == CycleWeek {
    var hasPercentages: Bool { contains { $0.sets.contains { $0.load == .percent && !$0.isReduction } } }
    /// Whether a rule chooses the week that follows one.
    var haveJumps: Bool { contains { ($0.rules ?? []).contains { $0.goTo != nil } } }
    /// The same weeks but for their ids.
    internal func isAlike(_ other: [CycleWeek]) -> Bool {
        count == other.count && zip(self, other).allSatisfy { a, b in
            a.name == b.name && a.sets.count == b.sets.count && zip(a.sets, b.sets).allSatisfy { $0.isSame(as: $1) }
                && rules(of: a).elementsEqual(other.rules(of: b)) { $0 == $1 }
        }
    }
    /// Whether both have the same rules, week by week.
    internal func hasSameRules(as other: [CycleWeek]) -> Bool {
        count == other.count && zip(self, other).allSatisfy { a, b in rules(of: a).elementsEqual(other.rules(of: b)) { $0 == $1 } }
    }
    /// The weight work starts at, in the week given or the first after it with sets, for a max.
    internal func leadWeight(from week: Int, max: Double, rounding: Double, plates: PlateSet?) -> Double? {
        guard let sets = (self[week...] + self[..<week]).lazy.map({ $0.sets.filter { $0.kind != .warmup } }).first(where: { !$0.isEmpty }) else { return nil }
        return Variant(exerciseID: UUID(), label: "", workingWeight: max, rounding: rounding, sets: sets).resolvedWeights(plates: plates).first ?? nil
    }
    /// Whether these can't go on one max with others' weeks: each has rules for it and they differ, or a rule that
    /// chooses the week would choose theirs.
    internal func conflicts(with others: [[CycleWeek]]) -> Bool {
        func haveRules(_ weeks: [CycleWeek]) -> Bool { weeks.contains { !($0.rules ?? []).isEmpty } }
        return others.contains { other in
            !hasSameRules(as: other) && (haveRules(self) && haveRules(other) || (haveJumps || other.haveJumps) && count > 1 && other.count > 1)
        }
    }
    /// A week's rules, the weeks they go to by place.
    private func rules(of week: CycleWeek) -> [(CycleRule, Int?)] {
        (week.rules ?? []).map { rule in
            var plain = rule
            plain.goTo = nil
            return (plain, rule.goTo.flatMap { id in firstIndex { $0.id == id } })
        }
    }
    /// These weeks for another day of the same block, whose own were `twin` when these were `was`. What both had keeps
    /// its ids there, so a workout running on it, its changes for a next workout, and the session it is at still match.
    internal func copied(onto twin: [CycleWeek], since was: [CycleWeek], plan: UUID) -> [CycleWeek] {
        var ids: [UUID: UUID] = [:]
        for (mine, other) in zip(was, twin) {
            ids[mine.id] = other.id
            for (set, same) in zip(mine.sets, other.sets) { ids[set.id] = same.id }
        }
        func id(_ old: UUID) -> UUID { ids[old] ?? ExternalHistoryCSV.stableID("block|\(plan)|\(old)") }
        return map { week in
            var week = week
            week.id = id(week.id)
            for s in week.sets.indices { week.sets[s].id = id(week.sets[s].id) }
            for r in (week.rules ?? []).indices { week.rules![r].goTo = week.rules![r].goTo.map(id) }
            return week
        }
    }
}

public extension CycleRule {
    var isValid: Bool {
        (0...10_000).contains(reps) && weight.isFinite && abs(weight) <= 100_000 && percent.isFinite && (-100...1000).contains(percent)
            && (addReps.map { (-1000...1000).contains($0) } ?? true) && (ofBest.map { $0.isFinite && (0...1000).contains($0) } ?? true)
    }
}

extension Cycle {
    var isValid: Bool {
        max.isFinite && (0...10_000_000).contains(max) && (0...10_000).contains(misses) && (0...100).contains(resetAfter)
            && resetPercent.isFinite && (0...100).contains(resetPercent) && (workoutsPerWeek.map { (1...1000).contains($0) } ?? true)
            && (workoutsDone.map { (0...1000).contains($0) } ?? true) && tables.count <= 1000
            && (result.map { $0.percent.isFinite && (0...10_000).contains($0.reps) && ($0.best.map { $0.isFinite && $0 >= 0 } ?? true) } ?? true)
            && tables.allSatisfy { table in
                (1...520).contains(table.weeks.count) && table.weeks.indices.contains(table.week)
                    && table.weeks.allSatisfy { week in
                        (week.name?.count ?? 0) <= 200 && week.sets.count <= 1000 && week.sets.allSatisfy(\.isValid)
                            && Set(week.sets.map(\.id)).count == week.sets.count
                            && (week.rules?.count ?? 0) <= 100 && (week.rules ?? []).allSatisfy(\.isValid)
                    }
            }
    }

    /// Moves the max, and the working sets held at weights of their own by as much. One that would leave no weight is
    /// not made.
    mutating func setMax(_ value: Double) {
        guard value.isFinite, value > 0, value <= 10_000_000 else { return }
        let change = value - max
        if max > 0 {
            for t in tables.indices { for w in tables[t].weeks.indices { for s in tables[t].weeks[w].sets.indices {
                guard tables[t].weeks[w].sets[s].load == .working, let own = tables[t].weeks[w].sets[s].weightOverride, own + change > 0 else { continue }
                tables[t].weeks[w].sets[s].weightOverride = own + change
            } } }
        }
        max = value
    }

    /// Carries the weights its rules and percentages add from one unit's steps to the other's.
    mutating func carrySteps(from old: WeightUnit, to unit: WeightUnit) {
        func step(_ value: Double) -> Double { value < 0 ? -old.step(-value, standard: \.defaultIncrement, to: unit) : old.step(value, standard: \.defaultIncrement, to: unit) }
        for t in tables.indices { for w in tables[t].weeks.indices {
            for r in (tables[t].weeks[w].rules ?? []).indices { tables[t].weeks[w].rules![r].weight = step(tables[t].weeks[w].rules![r].weight) }
            for s in tables[t].weeks[w].sets.indices { tables[t].weeks[w].sets[s].addedWeight = tables[t].weeks[w].sets[s].addedWeight.map(step) }
        } }
    }

    /// Ends the week: runs its rules, then moves every plan to the week that follows. A rule with nothing logged to
    /// read changes no weight, so skipping through a block raises nothing.
    mutating func endWeek() {
        var goTo: Int?
        if let table = tables.first(where: { !($0.current.rules ?? []).isEmpty }) {
            let rules = table.current.rules!.sorted { $0.reps < $1.reps }
            var applied = rules.first { $0.reps == 0 }
            if let result {
                applied = rules.last { $0.reps <= result.reps }
                if let applied { apply(applied, result: result); misses = 0 }
                else {
                    misses += 1
                    if resetAfter > 0, misses >= resetAfter { setMax(max * (1 - resetPercent / 100)); misses = 0 }
                }
                self.result = nil
            }
            goTo = applied?.goTo.flatMap { id in table.weeks.firstIndex { $0.id == id } }
        }
        for t in tables.indices {
            tables[t].week = goTo.flatMap { tables[t].weeks.indices.contains($0) ? $0 : nil } ?? (tables[t].week + 1) % tables[t].weeks.count
        }
        result?.stale = true
        workoutsDone = nil
    }

    /// Goes on past sessions with no sets, which no workout would end, where the weeks go by the exercise's workouts.
    mutating func passEmptySessions() {
        guard workoutsPerWeek != nil else { return }
        let running = tables.indices.filter { tables[$0].weeks.count > 1 }
        guard running.contains(where: { t in tables[t].weeks.contains { !$0.sets.isEmpty } }) else { return }
        for _ in 0..<(running.map { tables[$0].weeks.count }.max() ?? 0) {
            guard running.allSatisfy({ tables[$0].current.sets.isEmpty }) else { return }
            for t in running { tables[t].week = (tables[t].week + 1) % tables[t].weeks.count }
        }
    }

    private mutating func apply(_ rule: CycleRule, result: CycleResult) {
        var value = max
        if let share = rule.ofBest, let best = result.best { value = best * share / 100 }
        value = value * (1 + rule.percent / 100) + rule.weight
        if max > 0 || rule.ofBest != nil, value != max { setMax(value) }
        guard let more = rule.addReps, more != 0 else { return }
        for t in tables.indices { for w in tables[t].weeks.indices { for s in tables[t].weeks[w].sets.indices {
            if let reps = tables[t].weeks[w].sets[s].reps { tables[t].weeks[w].sets[s].reps = Swift.max(1, reps + more) }
            if let ceiling = tables[t].weeks[w].sets[s].repCeiling { tables[t].weeks[w].sets[s].repCeiling = Swift.max(1, ceiling + more) }
        } } }
    }
}

extension Variant {
    /// The plan's sets that a week holds.
    var weekSets: [SetPlan] { sets.filter { $0.kind != .warmup } }
    /// Whether any of its work is a percentage of its max. A warm-up or a drop is one of its own working weight.
    public var hasPercentages: Bool { sets.contains { $0.kind != .warmup && $0.load == .percent && !$0.isReduction } }
    mutating func writeWeek(_ week: [SetPlan]) { sets = sets.filter { $0.kind == .warmup } + week }
}

/// The cycles around a skip, so an undo puts back only what the skip did.
struct CycleStep: Equatable, Sendable {
    let before: [Cycle]
    let after: [Cycle]
}

/// What the Weeks sheet edits, and what a preset fills in.
public struct WeeksEdit: Equatable, Sendable {
    public var weeks: [CycleWeek]
    public var week: Int
    public var max: Double
    /// The cycle whose max the plan shares. Nil is one of its own.
    public var cycleID: UUID?
    public var resetAfter: Int
    public var resetPercent: Double
    public var workoutsPerWeek: Int?
    public init(weeks: [CycleWeek] = [], week: Int = 0, max: Double = 0, cycleID: UUID? = nil, resetAfter: Int = 0, resetPercent: Double = 10, workoutsPerWeek: Int? = nil) {
        self.weeks = weeks; self.week = week; self.max = max; self.cycleID = cycleID
        self.resetAfter = resetAfter; self.resetPercent = resetPercent; self.workoutsPerWeek = workoutsPerWeek
    }
}

public extension TrainingData {
    // MARK: Reading

    /// Where a plan's weeks are, when it has them.
    internal func cyclePlace(_ variantID: UUID) -> (cycle: Int, table: Int)? {
        for c in cycles.indices { if let t = cycles[c].tables.firstIndex(where: { $0.variantID == variantID }) { return (c, t) } }
        return nil
    }
    func cycleTable(for variantID: UUID) -> CycleTable? { cyclePlace(variantID).map { cycles[$0.cycle].tables[$0.table] } }

    /// The cycle whose max a plan's percentages are of: its own, or for a plan of percentages alone, the one its
    /// exercise has in the same program, as 5 × 10 at 50% on another day reads the squat's training max.
    func cycle(for variantID: UUID) -> Cycle? {
        if let place = cyclePlace(variantID) { return cycles[place.cycle] }
        guard !cycles.isEmpty, let plan = variant(variantID), plan.isAllPercentages, let owner = cycleOwner(of: variantID) else { return nil }
        return percentCycle(of: plan.exerciseID, in: owner)
    }
    /// The cycle with an exercise's max in a program. One that goes by the exercise's own workouts is a block of its
    /// own, so any other is read first.
    internal func percentCycle(of exerciseID: UUID, in owner: UUID) -> Cycle? {
        let found = cycles.filter { $0.ownerID == owner && $0.exerciseID == exerciseID && $0.hasPercentages }
        return found.first { $0.workoutsPerWeek == nil } ?? found.first
    }

    /// The program a plan is trained in, or its day when that is in no program.
    func cycleOwner(of variantID: UUID) -> UUID? {
        if let day = routines.first(where: { $0.slots.contains { $0.variantID == variantID } }) { return programForDay(day.id)?.id ?? day.id }
        return cyclePlace(variantID).map { cycles[$0.cycle].ownerID }
    }

    /// The other cycles in a plan's program, whose max it could share.
    func cyclesToShare(for variantID: UUID) -> [Cycle] {
        guard let owner = cycleOwner(of: variantID) else { return [] }
        return cycles.filter { cycle in cycle.ownerID == owner && cycle.tables.contains { $0.variantID != variantID } }
    }

    /// The week in progress and how many there are: of a day, or of a whole program, by its longest table. Nil when
    /// nothing in it changes by the week.
    func weekInProgress(dayID: UUID) -> (week: CycleWeek, number: Int, count: Int)? {
        guard !cycles.isEmpty, let day = routine(dayID) else { return nil }
        return longest(day.slots.compactMap { cycleTable(for: $0.variantID) })
    }
    func weekInProgress(programID: UUID) -> (week: CycleWeek, number: Int, count: Int)? {
        let inProgram = cycles.filter { $0.ownerID == programID && $0.workoutsPerWeek == nil }
        let tables = inProgram.flatMap(\.tables)
        // Lifts that each go to weeks of their own have no one week to name.
        guard inProgram.count < 2 || !tables.contains(where: { $0.weeks.contains { ($0.rules ?? []).contains { $0.goTo != nil } } }) else { return nil }
        return longest(tables)
    }
    /// The names of a program's weeks, or a day's in none, by its longest table; nil for a week with no name.
    func weekTitles(in ownerID: UUID) -> [String?] {
        cycles.filter { $0.ownerID == ownerID && $0.workoutsPerWeek == nil }.flatMap(\.tables).max { $0.weeks.count < $1.weeks.count }?.weeks.map(\.name) ?? []
    }
    private func longest(_ tables: [CycleTable]) -> (week: CycleWeek, number: Int, count: Int)? {
        guard let table = tables.filter({ $0.weeks.count > 1 }).max(by: { $0.weeks.count < $1.weeks.count }) else { return nil }
        return (table.current, table.week + 1, table.weeks.count)
    }

    /// An exercise with no sets this week, which the day's workout leaves out.
    func restsThisWeek(_ variantID: UUID) -> Bool {
        guard !cycles.isEmpty, let table = cycleTable(for: variantID) else { return false }
        return table.current.sets.isEmpty
    }
    /// A day whose every exercise rests this week, which the program passes over.
    func isRestDay(_ dayID: UUID) -> Bool {
        guard !cycles.isEmpty, let day = routine(dayID), !day.slots.isEmpty else { return false }
        return day.slots.allSatisfy { restsThisWeek($0.variantID) }
    }

    /// What the Weeks sheet opens on: the plan's weeks, or its sets as the one week, reading the max its exercise
    /// already has in the program.
    func weeksEdit(for variantID: UUID) -> WeeksEdit {
        if let place = cyclePlace(variantID) {
            let cycle = cycles[place.cycle], table = cycle.tables[place.table]
            return WeeksEdit(weeks: table.weeks, week: table.week, max: cycle.max, cycleID: cycle.id, resetAfter: cycle.resetAfter,
                             resetPercent: cycle.resetPercent, workoutsPerWeek: cycle.workoutsPerWeek)
        }
        guard let plan = variant(variantID) else { return WeeksEdit() }
        let week = CycleWeek(sets: plan.weekSets)
        if let shared = cyclesToShare(for: variantID).first(where: { $0.exerciseID == plan.exerciseID && $0.hasPercentages && $0.workoutsPerWeek == nil }) {
            return WeeksEdit(weeks: [week], max: shared.max, cycleID: shared.id, resetAfter: shared.resetAfter, resetPercent: shared.resetPercent, workoutsPerWeek: shared.workoutsPerWeek)
        }
        return WeeksEdit(weeks: [week], max: plan.workingSetWeight)
    }

    /// Whether the end of the week reads this AMRAP set and it has no count yet: the heaviest AMRAP set of its week,
    /// under a rule that asks for reps or takes the max from the set.
    func weekNeedsCount(of set: LoggedSet, in item: SessionExercise) -> Bool {
        guard !cycles.isEmpty, set.plan.amrap, set.repCount == nil, let place = cyclePlace(item.variantID) else { return false }
        let week = cycles[place.cycle].tables[place.table].current.sets
        guard week.contains(where: { $0.id == set.plan.id }), let rules = cycles[place.cycle].tables.first(where: { !($0.current.rules ?? []).isEmpty })?.current.rules,
              rules.contains(where: { $0.reps > 0 || $0.ofBest != nil }) else { return false }
        func percent(_ plan: SetPlan) -> Double { plan.load == .percent ? plan.percent : plan.load == .working ? 100 : 0 }
        return !week.contains { $0.amrap && percent($0) > percent(set.plan) }
    }

    // MARK: Editing

    /// Gives a plan weeks, or replaces the ones it has. The week in progress is written into the day.
    mutating func setWeeks(_ edit: WeeksEdit, for variantID: UUID) throws {
        guard let v = variants.firstIndex(where: { $0.id == variantID }), let owner = cycleOwner(of: variantID) else { throw TrainingError.invalid("Exercise unavailable.") }
        guard !edit.weeks.isEmpty, edit.weeks.indices.contains(edit.week) else { throw TrainingError.invalid("Add a week first.") }
        var weeks = edit.weeks
        // Warm-ups are the plan's own, whatever the week.
        for w in weeks.indices { weeks[w].sets.removeAll { $0.kind == .warmup } }
        let own = cyclePlace(variantID).map { cycles[$0.cycle] }
        for c in cycles.indices { cycles[c].tables.removeAll { $0.variantID == variantID } }
        var table = CycleTable(variantID: variantID, weeks: weeks, week: edit.week)
        let c: Int
        if let id = edit.cycleID, let shared = cycles.firstIndex(where: { $0.id == id }) { c = shared }
        else {
            // Its own max, apart from one it shared until now.
            let keeps = own.map { own in own.tables.count == 1 } ?? false
            cycles.append(Cycle(id: keeps ? own!.id : UUID(), ownerID: owner, exerciseID: variants[v].exerciseID))
            c = cycles.count - 1
        }
        let position = own?.id == cycles[c].id ? own?.tables.firstIndex { $0.variantID == variantID } : nil
        // Joining a block done on another day, it goes on from the session that one is at.
        if position == nil, edit.workoutsPerWeek == 1, let running = cycles[c].tables.first(where: { $0.weeks.isAlike(weeks) }) { table.week = running.week }
        cycles[c].tables.insert(table, at: Swift.min(position ?? cycles[c].tables.count, cycles[c].tables.count))
        // Making another week current takes the days that share the max with it, where they were on the same week.
        if let old = own?.tables.first(where: { $0.variantID == variantID }), own?.id == cycles[c].id, old.current.id != table.current.id {
            for t in cycles[c].tables.indices where cycles[c].tables[t].week == old.week { cycles[c].tables[t].week = Swift.min(edit.week, cycles[c].tables[t].weeks.count - 1) }
        }
        if let old = own?.tables.first(where: { $0.variantID == variantID }), position != nil, edit.workoutsPerWeek == 1 { shareSessions(of: variantID, since: old.weeks, cycle: c) }
        if edit.max > 0, !sameWeight(edit.max, cycles[c].max) { cycles[c].max = edit.max } else if edit.max == 0 { cycles[c].max = 0 }
        cycles[c].resetAfter = edit.resetAfter; cycles[c].resetPercent = edit.resetPercent; cycles[c].workoutsPerWeek = edit.workoutsPerWeek
        cycles.removeAll { $0.tables.isEmpty }
        passEmptySessions()
        guard cycles.allSatisfy(\.isValid) else { throw TrainingError.invalid("Check the weeks' sets and rules.") }
        settleCycles()
        passRestDays(in: owner)
    }

    /// Keeps one block done on several days one block: the days that had the same sessions as a plan before it changed
    /// take the ones it has now.
    private mutating func shareSessions(of variantID: UUID, since old: [CycleWeek], cycle c: Int) {
        guard let table = cycles[c].tables.first(where: { $0.variantID == variantID }), table.weeks != old else { return }
        for t in cycles[c].tables.indices where cycles[c].tables[t].variantID != variantID && cycles[c].tables[t].weeks.isAlike(old) {
            let twin = cycles[c].tables[t]
            cycles[c].tables[t] = CycleTable(variantID: twin.variantID, weeks: table.weeks.copied(onto: twin.weeks, since: old, plan: twin.variantID), week: table.week)
        }
    }

    /// Takes the weeks off a plan, which keeps this week's sets.
    mutating func removeWeeks(for variantID: UUID) {
        // A plan swapped in for one with weeks takes them from it (`settleCycles`), so those go too.
        let origin = variant(variantID)?.substitutionSourceID
        let inDays = Set(routines.flatMap(\.slots).map(\.variantID))
        for c in cycles.indices { cycles[c].tables.removeAll { $0.variantID == variantID || ($0.variantID == origin && !inDays.contains($0.variantID)) } }
        cycles.removeAll { $0.tables.isEmpty }
    }

    /// Sets the max of a plan with weeks, or of a plan of percentages, which reads its working weight.
    mutating func setTrainingMax(_ value: Double, for variantID: UUID) throws {
        guard value.isFinite, (0...100_000).contains(value) else { throw TrainingError.invalid("Enter a valid weight.") }
        if let id = cycle(for: variantID)?.id, let c = cycles.firstIndex(where: { $0.id == id }) { cycles[c].max = value; settleCycles() }
        else if let v = variants.firstIndex(where: { $0.id == variantID }) { variants[v].workingWeight = value }
    }

    /// Moves a whole program, or a day in none, to a week, its number counted from zero. Shorter tables wrap round.
    mutating func setWeek(_ week: Int, in ownerID: UUID) {
        for c in cycles.indices where cycles[c].ownerID == ownerID && cycles[c].workoutsPerWeek == nil {
            for t in cycles[c].tables.indices { cycles[c].tables[t].week = Swift.max(0, week) % cycles[c].tables[t].weeks.count }
        }
        settleCycles()
        passRestDays(in: ownerID)
    }

    /// Makes the next day one with sets this week, when the week was chosen and not reached: the first after it, or
    /// from the program's first day. No week ends by it.
    internal mutating func passRestDays(in programID: UUID) {
        guard let p = programs.firstIndex(where: { $0.id == programID }), programs[p].dayIDs.indices.contains(programs[p].nextDayIndex) else { return }
        let days = programs[p].dayIDs, next = programs[p].nextDayIndex
        guard isRestDay(days[next]) else { return }
        if let day = (next..<days.count).first(where: { !isRestDay(days[$0]) }) ?? days.indices.first(where: { !isRestDay(days[$0]) }) { programs[p].nextDayIndex = day }
    }

    /// The maxes that differ from an earlier copy of the library, one for each exercise, in the order of the cycles.
    /// A working weight is not one: its next workout shows it.
    func changedMaxes(since old: TrainingData) -> [(exercise: Exercise, from: Double, to: Double)] {
        let before = Dictionary(old.cycles.map { ($0.id, $0.max) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        return cycles.compactMap { cycle in
            guard cycle.hasPercentages, let from = before[cycle.id], from > 0, abs(from - cycle.max) > 0.001,
                  let exercise = exercise(cycle.exerciseID), seen.insert(exercise.id).inserted else { return nil }
            return (exercise, from, cycle.max)
        }
    }

    // MARK: Running

    /// Reads a finished workout: the hardest set of each plan with weeks, for the rule that ends its week. `plans` are
    /// the plans as they stood before the workout changed them.
    internal mutating func recordCycleResults(_ session: Session, plans: [UUID: Variant]) {
        guard !cycles.isEmpty else { return }
        var trained = Set<Int>()
        for c in cycles.indices {
            for table in cycles[c].tables {
                let ids = Set(table.current.sets.map(\.id))
                let items = session.exercises.filter { $0.variantID == table.variantID }
                let sets = items.flatMap(\.sets).filter { ids.contains($0.plan.id) && $0.plan.kind != .warmup && !$0.plan.isReduction && !$0.plan.kind.isFatigued }
                guard sets.contains(where: { $0.completedAt != nil }) else { continue }
                // Sets that are the same every time only read the max; the workouts counted are those of its weeks.
                if table.weeks.count > 1 || cycles[c].tables.allSatisfy({ $0.weeks.count == 1 }) { trained.insert(c) }
                guard items.allSatisfy(\.progressionEligible), let plan = plans[table.variantID] else { continue }
                var found = Self.cycleResult(of: sets, plan: plan, plates: plateSet(for: plan.exerciseID))
                // A test's best can be a set added on the way up.
                found.best = items.compactMap { bestEstimate(in: $0, bodyWeight: session.bodyWeight, asPlanned: true) }.max()
                if cycles[c].result.map({ found.outranks($0) }) ?? true { cycles[c].result = found }
            }
        }
        for c in trained.sorted() {
            guard let length = cycles[c].workoutsPerWeek else { continue }
            let done = (cycles[c].workoutsDone ?? 0) + 1
            if done >= length { cycles[c].endWeek() } else { cycles[c].workoutsDone = done }
        }
        passEmptySessions()
    }

    internal mutating func passEmptySessions() { for c in cycles.indices { cycles[c].passEmptySessions() } }

    /// The set a rule reads: the heaviest AMRAP set done, or with none, the heaviest planned sets, which count as
    /// their lowest count, zero when one was not done.
    private static func cycleResult(of sets: [LoggedSet], plan: Variant, plates: PlateSet?) -> CycleResult {
        func percent(_ set: LoggedSet) -> Double { set.plan.load == .percent ? set.plan.percent : set.plan.load == .working ? 100 : 0 }
        let planned = Dictionary(zip(plan.sets.map(\.id), plan.resolvedWeights(plates: plates)), uniquingKeysWith: { first, _ in first })
        func count(_ set: LoggedSet) -> Int {
            guard set.completedAt != nil else { return 0 }
            // A step lighter than planned is the plates at hand; lighter than that is not the set the rule asks about.
            if let weight = set.weight, let asked = planned[set.plan.id] ?? nil, asked > 0, weight < asked - Swift.max(plan.rounding, 0.5) - 0.001 { return 0 }
            // Checked with no count, it was done as planned.
            return set.repCount.map { Int($0.rounded(.down)) } ?? set.plan.reps ?? 0
        }
        if let top = sets.filter({ $0.plan.amrap && $0.completedAt != nil }).max(by: { percent($0) < percent($1) }) {
            return CycleResult(amrap: true, percent: percent(top), reps: count(top), stale: false)
        }
        let highest = sets.map(percent).max() ?? 0
        let top = sets.filter { percent($0) == highest }
        return CycleResult(amrap: false, percent: highest, reps: top.map(count).min() ?? 0, stale: false)
    }

    /// Whether a workout's sets are of a week its program is no longer in, one having been chosen while it ran.
    internal func isOfAnotherWeek(_ session: Session) -> Bool {
        // The same sets done every week say nothing of which it was.
        for table in cycles.filter({ $0.workoutsPerWeek == nil }).flatMap(\.tables) where table.weeks.count > 1 {
            let done = Set(session.exercises.filter { $0.variantID == table.variantID }.flatMap(\.sets).map(\.plan.id))
            // Two weeks that go round among four can be back at the one that was done.
            if !table.current.sets.contains(where: { done.contains($0.id) }), table.weeks.contains(where: { $0.sets.contains { done.contains($0.id) } }) { return true }
        }
        return false
    }

    /// The weight a workout moves a plan of weeks without percentages to: the one its first working set was done at.
    internal mutating func takeCycleWeight(from item: SessionExercise) {
        guard item.mode == .strength, let place = cyclePlace(item.variantID), !cycles[place.cycle].hasPercentages,
              let set = item.sets.first(where: { $0.plan.kind != .warmup && $0.plan.load == .working }), set.completedAt != nil,
              set.plan.weightOverride.map({ sameWeight($0, cycles[place.cycle].max) }) ?? true,
              let weight = set.weight, weight > 0, !sameWeight(weight, cycles[place.cycle].max) else { return }
        // Done at the weight the workout started with, it changed nothing. The max was edited since.
        if let start = item.startingWeight, sameWeight(weight, start) { return }
        cycles[place.cycle].setMax(weight)
    }

    /// Ends the week for everything in a program, or a day in none, that goes by its rotation.
    internal mutating func endWeek(of ownerID: UUID) {
        for c in cycles.indices where cycles[c].ownerID == ownerID && cycles[c].workoutsPerWeek == nil { cycles[c].endWeek() }
    }

    /// Moves a program on from the day at `index`. Coming back round to the first day ends the week, and a day with
    /// nothing to do in the week that follows is passed over.
    internal mutating func moveOn(program p: Int, from index: Int) {
        let count = programs[p].dayIDs.count
        var next = index
        // As many weeks as a table can hold, so a program resting on every day can't go round for ever.
        for _ in 0..<(count * 520) {
            next += 1
            if next >= count { next = 0; endWeek(of: programs[p].id) }
            if !isRestDay(programs[p].dayIDs[next]) { break }
        }
        programs[p].nextDayIndex = next
    }

    // MARK: Keeping plans and weeks in step

    /// Makes every plan with weeks hold its week in progress, and every plan that reads a max hold it. With `old`, the
    /// library before an edit, sets changed on the plan itself, as on its card in the day or by Save to Plan, become
    /// the week's sets first. Without it, as after a merge or a restore, the weeks win.
    mutating func settleCycles(since old: TrainingData? = nil) {
        guard !cycles.isEmpty else { return }
        settleCycleOwners()
        let places = Dictionary(variants.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let before = old.map { Dictionary($0.variants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        for c in cycles.indices {
            for t in cycles[c].tables.indices {
                guard let v = places[cycles[c].tables[t].variantID] else { continue }
                if let was = before?[variants[v].id], was != variants[v] { takeEdit(of: variants[v], was: was, cycle: c, table: t) }
            }
        }
        for c in cycles.indices {
            for table in cycles[c].tables {
                guard let v = places[table.variantID] else { continue }
                let was = variants[v]
                variants[v].writeWeek(table.current.sets)
                variants[v].workingWeight = cycles[c].max
                carryDayChanges(from: was, to: variants[v])
            }
        }
        let owners = Dictionary(routines.flatMap { day in day.slots.map { ($0.variantID, programForDay(day.id)?.id ?? day.id) } }, uniquingKeysWith: { first, _ in first })
        let tabled = Set(cycles.flatMap(\.tables).map(\.variantID))
        for v in variants.indices where !tabled.contains(variants[v].id) && variants[v].isAllPercentages {
            guard let owner = owners[variants[v].id],
                  let shared = percentCycle(of: variants[v].exerciseID, in: owner) else { continue }
            let was = variants[v]
            variants[v].workingWeight = shared.max
            carryDayChanges(from: was, to: variants[v])
        }
        pruneDayChanges()
    }

    /// Puts an edit made on the plan into its week. One made to a copy from another week is not taken: the plan has
    /// moved on since.
    private mutating func takeEdit(of plan: Variant, was: Variant, cycle c: Int, table t: Int) {
        let table = cycles[c].tables[t]
        var sets = plan.weekSets
        let elsewhere = Set(table.weeks.enumerated().filter { $0.offset != table.week }.flatMap { $0.element.sets.map(\.id) })
        guard !sets.contains(where: { elsewhere.contains($0.id) }) else { return }
        if !sameWeight(plan.workingWeight, was.workingWeight) {
            cycles[c].max = plan.workingWeight
            // The first working set's entry is the max itself.
            if let lead = sets.firstIndex(where: { $0.load == .working }), let own = sets[lead].weightOverride, sameWeight(own, plan.workingWeight) { sets[lead].weightOverride = nil }
        }
        cycles[c].tables[t].weeks[table.week].sets = sets
        if cycles[c].workoutsPerWeek == 1 { shareSessions(of: plan.id, since: table.weeks, cycle: c) }
    }

    /// Drops weeks whose plan or program is gone, moves those of a day that joined a program into it, and gives the
    /// plan swapped in for one with weeks its own. Made ids come from the plans', so every device makes the same.
    private mutating func settleCycleOwners() {
        let plans = Dictionary(variants.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var owners: [UUID: UUID] = [:], inDays: [UUID: UUID] = [:]
        for program in programs { owners[program.id] = program.id }
        for day in routines {
            let owner = programForDay(day.id)?.id ?? day.id
            owners[day.id] = owner
            for slot in day.slots where inDays[slot.variantID] == nil { inDays[slot.variantID] = owner }
        }
        func origin(_ id: UUID) -> UUID { plans[id]?.substitutionSourceID ?? id }
        let originsInUse = Dictionary(inDays.map { (origin($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<UUID>()
        // Two devices can each give one plan weeks. The cycle with the lower id keeps it.
        for c in cycles.indices.sorted(by: { cycles[$0].id.uuidString < cycles[$1].id.uuidString }) {
            cycles[c].tables.removeAll { table in
                plans[table.variantID] == nil || originsInUse[origin(table.variantID)] == nil || !seen.insert(table.variantID).inserted
            }
            if let owner = cycles[c].tables.lazy.compactMap({ originsInUse[origin($0.variantID)] }).first ?? owners[cycles[c].ownerID] { cycles[c].ownerID = owner }
        }
        cycles.removeAll { $0.tables.isEmpty }
        for plan in variants {
            guard let source = plan.substitutionSourceID, let owner = inDays[plan.id], inDays[source] == nil, !seen.contains(plan.id),
                  let place = cyclePlace(source), let old = plans[source], exercise(old.exerciseID)?.mode == exercise(plan.exerciseID)?.mode else { continue }
            let from = cycles[place.cycle]
            var table = from.tables[place.table]
            table.variantID = plan.id
            table.renumber(as: plan.id)
            // Sets it was swapped in with for a next workout are this week's, which that workout may have done.
            let own = plan.weekSets, sets = table.current.sets
            if own.count == sets.count, zip(own, sets).allSatisfy({ $0.isSame(as: $1) }) { table.weeks[table.week].sets = own }
            // Swapped in on several days for the days of one cycle, it has one max too.
            let sources = Set(from.tables.map(\.variantID))
            if let c = cycles.firstIndex(where: { cycle in
                cycle.ownerID == owner && cycle.exerciseID == plan.exerciseID && cycle.workoutsPerWeek == from.workoutsPerWeek
                    && cycle.tables.contains { $0.variantID != plan.id && plans[$0.variantID]?.substitutionSourceID.map(sources.contains) == true }
            }) {
                if cycles[c].max == 0 { cycles[c].max = plan.workingSetWeight }
                cycles[c].tables.append(table); seen.insert(plan.id)
                continue
            }
            var cycle = Cycle(id: ExternalHistoryCSV.stableID("cycle|\(plan.id)"), ownerID: owner, exerciseID: plan.exerciseID, max: plan.workingSetWeight, tables: [table],
                              resetAfter: from.resetAfter, resetPercent: from.resetPercent, workoutsPerWeek: from.workoutsPerWeek)
            cycle.workoutsDone = from.workoutsDone
            cycles.append(cycle); seen.insert(plan.id)
        }
    }

    /// Gives plans swapped in for a workout, whose day is now saved with them, their weeks, this one with the sets as
    /// they were changed for it.
    internal mutating func keepSwappedSets(of ids: [UUID]) {
        let swapped = ids.compactMap(variant).filter { plan in cyclePlace(plan.id) == nil && plan.substitutionSourceID.flatMap(cyclePlace) != nil && !plan.weekSets.isEmpty }
        guard !swapped.isEmpty else { return }
        settleCycleOwners()
        for plan in swapped {
            guard let place = cyclePlace(plan.id) else { continue }
            cycles[place.cycle].tables[place.table].weeks[cycles[place.cycle].tables[place.table].week].sets = plan.weekSets
        }
    }

    /// Gives a copy of a plan the weeks of the plan it was copied from. `owner` is the copy's program or day: a cycle
    /// there that came from the same one takes it (`copied`, by the source cycle's id), so copied days share a max as
    /// the originals do.
    internal mutating func copyWeeks(from source: UUID, to copy: UUID, owner: UUID, copied: inout [UUID: UUID]) {
        guard let place = cyclePlace(source), let v = variants.firstIndex(where: { $0.id == copy }) else { return }
        let from = cycles[place.cycle]
        var table = from.tables[place.table]
        table.variantID = copy
        table.renumber(as: UUID())
        variants[v].writeWeek(table.current.sets)
        if from.ownerID == owner { cycles[place.cycle].tables.append(table) }
        else if let id = copied[from.id], let c = cycles.firstIndex(where: { $0.id == id }) { cycles[c].tables.append(table) }
        else {
            let cycle = Cycle(ownerID: owner, exerciseID: from.exerciseID, max: from.max, tables: [table], resetAfter: from.resetAfter, resetPercent: from.resetPercent, workoutsPerWeek: from.workoutsPerWeek)
            copied[from.id] = cycle.id
            cycles.append(cycle)
        }
    }
}

extension CycleResult {
    /// An AMRAP set over any other, then this week's over an earlier one's, then the heavier.
    func outranks(_ other: CycleResult) -> Bool {
        if amrap != other.amrap { return amrap }
        if other.stale != stale { return other.stale }
        return percent >= other.percent
    }
}

extension CycleTable {
    /// Gives the weeks and their sets ids made from `seed`, and points the rules at them.
    mutating func renumber(as seed: UUID) {
        var ids: [UUID: UUID] = [:]
        for w in weeks.indices {
            let id = ExternalHistoryCSV.stableID("week|\(seed)|\(w)")
            ids[weeks[w].id] = id
            weeks[w].id = id
            for s in weeks[w].sets.indices { weeks[w].sets[s].id = ExternalHistoryCSV.stableID("week|\(seed)|\(w)|\(s)") }
        }
        for w in weeks.indices { for r in (weeks[w].rules ?? []).indices { weeks[w].rules![r].goTo = weeks[w].rules![r].goTo.flatMap { ids[$0] } } }
    }
}

extension Variant {
    /// Every work set is a percentage of the working weight.
    var isAllPercentages: Bool {
        let work = sets.filter { $0.kind != .warmup && !$0.isReduction }
        return !work.isEmpty && work.allSatisfy { $0.load == .percent }
    }
}
