import Foundation

/// An exercise's heaviest completed working set in one session.
public struct TopSet: Equatable, Sendable {
    public var sessionID: UUID
    public var date: Date
    public var weight: Double
    public var reps: Double
}

/// The heaviest weight lifted for at least `reps` reps, and the workout it was lifted in.
public struct RepRecord: Equatable, Sendable {
    public var reps: Int
    public var weight: Double
    public var date: Date
    public var sessionID: UUID
}

/// Training volume in one week or month, starting at `start`.
public struct VolumeBucket: Equatable, Sendable {
    public var start: Date
    public var volume: Double
    /// The part of the period with history, a week at least: 1, but less for a first month the first workout came
    /// partway through, so an average a month is not pulled down by the days before it, and for the month in
    /// progress, up to now.
    public var share: Double = 1
}

public extension Array where Element == VolumeBucket {
    /// The average a week or month of `values`, one for each bucket: the complete periods' total over the part of
    /// them with history (`share`). The period in progress is left out; before any is complete, it is the one in
    /// progress over its share so far, so the figure does not jump when that period ends.
    func averagePerPeriod(_ values: [Double]) -> Double {
        guard count > 1 else {
            let share = first?.share ?? 1
            return share > 0 ? (values.first ?? 0) / share : 0
        }
        let complete = indices.dropLast()
        let shares = complete.reduce(0.0) { $0 + self[$1].share }
        let total = complete.reduce(0.0) { $0 + (values.indices.contains($1) ? values[$1] : 0) }
        return shares > 0 ? total / shares : 0
    }
}

public extension Calendar {
    /// The calendar week, or month when `monthly`, that holds `date`: a period of the Muscles and Cardio charts.
    func period(holding date: Date, monthly: Bool) -> DateInterval? {
        dateInterval(of: monthly ? .month : .weekOfYear, for: date)
    }

    /// The calendar weeks, or months when `monthly`, from the one holding `first` to the one in progress at `until`.
    /// Past `limit` only the latest are kept, so a history reaching back decades still ends at the current period.
    func periods(from first: Date, until: Date, monthly: Bool, limit: Int = 520) -> [DateInterval] {
        let unit: Calendar.Component = monthly ? .month : .weekOfYear
        guard let earliest = period(holding: first, monthly: monthly)?.start, var start = period(holding: until, monthly: monthly)?.start else { return [] }
        // A period starting at `until` has not begun.
        if start == until, let earlier = date(byAdding: unit, value: -1, to: start) { start = earlier }
        var periods: [DateInterval] = []
        while start >= earliest, periods.count < limit, let end = date(byAdding: unit, value: 1, to: start) {
            periods.append(DateInterval(start: start, end: end))
            guard let earlier = date(byAdding: unit, value: -1, to: start) else { break }
            start = earlier
        }
        return periods.reversed()
    }
}

/// Body weight smoothed over the seven days up to each weigh-in.
/// One session's cardio for an exercise: its completed, non-warm-up sets' time and distance added up.
public struct CardioEffort: Equatable, Sendable {
    public var sessionID: UUID
    public var date: Date
    public var seconds: Double
    public var meters: Double
    /// The time and distance of the sets that logged both, so a time-only interval never slows the pace.
    public var pacedSeconds: Double = 0
    public var pacedMeters: Double = 0
    /// Seconds per kilometer over the sets that logged both time and distance.
    public var pace: Double? { Self.pace(seconds: pacedSeconds, meters: pacedMeters) }
    static func pace(seconds: Double, meters: Double) -> Double? {
        guard seconds > 0, meters > 0 else { return nil }
        let pace = seconds / meters * 1000
        // An extremely small imported distance can overflow even a finite duration when shown per mile.
        guard Int(exactly: (pace * DistanceUnit.mi.meters / 1000).rounded(.up)) != nil else { return nil }
        return pace
    }
}

public struct BodyWeightTrend: Equatable, Sendable {
    public var date: Date
    public var average: Double
}

public extension TrainingData {
    /// Each session's heaviest completed working set with a logged weight and reps, oldest first.
    func topSets(exerciseID: UUID, variantID: UUID? = nil, since: Date = .distantPast) -> [TopSet] {
        sessions.filter { $0.startedAt >= since }.sorted { $0.startedAt < $1.startedAt }.compactMap { session in
            session.exercises.filter { $0.exerciseID == exerciseID && (variantID == nil || $0.variantID == variantID) }
                .flatMap(\.sets)
                .compactMap { set -> TopSet? in
                    set.lifted.map { TopSet(sessionID: session.id, date: session.startedAt, weight: $0.weight, reps: $0.reps) }
                }
                .max { outlifts(($1.weight, $1.reps), ($0.weight, $0.reps)) }
        }
    }

