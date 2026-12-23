import Foundation

/// A program laid out whole, to build or to change: its lifts with their maxes, its days, and each exercise's sets in
/// every week. The library changes when the draft becomes a program (`createProgram(from:)`) or is written back to the
/// one it was read from (`saveDraft`).
public struct ProgramDraft: Equatable, Sendable {
    /// A max, and the exercise it is of. Every item with the lift reads the one max.
    public struct Lift: Identifiable, Equatable, Sendable {
        /// The cycle's id, or for an exercise with no weeks its plan's, when read from a program.
        public var id = UUID()
        public var exerciseID: UUID?
        /// Tells apart a lift trained at two weights, as GZCLP's tiers.
        public var tier: String?
        /// In kilograms. Zero is not entered.
        public var max: Double = 0
        /// The max came from history and nothing was typed over it, so it follows the program's share of 1RM.
        public var isSuggested = false
        var resetAfter = 0
        var resetPercent = 10.0
        var workoutsPerWeek: Int?
    }
    /// An exercise on a day.
    public struct Item: Identifiable, Equatable, Sendable {
        /// The plan's id, when read from a program.
        public var id = UUID()
        public var liftID: UUID
        /// The exercise trained, when it is not the one its max is of: front squats at a share of the squat's max.
        public var exerciseID: UUID?
        /// One week is done every week. A week with no sets rests.
        public var weeks: [CycleWeek]
        /// The week in progress.
        public var current = 0
        /// The plan it was read or copied from, for its warm-ups, rests and progression.
        var plan: Variant?
        var slot: RoutineSlot?
        var restSeconds: Int?
        public var changesByWeek: Bool { weeks.count > 1 }
    }
    public struct Day: Identifiable, Equatable, Sendable {
        public var id = UUID()
        public var name: String
        var notes = ""
        public var items: [Item] = []
    }
    /// Sets in a row that are the same: 4 × 9 at 70%.
    public struct Group: Identifiable, Equatable, Sendable {
        public var set: SetPlan
        var ids: [UUID]
        public var id: UUID { ids[0] }
        public var count: Int { ids.count }
        func isAlike(_ other: Group) -> Bool { count == other.count && set.isAlike(other.set) }
    }
    /// How far a change to an exercise's sets goes: to the exercises, and to the weeks, that have the same sets there.
    public struct Reach: Equatable, Sendable {
        public var lifts: Bool
        public var weeks: Bool
        public init(lifts: Bool = false, weeks: Bool = false) { self.lifts = lifts; self.weeks = weeks }
    }

    public var name = ""
    /// The built-in program, or the id of the lifter's own, it was started from.
    public var start: String?
    /// The percentage of 1RM the maxes are. Nil for working weights.
    public var share: Double?
    public var lifts: [Lift] = []
    public var days: [Day] = []
    public init() {}
}

// MARK: Reading

public extension ProgramDraft {
    /// The program's weeks, by its longest exercise.
    var weekCount: Int { days.flatMap(\.items).map(\.weeks.count).max() ?? 1 }
    var hasPercentages: Bool { days.contains { $0.items.contains { $0.weeks.hasPercentages } } }
    func item(_ id: UUID) -> Item? { place(id).map { days[$0.day].items[$0.item] } }
    func lift(_ id: UUID) -> Lift? { lifts.first { $0.id == id } }
    func exerciseID(of item: Item) -> UUID? { item.exerciseID ?? lift(item.liftID)?.exerciseID }
    /// Whether the weeks, their rules and the maxes are ones a program can have.
    var isValid: Bool {
        lifts.allSatisfy { lift in
            let tables = days.flatMap(\.items).filter { $0.liftID == lift.id }.map { CycleTable(variantID: $0.id, weeks: $0.weeks, week: $0.current) }
            return Cycle(ownerID: lift.id, exerciseID: lift.id, max: lift.max, tables: tables, resetAfter: lift.resetAfter, resetPercent: lift.resetPercent, workoutsPerWeek: lift.workoutsPerWeek).isValid
        }
    }
    /// The step its weights round to, when it comes from a plan.
    func rounding(of item: Item) -> Double? { item.plan?.rounding }
    /// The lifts whose max a percentage is of, or that change by the week, in the order the days have them.
    var liftsWithMax: [Lift] {
        lifts.filter { lift in days.contains { $0.items.contains { $0.liftID == lift.id && ($0.changesByWeek || $0.weeks.hasPercentages || $0.weeks.contains { !($0.rules ?? []).isEmpty }) } } }
    }
    /// The place in an exercise's own weeks of a week of the program. A shorter run of weeks goes round again.
    func week(_ page: Int, of item: Item) -> Int { page % item.weeks.count }
    func sets(of item: Item, page: Int) -> [SetPlan] { item.weeks[week(page, of: item)].sets }
    /// The working weight of an exercise's first working sets, where they are the only place the builder shows it.
    func weightOnlyInSets(of item: Item, group: Int, page: Int) -> Double? {
        let groups = Self.groups(sets(of: item, page: page))
        guard groups.firstIndex(where: { $0.set.kind != .warmup }) == group, groups[group].set.load == .working, groups[group].set.weightOverride == nil,
              let lift = lift(item.liftID), lift.max > 0, !liftsWithMax.contains(where: { $0.id == lift.id }) else { return nil }
        return lift.max
    }
    static func groups(_ sets: [SetPlan]) -> [Group] {
        var groups: [Group] = []
        for set in sets {
            if let last = groups.last, last.set.isSame(as: set) { groups[groups.count - 1].ids.append(set.id) } else { groups.append(Group(set: set, ids: [set.id])) }
        }
        return groups
    }
    /// The name of a week, where every exercise that runs the program's length gives it the same one.
    func weekName(_ page: Int) -> String? {
        let names = Set(fullLength.map { days[$0.day].items[$0.item].weeks[page].name })
        return names.count == 1 ? names.first! : nil
    }
    /// The week in progress, when the exercises that run the program's length are all on it.
    var currentWeek: Int? {
        let weeks = Set(fullLength.map { days[$0.day].items[$0.item].current })
        return weeks.count == 1 ? weeks.first : nil
    }
    /// Whether any other exercise has the sets this one has in a week, or in part of it.
    var hasAlikeLifts: Bool {
        for page in 0..<weekCount {
            var seen: [Group] = []
            for item in days.flatMap(\.items) {
                let groups = Self.groups(sets(of: item, page: page))
                if groups.contains(where: { group in seen.contains { $0.isAlike(group) } }) { return true }
                seen += groups
            }
        }
        return false
    }

    internal typealias Place = (day: Int, item: Int)
    internal func place(_ id: UUID) -> Place? {
        for d in days.indices { if let i = days[d].items.firstIndex(where: { $0.id == id }) { return (d, i) } }
        return nil
    }
    private var places: [Place] { days.indices.flatMap { d in days[d].items.indices.map { (d, $0) } } }
    private var fullLength: [Place] { let count = weekCount; return places.filter { days[$0.day].items[$0.item].weeks.count == count } }
}

