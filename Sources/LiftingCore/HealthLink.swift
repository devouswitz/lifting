import Foundation

/// Active energy recorded during part of a workout, such as one of an Apple Watch's per-minute samples.
public struct HealthSegment: Equatable, Sendable {
    public var start: Date
    public var end: Date
    public var kcal: Double
    public init(start: Date, end: Date, kcal: Double) { self.start = start; self.end = end; self.kcal = kcal }
}

/// A workout in Apple Health, as Lifting reads it. Workouts from other apps and devices
/// (an Apple Watch, for example) are only ever read; Lifting can delete only the copies it saved itself.
public struct HealthWorkout: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date
    public var sourceName: String
    /// Saved by Lifting.
    public var isOwn: Bool
    /// For a workout Lifting saved, the session it copies.
    public var sessionID: UUID?
    public var activityName: String
    public var activeKcal: Double?
    public var averageHeartRate: Double?
    /// When the energy was burned, read only for a workout that spans more than one session.
    public var energySegments: [HealthSegment]?
    public init(id: UUID = UUID(), start: Date, end: Date, sourceName: String, isOwn: Bool = false, sessionID: UUID? = nil, activityName: String = "Workout", activeKcal: Double? = nil, averageHeartRate: Double? = nil, energySegments: [HealthSegment]? = nil) {
        self.id = id; self.start = start; self.end = end; self.sourceName = sourceName; self.isOwn = isOwn; self.sessionID = sessionID
        self.activityName = activityName; self.activeKcal = activeKcal; self.averageHeartRate = averageHeartRate; self.energySegments = energySegments
    }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    var hasData: Bool { activeKcal != nil || averageHeartRate != nil }
}

/// One Apple Health workout's share of a session, for example a watch strength workout and a run.
public struct HealthPart: Codable, Equatable, Sendable {
    public var workoutID: UUID
    public var activityName: String
    public var sourceName: String
    public var start: Date
    /// Time of the workout counted toward this session; less than the whole workout when it spans two sessions.
    public var duration: TimeInterval
    public var activeKcal: Double?
    public init(workoutID: UUID, activityName: String, sourceName: String, start: Date, duration: TimeInterval, activeKcal: Double?) {
        self.workoutID = workoutID; self.activityName = activityName; self.sourceName = sourceName; self.start = start; self.duration = duration; self.activeKcal = activeKcal
    }
    var isValid: Bool {
        activityName.count <= 100 && sourceName.count <= 200 && duration.isFinite && duration >= 0
            && start.isTrainingDate && start.addingTimeInterval(duration).isTrainingDate
            && (activeKcal.map { $0.isFinite && (0...100_000).contains($0) } ?? true)
    }
}

/// Calories and heart rate a session took from the Apple Health workouts recorded at the same time.
/// The values stay in Lifting's log even if Health later stops sharing them.
public struct HealthLink: Codable, Equatable, Sendable {
    public var workoutIDs: [UUID] = []
    public var sourceName: String = ""
    public var activeKcal: Double?
    public var averageHeartRate: Double?
    /// Each workout that contributed, in time order.
    public var parts: [HealthPart]?
    /// Workouts Lifting saved to Apple Health for this session, covering only time nothing else recorded.
    public var savedWorkoutIDs: [UUID]?
    /// The person removed the match, so Lifting does not link this session again.
    public var unlinked: Bool?
    public init(workoutIDs: [UUID] = [], sourceName: String = "", activeKcal: Double? = nil, averageHeartRate: Double? = nil, parts: [HealthPart]? = nil, savedWorkoutIDs: [UUID]? = nil, unlinked: Bool? = nil) {
        self.workoutIDs = workoutIDs; self.sourceName = sourceName; self.activeKcal = activeKcal; self.averageHeartRate = averageHeartRate
        self.parts = parts; self.savedWorkoutIDs = savedWorkoutIDs; self.unlinked = unlinked
    }
    public var hasData: Bool { activeKcal != nil || averageHeartRate != nil }
    var isValid: Bool {
        workoutIDs.count <= 50 && sourceName.count <= 200 && (parts ?? []).count <= 50 && (parts ?? []).allSatisfy(\.isValid)
            && (savedWorkoutIDs ?? []).count <= 50
            && (activeKcal.map { $0.isFinite && (0...100_000).contains($0) } ?? true)
            && (averageHeartRate.map { $0.isFinite && (20...300).contains($0) } ?? true)
    }
    mutating func clearValues() { workoutIDs = []; sourceName = ""; activeKcal = nil; averageHeartRate = nil; parts = nil }
}

