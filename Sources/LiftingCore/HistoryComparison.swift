import Foundation

public enum ComparisonPeriod: String, CaseIterable, Identifiable {
    case week, month, quarter, year
    public var id: String { rawValue }
    public var title: String {
        switch self { case .week: return "Past Week"; case .month: return "Month"; case .quarter: return "3 Months"; case .year: return "Year" }
    }

    /// Partial periods compare the same number of calendar days. Completed periods keep their natural boundaries.
    public func ranges(month: Date, now: Date, calendar: Calendar) -> (current: DateInterval, previous: DateInterval) {
        let shown = calendar.dateInterval(of: .month, for: month) ?? DateInterval(start: month, duration: 0)
        func offset(_ component: Calendar.Component, _ count: Int, _ date: Date) -> Date {
            calendar.date(byAdding: component, value: count, to: date) ?? date
        }
        let tomorrow = offset(.day, 1, calendar.startOfDay(for: now))
        if shown.start >= tomorrow {
            let empty = DateInterval(start: shown.start, duration: 0)
            return (empty, empty)
        }
        let end = min(shown.end, tomorrow)
        if self == .week {
            let start = offset(.day, -7, end)
            return (DateInterval(start: start, end: end), DateInterval(start: offset(.day, -7, start), end: start))
        }
        let months = self == .month ? 1 : self == .quarter ? 3 : 12
        let start = offset(.month, 1 - months, shown.start)
        let previousStart = offset(.month, -months, start)
        // A period is unfinished while today is in it, its last day included.
        if end < shown.end || now < shown.end {
            let elapsed = calendar.dateComponents([.day], from: start, to: end).day ?? 0
            let previousEnd = min(offset(.day, elapsed, previousStart), start)
            return (DateInterval(start: start, end: end),
                    DateInterval(start: offset(.day, -elapsed, previousEnd), end: previousEnd))
        }
        return (DateInterval(start: start, end: end), DateInterval(start: previousStart, end: start))
    }
}

public struct HistoryPeriodStats {
    public let workouts: Int
    public let restDays: Int?
    /// Each workout's set total (`Session.countedSets`) added up.
    public let sets: Double
    public let reps: Double
    public let duration: Double
    public let volume: Double
    public var averageDuration: Double { workouts > 0 ? duration / Double(workouts) : 0 }
    public var averageVolume: Double { workouts > 0 ? volume / Double(workouts) : 0 }

    /// The stats of a period and of the one before it. Rest days count over the same days of each: the current
    /// period's days that have passed, and as many from the start of the previous.
    public static func compared(_ ranges: (current: DateInterval, previous: DateInterval), sessions: [Session], calendar: Calendar,
                                now: Date = Date(), counting: SetCounting = SetCounting()) -> (current: Self, previous: Self) {
        let current = ranges.current
        let unpassed = calendar.dateComponents([.day], from: passedEnd(of: current, now: now, calendar: calendar), to: current.end).day ?? 0
        let previousEnd = calendar.date(byAdding: .day, value: -unpassed, to: ranges.previous.end) ?? ranges.previous.end
        return (Self(interval: current, sessions: sessions, calendar: calendar, now: now, counting: counting),
                Self(interval: ranges.previous, sessions: sessions, calendar: calendar, now: now, restDaysEnd: previousEnd, counting: counting))
    }

    /// The end of the days of `interval` that have passed, so today is neither a rest day nor a trained one until it
    /// is over.
    static func passedEnd(of interval: DateInterval, now: Date, calendar: Calendar) -> Date { min(interval.end, calendar.startOfDay(for: now)) }

    /// Rest days count up to `restDaysEnd`, by default the end of the days that have passed.
    public init(interval: DateInterval, sessions: [Session], calendar: Calendar, now: Date = Date(), restDaysEnd: Date? = nil, counting: SetCounting = SetCounting()) {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let end = min(interval.end, tomorrow)
        let recorded = sessions.filter { $0.endedAt != nil && $0.startedAt >= interval.start && $0.startedAt < end }
        let workouts = recorded.filter { $0.skipped != true }
        let completed = workouts.flatMap(\.exercises).flatMap(\.sets).filter { $0.completedAt != nil }
        self.workouts = workouts.count
        // An empty period is unknown, not evidence that every day was a rest day, and so are the days before the
        // first recorded workout.
        if recorded.isEmpty {
            restDays = nil
        } else {
            let passed = min(interval.end, restDaysEnd ?? Self.passedEnd(of: interval, now: now, calendar: calendar))
            let firstDay = sessions.lazy.filter { $0.endedAt != nil }.map(\.startedAt).min().map { calendar.startOfDay(for: $0) }
            let days = max(0, calendar.dateComponents([.day], from: max(interval.start, firstDay ?? interval.start), to: passed).day ?? 0)
            let trained = Set(workouts.map { calendar.startOfDay(for: $0.startedAt) }).filter { $0 < passed }
            restDays = max(0, days - trained.count)
        }
        sets = workouts.reduce(0) { $0 + $1.countedSets(counting) }
        reps = completed.reduce(0) { $0 + ($1.repCount ?? 0) }
        duration = workouts.reduce(0) { $0 + $1.duration() }
        volume = workouts.reduce(0) { $0 + $1.volume(counting) }
    }
}