extension [ProgramDraft.Group] {
    /// Writes the weight each group of working sets comes to on it.
    mutating func writeWeights(max: Double) {
        var last = max
        for g in indices where self[g].set.kind != .warmup && self[g].set.load == .working && !self[g].set.isReduction && self[g].set.bodyweightEntry == nil {
            if let own = self[g].set.weightOverride { last = own } else if last != 0 { self[g].set.weightOverride = last }
        }
    }
    /// The first groups at the max follow it again.
    mutating func followMax(_ max: Double) {
        for g in indices where self[g].set.kind != .warmup && self[g].set.load == .working && !self[g].set.isReduction {
            guard max > 0, self[g].set.weightOverride == max else { return }
            self[g].set.weightOverride = nil
        }
    }
}

extension [SetPlan] {
    /// Each working set after one with a weight of its own has that weight written on it, so sets at one weight are one
    /// group.
    var withWeightsWritten: [SetPlan] {
        var last: Double?
        return map { set in
            var set = set
            guard set.kind != .warmup, set.load == .working, !set.isReduction else { return set }
            if set.bodyweightEntry != nil { last = nil } else if let own = set.weightOverride { last = own != 0 ? own : nil } else { set.weightOverride = last }
            return set
        }
    }
    /// Only the first of a run of working sets at one weight has it as its own, so in a workout the others follow it.
    var withWeightsFollowing: [SetPlan] {
        var last: Double?
        return map { set in
            var set = set
            guard set.kind != .warmup, set.load == .working, !set.isReduction else { return set }
            if set.bodyweightEntry != nil { last = nil } else if let own = set.weightOverride { if own == last, own != 0 { set.weightOverride = nil }; last = own }
            return set
        }
    }
}

extension SetPlan {
    func isSame(as other: SetPlan) -> Bool { var copy = other; copy.id = id; return copy == self }
    /// The same but for a weight added to the percentage, which one week can have over another.
    func isAlike(_ other: SetPlan) -> Bool { var copy = other; copy.id = id; copy.addedWeight = addedWeight; return copy == self }
    /// Takes each value that differs between `old` and `new`, and keeps its others.
    mutating func take(changesFrom old: SetPlan, to new: SetPlan) {
        if (old.kind, old.customTypeID, old.reducesPrevious) != (new.kind, new.customTypeID, new.reducesPrevious) {
            kind = new.kind; customTypeID = new.customTypeID; reducesPrevious = new.reducesPrevious; countedAs = new.countedAs
        }
        func take<Value: Equatable>(_ path: WritableKeyPath<SetPlan, Value>) { if old[keyPath: path] != new[keyPath: path] { self[keyPath: path] = new[keyPath: path] } }
        take(\.load); take(\.fixedWeight); take(\.percent); take(\.addedWeight); take(\.weightOverride); take(\.bodyweightEntry)
        take(\.reps); take(\.repCeiling); take(\.amrap); take(\.seconds); take(\.meters); take(\.rpe); take(\.restSeconds); take(\.outOfGroup)
    }
}

// MARK: Sets