/// Apple Health choices for this device. Health access is granted per device, so these do not sync.
public struct HealthSettings: Codable, Equatable, Sendable {
    public var read = false
    public var write = false
    /// Saving starts with sessions that end after this, so turning it on never copies old history.
    public var writeSince: Date?
    public init(read: Bool = false, write: Bool = false, writeSince: Date? = nil) { self.read = read; self.write = write; self.writeSince = writeSince }
}

/// The activity type of a workout Lifting saves.
public enum HealthActivity: String, Equatable, Sendable {
    case strength, running, walking, cycling, rowing, stairs, elliptical, swimming, mixedCardio
    /// The closest activity for a cardio exercise, from its name.
    public static func cardio(named name: String) -> HealthActivity {
        let text = name.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }
        if has("run", "sprint", "jog") { return .running }
        if has("walk", "hike") { return .walking }
        if has("bike", "cycl", "spin") { return .cycling }
        if has("row") { return .rowing }
        if has("stair", "step") { return .stairs }
        if has("ellip") { return .elliptical }
        if has("swim") { return .swimming }
        return .mixedCardio
    }
}

/// A workout Lifting should save: part or all of a session's time that no other source recorded.
public struct HealthSave: Equatable, Sendable {
    public var sessionID: UUID
    public var start: Date
    public var end: Date
    public var activity: HealthActivity
    /// The session's pauses within the workout, marked in it so Health leaves them out of its duration.
    public var pauses: [DateInterval]
    public init(sessionID: UUID, start: Date, end: Date, activity: HealthActivity, pauses: [DateInterval] = []) {
        self.sessionID = sessionID; self.start = start; self.end = end; self.activity = activity; self.pauses = pauses
    }
}

/// What to change in Apple Health after reconciling: only Lifting's own workouts are ever deleted.
public struct HealthPlan: Equatable, Sendable {
    public var deletions: [UUID] = []
    public var saves: [HealthSave] = []
    public init(deletions: [UUID] = [], saves: [HealthSave] = []) { self.deletions = deletions; self.saves = saves }
}

public enum HealthMatching {
    /// A watch workout often starts a few minutes before the first set and ends after Finish.
    public static let margin: TimeInterval = 10 * 60
    /// Watch workouts can take a few minutes to reach the phone, so Lifting waits before saving its own.
    public static let saveDelay: TimeInterval = 10 * 60
    /// How far back Lifting looks for workouts to match.
    public static let lookback: TimeInterval = 60 * 86_400
    /// Time left over beside another source's workout shorter than this is not saved on its own.
    public static let shortestFill: TimeInterval = 5 * 60
    /// Lifting's own workout may touch another source's by up to this much before it counts as a repeat.
    static let tolerance: TimeInterval = 60

    static func overlap(_ a: (Date, Date), _ b: (Date, Date)) -> TimeInterval {
        max(0, min(a.1, b.1).timeIntervalSince(max(a.0, b.0)))
    }
    /// A workout from another source belongs to a session when at least half of it falls within the session, give or take the margin.
    public static func belongs(_ workout: HealthWorkout, to session: Session) -> Bool {
        guard let end = session.endedAt, workout.duration > 0 else { return false }
        let window = (session.startedAt.addingTimeInterval(-margin), end.addingTimeInterval(margin))
        return overlap((workout.start, workout.end), window) >= 0.5 * workout.duration
    }

