import Foundation

/// An exercise's heaviest completed working set in one session.
public struct TopSet: Equatable, Sendable {
    public var sessionID: UUID
    public var date: Date
    public var weight: Double
    public var reps: Int
}

/// The heaviest weight lifted for at least `reps` reps, and the workout it was lifted in.
public struct RepRecord: Equatable, Sendable {
    public var reps: Int
    public var weight: Double
    public var date: Date
    public var sessionID: UUID
}

/// One week's or month's training, starting at `start`, from workouts that were not skipped.
public struct TrainingBucket: Equatable, Sendable {
    public var start: Date
    public var workouts: Int
    /// Completed working sets of strength and bodyweight exercises.
    public var sets: Int
    /// Load × reps of completed working sets, as a workout's volume counts it.
    public var volume: Double
    /// Time trained, from workouts with a recorded end.
    public var seconds: Double
    /// The workouts in the period, oldest first.
    public var sessionIDs: [UUID] = []
}

public extension Session {
    /// Completed working sets of strength and bodyweight exercises, as Weeks counts them.
    var workingSetCount: Int {
        exercises.filter { $0.mode != .cardio }.reduce(0) { $0 + $1.sets.filter { $0.completedAt != nil && $0.plan.kind != .warmup }.count }
    }
    /// Time trained, when the workout has a recorded end.
    var trainedSeconds: Double? {
        guard let ended = endedAt, ended > startedAt else { return nil }
        return duration(at: ended)
    }
}

/// Training volume in one week or month, starting at `start`.
public struct VolumeBucket: Equatable, Sendable {
    public var start: Date
    public var volume: Double
}

/// Body weight smoothed over the seven days up to each weigh-in.
/// One session's cardio for an exercise: its completed, non-warm-up sets' time and distance added up.
public struct CardioEffort: Equatable, Sendable {
    public var sessionID: UUID
    public var date: Date
    public var seconds: Double
    public var meters: Double
    /// Seconds per kilometer, when both time and distance were logged.
    public var pace: Double? { seconds > 0 && meters > 0 ? seconds / meters * 1000 : nil }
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
            return CardioEffort(sessionID: session.id, date: session.startedAt, seconds: seconds, meters: meters)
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
                .compactMap { set -> (weight: Double, reps: Int, date: Date, sessionID: UUID)? in
                    set.lifted.map { ($0.weight, $0.reps, session.startedAt, session.id) }
                }
        }
        let records = counts.compactMap { count in
            sets.filter { $0.reps >= count }
                .max { sameWeight($0.weight, $1.weight) ? $0.date > $1.date : $0.weight < $1.weight }
                .map { RepRecord(reps: count, weight: $0.weight, date: $0.date, sessionID: $0.sessionID) }
        }
        return records.enumerated().filter { index, record in index + 1 == records.count || records[index + 1].weight < record.weight - 0.001 }.map(\.element)
    }

    /// Workouts, sets, volume, and time per week (or month). Each period counts its whole length, so the first
    /// bar is never a partial week; empty periods are kept so gaps show. Sets and volume leave out warm-ups.
    func trainingBuckets(programID: UUID? = nil, since: Date, until: Date = .now, monthly: Bool, calendar: Calendar = .current) -> [TrainingBucket] {
        let done = sessions(inProgram: programID).filter { $0.skipped != true }
        let first = since == .distantPast ? done.map(\.startedAt).min() ?? until : since
        let unit: Calendar.Component = monthly ? .month : .weekOfYear
        guard var start = calendar.dateInterval(of: unit, for: first)?.start else { return [] }
        var buckets: [TrainingBucket] = []
        while start < until, buckets.count < 520 {
            guard let end = calendar.date(byAdding: unit, value: 1, to: start) else { break }
            let inPeriod = done.filter { $0.startedAt >= start && $0.startedAt < end }.sorted { $0.startedAt < $1.startedAt }
            let sets = inPeriod.reduce(0) { $0 + $1.workingSetCount }
            let seconds = inPeriod.reduce(0.0) { $0 + ($1.trainedSeconds ?? 0) }
            buckets.append(TrainingBucket(start: start, workouts: inPeriod.count, sets: sets, volume: inPeriod.reduce(0) { $0 + $1.volume }, seconds: seconds,
                                          sessionIDs: inPeriod.map(\.id)))
            start = end
        }
        return buckets
    }

    /// Cardio time in seconds, or distance in meters, per week (or month), from completed sets of cardio
    /// exercises. Each period counts its whole length, so the first bar is never a partial week. Empty
    /// periods are kept so gaps show. `exerciseID` limits it to one exercise.
    func cardioBuckets(programID: UUID? = nil, since: Date, until: Date = .now, exerciseID: UUID? = nil, distance: Bool, monthly: Bool, calendar: Calendar = .current) -> [VolumeBucket] {
        let cardio = sessions(inProgram: programID).filter { $0.skipped != true }.map { session in
            (date: session.startedAt, amount: session.exercises.filter { $0.mode == .cardio && (exerciseID == nil || $0.exerciseID == exerciseID) }
                .flatMap(\.sets).filter { $0.completedAt != nil && $0.plan.kind != .warmup }
                .reduce(0.0) { $0 + ((distance ? $1.meters : $1.seconds) ?? 0) })
        }.filter { $0.amount > 0 }
        let first = since == .distantPast ? cardio.map(\.date).min() ?? until : since
        let unit: Calendar.Component = monthly ? .month : .weekOfYear
        guard var start = calendar.dateInterval(of: unit, for: first)?.start else { return [] }
        var buckets: [VolumeBucket] = []
        while start < until, buckets.count < 520 {
            guard let end = calendar.date(byAdding: unit, value: 1, to: start) else { break }
            let amount = cardio.filter { $0.date >= start && $0.date < end }.reduce(0) { $0 + $1.amount }
            buckets.append(VolumeBucket(start: start, volume: amount))
            start = end
        }
        return buckets
    }

    /// The seven-day average at each weigh-in from `since`, so one heavy morning doesn't swing the trend.
    func bodyWeightTrend(since: Date = .distantPast) -> [BodyWeightTrend] {
        let entries = bodyWeights.sorted { $0.date < $1.date }
        var trend: [BodyWeightTrend] = [], start = 0, sum = 0.0
        for (index, entry) in entries.enumerated() {
            sum += entry.kilograms
            while entries[start].date <= entry.date.addingTimeInterval(-7 * 86_400) { sum -= entries[start].kilograms; start += 1 }
            if entry.date >= since { trend.append(BodyWeightTrend(date: entry.date, average: sum / Double(index - start + 1))) }
        }
        return trend
    }
}