public extension ProgramDraft {
    /// Changes the sets of a group, and how many there are, there and in the alike groups `reach` takes in.
    /// The weight of an exercise's first working sets is its max where nothing is a percentage of it and it has none
    /// yet, or no other weeks or exercises hold it.
    mutating func change(_ group: Int, of id: UUID, page: Int, to set: SetPlan, count: Int? = nil, reach: Reach = Reach()) {
        eachAlike(group, of: id, page: page, reach: reach) { groups, g, from in
            groups[g].set.take(changesFrom: from.set, to: set)
            if let count, count != from.count {
                let count = Swift.min(Swift.max(count, 1), 100)
                groups[g].ids = (0..<count).map { groups[g].ids.indices.contains($0) ? groups[g].ids[$0] : UUID() }
            }
        }
        guard set.load == .working, set.weightOverride != nil, let place = place(id) else { return }
        for p in reach.lifts ? places : [place] { takeLeadWeight(p, page: page, everyWeek: reach.weeks) }
    }
    private mutating func takeLeadWeight(_ place: Place, page: Int, everyWeek: Bool) {
        let item = days[place.day].items[place.item], w = week(page, of: item), sets = item.weeks[w].sets
        guard let l = lifts.firstIndex(where: { $0.id == item.liftID }), !hasPercentages(lift: item.liftID),
              lifts[l].max == 0 || !item.changesByWeek && places.filter({ days[$0.day].items[$0.item].liftID == item.liftID }).count == 1,
              let lead = sets.firstIndex(where: { $0.kind != .warmup }), sets[lead].load == .working, sets[lead].bodyweightEntry == nil,
              let own = sets[lead].weightOverride, own > 0 else { return }
        lifts[l].max = own
        for w in everyWeek ? Array(item.weeks.indices) : [w] {
            for s in item.weeks[w].sets.indices where item.weeks[w].sets[s].kind != .warmup && item.weeks[w].sets[s].load == .working {
                let weight = item.weeks[w].sets[s].weightOverride
                guard weight == nil || weight == own else { break }
                days[place.day].items[place.item].weeks[w].sets[s].weightOverride = nil
            }
        }
    }
    mutating func removeGroup(_ group: Int, of id: UUID, page: Int, reach: Reach = Reach()) {
        let before = self
        eachAlike(group, of: id, page: page, reach: reach, holding: true) { groups, g, _ in groups.remove(at: g) }
        followLeadWeights(since: before)
    }
    /// Adds sets after a group, or last, there and in the weeks `reach` takes in whose sets are all alike.
    mutating func addSets(_ set: SetPlan, count: Int, after group: Int? = nil, to id: UUID, page: Int, reach: Reach = Reach()) {
        eachAlikeWeek(of: id, page: page, reach: reach) { groups in
            groups.insert(Group(set: set, ids: (0..<Swift.min(Swift.max(count, 1), 100)).map { _ in UUID() }), at: group.map { Swift.min($0 + 1, groups.count) } ?? groups.count)
        }
    }
    mutating func moveGroup(from: Int, to: Int, of id: UUID, page: Int, reach: Reach = Reach()) {
        let before = self
        eachAlikeWeek(of: id, page: page, reach: reach, holding: true) { groups in
            guard groups.indices.contains(from), groups.indices.contains(to) else { return }
            groups.insert(groups.remove(at: from), at: to)
        }
        followLeadWeights(since: before)
    }
    /// Where nothing is a percentage of a lift and every week of it starts at one weight, that weight is its max and
    /// the first sets follow it, once those were changed.
    private mutating func followLeadWeights(since before: ProgramDraft) {
        for l in lifts.indices where !hasPercentages(lift: lifts[l].id) {
            let trained = places.filter { days[$0.day].items[$0.item].liftID == lifts[l].id }
            func leading(_ item: Item?) -> [SetPlan?]? { item?.weeks.map { $0.sets.first { $0.kind != .warmup } } }
            guard trained.contains(where: { leading(before.item(days[$0.day].items[$0.item].id)) != leading(days[$0.day].items[$0.item]) }) else { continue }
            var leads = Set<Double>()
            for p in trained { for week in days[p.day].items[p.item].weeks {
                guard let lead = week.sets.first(where: { $0.kind != .warmup }) else { continue }
                guard lead.load == .working, lead.bodyweightEntry == nil else { leads = [0, 1]; break }
                leads.insert(lead.weightOverride ?? lifts[l].max)
            } }
            guard leads.count == 1, let own = leads.first, own > 0 else { continue }
            lifts[l].max = own
            for p in trained { for w in days[p.day].items[p.item].weeks.indices {
                for s in days[p.day].items[p.item].weeks[w].sets.indices {
                    let set = days[p.day].items[p.item].weeks[w].sets[s]
                    guard set.kind != .warmup, set.load == .working, !set.isReduction else { continue }
                    guard set.bodyweightEntry == nil, set.weightOverride == nil || set.weightOverride == own else { break }
                    days[p.day].items[p.item].weeks[w].sets[s].weightOverride = nil
                }
            } }
        }
    }
    /// Adds a copy of a group to the end of every other week that has sets.
    mutating func addToEveryWeek(_ group: Int, of id: UUID, page: Int, reach: Reach = Reach()) {
        guard let place = place(id) else { return }
        let source = Self.groups(sets(of: days[place.day].items[place.item], page: page))
        guard source.indices.contains(group) else { return }
        for p in reach.lifts ? places : [place] {
            let item = days[p.day].items[p.item], here = week(page, of: item)
            guard p == place || Self.groups(item.weeks[here].sets).contains(where: { $0.isAlike(source[group]) }) else { continue }
            for w in item.weeks.indices where w != here && !item.weeks[w].sets.isEmpty {
                days[p.day].items[p.item].weeks[w].sets += source[group].ids.map { _ in var set = source[group].set; set.id = UUID(); return set }
            }
        }
    }
    /// Takes every set out of a week, which then rests.
    mutating func rest(_ id: UUID, page: Int) {
        guard let place = place(id) else { return }
        let w = week(page, of: days[place.day].items[place.item])
        days[place.day].items[place.item].weeks[w].sets = []
    }
    /// Sets what the end of a week does to an exercise's max. One set of rules decides for a max, so the other
    /// exercises that share it lose theirs for that week.
    mutating func setRules(_ rules: [CycleRule], of id: UUID, page: Int) {
        guard let place = place(id) else { return }
        let lift = days[place.day].items[place.item].liftID
        let sharing = places.filter { days[$0.day].items[$0.item].liftID == lift }
        // Weeks that go round again are written out first, so a rule is of one week of the program.
        // Where a rule chooses each lift's week, as in GZCLP, there is no week of the program to write them out for.
        if sharing.count > 1, !rules.isEmpty, fullLength.contains(where: { !days[$0.day].items[$0.item].weeks.haveJumps }) {
            for p in sharing {
                let item = days[p.day].items[p.item]
                if p == place || item.weeks[week(page, of: item)].rules?.isEmpty == false { changeByWeek(item.id); writeOutWeeks(p) }
            }
        }
        for p in sharing where p != place && !rules.isEmpty {
            days[p.day].items[p.item].weeks[week(page, of: days[p.day].items[p.item])].rules = nil
        }
        let w = week(page, of: days[place.day].items[place.item])
        days[place.day].items[place.item].weeks[w].rules = rules.isEmpty ? nil : rules
    }
    /// Adds to the sets of a week, or of every week, of one exercise or of all: to each percentage, to the weight each
    /// set comes to, and to each rep target. The bodyweight exercises can go below zero, to assistance.
    mutating func adjust(page: Int?, item id: UUID? = nil, percent: Double = 0, weight: Double = 0, reps: Int = 0, bodyweight: Set<UUID> = []) {
        let before = self
        for p in places where id == nil || days[p.day].items[p.item].id == id {
            let item = days[p.day].items[p.item], assisted = exerciseID(of: item).map(bodyweight.contains) ?? false
            func moved(_ value: Double) -> Double { assisted ? value + weight : Swift.max(value + weight, 0) }
            for w in item.weeks.indices where page == nil || w == week(page!, of: item) {
                // A set with no weight of its own follows the working set before it, and so do percentages after one.
                var follows = false, last: Double?
                for s in item.weeks[w].sets.indices {
                    var set = item.weeks[w].sets[s]
                    if set.load == .percent, !set.isReduction { set.percent = Swift.min(Swift.max(set.percent + percent, 0), 1000) }
                    if weight != 0, !set.isReduction {
                        switch set.load {
                        case .percent where !follows:
                            let added = (set.addedWeight ?? 0) + weight
                            set.addedWeight = abs(added) < 0.0001 ? nil : added
                        case .fixed: set.fixedWeight = moved(set.fixedWeight)
                        case .working:
                            if let own = set.weightOverride ?? (follows ? nil : lift(item.liftID)?.max), own != 0 || set.weightOverride != nil { last = moved(own); follows = true }
                            set.weightOverride = last
                        case .none where assisted: set.load = .fixed; set.fixedWeight = weight
                        default: break
                        }
                    }
                    if reps == 0 { days[p.day].items[p.item].weeks[w].sets[s] = set; continue }
                    set.reps = set.reps.map { Swift.min(Swift.max($0 + reps, 1), 10_000) }
                    set.repCeiling = set.repCeiling.map { Swift.min(Swift.max($0 + reps, 1), 10_000) }
                    days[p.day].items[p.item].weeks[w].sets[s] = set
                }
                days[p.day].items[p.item].weeks[w].sets = days[p.day].items[p.item].weeks[w].sets.withWeightsWritten
            }
        }
        if weight != 0 { followLeadWeights(since: before) }
    }

    private func targets(from place: Place, page: Int, reach: Reach) -> [(place: Place, week: Int)] {
        (reach.lifts ? places : [place]).flatMap { p -> [(place: Place, week: Int)] in
            let item = days[p.day].items[p.item]
            return (reach.weeks ? Array(item.weeks.indices) : [week(page, of: item)]).map { (p, $0) }
        }
    }
    /// `holding` keeps each group's weight when the working sets it followed move or go.
    private mutating func eachAlike(_ group: Int, of id: UUID, page: Int, reach: Reach, holding: Bool = false, _ change: (inout [Group], Int, Group) -> Void) {
        guard let place = place(id) else { return }
        let here = week(page, of: days[place.day].items[place.item]), all = Self.groups(days[place.day].items[place.item].weeks[here].sets)
        guard all.indices.contains(group) else { return }
        for target in targets(from: place, page: page, reach: reach) {
            var groups = Self.groups(days[target.place.day].items[target.place.item].weeks[target.week].sets)
            let own = target.place == place && target.week == here
            guard let g = own || (groups.indices.contains(group) && groups[group].isAlike(all[group])) ? group : groups.firstIndex(where: { $0.isAlike(all[group]) }) else { continue }
            if holding { groups.writeWeights(max: max(at: target.place)) }
            change(&groups, g, all[group])
            if holding { groups.followMax(max(at: target.place)) }
            write(groups, to: target)
        }
    }
    private func max(at place: Place) -> Double { lift(days[place.day].items[place.item].liftID)?.max ?? 0 }
    private mutating func eachAlikeWeek(of id: UUID, page: Int, reach: Reach, holding: Bool = false, _ change: (inout [Group]) -> Void) {
        guard let place = place(id) else { return }
        let here = week(page, of: days[place.day].items[place.item]), all = Self.groups(days[place.day].items[place.item].weeks[here].sets)
        for target in targets(from: place, page: page, reach: reach) {
            var groups = Self.groups(days[target.place.day].items[target.place.item].weeks[target.week].sets)
            let own = target.place == place && target.week == here
            guard own || (!all.isEmpty && groups.count == all.count && zip(groups, all).allSatisfy({ $0.isAlike($1) })) else { continue }
            if holding { groups.writeWeights(max: max(at: target.place)) }
            change(&groups)
            if holding { groups.followMax(max(at: target.place)) }
            write(groups, to: target)
        }
    }
    private mutating func write(_ groups: [Group], to target: (place: Place, week: Int)) {
        let before = days[target.place.day].items[target.place.item].weeks[target.week].sets
        let sets = groups.flatMap { group in group.ids.map { id in var set = group.set; set.id = id; return set } }
        days[target.place.day].items[target.place.item].weeks[target.week].sets = sets.settled(since: before, plan: \.self)
    }
}