    /// The workouts whose calories count. When two sources recorded the same time, such as an Apple Watch and a
    /// strap's app, only one counts: the one with calories, then per-minute energy, then the longer one. Workouts
    /// that overlap by less than half of the shorter one, such as a lift and then a run, both count. Only workouts
    /// that count toward one of the sessions are compared, so a long walk that fits no session hides nothing.
    static func counted(_ workouts: [HealthWorkout], among sessions: [Session]) -> [HealthWorkout] {
        let ranked = workouts.filter { $0.hasData && !shares(of: [$0], among: sessions).isEmpty }.sorted { a, b in
            if (a.activeKcal != nil) != (b.activeKcal != nil) { return a.activeKcal != nil }
            let timed = !(a.energySegments ?? []).isEmpty, otherTimed = !(b.energySegments ?? []).isEmpty
            if timed != otherTimed { return timed }
            if a.duration != b.duration { return a.duration > b.duration }
            return a.id.uuidString < b.id.uuidString
        }
        var counted: [HealthWorkout] = []
        for workout in ranked where !counted.contains(where: { overlap((workout.start, workout.end), ($0.start, $0.end)) > 0.5 * min(workout.duration, $0.duration) }) {
            counted.append(workout)
        }
        return counted
    }

    /// The time a workout shares with the sessions' windows, counting time inside two windows once.
    static func covered(_ workout: HealthWorkout, by sessions: [Session]) -> TimeInterval {
        let windows = sessions.compactMap { session in session.endedAt.map { (max(workout.start, session.startedAt.addingTimeInterval(-margin)), min(workout.end, $0.addingTimeInterval(margin))) } }
            .filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        var total: TimeInterval = 0, cursor = workout.start
        for window in windows where window.1 > cursor {
            total += window.1.timeIntervalSince(max(cursor, window.0))
            cursor = window.1
        }
        return total
    }

    /// How much of each workout counts toward each session. A workout near one session counts toward it in full.
    /// A workout near several (one watch workout kept running across two sessions) is split by when its time and
    /// energy fall, so no calorie counts twice. The sessions it ran through count together: a watch workout
    /// left running from a long lift into a shorter run is split even though most of it belongs to the lift.
    static func shares(of workouts: [HealthWorkout], among sessions: [Session]) -> [UUID: [HealthPart]] {
        var result: [UUID: [HealthPart]] = [:]
        for workout in workouts where workout.hasData {
            let candidates = sessions.filter { session in
                belongs(workout, to: session) || session.endedAt.map { overlap((workout.start, workout.end), (session.startedAt, $0)) > 0 } == true
            }
            guard !candidates.isEmpty, covered(workout, by: candidates) >= 0.5 * workout.duration else { continue }
            if candidates.count == 1 {
                result[candidates[0].id, default: []].append(HealthPart(workoutID: workout.id, activityName: workout.activityName, sourceName: workout.sourceName, start: workout.start, duration: workout.duration, activeKcal: workout.activeKcal))
                continue
            }
            func nearest(_ moment: Date) -> UUID {
                candidates.min { a, b in distance(moment, a) < distance(moment, b) }!.id
            }
            var seconds: [UUID: TimeInterval] = [:], first: [UUID: Date] = [:], kcal: [UUID: Double] = [:]
            var cursor = workout.start
            while cursor < workout.end {
                let next = min(workout.end, cursor.addingTimeInterval(60))
                let owner = nearest(cursor.addingTimeInterval(next.timeIntervalSince(cursor) / 2))
                seconds[owner, default: 0] += next.timeIntervalSince(cursor)
                first[owner] = first[owner] ?? cursor
                cursor = next
            }
            if let total = workout.activeKcal {
                let segments = (workout.energySegments ?? []).filter { $0.kcal.isFinite && $0.kcal >= 0 && $0.end >= $0.start }
                let sum = segments.reduce(0) { $0 + $1.kcal }
                if sum > 0 {
                    for segment in segments {
                        let middle = segment.start.addingTimeInterval(segment.end.timeIntervalSince(segment.start) / 2)
                        kcal[nearest(middle), default: 0] += segment.kcal * total / sum
                    }
                } else {
                    for (id, time) in seconds { kcal[id] = total * time / workout.duration }
                }
            }
            for session in candidates {
                let time = seconds[session.id] ?? 0
                let energy = kcal[session.id]
                guard time > 0 || (energy ?? 0) > 0 else { continue }
                result[session.id, default: []].append(HealthPart(workoutID: workout.id, activityName: workout.activityName, sourceName: workout.sourceName, start: first[session.id] ?? workout.start, duration: time, activeKcal: workout.activeKcal == nil ? nil : energy ?? 0))
            }
        }
        return result
    }
    static func distance(_ moment: Date, _ session: Session) -> TimeInterval {
        let end = session.endedAt ?? session.startedAt
        return max(0, session.startedAt.timeIntervalSince(moment), moment.timeIntervalSince(end))
    }