    /// Every exercise's heaviest completed working set across history, more reps breaking a tie.
    func bestSets() -> [UUID: TopSet] {
        var best: [UUID: TopSet] = [:]
        for session in sessions where session.skipped != true {
            for item in session.exercises where item.mode == .strength {
                for set in item.sets {
                    guard let (weight, reps) = set.lifted else { continue }
                    if let held = best[item.exerciseID], !outlifts((weight, reps), (held.weight, held.reps)) { continue }
                    best[item.exerciseID] = TopSet(sessionID: session.id, date: session.startedAt, weight: weight, reps: reps)
                }
            }
        }
        return best
    }

    /// Each session's cardio for an exercise, oldest first; sessions with no time or distance are left out.
    func cardioEfforts(exerciseID: UUID, variantID: UUID? = nil, programID: UUID? = nil, since: Date = .distantPast) -> [CardioEffort] {
        sessions(inProgram: programID).filter { $0.startedAt >= since && $0.skipped != true }.sorted { $0.startedAt < $1.startedAt }.compactMap { session in
            let sets = session.exercises.filter { $0.exerciseID == exerciseID && (variantID == nil || $0.variantID == variantID) }
                .flatMap(\.sets).filter { $0.completedAt != nil && $0.plan.kind != .warmup }
            let seconds = sets.compactMap(\.seconds).reduce(0, +), meters = sets.compactMap(\.meters).reduce(0, +)
            guard seconds > 0 || meters > 0 else { return nil }
            let timed = sets.filter { ($0.seconds ?? 0) > 0 && ($0.meters ?? 0) > 0 }
            return CardioEffort(sessionID: session.id, date: session.startedAt, seconds: seconds, meters: meters,
                                pacedSeconds: timed.compactMap(\.seconds).reduce(0, +), pacedMeters: timed.compactMap(\.meters).reduce(0, +))
        }
    }

    /// Light days by top-set weight, by the rule in `lightSessions(values:)`.
    static func lightSessions(_ tops: [TopSet], threshold: Double = 0.85) -> Set<UUID> {
        lightSessions(values: tops.map { ($0.sessionID, $0.date, $0.weight) }, threshold: threshold)
    }

    /// The last regular point minus the first. Light days are left out, so a deload never reads as a drop.
    /// Nil with fewer than two regular points.
    static func change(_ points: [ProgressPoint], light: Set<UUID> = []) -> Double? {
        let regular = points.filter { !light.contains($0.id) }.sorted { $0.date < $1.date }
        guard regular.count >= 2, let first = regular.first, let last = regular.last else { return nil }
        return last.value - first.value
    }

    /// The highest regular point, the latest of equals, so matching a best counts as being at it.
    static func bestPoint(_ points: [ProgressPoint], light: Set<UUID> = []) -> ProgressPoint? {
        points.filter { !light.contains($0.id) }.sorted { $0.date < $1.date }.reduce(nil) { best, point in
            guard let best else { return point }
            return point.value >= best.value - 0.001 ? point : best
        }
    }

    /// For each rep count up to the most reps logged, the heaviest weight lifted for at least that many reps.
    /// A count is left out when a higher one matches its weight: 190 × 8 already says 190 for 5. Drop and MYO
    /// mini-sets are done fatigued and left out, as they are from records. Of equal weights, the first.
    func repRecords(exerciseID: UUID, variantID: UUID? = nil, counts: [Int] = [1, 3, 5, 8, 10, 12]) -> [RepRecord] {
        let sets = sessions.filter { $0.skipped != true }.flatMap { session in
            session.exercises.filter { $0.exerciseID == exerciseID && (variantID == nil || $0.variantID == variantID) }.flatMap(\.sets)
                .filter { $0.plan.kind != .drop && $0.plan.kind != .myoMini }
                .compactMap { set -> (weight: Double, reps: Double, date: Date, sessionID: UUID)? in
                    set.lifted.map { ($0.weight, $0.reps, session.startedAt, session.id) }
                }
        }
        let records = counts.compactMap { count in
            sets.filter { $0.reps >= Double(count) }
                .max { sameWeight($0.weight, $1.weight) ? $0.date > $1.date : $0.weight < $1.weight }
                .map { RepRecord(reps: count, weight: $0.weight, date: $0.date, sessionID: $0.sessionID) }
        }
        return records.enumerated().filter { index, record in index + 1 == records.count || records[index + 1].weight < record.weight - 0.001 }.map(\.element)
    }