// MARK: Weeks

public extension ProgramDraft {
    /// Adds a week after the last, or after `page`, as a copy of the one before it. The first week added gives weeks to
    /// the exercises with percentages, or with none, to every one.
    mutating func addWeek(after page: Int? = nil) {
        guard weekCount < 520 else { return }
        let page = page ?? weekCount - 1
        let starting = weekCount == 1, percentages = hasPercentages
        for p in fullLength {
            let item = days[p.day].items[p.item]
            if starting, percentages, !item.weeks.hasPercentages, (item.weeks[0].rules ?? []).isEmpty { continue }
            var copy = item.weeks[page].copied()
            if copy.name != nil { copy.name = nil }
            // The rules stay with the week the block ended on, which is now the copy when it was the last.
            if page == item.weeks.count - 1, (copy.rules ?? []).allSatisfy({ $0.goTo == nil }) { days[p.day].items[p.item].weeks[page].rules = nil } else { copy.rules = nil }
            days[p.day].items[p.item].weeks.insert(copy, at: page + 1)
            if item.current > page { days[p.day].items[p.item].current += 1 }
        }
    }
    /// Adds every week again after the last, a block done twice.
    mutating func repeatWeeks() {
        guard canRepeatWeeks else { return }
        for p in fullLength {
            let weeks = days[p.day].items[p.item].weeks
            guard !weeks.haveJumps else { continue }
            days[p.day].items[p.item].weeks += Self.renumbered(weeks)
        }
    }
    /// Weeks that a rule chooses are a loop already.
    var canRepeatWeeks: Bool { weekCount > 1 && weekCount * 2 <= 520 && fullLength.contains { !days[$0.day].items[$0.item].weeks.haveJumps } }
    mutating func removeWeek(_ page: Int) {
        guard weekCount > 1 else { return }
        for p in fullLength {
            var item = days[p.day].items[p.item]
            let gone = item.weeks.remove(at: page)
            for w in item.weeks.indices { for r in (item.weeks[w].rules ?? []).indices where item.weeks[w].rules![r].goTo == gone.id { item.weeks[w].rules![r].goTo = nil } }
            // The rules of the block's end move to the week that ends it now.
            if page == item.weeks.count, item.weeks[page - 1].rules == nil { item.weeks[page - 1].rules = gone.rules.map { $0.filter { $0.ofBest == nil && $0.goTo == nil } }.flatMap { $0.isEmpty ? nil : $0 } }
            if item.current > page || item.current == item.weeks.count { item.current -= 1 }
            days[p.day].items[p.item] = item
        }
    }
    mutating func moveWeek(from: Int, to: Int) {
        guard (0..<weekCount).contains(from), (0..<weekCount).contains(to), from != to else { return }
        for p in fullLength {
            var item = days[p.day].items[p.item]
            let current = item.weeks[item.current].id
            item.weeks.insert(item.weeks.remove(at: from), at: to)
            item.current = item.weeks.firstIndex { $0.id == current } ?? 0
            days[p.day].items[p.item] = item
        }
    }
    mutating func nameWeek(_ page: Int, _ name: String?) {
        for p in fullLength { days[p.day].items[p.item].weeks[page].name = name.flatMap { $0.isEmpty ? nil : String($0.prefix(200)) } }
    }
    mutating func makeCurrent(_ page: Int) {
        for p in places where days[p.day].items[p.item].changesByWeek { days[p.day].items[p.item].current = week(page, of: days[p.day].items[p.item]) }
    }
    /// Gives an exercise that is the same every week sets of its own in each.
    mutating func changeByWeek(_ id: UUID) {
        guard let place = place(id), !days[place.day].items[place.item].changesByWeek else { return }
        let one = days[place.day].items[place.item].weeks[0], names = (0..<weekCount).map(weekName), current = currentWeek ?? 0
        days[place.day].items[place.item].weeks = names.indices.map { index in
            var week = index == 0 ? one : one.copied()
            week.name = names[index]
            return week
        }
        days[place.day].items[place.item].current = current
    }
    /// Writes out a shorter run of weeks, which goes round again, for the program's length, so one of them can change
    /// alone.
    private mutating func writeOutWeeks(_ place: Place) {
        let item = days[place.day].items[place.item], count = weekCount
        guard item.changesByWeek, item.weeks.count < count, !item.weeks.haveJumps else { return }
        let names = (0..<count).map(weekName), current = currentWeek ?? item.current
        days[place.day].items[place.item].weeks = (0..<count).map { page in
            var week = page < item.weeks.count ? item.weeks[page] : item.weeks[page % item.weeks.count].copied()
            week.name = names[page]
            return week
        }
        days[place.day].items[place.item].current = current
    }
    /// Does one week's sets every week.
    mutating func sameEveryWeek(_ id: UUID, as page: Int) {
        guard let place = place(id) else { return }
        var one = days[place.day].items[place.item].weeks[week(page, of: days[place.day].items[place.item])]
        one.name = nil; one.rules = nil
        days[place.day].items[place.item].weeks = [one]
        days[place.day].items[place.item].current = 0
    }
}

// MARK: Exercises and days

