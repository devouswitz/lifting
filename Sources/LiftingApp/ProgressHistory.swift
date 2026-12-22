import SwiftUI
import LiftingCore

/// History as Progress reads it: the logged exercises and their tracks under one program filter.
/// Built once per change to history and reused. An active workout changes none of what it is made from,
/// so logging a set with Progress on screen recomputes nothing.
@MainActor final class ProgressHistory {
    private struct Descriptor {
        let id: UUID
        let exercise: Exercise
        let label: String
    }
    let data: TrainingData
    /// How the library's sets count (`SetCounting`).
    let counting: SetCounting
    let exercises: [Exercise]
    /// Each exercise's plans logged as its type now, in track order: by plan name, then id.
    private let descriptors: [UUID: [Descriptor]]
    /// Each plan's name in a picker, numbered when an exercise has two plans of one name (`trackLabel`).
    private let trackLabels: [UUID: String]
    /// Each exercise's own sessions, so its charts and records never scan the rest of history.
    private let scoped: [UUID: TrainingData]
    /// Each plan's own sessions, so an exercise with many plans charts each without scanning the others.
    private let scopedPlans: [UUID: TrainingData]
    // Results are kept, so an unchanged screen is handed the same values and redraws nothing.
    private var trackCache: [TrackKey: [ProgressTrack]] = [:]
    private var seriesCache: [SeriesKey: LiftSeries] = [:]
    private var measureCache: [UUID: [Metric]] = [:]
    private var liftSessionCache: [UUID: [LiftSession]] = [:]
    private var measuredSessionCache: [UUID: [LiftSession]] = [:]
    private var recentCache: [Exercise]?
    private var lightCache: [LightKey: Set<UUID>] = [:]
    private var liftRecordCache: [UUID: [LiftRecord]] = [:]
    private var liftBestsCache: [UUID: LiftBests] = [:]
    private var creditCache: [MuscleCredit]?
    private var effortCache: [UUID: [CardioEffort]] = [:]
    private var cardioCache: [CardioKey: [VolumeBucket]] = [:]
    private var musclePeriodCache: [MusclePeriodKey: [MusclePeriod]] = [:]
    private struct TrackKey: Hashable {
        var exerciseID: UUID?, variantID: UUID?
        /// The compared lifts, as "slot id" pairs.
        var lifts: [String] = []
        let metric: Metric, range: ProgressRange
    }
    private struct SeriesKey: Hashable { let exerciseID: UUID, variantID: UUID?, metric: Metric }
    private struct LightKey: Hashable { let exerciseID: UUID, variantID: UUID?, estimates: Bool }
    private struct CardioKey: Hashable { let since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool }
    private struct MusclePeriodKey: Hashable { let since: Date, monthly: Bool, calendar: Calendar }

    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], variants: [Variant], programs: [TrainingProgram], unit: WeightUnit, distance: DistanceUnit
        /// How drop and MYO mini-sets count toward muscles, and how each set counts.
        let clusterSets: ClusterCount?, counting: SetCounting
        /// The body weight ratio divides by weigh-ins, including ones logged after every workout.
        let bodyWeights: [BodyWeightEntry]
        let gyms: [Gym], sharesFreeWeights: Bool
        /// Ranges run back from today, so a new day starts fresh.
        let day: Date
    }
    private struct Scope: Hashable {
        let programID: UUID?, includeHidden: Bool
    }
    private static var cache: (source: Source, histories: [Scope: ProgressHistory], programs: [RecordedProgram]?)?

    /// Starts the cache over once anything Progress reads has changed.
    private static func refreshCache(for data: TrainingData) {
        let source = Source(sessions: data.sessions, exercises: data.exercises, variants: data.variants, programs: data.programs, unit: data.settings.unit,
                            distance: DistanceDisplay.unit, clusterSets: data.settings.clusterSets, counting: data.counting, bodyWeights: data.bodyWeights,
                            gyms: data.gyms, sharesFreeWeights: data.settings.sharesFreeWeightsBetweenGyms, day: Calendar.current.startOfDay(for: .now))
        if cache?.source != source { cache = (source, [:], nil) }
    }

    /// The programs with workouts in history (`TrainingData.recordedPrograms`). Listing them sorts every workout, so
    /// it is done once per change to history, not each time the program filter is read.
    static func recordedPrograms(_ data: TrainingData) -> [RecordedProgram] {
        refreshCache(for: data)
        if let programs = cache?.programs { return programs }
        let programs = data.recordedPrograms
        cache?.programs = programs
        return programs
    }

    /// The Exercises view leaves out exercises hidden from Progress; an exercise's own screen, Muscles, and Cardio
    /// include them.
    static func current(_ data: TrainingData, programID: UUID? = nil, includeHidden: Bool = true) -> ProgressHistory {
        refreshCache(for: data)
        let scope = Scope(programID: programID, includeHidden: includeHidden)
        if let history = cache?.histories[scope] { return history }
        let history = ProgressHistory(data: data, programID: programID, includeHidden: includeHidden)
        cache?.histories[scope] = history
        return history
    }

    private init(data: TrainingData, programID: UUID?, includeHidden: Bool) {
        var data = data
        if !includeHidden {
            let hidden = Set(data.exercises.filter { $0.hiddenFromProgress == true }.map(\.id))
            if !hidden.isEmpty { data.sessions = data.sessions.map { session in var copy = session; copy.exercises.removeAll { hidden.contains($0.exerciseID) }; return copy } }
        }
        data.sessions = data.sessions(inProgram: programID)
        self.data = data
        counting = data.counting
        let measuredModes = Dictionary(data.exercises.map { ($0.id, data.measuredMode(of: $0.id)) }, uniquingKeysWith: { first, _ in first })
        var loggedIDs: Set<UUID> = []
        // Each plan's latest exercise logged as its lift's type now. A plan's measures read only those sets, so a plan
        // logged only as an earlier type has no chart and is left out.
        var measuredPlans: [UUID: SessionExercise] = [:]
        var sessions: [UUID: [Session]] = [:], planSessions: [UUID: [Session]] = [:]
        for session in data.sessions {
            for id in Set(session.exercises.map(\.exerciseID)) { sessions[id, default: []].append(session) }
            for id in Set(session.exercises.map(\.variantID)) { planSessions[id, default: []].append(session) }
            for item in session.exercises where item.hasLoggedWork(counting) {
                loggedIDs.insert(item.exerciseID)
                if item.logs(item.exerciseID, as: measuredModes[item.exerciseID] ?? nil) { measuredPlans[item.variantID] = item }
            }
        }
        scoped = sessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        scopedPlans = planSessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        exercises = data.exercises.filter { loggedIDs.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let logged = measuredPlans.values.compactMap { item -> Descriptor? in
            guard let exercise = data.exercise(item.exerciseID) else { return nil }
            return Descriptor(id: item.variantID, exercise: exercise, label: data.variant(item.variantID)?.label ?? item.label)
        }
        descriptors = Dictionary(grouping: logged, by: \.exercise.id).mapValues { plans in
            plans.sorted { $0.label != $1.label ? $0.label.localizedStandardCompare($1.label) == .orderedAscending : $0.id.uuidString < $1.id.uuidString }
        }
        var labels: [UUID: String] = [:]
        for plans in descriptors.values {
            for namesakes in Dictionary(grouping: plans, by: \.label).values {
                for (index, descriptor) in namesakes.enumerated() {
                    labels[descriptor.id] = namesakes.count > 1 ? "\(descriptor.label) (\(index + 1))" : descriptor.label
                }
            }
        }
        trackLabels = labels
    }

    /// Logged strength and bodyweight exercises, A to Z.
    var lifts: [Exercise] { exercises.filter { $0.mode != .cardio } }

    /// Logged strength and bodyweight exercises, the most recently trained first. Lifts from one workout keep its
    /// order, so the first of them is the day's main lift rather than its last accessory.
    var recentLifts: [Exercise] {
        if let recentCache { return recentCache }
        let order = Dictionary(uniqueKeysWithValues: lifts.map { lift -> (UUID, (date: Date, position: Int)) in
            guard let latest = latestSession(lift.id) else { return (lift.id, (.distantPast, 0)) }
            let position = data(for: lift.id).sessions.first { $0.id == latest.id }?.exercises.firstIndex { $0.exerciseID == lift.id } ?? 0
            return (lift.id, (latest.date, position))
        })
        let recent = lifts.sorted { a, b in
            guard let left = order[a.id], let right = order[b.id] else { return false }
            return left.date != right.date ? left.date > right.date : left.position < right.position
        }
        recentCache = recent
        return recent
    }

    /// A lift's workouts in scope, oldest first, whatever type each was logged as (`TrainingData.liftSessions`), so
    /// the lift list and Last trained keep the workouts from before a type change.
    func liftSessions(_ exerciseID: UUID) -> [LiftSession] {
        if let cached = liftSessionCache[exerciseID] { return cached }
        let sessions = data(for: exerciseID).liftSessions(exerciseID: exerciseID)
        liftSessionCache[exerciseID] = sessions
        return sessions
    }

    /// A lift's latest workout in scope.
    func latestSession(_ exerciseID: UUID) -> LiftSession? { liftSessions(exerciseID).last }

    /// A lift's workouts in scope as its measures read them: only the sets logged as its type now
    /// (`TrainingData.measuredMode`).
    func measuredSessions(_ exerciseID: UUID) -> [LiftSession] {
        if let cached = measuredSessionCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        let sessions = own.liftSessions(exerciseID: exerciseID, mode: own.measuredMode(of: exerciseID))
        measuredSessionCache[exerciseID] = sessions
        return sessions
    }

    /// The library with only the sessions that include an exercise, or one plan of it.
    func data(for exerciseID: UUID, variantID: UUID? = nil) -> TrainingData {
        if let variantID, let found = scopedPlans[variantID] { return found }
        if variantID == nil, let found = scoped[exerciseID] { return found }
        var empty = data; empty.sessions = []
        return empty
    }

    static func metrics(for mode: ExerciseMode) -> [Metric] {
        mode == .cardio ? [.duration, .distance, .pace, .rpe] : [.weight, .volume, .estimatedMax, .reps, .duration, .distance, .rpe]
    }

    func trackLabel(_ id: UUID, fallback: String) -> String { trackLabels[id] ?? fallback }

    /// What an exercise's plan picker offers, in track order, whatever is charted; empty when there is no picker.
    func pickerPlans(exerciseID: UUID) -> [ProgressPlan] {
        pickable(exerciseID).map { ProgressPlan(id: $0.id, label: trackLabel($0.id, fallback: $0.label)) }
    }

    /// The plan an exercise's screen charts: the one picked while the picker offers it, otherwise nil for all.
    func shownPlan(_ picked: UUID?, exerciseID: UUID) -> UUID? {
        pickable(exerciseID).contains { $0.id == picked } ? picked : nil
    }

    /// An exercise's plans when it has more than one. One plan is the whole exercise here, so it gets no picker
    /// and is never a filter: a filter would also narrow the bests drawn from every program.
    private func pickable(_ exerciseID: UUID) -> [Descriptor] {
        let plans = descriptors[exerciseID, default: []]
        return plans.count > 1 ? plans : []
    }

    /// An exercise's tracks with values in a measure: one per plan, or the given plan's alone.
    func tracks(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, range: ProgressRange = .all) -> [ProgressTrack] {
        let key = TrackKey(exerciseID: exerciseID, variantID: variantID, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        // Colors start from the first slot in track order, so a plan keeps its color when it is charted alone.
        let tracks = descriptors[exerciseID, default: []].enumerated().compactMap { index, descriptor -> ProgressTrack? in
            guard variantID == nil || descriptor.id == variantID,
                  Self.metrics(for: descriptor.exercise.mode).contains(metric) else { return nil }
            let points = points(exerciseID: exerciseID, variantID: descriptor.id, metric: metric, since: range.since, unit: data.unit(for: exerciseID))
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: descriptor.id, label: trackLabel(descriptor.id, fallback: descriptor.label), colorIndex: index,
                                 points: points, light: lightSessions(exerciseID: exerciseID, variantID: descriptor.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// The compare chart's lines: one for each compared lift that is switched on, across all its tracks, colored
    /// by its slot.
    func liftTracks(_ lifts: [ComparedLift], metric: Metric, range: ProgressRange) -> [ProgressTrack] {
        let shown = lifts.filter(\.on)
        let key = TrackKey(lifts: shown.map { "\($0.slot) \($0.exercise.id)" }, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        let tracks = shown.compactMap { lift -> ProgressTrack? in
            let points = points(exerciseID: lift.exercise.id, metric: metric, since: range.since, unit: data.settings.unit)
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: lift.exercise.id, label: lift.exercise.name,
                                 colorIndex: lift.slot, points: points, light: lightSessions(exerciseID: lift.exercise.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// A lift's values for one measure: a point per workout across all its tracks, in the app's unit.
    func series(_ exerciseID: UUID, variantID: UUID? = nil, metric: Metric) -> LiftSeries {
        let key = SeriesKey(exerciseID: exerciseID, variantID: variantID, metric: metric)
        if let cached = seriesCache[key] { return cached }
        let series = LiftSeries(metric: metric, points: points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: .distantPast, unit: data.unit(for: exerciseID)),
                                light: lightSessions(exerciseID: exerciseID, variantID: variantID, metric: metric))
        seriesCache[key] = series
        return series
    }

    /// The measures a lift's card offers, those it has values for: estimated 1RM, top weight, and volume, and for a
    /// bodyweight lift most reps in a set. A lift with none of them offers most reps. Found without building the
    /// series, so a row builds only the one it shows.
    func measures(for lift: Exercise) -> [Metric] {
        if let cached = measureCache[lift.id] { return cached }
        let offered: [Metric] = lift.mode == .bodyweight ? [.estimatedMax, .weight, .volume, .topReps] : [.estimatedMax, .weight, .volume, .bodyWeightRatio]
        let found = data(for: lift.id).loggedMetrics(exerciseID: lift.id)
        let logged = offered.filter(found.contains)
        let measures = logged.isEmpty ? [Metric.topReps] : logged
        measureCache[lift.id] = measures
        return measures
    }

    /// The measure the lift's workouts carry (`TrainingData.defaultMeasure`): estimated 1RM, or top weight for a
    /// lift trained above 12 reps, or most reps in a set for a bodyweight lift done without added weight.
    func defaultMeasure(for lift: Exercise) -> Metric {
        TrainingData.defaultMeasure(measuredSessions(lift.id), mode: lift.mode, measures: measures(for: lift))
    }

    /// An exercise's points, across all its tracks or for one, in the unit shown.
    private func points(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, since: Date, unit: WeightUnit) -> [ProgressPoint] {
        data(for: exerciseID, variantID: variantID).points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: since).map { point in
            var shown = point
            shown.value = displayed(point.value, metric: metric, unit: unit)
            return shown
        }.filter { $0.value.isFinite }
    }

    /// Judged on the whole history, so the first session in a short range is compared with the ones before it.
    /// Estimated 1RM reads its own estimates, so a higher-rep day at a lighter weight is not light; the rest
    /// follow the top set's weight.
    private func lightSessions(exerciseID: UUID, variantID: UUID? = nil, metric: Metric) -> Set<UUID> {
        guard data.exercise(exerciseID)?.mode == .strength else { return [] }
        let estimates = metric == .estimatedMax || metric == .bodyWeightRatio
        let key = LightKey(exerciseID: exerciseID, variantID: variantID, estimates: estimates)
        if let cached = lightCache[key] { return cached }
        let own = data(for: exerciseID, variantID: variantID)
        let light = estimates
            ? TrainingData.lightSessions(values: own.points(exerciseID: exerciseID, variantID: variantID, metric: .estimatedMax).map { ($0.id, $0.date, $0.value) })
            : TrainingData.lightSessions(own.topSets(exerciseID: exerciseID, variantID: variantID))
        lightCache[key] = light
        return light
    }

    /// A cardio exercise's first measure with values: distance, then time, then RPE.
    func preferredCardioMetric(for exercise: Exercise, variantID: UUID?) -> Metric {
        [Metric.distance, .duration, .rpe].first { !tracks(exerciseID: exercise.id, variantID: variantID, metric: $0).isEmpty } ?? .duration
    }

    /// A lift's records across all its tracks (`TrainingData.liftRecords`), the ones a workout's summary lists.
    func liftRecords(_ exerciseID: UUID) -> [LiftRecord] {
        if let cached = liftRecordCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        // History still shows a record earned before the exercise changed
        // type. Judge bar weights and bodyweight loads separately.
        let modes = Set(own.sessions.lazy.flatMap(\.exercises).filter { $0.exerciseID == exerciseID && $0.mode != .cardio }.map(\.mode))
        let records = modes.flatMap { mode in
            TrainingData.liftRecords(own.liftSessions(exerciseID: exerciseID, mode: mode), exerciseID: exerciseID, mode: mode)
        }.sorted { $0.date < $1.date }
        liftRecordCache[exerciseID] = records
        return records
    }

    /// The workouts that set a record for the lift, the same ones History stars.
    func recordSessions(_ exerciseID: UUID) -> Set<UUID> { Set(liftRecords(exerciseID).map(\.sessionID)) }

    /// The lift's all-time bests (`TrainingData.liftBests`), of the sets logged as its type now.
    func liftBests(_ exerciseID: UUID) -> LiftBests {
        if let cached = liftBestsCache[exerciseID] { return cached }
        let mode = data(for: exerciseID).measuredMode(of: exerciseID) ?? .strength
        let bests = mode == .cardio ? LiftBests() : TrainingData.liftBests(measuredSessions(exerciseID), mode: mode)
        liftBestsCache[exerciseID] = bests
        return bests
    }

    // MARK: Muscles and cardio

    /// Sets and volume credited to muscles, oldest first.
    var credits: [MuscleCredit] {
        if let creditCache { return creditCache }
        let credits = data.muscleCredits()
        creditCache = credits
        return credits
    }

    /// Each week's or month's sets and volume by muscle from `since` to now. Grouping reads every credit in the
    /// range, so a range is grouped once, and sliding along the Muscles chart groups nothing again.
    func musclePeriods(since: Date, monthly: Bool) -> [MusclePeriod] {
        let key = MusclePeriodKey(since: since, monthly: monthly, calendar: .current)
        if let cached = musclePeriodCache[key] { return cached }
        let periods = credits.periods(since: since, until: .now, monthly: monthly, calendar: key.calendar)
        musclePeriodCache[key] = periods
        return periods
    }

    /// A cardio exercise's sessions in scope, oldest first.
    func cardioEfforts(_ exerciseID: UUID) -> [CardioEffort] {
        if let cached = effortCache[exerciseID] { return cached }
        let efforts = data(for: exerciseID).cardioEfforts(exerciseID: exerciseID)
        effortCache[exerciseID] = efforts
        return efforts
    }

    /// A cardio exercise's chart color: its place among the cardio exercises logged in scope, A to Z, so an
    /// exercise added to the library never repaints the others.
    func cardioColor(_ exerciseID: UUID) -> Int? {
        exercises.filter { $0.mode == .cardio && !cardioEfforts($0.id).isEmpty }.firstIndex { $0.id == exerciseID }
    }

    func cardioBuckets(since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool) -> [VolumeBucket] {
        let key = CardioKey(since: since, exerciseID: exerciseID, distance: distance, monthly: monthly)
        if let cached = cardioCache[key] { return cached }
        let buckets = data.cardioBuckets(since: since, exerciseID: exerciseID, distance: distance, monthly: monthly)
        cardioCache[key] = buckets
        return buckets
    }
}

extension SessionExercise {
    /// Whether a set with a place on the lift's charts was completed, which is what Progress counts as the exercise being logged.
    func hasLoggedWork(_ counting: SetCounting) -> Bool { sets.contains { $0.completedAt != nil && counting.charted($0.plan) } }
}