    /// Cardio time in seconds, or distance in meters, per week (or month), from completed sets of cardio
    /// exercises. Each period is drawn whole, so the first bar is never a partial week; a first month the first
    /// cardio came partway through has the share of it since that day, and the month in progress the share up to
    /// `until`, as the Muscles periods count their days. Empty periods are kept so gaps show.
    /// `exerciseID` limits the amounts to one exercise; the periods are the same for every exercise, so one
    /// exercise's bars stack on another's.
    func cardioBuckets(programID: UUID? = nil, since: Date, until: Date = .now, exerciseID: UUID? = nil, distance: Bool, monthly: Bool, calendar: Calendar = .current) -> [VolumeBucket] {
        let cardio = sessions(inProgram: programID).filter { $0.skipped != true }.map { session -> (date: Date, all: Double, amount: Double) in
            var all = 0.0, amount = 0.0
            for item in session.exercises where item.mode == .cardio {
                let logged = item.sets.filter { $0.completedAt != nil && $0.plan.kind != .warmup }.reduce(0.0) { $0 + ((distance ? $1.meters : $1.seconds) ?? 0) }
                all += logged
                if exerciseID == nil || item.exerciseID == exerciseID { amount += logged }
            }
            return (session.startedAt, all, amount)
        }.filter { $0.all > 0 }
        // No empty periods before the first cardio of any exercise, as muscle volume starts at the first workout
        // whichever muscle is shown.
        let first = max(since, cardio.map(\.date).min() ?? until)
        let origin = calendar.startOfDay(for: cardio.map(\.date).min() ?? until)
        return calendar.periods(from: first, until: until, monthly: monthly).map { period in
            let amount = cardio.filter { $0.date >= period.start && $0.date < period.end }.reduce(0) { $0 + $1.amount }
            let length = max(1, calendar.dateComponents([.day], from: period.start, to: period.end).day ?? 7)
            let days = max(7, calendar.dateComponents([.day], from: max(period.start, origin), to: min(period.end, until)).day ?? length)
            return VolumeBucket(start: period.start, volume: amount, share: min(1, Double(days) / Double(length)))
        }
    }

    /// The seven-day average at each weigh-in from `since`, so one heavy morning doesn't swing the trend.
    func bodyWeightTrend(since: Date = .distantPast) -> [BodyWeightTrend] {
        let entries = bodyWeights.sorted { $0.date < $1.date }
        var trend: [BodyWeightTrend] = [], start = 0, sum = 0.0
        for (index, entry) in entries.enumerated() {
            sum += entry.kilograms
            while start < index, entries[start].date <= entry.date.addingTimeInterval(-7 * 86_400) { sum -= entries[start].kilograms; start += 1 }
            if entry.date >= since { trend.append(BodyWeightTrend(date: entry.date, average: sum / Double(index - start + 1))) }
        }
        return trend
    }
}

/// A lift's goal: one value of one of its Progress measures. Top weight, estimated 1RM, and volume are in kilograms.
public struct LiftGoal: Codable, Equatable, Sendable {
    /// The measure's name as stored, so a goal on a measure from a newer build is kept as it is.
    public var measure: String
    public var value: Double
    public init(metric: Metric, value: Double) { measure = metric.rawValue; self.value = value }
    /// A value typed as shown: a load in `unit`.
    public init(metric: Metric, shown: Double, unit: WeightUnit) {
        self.init(metric: metric, value: metric.isLoad ? unit.kilograms(shown) : shown)
    }
    /// Nil for a measure this build does not know.
    public var metric: Metric? { Metric(rawValue: measure) }
    /// The value as shown: a load in `unit`.
    public func shown(in unit: WeightUnit) -> Double { metric?.isLoad == true ? unit.display(value) : value }
    public var isValid: Bool { !measure.isEmpty && measure.count <= 50 && value.isFinite && abs(value) <= 10_000_000 }
}

/// Where the best so far stands against a goal.
public enum GoalProgress: Equatable, Sendable {
    case reached
    /// What is left, in the goal's units; always above zero.
    case remaining(Double)
    /// Reached at the goal or past it: at or above it, or at or below it where lower is better. A difference no
    /// larger than a unit conversion's rounding counts as reached.
    public init(goal: Double, best: Double, lowerIsBetter: Bool) {
        let left = lowerIsBetter ? best - goal : goal - best
        self = left <= Swift.max(abs(goal), 1) * 1e-9 ? .reached : .remaining(left)
    }
}

public extension TrainingData {
    /// Gives a lift its one goal, in place of any it had; nil takes it away.
    mutating func setGoal(_ goal: LiftGoal?, exerciseID: UUID) throws {
        guard goal?.isValid ?? true else { throw TrainingError.invalid("The goal is out of range.") }
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        exercises[index].goal = goal
    }
}