    /// The parts of `interval` that none of `covered` overlaps. With nothing covering it, the whole interval;
    /// otherwise only pieces long enough to stand as a workout.
    static func uncovered(_ interval: (Date, Date), by covered: [(Date, Date)]) -> [(Date, Date)] {
        let clipped = covered.map { (max($0.0, interval.0), min($0.1, interval.1)) }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
        guard !clipped.isEmpty else { return interval.1 > interval.0 ? [interval] : [] }
        var gaps: [(Date, Date)] = [], cursor = interval.0
        for piece in clipped {
            if piece.0 > cursor { gaps.append((cursor, piece.0)) }
            cursor = max(cursor, piece.1)
        }
        if interval.1 > cursor { gaps.append((cursor, interval.1)) }
        return gaps.filter { $0.1.timeIntervalSince($0.0) >= shortestFill }
    }
}

public extension TrainingData {
    /// Sessions that Apple Health workouts can attach to: finished, not skipped, and recent.
    func healthEligible(_ session: Session, now: Date) -> Bool {
        session.endedAt != nil && session.skipped != true && session.startedAt >= now.addingTimeInterval(-HealthMatching.lookback)
    }

    /// The time span to read from Apple Health: the whole lookback, so that a copy Lifting saved is read even after its
    /// session was moved away from it, as far as before the lookback. Nil when no session can use Health and none lists
    /// a copy.
    func healthRange(now: Date) -> DateInterval? {
        guard sessions.contains(where: { healthEligible($0, now: now) || $0.health?.savedWorkoutIDs != nil }) else { return nil }
        return DateInterval(start: now.addingTimeInterval(-HealthMatching.lookback - HealthMatching.margin), end: now)
    }

    /// The copies Lifting saved, or queued for deletion, that a read of `healthRange` did not return, as when a busy
    /// history passes the read's limit. They are looked up by id and reconciled with the rest, so a copy is never
    /// judged by its absence.
    func healthCopiesToLookUp(among returned: [HealthWorkout], now: Date) -> [UUID] {
        let read = Set(returned.map(\.id))
        let saved = sessions.filter { healthEligible($0, now: now) }.flatMap { $0.health?.savedWorkoutIDs ?? [] }
        var seen = Set<UUID>()
        return (saved + (healthCopiesToDelete ?? [])).filter { !read.contains($0) && seen.insert($0).inserted }
    }

    /// The windows around recent sessions where Apple Health workouts can match.
    func healthWindows(now: Date) -> [DateInterval] {
        sessions.filter { healthEligible($0, now: now) }.compactMap { session in
            session.endedAt.map { DateInterval(start: session.startedAt.addingTimeInterval(-HealthMatching.margin), end: $0.addingTimeInterval(HealthMatching.margin)) }
        }
    }