public extension ProgramDraft {
    /// Adds a day, with the exercises of another when given one.
    @discardableResult mutating func addDay(named name: String, copying id: UUID? = nil) -> UUID {
        var day = Day(name: name)
        if let source = days.first(where: { $0.id == id }) {
            day.notes = source.notes
            day.items = source.items.map { item in
                var copy = item
                copy.id = UUID(); copy.weeks = Self.renumbered(item.weeks)
                // A working weight is one day's, unless the program already has it on several.
                if !hasPercentages(lift: item.liftID), places.filter({ days[$0.day].items[$0.item].liftID == item.liftID }).count == 1, var lift = lift(item.liftID) {
                    lift.id = UUID(); lifts.append(lift); copy.liftID = lift.id
                }
                return copy
            }
        }
        days.append(day)
        return day.id
    }
    mutating func removeDay(_ id: UUID) { days.removeAll { $0.id == id }; dropUnusedLifts() }
    /// Adds an exercise to a day with the sets a new plan has, done every week.
    @discardableResult mutating func add(_ exercise: Exercise, to day: UUID) -> UUID? {
        guard let d = days.firstIndex(where: { $0.id == day }) else { return nil }
        let lift = Lift(exerciseID: exercise.id)
        let sets = Variant.standard(for: exercise, label: "").sets
        let item = Item(liftID: lift.id, weeks: [CycleWeek(sets: sets)])
        lifts.append(lift); days[d].items.append(item)
        return item.id
    }
    mutating func removeItem(_ id: UUID) {
        guard let place = place(id) else { return }
        days[place.day].items.remove(at: place.item)
        dropUnusedLifts()
    }
    /// Trains another exercise wherever this one is trained at a share of the same max. `was` is how the exercise it
    /// takes the place of is logged.
    mutating func swapEverywhere(_ id: UUID, for exercise: Exercise, was: ExerciseMode = .strength) {
        guard let item = item(id) else { return }
        guard let old = item.exerciseID else { return swapLift(item.liftID, for: exercise, was: was) }
        for p in places where days[p.day].items[p.item].liftID == item.liftID && days[p.day].items[p.item].exerciseID == old { train(exercise, at: p, was: was) }
    }
    /// Gives a max to another exercise, which is trained wherever the one it was of is. Its weight is not entered.
    mutating func swapLift(_ id: UUID, for exercise: Exercise, was: ExerciseMode = .strength) {
        guard let l = lifts.firstIndex(where: { $0.id == id }), lifts[l].exerciseID != exercise.id else { return }
        let trained = places.filter { days[$0.day].items[$0.item].liftID == id && days[$0.day].items[$0.item].exerciseID == nil }
        lifts[l].exerciseID = exercise.id; lifts[l].max = 0
        for p in trained { adapt(p, from: was, to: exercise.mode) }
        for p in places where days[p.day].items[p.item].liftID == id && days[p.day].items[p.item].exerciseID == exercise.id { days[p.day].items[p.item].exerciseID = nil }
    }
    /// Trains another exercise on one day, or in one week of it, at the same percentages of the same max. One alone
    /// with its lift takes the lift with it.
    mutating func swapItem(_ id: UUID, for exercise: Exercise, onlyIn page: Int? = nil, was: ExerciseMode = .strength) {
        guard let place = place(id), exerciseID(of: days[place.day].items[place.item]) != exercise.id else { return }
        let swapped = days[place.day].items[place.item]
        // One trained in that week alone is swapped where it is, and so are stages a rule moves between, as GZCLP's.
        if let page, !swapped.weeks.haveJumps, (0..<weekCount).contains(where: { $0 != page && !sets(of: swapped, page: $0).isEmpty }) {
            changeByWeek(id)
            writeOutWeeks(place)
            let item = days[place.day].items[place.item], w = week(page, of: item)
            var other = Item(liftID: item.liftID, exerciseID: item.exerciseID, weeks: Self.renumbered(item.weeks), current: item.current, plan: item.plan, slot: item.slot, restSeconds: item.restSeconds)
            for index in other.weeks.indices { other.weeks[index].rules = nil; if index != w { other.weeks[index].sets = [] } }
            days[place.day].items[place.item].weeks[w].sets = []
            days[place.day].items.insert(other, at: place.item + 1)
            train(exercise, at: (place.day, place.item + 1), was: was)
            return
        }
        let lift = days[place.day].items[place.item].liftID
        guard places.filter({ days[$0.day].items[$0.item].liftID == lift }).count == 1 else { return train(exercise, at: place, was: was) }
        days[place.day].items[place.item].exerciseID = nil
        if self.lift(lift)?.exerciseID == exercise.id { adapt(place, from: was, to: exercise.mode) } else { swapLift(lift, for: exercise, was: was) }
    }
    private mutating func train(_ exercise: Exercise, at place: Place, was: ExerciseMode) {
        days[place.day].items[place.item].exerciseID = lift(days[place.day].items[place.item].liftID)?.exerciseID == exercise.id ? nil : exercise.id
        adapt(place, from: was, to: exercise.mode)
        // With no percentages, the weight it shared was the last exercise's.
        let item = days[place.day].items[place.item]
        guard item.exerciseID != nil, !item.weeks.hasPercentages, var own = lift(item.liftID) else { return }
        own.id = UUID(); own.exerciseID = exercise.id; own.max = 0; own.isSuggested = false
        lifts.append(own)
        days[place.day].items[place.item].liftID = own.id; days[place.day].items[place.item].exerciseID = nil
        dropUnusedLifts()
    }
    /// Takes out the weights that were the last exercise's own, and the loads that the way the new one is logged has no
    /// use for. Percentages stay.
    private mutating func adapt(_ place: Place, from old: ExerciseMode, to mode: ExerciseMode) {
        var item = days[place.day].items[place.item]
        if old != mode, old == .cardio || mode == .cardio {
            for w in item.weeks.indices where !item.weeks[w].sets.isEmpty { item.weeks[w].sets = (0..<(mode == .cardio ? 1 : 3)).map { _ in .standard(for: mode) } }
            item.plan = nil
        } else {
            for w in item.weeks.indices {
                var week = Variant(exerciseID: item.id, label: "", sets: item.weeks[w].sets)
                if old != mode { week.adaptLoads(to: mode) }
                for s in week.sets.indices where !week.sets[s].isReduction && (week.sets[s].load == .fixed || week.sets[s].load == .working) {
                    week.sets[s].load = mode == .bodyweight ? .none : .working
                    week.sets[s].fixedWeight = 0; week.sets[s].clearWeightEntry()
                }
                item.weeks[w].sets = week.sets
            }
            if var plan = item.plan {
                if old != mode { plan.adaptLoads(to: mode) }
                // A fixed warm-up was a weight for the last exercise.
                for s in plan.sets.indices where plan.sets[s].kind == .warmup && plan.sets[s].load == .fixed { plan.sets[s].load = mode == .bodyweight ? .none : .percent; plan.sets[s].fixedWeight = 0; plan.sets[s].clearWeightEntry() }
                item.plan = plan
            }
        }
        days[place.day].items[place.item] = item
    }
    /// Gives an exercise the weeks of another, with its own max, or the one its exercise has already.
    mutating func copyWeeks(from source: UUID, to id: UUID) {
        guard source != id, let from = item(source), let place = place(id) else { return }
        sharingMax(of: id) { draft in
            draft.days[place.day].items[place.item].weeks = Self.renumbered(from.weeks)
            draft.days[place.day].items[place.item].current = from.current
            draft.days[place.day].items[place.item].restSeconds = from.restSeconds ?? from.plan?.restSeconds
        }
    }
    /// Gives an exercise the weeks of a preset. How its week ends and what its misses do come along when no other
    /// exercise reads the max.
    mutating func take(_ preset: WeekPreset, for id: UUID) {
        guard let place = place(id) else { return }
        let current = currentWeek ?? 0, had = item(id)?.weeks.hasPercentages == true
        days[place.day].items[place.item].weeks = preset.copiedWeeks().map { week in var week = week; week.sets = week.sets.withWeightsWritten; return week }
        days[place.day].items[place.item].current = preset.workoutsPerWeek == nil && !preset.weeks.haveJumps ? current % Swift.max(preset.weeks.count, 1) : 0
        let lift = days[place.day].items[place.item].liftID
        if places.filter({ days[$0.day].items[$0.item].liftID == lift }).count == 1, let l = lifts.firstIndex(where: { $0.id == lift }) {
            lifts[l].resetAfter = preset.resetAfter; lifts[l].resetPercent = preset.resetPercent; lifts[l].workoutsPerWeek = preset.workoutsPerWeek
        }
        if !had { shareMax(id) }
    }
    /// The max an exercise's percentages are of: another lift's, or with nil one of its own.
    mutating func setMax(of id: UUID, from lift: UUID?) {
        guard let place = place(id), let exercise = exerciseID(of: days[place.day].items[place.item]) else { return }
        let old = days[place.day].items[place.item].liftID
        if let lift, let shared = self.lift(lift) {
            days[place.day].items[place.item].liftID = lift
            days[place.day].items[place.item].exerciseID = shared.exerciseID == exercise ? nil : exercise
        } else if places.filter({ days[$0.day].items[$0.item].liftID == old }).count > 1 {
            var own = Lift(exerciseID: exercise)
            if let shared = self.lift(old), shared.exerciseID == exercise { own.max = shared.max; own.isSuggested = shared.isSuggested }
            lifts.append(own)
            days[place.day].items[place.item].liftID = own.id
            days[place.day].items[place.item].exerciseID = nil
        } else if let l = lifts.firstIndex(where: { $0.id == old }) {
            lifts[l].exerciseID = exercise; days[place.day].items[place.item].exerciseID = nil
        }
        dropUnusedLifts()
    }
    /// Makes a change, after which an exercise given its first percentages reads the max its exercise has elsewhere in
    /// the program. One that had some keeps the max chosen for it.
    mutating func sharingMax(of id: UUID, _ change: (inout ProgramDraft) -> Void) {
        let had = item(id)?.weeks.hasPercentages == true
        change(&self)
        if !had { shareMax(id) }
    }
    private mutating func shareMax(_ id: UUID) {
        guard let place = place(id) else { return }
        let item = days[place.day].items[place.item]
        guard item.weeks.hasPercentages, let own = lift(item.liftID), own.tier == nil, let exercise = exerciseID(of: item),
              places.filter({ days[$0.day].items[$0.item].liftID == own.id }).count == 1,
              let shared = liftsWithMax.first(where: { $0.id != own.id && $0.tier == nil && $0.exerciseID == exercise && hasPercentages(lift: $0.id) }) else { return }
        days[place.day].items[place.item].liftID = shared.id
        days[place.day].items[place.item].exerciseID = nil
        dropUnusedLifts()
    }