/// Editing a finished workout from History.
public extension Session {
    /// Takes an exercise out of the workout, live or from History, and returns it with its place so it can be put
    /// back. The exercise planned in its place is listed as left out once no card of the place is left.
    @discardableResult mutating func removeExercise(_ exerciseID: UUID) -> (item: SessionExercise, index: Int)? {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return nil }
        let item = exercises.remove(at: index)
        if let planned = leftOut(item) { removedExercises = (removedExercises ?? []) + [planned] }
        // The card its place ended as passes that on to the card the place reads as without it, so later set times
        // do not decide it.
        if item.lastSwappedTo == true, let left = exercises.firstIndex(where: { $0.place == item.place }), placeParts(of: left).count > 1 {
            exercises[currentCard(inPlaceOf: left)].lastSwappedTo = true
        }
        return (item, index)
    }

    /// Puts back an exercise taken out with `removeExercise`, and with it the planned exercise it listed as left out.
    mutating func restoreExercise(_ item: SessionExercise, at index: Int) {
        guard !exercises.contains(where: { $0.id == item.id }) else { return }
        if let planned = leftOut(item), let listed = removedExercises?.lastIndex(of: planned) {
            removedExercises!.remove(at: listed)
            if removedExercises!.isEmpty { removedExercises = nil }
        }
        // Put back as the card its place ended as, it takes that back from the card it passed it to.
        if item.lastSwappedTo == true { for e in exercises.indices where exercises[e].place == item.place { exercises[e].lastSwappedTo = nil } }
        exercises.insert(item, at: min(index, exercises.count))
    }

    /// The planned exercise `item`, a card out of the workout, leaves out: the one planned in its slot, while no other
    /// card of its place (`SessionExercise.place`) is in the workout. Nil for an exercise added on the day.
    private func leftOut(_ item: SessionExercise) -> String? {
        guard item.slotID != nil, !exercises.contains(where: { $0.place == item.place }) else { return nil }
        return item.substitutedFrom ?? item.name
    }

    /// Deletes sets from an exercise. An exercise left with no sets is taken out of the workout.
    mutating func removeSets(_ setIDs: Set<UUID>, from exerciseID: UUID) {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
        exercises[index].sets.removeAll { setIDs.contains($0.id) }
        if exercises[index].sets.isEmpty { removeExercise(exerciseID) }
    }

    /// Sets how long a finished workout took by moving its end. Pauses that began before the new end still count
    /// as paused, so the time shown is the time trained; later pauses are dropped.
    mutating func changeDuration(to seconds: TimeInterval) {
        var end = startedAt.addingTimeInterval(max(0, seconds))
        var kept: [DateInterval] = []
        for pause in (pauses ?? []).sorted(by: { $0.start < $1.start }) where pause.start < end {
            kept.append(pause)
            end = end.addingTimeInterval(pause.duration)
        }
        pauses = kept.isEmpty ? nil : kept
        endedAt = end
    }
    /// The most `changeDuration` may set: a duration that ends the workout by now. A workout saved to end later
    /// keeps its own duration as the most, so it can be shortened but not run on.
    func longestDuration(endingBy now: Date = Date()) -> TimeInterval {
        duration(at: now) + max(0, now.timeIntervalSince(endedAt ?? startedAt))
    }

    /// Adds a set that was done but not logged: a completed copy of the last completed working set, placed
    /// after it and timed at the end of the workout. A skipped set is never the copy, since it would read as
    /// done with nothing in it. With nothing completed to copy, the set is added unchecked, as a saved workout
    /// keeps a set not done (skipped), after the last working set, with that set's plan and its target.
    /// Returns the new set's ID.
    @discardableResult mutating func addSet(to exerciseID: UUID) -> UUID? {
        guard let index = exercises.firstIndex(where: { $0.id == exerciseID }) else { return nil }
        let sets = exercises[index].sets
        func last(_ test: (LoggedSet) -> Bool) -> Int? { sets.lastIndex(where: test) }
        if let source = last({ $0.completedAt != nil && $0.plan.kind == .working }) ?? last({ $0.completedAt != nil && $0.plan.kind != .warmup }) {
            var set = sets[source]
            set.id = UUID(); set.plan.id = UUID(); set.sourceFields = nil
            set.completedAt = endedAt ?? startedAt; set.skipped = nil
            exercises[index].sets.insert(set, at: source + 1)
            return set.id
        }
        guard let source = last({ $0.plan.kind == .working }) ?? last({ $0.plan.kind != .warmup }) ?? sets.indices.last else { return nil }
        var set = sets[source]
        set.id = UUID(); set.plan.id = UUID(); set.sourceFields = nil
        set.completedAt = nil; set.skipped = true; set.rpe = nil; set.repSource = nil
        set.reps = set.plan.initialReps; set.seconds = set.plan.seconds; set.meters = set.plan.meters
        exercises[index].sets.insert(set, at: source + 1)
        return set.id
    }
}