    /// Updates sessions from the Apple Health workouts in `healthRange` and returns what Lifting should
    /// change there. Workouts from other sources are never changed. Lifting's own workouts cover only time no
    /// other source recorded; one that overlaps another source's workout is removed and, when saving is on,
    /// replaced with the time still uncovered.
    mutating func reconcileHealth(_ workouts: [HealthWorkout], now: Date = Date(), saveDelay: TimeInterval = HealthMatching.saveDelay) -> HealthPlan {
        var plan = HealthPlan()
        let others = workouts.filter { !$0.isOwn }
        let own = workouts.filter(\.isOwn)
        let health = settings.health ?? HealthSettings()
        let eligible = sessions.filter { healthEligible($0, now: now) }
        let shares = HealthMatching.shares(of: HealthMatching.counted(others, among: eligible), among: eligible)
        func repeats(_ copy: HealthWorkout) -> Bool {
            others.contains { HealthMatching.overlap((copy.start, copy.end), ($0.start, $0.end)) > HealthMatching.tolerance }
        }
        // A copy outside its session's time, after the session was moved or shortened, or for a session left
        // with no sets, no longer belongs in Health.
        func fits(_ copy: HealthWorkout, _ session: Session) -> Bool {
            guard let end = session.endedAt, session.completedSets > 0 else { return false }
            return copy.start >= session.startedAt.addingTimeInterval(-HealthMatching.tolerance) && copy.end <= end.addingTimeInterval(HealthMatching.tolerance)
        }
        var handled = Set<UUID>()
        for index in sessions.indices where healthEligible(sessions[index], now: now) {
            let session = sessions[index]
            guard let end = session.endedAt else { continue }
            var link = session.health ?? HealthLink()
            let parts = (shares[session.id] ?? []).sorted { $0.start < $1.start }
            // Workouts this session linked that now belong elsewhere, or were deleted in Health, no longer count here.
            // Values are kept only when Health shows no other source's workouts at all, for example after access is
            // turned off. Values imported from a logged-set CSV or restored from a backup name no workout and stay until
            // a match replaces them.
            let lost = others.isEmpty && !link.workoutIDs.isEmpty
            if parts.isEmpty, !lost, !link.workoutIDs.isEmpty { link.clearValues() }
            if link.unlinked != true, !parts.isEmpty {
                link.workoutIDs = parts.map(\.workoutID)
                link.sourceName = parts.max { $0.duration < $1.duration }?.sourceName ?? ""
                let calories = parts.compactMap(\.activeKcal)
                link.activeKcal = calories.isEmpty ? nil : calories.reduce(0, +)
                let rates = Dictionary(others.compactMap { workout in workout.averageHeartRate.map { (workout.id, $0) } }, uniquingKeysWith: { first, _ in first })
                let rated = parts.filter { rates[$0.workoutID] != nil && $0.duration > 0 }
                let time = rated.reduce(0) { $0 + $1.duration }
                link.averageHeartRate = time > 0 ? rated.reduce(0) { $0 + rates[$1.workoutID]! * $1.duration } / time : nil
                link.parts = parts
            }
            if link.unlinked == true { link.clearValues() }
            // Lifting's own workouts for this session. A copy saved here that neither the read nor a lookup by its id
            // returned is gone from Health, so it is forgotten.
            let copies = own.filter { $0.sessionID == session.id }
            handled.formUnion(copies.map(\.id))
            let canSave = health.write && session.completedSets > 0 && !lost
                && (health.writeSince.map { end >= $0 } ?? false) && end <= now.addingTimeInterval(-saveDelay)
            var kept: [UUID] = []
            if canSave {
                // Pauses inside the time are marked in the saved workout rather than splitting it; time paused at
                // either end is left out. What is left beside another source's workout is saved only if it is still
                // long enough to stand as a workout.
                let pauses = session.pauses ?? []
                let recorded = others.contains { HealthMatching.overlap(($0.start, $0.end), (session.startedAt, end)) > 0 }
                let gaps = HealthMatching.uncovered((session.startedAt, end), by: others.map { ($0.start, $0.end) }).compactMap { gap -> (Date, Date)? in
                    var (start, finish) = gap
                    for pause in pauses where pause.start <= start && pause.end > start { start = pause.end }
                    for pause in pauses.reversed() where pause.start < finish && pause.end >= finish { finish = pause.start }
                    let length = finish.timeIntervalSince(start)
                    return length > 0 && (!recorded || length >= HealthMatching.shortestFill) ? (start, finish) : nil
                }
                func matches(_ copy: HealthWorkout, _ gap: (Date, Date)) -> Bool {
                    abs(gap.0.timeIntervalSince(copy.start)) <= HealthMatching.tolerance && abs(gap.1.timeIntervalSince(copy.end)) <= HealthMatching.tolerance
                }
                for gap in gaps {
                    // Two devices that both save can each leave a copy of the same time. Both keep the same one.
                    if let copy = copies.filter({ matches($0, gap) }).min(by: { $0.id.uuidString < $1.id.uuidString }) { kept.append(copy.id); continue }
                    let inside = pauses.filter { $0.start > gap.0 && $0.end < gap.1 && $0.duration > 0 }
                    plan.saves.append(HealthSave(sessionID: session.id, start: gap.0, end: gap.1, activity: activity(for: session, from: gap.0, to: gap.1), pauses: inside))
                }
                // An extra copy of kept time is deleted only by the device that saved it. Once another copy is kept,
                // this device no longer lists it, so it is queued until Health has deleted it.
                let saved = link.savedWorkoutIDs ?? []
                for copy in copies where !kept.contains(copy.id) {
                    let extra = gaps.contains { matches(copy, $0) }
                    guard !extra || saved.contains(copy.id) else { continue }
                    plan.deletions.append(copy.id)
                    if extra { queueHealthCopiesForDeletion([copy.id]) }
                }
            } else {
                for copy in copies { if repeats(copy) || !fits(copy, session) { plan.deletions.append(copy.id) } else { kept.append(copy.id) } }
            }
            link.savedWorkoutIDs = kept.isEmpty ? nil : kept
            sessions[index].health = link == HealthLink() ? nil : link
        }
        // Copies whose session is gone or too old to save again are removed only where they repeat another recording,
        // where their session was moved away from them, or where this device saved them for a session another device
        // deleted. A copy for a session this device never had may be another device's, for a workout that has not
        // synced here yet, so it stays.
        for copy in own where !handled.contains(copy.id) {
            let index = sessions.firstIndex { $0.id == copy.sessionID }
            guard repeats(copy) || index.map({ !fits(copy, sessions[$0]) }) == true else { continue }
            plan.deletions.append(copy.id)
            if let index, var link = sessions[index].health {
                link.savedWorkoutIDs = link.savedWorkoutIDs?.filter { $0 != copy.id }
                if link.savedWorkoutIDs?.isEmpty == true { link.savedWorkoutIDs = nil }
                sessions[index].health = link == HealthLink() ? nil : link
            }
        }
        // A copy a session keeps is not deleted, even if an earlier pass queued it. The rest stay queued until a deletion
        // succeeds, so a failed one is tried again.
        let kept = Set(sessions.flatMap { $0.health?.savedWorkoutIDs ?? [] })
        healthCopiesToDelete?.removeAll { kept.contains($0) }
        if healthCopiesToDelete?.isEmpty == true { healthCopiesToDelete = nil }
        for id in healthCopiesToDelete ?? [] where !plan.deletions.contains(id) { plan.deletions.append(id) }
        return plan
    }