    func hasPercentages(lift: UUID) -> Bool { days.contains { $0.items.contains { $0.liftID == lift && $0.weeks.hasPercentages } } }
    internal mutating func dropUnusedLifts() {
        let used = Set(days.flatMap(\.items).map(\.liftID))
        lifts.removeAll { !used.contains($0.id) }
    }
    internal static func renumbered(_ weeks: [CycleWeek]) -> [CycleWeek] {
        var table = CycleTable(variantID: UUID(), weeks: weeks)
        table.renumber(as: UUID())
        return table.weeks
    }
    /// The draft as a new program's: ids of its own, from the first week.
    internal func copied() -> ProgramDraft {
        var copy = self
        var ids: [UUID: UUID] = [:]
        for l in copy.lifts.indices { let id = UUID(); ids[copy.lifts[l].id] = id; copy.lifts[l].id = id }
        for d in copy.days.indices {
            copy.days[d].id = UUID()
            for i in copy.days[d].items.indices {
                copy.days[d].items[i].id = UUID(); copy.days[d].items[i].current = 0
                copy.days[d].items[i].liftID = ids[copy.days[d].items[i].liftID] ?? copy.days[d].items[i].liftID
                copy.days[d].items[i].weeks = Self.renumbered(copy.days[d].items[i].weeks)
            }
        }
        return copy
    }
}

// MARK: Library

public extension TrainingData {
    /// An exercise of the library, or of the catalog when the library lacks it.
    func exerciseOrCatalog(_ id: UUID) -> Exercise? { exercise(id) ?? ExerciseCatalog.exercise(id) }

    /// A preset laid out with the library's or the catalog's exercises, its maxes not entered.
    func draft(of preset: ProgramPreset) -> ProgramDraft {
        var draft = ProgramDraft()
        draft.name = preset.name; draft.start = preset.id; draft.share = preset.share
        draft.lifts = preset.lifts.map { ProgramDraft.Lift(exerciseID: presetExercise($0.name)?.id, tier: $0.tier) }
        draft.days = preset.days.map { day in
            ProgramDraft.Day(name: day.name, items: day.items.map { ProgramDraft.Item(liftID: draft.lifts[$0.lift].id, weeks: ProgramDraft.renumbered($0.weeks), restSeconds: 180) })
        }
        return draft
    }

    /// A program laid out as it is, to change (`saveDraft`), or with `copy`, to make another from.
    func draft(ofProgram id: UUID, copy: Bool = false) -> ProgramDraft? {
        guard let program = program(id) else { return nil }
        var draft = ProgramDraft()
        draft.name = program.name
        for dayID in program.dayIDs {
            guard let routine = routine(dayID) else { continue }
            var day = ProgramDraft.Day(id: routine.id, name: routine.name, notes: routine.notes)
            for slot in routine.slots {
                guard var plan = variant(slot.variantID) else { continue }
                // A first set with a weight of its own is the plan's weight, so changing that moves it.
                if let lead = plan.sets.firstIndex(where: { $0.kind != .warmup }), plan.sets[lead].load == .working, let own = plan.sets[lead].weightOverride, own > 0, plan.sets[lead].bodyweightEntry == nil {
                    plan.workingWeight = own; plan.sets[lead].weightOverride = nil
                }
                let table = cycleTable(for: plan.id), cycle = cycle(for: plan.id)
                var weeks = table?.weeks ?? [CycleWeek(id: plan.id, sets: plan.weekSets)]
                for w in weeks.indices { weeks[w].sets = weeks[w].sets.withWeightsWritten }
                let lift = cycle.map { ProgramDraft.Lift(id: $0.id, exerciseID: $0.exerciseID, max: $0.max, resetAfter: $0.resetAfter, resetPercent: $0.resetPercent, workoutsPerWeek: $0.workoutsPerWeek) }
                    ?? ProgramDraft.Lift(id: plan.id, exerciseID: plan.exerciseID, max: plan.workingWeight)
                if draft.lift(lift.id) == nil { draft.lifts.append(lift) }
                day.items.append(ProgramDraft.Item(id: plan.id, liftID: lift.id, exerciseID: plan.exerciseID == lift.exerciseID ? nil : plan.exerciseID,
                                                   weeks: weeks, current: table?.week ?? 0, plan: plan, slot: slot))
            }
            draft.days.append(day)
        }
        guard copy else { return draft }
        draft.start = id.uuidString
        return draft.copied()
    }