    /// Queues copies Lifting saved for deletion. Each stays queued until a deletion in Apple Health succeeds, which it
    /// also does for a copy Health no longer has.
    private mutating func queueHealthCopiesForDeletion(_ ids: [UUID]) {
        let queued = healthCopiesToDelete ?? []
        let added = ids.filter { !queued.contains($0) }
        if !added.isEmpty { healthCopiesToDelete = queued + added }
    }

    /// Forgets queued copies once Apple Health has deleted them.
    mutating func forgetDeletedHealthCopies(_ ids: [UUID]) {
        healthCopiesToDelete?.removeAll { ids.contains($0) }
        if healthCopiesToDelete?.isEmpty == true { healthCopiesToDelete = nil }
    }

    /// Deletes a workout from history and queues the copies Lifting saved to Apple Health for it.
    mutating func deleteSession(_ id: UUID) {
        let copies = sessions.first { $0.id == id }?.health?.savedWorkoutIDs ?? []
        sessions.removeAll { $0.id == id }
        if !copies.isEmpty { healthCopiesToDelete = (healthCopiesToDelete ?? []) + copies }
    }

    /// The activity for time Lifting saves: the cardio exercise done then, or strength training.
    func activity(for session: Session, from start: Date, to end: Date) -> HealthActivity {
        let done = session.exercises.filter { $0.sets.contains { $0.completedAt != nil } }
        let during = done.filter { item in item.sets.contains { set in set.completedAt.map { $0 >= start.addingTimeInterval(-HealthMatching.tolerance) && $0 <= end.addingTimeInterval(HealthMatching.tolerance) } ?? false } }
        let pool = during.isEmpty ? done : during
        guard !pool.isEmpty, pool.allSatisfy({ $0.mode == .cardio }) else { return .strength }
        let main = pool.max { a, b in a.sets.filter { $0.completedAt != nil }.count < b.sets.filter { $0.completedAt != nil }.count }!
        return HealthActivity.cardio(named: main.name)
    }