    /// Makes a program from a draft. A max of zero is entered later.
    @discardableResult mutating func createProgram(from draft: ProgramDraft) throws -> UUID {
        guard draft.days.flatMap(\.items).allSatisfy({ draft.exerciseID(of: $0) != nil }) else { throw TrainingError.invalid("Choose an exercise for each lift.") }
        guard draft.isValid else { throw TrainingError.invalid("Check the weeks' sets and rules.") }
        // A new program starts on its first week, whichever week that was before they were reordered.
        var draft = draft
        for d in draft.days.indices { for i in draft.days[d].items.indices { draft.days[d].items[i].current = 0 } }
        addCatalogExercises(draft.days.flatMap(\.items).compactMap(draft.exerciseID))
        let id = try createProgram(name: draft.name)
        guard let p = programs.firstIndex(where: { $0.id == id }) else { throw TrainingError.invalid("Program unavailable.") }
        for day in draft.days {
            let name = day.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { throw TrainingError.invalid("Enter a day name.") }
            var routine = Routine(name: name, notes: day.notes)
            for item in day.items {
                let plan = try makePlan(item, in: draft, program: programs[p].name, day: name)
                routine.slots.append(Self.slot(for: item, plan: plan.id))
                writeWeeks(item, plan: plan.id, in: draft, owner: id)
            }
            routines.append(routine)
            programs[p].dayIDs.append(routine.id)
        }
        settleCycles()
        passRestDays(in: id)
        self = try validated()
        return id
    }

    /// Writes a draft back to its program: the maxes, and the exercises' sets by week that changed since `original` was
    /// read, with the exercises added to its days and taken out of them. What changed in the library since then, as by
    /// sync, stays where the draft left it alone.
    mutating func saveDraft(_ edited: ProgramDraft, since opened: ProgramDraft, to programID: UUID) throws {
        guard edited != opened else { return }
        guard let program = program(programID), let original = draft(ofProgram: programID) else { throw TrainingError.invalid("Program unavailable.") }
        let draft = edited.carried(from: opened, to: original)
        guard draft.isValid else { throw TrainingError.invalid("Check the weeks' sets and rules.") }
        addCatalogExercises(draft.days.flatMap(\.items).compactMap(draft.exerciseID))
        for day in draft.days {
            guard let r = routines.firstIndex(where: { $0.id == day.id }), program.dayIDs.contains(day.id) else { continue }
            let gone = Set(opened.days.first { $0.id == day.id }?.items.map(\.id) ?? []).subtracting(day.items.map(\.id))
            routines[r].slots.removeAll { gone.contains($0.variantID) }
            var before: UUID?
            for item in day.items {
                // An exercise taken out of the day elsewhere stays out.
                if opened.item(item.id) != nil, original.item(item.id) == nil { continue }
                let was = original.item(item.id), exercise = draft.exerciseID(of: item)
                var id = item.id
                if was == nil {
                    try makePlan(item, in: draft, program: program.name, day: routines[r].name, id: id)
                    let index = before.map { before in routines[r].slots.firstIndex { $0.variantID == before }.map { $0 + 1 } ?? routines[r].slots.count } ?? 0
                    routines[r].slots.insert(Self.slot(for: item, plan: id), at: index)
                } else if let was, exercise != original.exerciseID(of: was) {
                    // Another exercise has a plan of its own, so the old one's history stays with it.
                    guard let slot = routines[r].slots.firstIndex(where: { $0.variantID == id }) else { continue }
                    for c in cycles.indices { cycles[c].tables.removeAll { $0.variantID == item.id } }
                    id = UUID()
                    try makePlan(item, in: draft, program: program.name, day: routines[r].name, id: id)
                    routines[r].slots[slot].variantID = id
                }
                before = id
                guard variant(id) != nil else { continue }
                let had = was.flatMap { original.lift($0.liftID) }.map(original.needsCycle) ?? false, needs = draft.lift(item.liftID).map(draft.needsCycle) ?? false
                let moved = !needs && !sameWeight(original.lift(item.liftID)?.max ?? 0, draft.lift(item.liftID)?.max ?? 0)
                if was != item || id != item.id || had != needs || moved { writeWeeks(item, plan: id, in: draft, owner: programID) }
            }
        }
        for lift in draft.lifts {
            guard let old = original.lift(lift.id), let c = cycles.firstIndex(where: { $0.id == lift.id }) else { continue }
            if !sameWeight(old.max, lift.max) { cycles[c].max = lift.max }
            if (old.resetAfter, old.resetPercent, old.workoutsPerWeek) != (lift.resetAfter, lift.resetPercent, lift.workoutsPerWeek) {
                cycles[c].resetAfter = lift.resetAfter; cycles[c].resetPercent = lift.resetPercent; cycles[c].workoutsPerWeek = lift.workoutsPerWeek; cycles[c].workoutsDone = nil
            }
            if old.exerciseID != lift.exerciseID, let exercise = lift.exerciseID {
                // What the last exercise did says nothing of this one's max.
                cycles[c].exerciseID = exercise; cycles[c].result = nil; cycles[c].misses = 0; cycles[c].workoutsDone = nil
            }
        }
        cycles.removeAll { $0.tables.isEmpty }
        guard cycles.allSatisfy(\.isValid) else { throw TrainingError.invalid("Check the weeks' sets and rules.") }
        settleCycles()
        pruneDayChanges()
        passRestDays(in: programID)
        self = try validated()
    }

    /// A place in a day for an item, in the superset it was in.
    private static func slot(for item: ProgramDraft.Item, plan: UUID) -> RoutineSlot {
        var slot = item.slot ?? RoutineSlot(variantID: plan)
        slot.id = UUID(); slot.variantID = plan
        return slot
    }

    /// Adds the plan of a draft's item.
    @discardableResult private mutating func makePlan(_ item: ProgramDraft.Item, in draft: ProgramDraft, program: String, day: String, id: UUID = UUID()) throws -> Variant {
        guard let exercise = draft.exerciseID(of: item).flatMap(exercise) else { throw TrainingError.invalid("Choose an exercise for each lift.") }
        let label = Self.uniqueName("\(program) · \(day)", among: variants.filter { $0.exerciseID == exercise.id }.map(\.label))
        var plan = item.plan ?? .standard(for: exercise, label: label, unit: settings.unit)
        // Warm-ups come along from the plan it was copied from.
        let warmups: [SetPlan] = item.plan == nil ? [] : plan.sets.filter { $0.kind == .warmup }.map { set in var copy = set; copy.id = UUID(); return copy }
        plan.id = id; plan.exerciseID = exercise.id; plan.label = label
        plan.substitutionSourceID = nil; plan.progression.failures = 0
        // The note is about the exercise it was written on.
        if let was = item.plan?.exerciseID, was != exercise.id { plan.notes = "" }
        if let rest = item.restSeconds { plan.restSeconds = rest }
        plan.workingWeight = draft.lift(item.liftID)?.max ?? 0
        plan.sets = warmups + item.weeks[item.current].sets.filter { $0.kind != .warmup }.withWeightsFollowing
        variants.append(plan)
        return plan
    }

    /// Writes an item's sets: into the weeks of its lift's cycle, or into the plan alone when nothing in it changes by
    /// the week.
    private mutating func writeWeeks(_ item: ProgramDraft.Item, plan id: UUID, in draft: ProgramDraft, owner: UUID) {
        guard let lift = draft.lift(item.liftID), let v = variants.firstIndex(where: { $0.id == id }) else { return }
        var weeks = item.weeks
        for w in weeks.indices { weeks[w].sets = weeks[w].sets.filter { $0.kind != .warmup }.withWeightsFollowing }
        let place = cyclePlace(id)
        let position = place.flatMap { cycles[$0.cycle].id == lift.id ? $0.table : nil }
        for c in cycles.indices { cycles[c].tables.removeAll { $0.variantID == id } }
        guard draft.needsCycle(lift), item.changesByWeek || weeks.hasPercentages || weeks.contains(where: { !($0.rules ?? []).isEmpty }) else {
            let was = variants[v]
            variants[v].writeWeek(weeks[0].sets); variants[v].workingWeight = lift.max
            carryDayChanges(from: was, to: variants[v])
            return
        }
        let table = CycleTable(variantID: id, weeks: weeks, week: Swift.min(item.current, weeks.count - 1))
        if let c = cycles.firstIndex(where: { $0.id == lift.id }) { cycles[c].tables.insert(table, at: Swift.min(position ?? cycles[c].tables.count, cycles[c].tables.count)) }
        else {
            cycles.append(Cycle(id: lift.id, ownerID: owner, exerciseID: lift.exerciseID ?? variants[v].exerciseID, max: lift.max, tables: [table],
                                resetAfter: lift.resetAfter, resetPercent: lift.resetPercent, workoutsPerWeek: lift.workoutsPerWeek))
        }
    }
}

extension ProgramDraft {
    /// Whether a lift's max is kept with weeks: something in it changes by the week, a rule moves it, or several
    /// exercises are percentages of it. One of its own beside such a max of the same exercise is kept too, or the
    /// percentages would be read as that one's (`cycle(for:)`).
    func needsCycle(_ lift: Lift) -> Bool {
        if runsWeeks(lift) { return true }
        let trained = Set(days.flatMap(\.items).filter { $0.liftID == lift.id }.compactMap(exerciseID))
        return hasPercentages(lift: lift.id) && lifts.contains { other in other.id != lift.id && other.exerciseID.map(trained.contains) == true && hasPercentages(lift: other.id) && runsWeeks(other) }
    }
    private func runsWeeks(_ lift: Lift) -> Bool {
        let items = days.flatMap(\.items).filter { $0.liftID == lift.id }
        return items.contains { $0.changesByWeek || $0.weeks.contains { !($0.rules ?? []).isEmpty } } || (items.count > 1 && items.contains { $0.weeks.hasPercentages })
    }

    /// The draft with what changed in its program between `opened`, the copy it was made from, and `now`, wherever the
    /// draft left it alone. A week changed in both is the draft's.
    func carried(from opened: ProgramDraft, to now: ProgramDraft) -> ProgramDraft {
        guard opened != now else { return self }
        var draft = self
        for lift in now.lifts {
            guard let l = draft.lifts.firstIndex(where: { $0.id == lift.id }) else { draft.lifts.append(lift); continue }
            guard let was = opened.lift(lift.id) else { continue }
            // A max is one exercise's: with another put in its place, what was typed for it goes.
            let swapped = lift.exerciseID != was.exerciseID && draft.lifts[l].exerciseID == was.exerciseID
            if draft.lifts[l].max == was.max && draft.lifts[l].exerciseID == was.exerciseID || swapped { draft.lifts[l].max = lift.max }
            if swapped { draft.lifts[l].exerciseID = lift.exerciseID }
            if (draft.lifts[l].resetAfter, draft.lifts[l].resetPercent, draft.lifts[l].workoutsPerWeek) == (was.resetAfter, was.resetPercent, was.workoutsPerWeek) {
                draft.lifts[l].resetAfter = lift.resetAfter; draft.lifts[l].resetPercent = lift.resetPercent; draft.lifts[l].workoutsPerWeek = lift.workoutsPerWeek
            }
        }
        for d in draft.days.indices { for i in draft.days[d].items.indices {
            var item = draft.days[d].items[i]
            // One added here is in the week the program was in.
            if opened.item(item.id) == nil, item.changesByWeek, item.current == opened.currentWeek, let current = now.currentWeek, item.weeks.indices.contains(current) { draft.days[d].items[i].current = current }
            guard let was = opened.item(item.id), let live = now.item(item.id), live != was else { continue }
            if item.liftID == was.liftID, item.exerciseID == was.exerciseID { item.liftID = live.liftID; item.exerciseID = live.exerciseID }
            item.plan = live.plan; item.slot = live.slot
            let sameWeek = item.weeks[item.current].id == was.weeks[was.current].id, current = item.weeks[item.current].id
            item.weeks = Self.carried(item.weeks, from: was.weeks, to: live.weeks)
            item.current = item.weeks.firstIndex { $0.id == (sameWeek ? live.weeks[live.current].id : current) } ?? item.weeks.firstIndex { $0.id == current } ?? 0
            draft.days[d].items[i] = item
        } }
        draft.dropUnusedLifts()
        return draft
    }
    private static func carried(_ mine: [CycleWeek], from was: [CycleWeek], to live: [CycleWeek]) -> [CycleWeek] {
        func byID(_ weeks: [CycleWeek]) -> [UUID: CycleWeek] { Dictionary(weeks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }) }
        let before = byID(was), now = byID(live), edited = byID(mine)
        func pick(_ week: CycleWeek) -> CycleWeek { before[week.id] == week ? now[week.id] ?? week : week }
        // With the draft's weeks as they were, the order is the program's.
        if mine.map(\.id) == was.map(\.id) { return live.map { edited[$0.id].map(pick) ?? $0 } }
        // With both changed, one removed elsewhere goes unless it was changed here, and one added there comes in after
        // the week it follows.
        var weeks = mine.filter { before[$0.id] != $0 || now[$0.id] != nil }.map(pick)
        for (index, week) in live.enumerated() where before[week.id] == nil && edited[week.id] == nil {
            let place = live.prefix(index).reversed().lazy.compactMap { earlier in weeks.firstIndex { $0.id == earlier.id } }.first
            weeks.insert(week, at: place.map { $0 + 1 } ?? 0)
        }
        return weeks.isEmpty ? mine : weeks
    }
}