    /// Notes a workout Lifting saved to Apple Health for a session. If the session was deleted while the workout
    /// was being saved, the workout is queued for deletion instead.
    mutating func recordSavedHealthWorkout(_ workoutID: UUID, for sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { healthCopiesToDelete = (healthCopiesToDelete ?? []) + [workoutID]; return }
        var link = sessions[index].health ?? HealthLink()
        link.savedWorkoutIDs = (link.savedWorkoutIDs ?? []) + [workoutID]
        sessions[index].health = link
    }

    /// Removes a session's Apple Health match and stops future matching for it.
    mutating func unlinkHealth(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }) else { return }
        sessions[index].health = HealthLink(savedWorkoutIDs: sessions[index].health?.savedWorkoutIDs, unlinked: true)
    }

    /// Lets a session match Apple Health workouts again after it was unlinked.
    mutating func relinkHealth(_ sessionID: UUID) {
        guard let index = sessions.firstIndex(where: { $0.id == sessionID }), var link = sessions[index].health else { return }
        link.unlinked = nil
        sessions[index].health = link == HealthLink() ? nil : link
    }

    /// Values in a restored backup name workouts that may not be in this device's Apple Health. They are kept as
    /// values from a logged-set CSV are, until a workout here matches the session and replaces them.
    mutating func keepRestoredHealthValues() {
        for index in sessions.indices {
            guard var link = sessions[index].health, !link.workoutIDs.isEmpty else { continue }
            link.workoutIDs = []
            sessions[index].health = link == HealthLink() ? nil : link
        }
    }

    /// The library without values read from Apple Health. Copies written to a shared folder, which may be
    /// iCloud Drive, leave health data out; each device reads it from Apple Health itself.
    var withoutHealthData: TrainingData {
        var copy = self
        for index in copy.sessions.indices { copy.sessions[index].health = nil }
        copy.healthCopiesToDelete = nil
        return copy
    }
}
