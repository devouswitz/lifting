import SwiftUI
import LiftingCore

/// History as Progress reads it: the logged exercises, their tracks, and everything drawn from them, under one
/// program filter. Built once per change to history and reused; each result is computed on first use and kept.
/// An active workout changes none of what it is made from, so logging a set with Progress on screen
/// recomputes nothing. Nothing here may read `activeSession`.
@MainActor final class ProgressHistory {
    private struct Descriptor {
        let id: UUID
        let exercise: Exercise
        let label: String
    }
    let data: TrainingData
    let exercises: [Exercise]
    private let descriptors: [Descriptor]
    /// Each exercise's own sessions, so its charts and records never scan the rest of history.
    private let scoped: [UUID: TrainingData]
    // Results are kept, so an unchanged screen is handed the same values and redraws nothing.
    private var trackCache: [TrackKey: [ProgressTrack]] = [:]
    private var lightCache: [LightKey: Set<UUID>] = [:]
    private var seriesCache: [UUID: LiftSeries] = [:]
    private var rowCache: [ProgressRange: [LiftRow]] = [:]
    private var feedCache: [LiftRecord]?
    private var creditCache: [MuscleCredit]?
    private var muscleNameCache: [String]?
    private var weeklyCache: [WeeklyKey: (current: [String: Double], previous: [String: Double]?)] = [:]
    private var fullWeekCache: [WeeklyKey: (current: [String: Double], previous: [String: Double]?, span: MuscleSpan)] = [:]
    private var muscleBucketCache: [MuscleBucketKey: [MuscleBucket]] = [:]
    private var effortCache: [UUID: [CardioEffort]] = [:]
    private var cardioCache: [CardioKey: [VolumeBucket]] = [:]
    private var statsCache: [DateInterval: HistoryPeriodStats] = [:]
    private struct TrackKey: Hashable {
        var exerciseID: UUID? = nil, variantID: UUID? = nil, lifts: [String] = []
        let metric: Metric, range: ProgressRange
    }
    private struct LightKey: Hashable { let exerciseID: UUID, variantID: UUID?, repCap: Int? }
    private struct WeeklyKey: Hashable { let days: Int, secondary: Bool }
    private struct CardioKey: Hashable { let since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool }
    private struct MuscleBucketKey: Hashable { let muscle: String?, since: Date, monthly: Bool }

    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], variants: [Variant], programs: [TrainingProgram], unit: WeightUnit, distance: DistanceUnit
        /// Windows run back from today, so a new day starts fresh.
        let day: Date
    }
    private struct Scope: Hashable {
        let programID: UUID?, includeHidden: Bool
    }
    private static var cache: (source: Source, histories: [Scope: ProgressHistory])?

    /// The overview leaves out exercises hidden from Progress; an exercise's own screen, Muscles, and Cardio
    /// include them.
    static func current(_ data: TrainingData, programID: UUID? = nil, includeHidden: Bool = true) -> ProgressHistory {
        let source = Source(sessions: data.sessions, exercises: data.exercises, variants: data.variants, programs: data.programs, unit: data.settings.unit,
                            distance: DistanceDisplay.unit, day: Calendar.current.startOfDay(for: .now))
        if cache?.source != source { cache = (source, [:]) }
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
        var observed: [UUID: SessionExercise] = [:]
        var sessions: [UUID: [Session]] = [:]
        for session in data.sessions {
            for id in Set(session.exercises.map(\.exerciseID)) { sessions[id, default: []].append(session) }
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil && $0.plan.kind != .warmup }) {
                observed[item.variantID] = item
            }
        }
        scoped = sessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        let loggedIDs = Set(observed.values.map(\.exerciseID))
        exercises = data.exercises.filter { loggedIDs.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        descriptors = observed.values.compactMap { item in
            guard let exercise = data.exercise(item.exerciseID) else { return nil }
            return Descriptor(id: item.variantID, exercise: exercise, label: data.variant(item.variantID)?.label ?? item.label)
        }.sorted {
            if $0.exercise.name != $1.exercise.name { return $0.exercise.name.localizedStandardCompare($1.exercise.name) == .orderedAscending }
            if $0.label != $1.label { return $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }
    }

    /// Logged strength and bodyweight exercises, A to Z.
    var lifts: [Exercise] { exercises.filter { $0.mode != .cardio } }

    /// The library with only the sessions that include an exercise.
    func data(for exerciseID: UUID) -> TrainingData {
        if let found = scoped[exerciseID] { return found }
        var empty = data; empty.sessions = []
        return empty
    }

    static func metrics(for mode: ExerciseMode) -> [Metric] {
        mode == .cardio ? [.duration, .distance, .pace, .rpe] : [.estimatedMax, .weight, .topReps, .volume, .reps, .duration, .distance, .rpe]
    }

    func trackLabel(_ id: UUID, fallback: String) -> String {
        guard let descriptor = descriptors.first(where: { $0.id == id }) else { return fallback }
        let matches = descriptors.filter { $0.exercise.id == descriptor.exercise.id && $0.label == descriptor.label }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == id }) else { return descriptor.label }
        return "\(descriptor.label) (\(index + 1))"
    }

    // MARK: Lifts

    /// One lift across all its tracks: its sessions, the measure its trend uses, the trend, and its records.
    func liftSeries(_ exerciseID: UUID) -> LiftSeries {
        if let cached = seriesCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        let exercise = own.exercise(exerciseID) ?? Exercise(id: exerciseID, name: "Exercise")
        let sessions = own.liftSessions(exerciseID: exerciseID)
        let basis = TrainingData.liftBasis(sessions)
        let points = TrainingData.liftPoints(sessions, basis: basis)
        let regular = points.filter { !$0.light }
        let best = regular.reduce(nil) { (held: LiftPoint?, point: LiftPoint) in held.map { point.value >= $0.value - 0.001 ? point : $0 } ?? point }
        let series = LiftSeries(exercise: exercise, sessions: sessions, basis: basis, points: points,
                                records: TrainingData.liftRecords(sessions, exerciseID: exerciseID, mode: exercise.mode),
                                sinceBest: TrainingData.sessionsSinceBest(points), best: best)
        seriesCache[exerciseID] = series
        return series
    }

    /// The Lifts list for a range: every logged lift, whether or not the range holds a session of it.
    func liftRows(range: ProgressRange) -> [LiftRow] {
        if let cached = rowCache[range] { return cached }
        let since = range.since
        let rows = lifts.map { exercise in
            let series = liftSeries(exercise.id)
            return LiftRow(series: series,
                           change: TrainingData.liftChange(series.points, basis: series.basis, since: since))
        }
        rowCache[range] = rows
        return rows
    }

    /// Every lift's records, newest first.
    func recordFeed() -> [LiftRecord] {
        if let feedCache { return feedCache }
        let kinds: [RecordKind] = [.weight, .estimatedMax, .reps]
        let feed = lifts.flatMap { liftSeries($0.id).records }.sorted {
            if $0.date != $1.date { return $0.date > $1.date }
            if $0.kind != $1.kind { return (kinds.firstIndex(of: $0.kind) ?? 0) < (kinds.firstIndex(of: $1.kind) ?? 0) }
            // Records from one workout read A to Z.
            let names = (exerciseName($0.exerciseID), exerciseName($1.exerciseID))
            if names.0 != names.1 { return names.0.localizedCaseInsensitiveCompare(names.1) == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }
        feedCache = feed
        return feed
    }

    func exerciseName(_ id: UUID) -> String { data.exercise(id)?.name ?? "Exercise" }

    // MARK: Muscles

    var credits: [MuscleCredit] {
        if let creditCache { return creditCache }
        let credits = data.muscleCredits()
        creditCache = credits
        return credits
    }

    /// Muscles in use: logged, assigned to an exercise, or targeted by default; Cardio is left out.
    var muscleNames: [String] {
        if let muscleNameCache { return muscleNameCache }
        var names = Set(MuscleGroups.targeted)
        for credit in credits { names.insert(credit.primary); names.formUnion(credit.secondary) }
        for exercise in data.exercises where exercise.mode != .cardio {
            names.insert(MuscleGroups.clean(exercise.muscle))
            names.formUnion((exercise.secondaryMuscles ?? []).map(MuscleGroups.clean))
        }
        names.remove("Cardio")
        let sorted = MuscleGroups.sorted(Array(names))
        muscleNameCache = sorted
        return sorted
    }

    /// Sets per muscle over the `days` before now, and the period before (`Array.weeklySets`).
    func weeklySets(days: Int, secondary: Bool) -> (current: [String: Double], previous: [String: Double]?) {
        let key = WeeklyKey(days: days, secondary: secondary)
        if let cached = weeklyCache[key] { return cached }
        let result = credits.weeklySets(days: days, now: .now, includeSecondary: secondary)
        weeklyCache[key] = result
        return result
    }

    /// Sets a week per muscle over whole weeks before the week in progress, the period before, and the weeks
    /// they cover (`Array.weeklySets(weeks:)`). The Muscles list, a muscle's screen, and its exercise rows all
    /// read these weeks.
    func fullWeekSets(weeks: Int, secondary: Bool) -> (current: [String: Double], previous: [String: Double]?, span: MuscleSpan) {
        let key = WeeklyKey(days: weeks, secondary: secondary)
        if let cached = fullWeekCache[key] { return cached }
        let result = credits.weeklySets(weeks: weeks, now: .now, includeSecondary: secondary, calendar: .current)
        fullWeekCache[key] = result
        return result
    }

    /// Weeks or months of sets and volume, from the one holding `since` to the one in progress.
    func muscleBuckets(muscle: String?, since: Date, monthly: Bool) -> [MuscleBucket] {
        let key = MuscleBucketKey(muscle: muscle, since: since, monthly: monthly)
        if let cached = muscleBucketCache[key] { return cached }
        let buckets = credits.buckets(muscle: muscle, since: since, until: .now, monthly: monthly, calendar: .current)
        muscleBucketCache[key] = buckets
        return buckets
    }

    /// Workouts, sets, reps, duration, and volume in a period.
    func periodStats(_ interval: DateInterval) -> HistoryPeriodStats {
        if let cached = statsCache[interval] { return cached }
        let stats = HistoryPeriodStats(interval: interval, sessions: data.sessions, calendar: .current)
        statsCache[interval] = stats
        return stats
    }

    // MARK: Cardio

    /// A cardio exercise's sessions across all history in scope, oldest first.
    func cardioEfforts(_ exerciseID: UUID) -> [CardioEffort] {
        if let cached = effortCache[exerciseID] { return cached }
        let efforts = data(for: exerciseID).cardioEfforts(exerciseID: exerciseID)
        effortCache[exerciseID] = efforts
        return efforts
    }

    /// A cardio exercise's chart color: its place among the cardio exercises logged in scope, A to Z, so an
    /// exercise added to the library never repaints the others, and its own screen uses the same color.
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

    // MARK: Charts

    func tracks(exerciseID: UUID? = nil, variantID: UUID? = nil, metric: Metric, range: ProgressRange = .all, repCap: Int = 12) -> [ProgressTrack] {
        let key = TrackKey(exerciseID: exerciseID, variantID: variantID, lifts: repCap == 12 ? [] : ["\(repCap)"], metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        // Within one exercise, colors start from the first slot in track order.
        let scoped = exerciseID.map { id in descriptors.filter { $0.exercise.id == id } } ?? descriptors
        let tracks = scoped.enumerated().compactMap { index, descriptor -> ProgressTrack? in
            guard variantID == nil || descriptor.id == variantID,
                  Self.metrics(for: descriptor.exercise.mode).contains(metric) else { return nil }
            let points = points(exerciseID: descriptor.exercise.id, variantID: descriptor.id, metric: metric, since: range.since, repCap: repCap)
            guard !points.isEmpty else { return nil }
            let shortLabel = trackLabel(descriptor.id, fallback: descriptor.label)
            let siblings = descriptors.filter { $0.exercise.id == descriptor.exercise.id }
            let label = exerciseID != nil ? shortLabel : siblings.count > 1 ? "\(descriptor.exercise.name) · \(shortLabel)" : descriptor.exercise.name
            return ProgressTrack(id: descriptor.id, exerciseID: descriptor.exercise.id, label: label, shortLabel: shortLabel, colorIndex: index, points: points,
                                 light: lightSessions(exerciseID: descriptor.exercise.id, variantID: descriptor.id, metric: metric, repCap: repCap))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// The Chart layout's lines: one for each charted lift that is switched on, across all its tracks, colored
    /// by its slot. Estimated 1RM reads sets of up to 30 reps for a lift trained mostly above 12.
    func liftTracks(_ lifts: [(slot: Int, exercise: Exercise)], metric: Metric, range: ProgressRange) -> [ProgressTrack] {
        let key = TrackKey(lifts: lifts.map { "\($0.slot) \($0.exercise.id)" }, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        let tracks = lifts.compactMap { lift -> ProgressTrack? in
            let repCap = highReps(lift.exercise.id) && metric == .estimatedMax ? 30 : 12
            let points = points(exerciseID: lift.exercise.id, metric: metric, since: range.since, repCap: repCap)
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: lift.exercise.id, exerciseID: lift.exercise.id, label: lift.exercise.name, shortLabel: lift.exercise.name,
                                 colorIndex: lift.slot, points: points, light: lightSessions(exerciseID: lift.exercise.id, metric: metric, repCap: repCap),
                                 highReps: repCap == 30)
        }
        trackCache[key] = tracks
        return tracks
    }

    /// A lift whose trend reads sets above 12 reps.
    func highReps(_ exerciseID: UUID) -> Bool { liftSeries(exerciseID).basis == .highRep }

    /// An exercise's points, across all its tracks or for one, in the display unit.
    private func points(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, since: Date, repCap: Int = 12) -> [ProgressPoint] {
        data(for: exerciseID).points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: since, repCap: repCap).map { point in
            var shown = point
            shown.value = displayed(point.value, metric: metric, unit: data.settings.unit)
            return shown
        }.filter { $0.value.isFinite }
    }

    /// Judged on the whole history, so the first session in a short range is compared with the ones before it.
    /// Estimated 1RM reads its own estimates, so a higher-rep day is not light; most reps has none; the rest
    /// follow the top set's weight.
    private func lightSessions(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, repCap: Int = 12) -> Set<UUID> {
        guard metric != .topReps else { return [] }
        // Estimates are keyed by their rep cap; every other metric shares the top-set rule.
        let key = LightKey(exerciseID: exerciseID, variantID: variantID, repCap: metric == .estimatedMax ? repCap : nil)
        if let cached = lightCache[key] { return cached }
        let own = data(for: exerciseID)
        let light: Set<UUID>
        if metric == .estimatedMax {
            light = TrainingData.lightSessions(values: own.points(exerciseID: exerciseID, variantID: variantID, metric: .estimatedMax, repCap: repCap).map { ($0.id, $0.date, $0.value) })
        } else {
            light = data.exercise(exerciseID)?.mode == .strength ? TrainingData.lightSessions(own.topSets(exerciseID: exerciseID, variantID: variantID)) : []
        }
        lightCache[key] = light
        return light
    }

    func preferredMetric(for exercise: Exercise, variantID: UUID? = nil, preferred: Metric) -> Metric {
        let choices: [Metric] = exercise.mode == .cardio ? [preferred, .distance, .duration, .rpe] : [preferred, .estimatedMax, .topReps, .weight, .reps, .duration, .distance, .rpe]
        for choice in choices where Self.metrics(for: exercise.mode).contains(choice) {
            if !tracks(exerciseID: exercise.id, variantID: variantID, metric: choice).isEmpty { return choice }
        }
        return exercise.mode == .cardio ? .duration : .estimatedMax
    }
}

/// One lift across all its tracks.
struct LiftSeries {
    let exercise: Exercise
    let sessions: [LiftSession]
    let basis: LiftBasis
    let points: [LiftPoint]
    let records: [LiftRecord]
    /// Regular points after the best; 0 when the latest is the best.
    let sinceBest: Int?
    /// The best regular point; of equals, the latest.
    let best: LiftPoint?
    var latest: LiftSession? { sessions.last }
    var latestPoint: LiftPoint? { points.last { !$0.light } }
    /// The set behind the trend in a session.
    func trendSet(_ session: LiftSession) -> LiftSet? {
        switch basis {
        case .estimatedMax: return session.estimatedMaxSet ?? session.topSet ?? session.mostRepsSet
        case .highRep: return session.highRepSet ?? session.topSet ?? session.mostRepsSet
        case .reps: return session.mostRepsSet
        }
    }
}

/// A lift in the Lifts list for one range.
struct LiftRow: Identifiable {
    let series: LiftSeries
    /// A fraction for an estimate, a rep difference for `.reps`; nil with fewer than two regular points.
    let change: Double?
    var id: UUID { series.exercise.id }
    var exercise: Exercise { series.exercise }
}

enum ProgressRange: Int, CaseIterable, Identifiable {
    case month = 30, quarter = 90, year = 365, all = 0
    var id: Int { rawValue }
    var title: String {
        switch self { case .month: return "1M"; case .quarter: return "3M"; case .year: return "1Y"; case .all: return "All" }
    }
    var name: String {
        switch self { case .month: return "1 month"; case .quarter: return "3 months"; case .year: return "1 year"; case .all: return "all time" }
    }
    var since: Date {
        self == .all ? .distantPast : Calendar.current.date(byAdding: .day, value: -rawValue, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
    }
}

struct ProgressTrack: Identifiable {
    let id: UUID
    let exerciseID: UUID
    let label: String
    let shortLabel: String
    let colorIndex: Int
    let points: [ProgressPoint]
    /// Deloads and light days: plotted, but off the line and out of the statistics.
    var light: Set<UUID> = []
    /// Estimated 1RM drawn from sets of up to 30 reps.
    var highReps = false
    /// The points the statistics read. A range holding only light days reads those rather than zero.
    var regularPoints: [ProgressPoint] {
        let regular = points.filter { !light.contains($0.id) }
        return regular.isEmpty ? points : regular
    }
    /// The same track with its colors moved along by `offset` slots.
    func colored(from offset: Int) -> ProgressTrack {
        ProgressTrack(id: id, exerciseID: exerciseID, label: label, shortLabel: shortLabel, colorIndex: colorIndex + offset, points: points, light: light, highReps: highReps)
    }
    var data: [ProgressChartDatum] {
        points.map { ProgressChartDatum(id: "\(id.uuidString)-\($0.id.uuidString)", sessionID: $0.id, trackID: id, date: $0.date, value: $0.value, light: light.contains($0.id), raw: $0.value) }
    }
}

struct ProgressChartDatum: Identifiable {
    let id: String
    let sessionID: UUID
    let trackID: UUID
    let date: Date
    /// As drawn: the recorded value, or its change in percent.
    var value: Double
    let light: Bool
    /// As recorded.
    let raw: Double
}

/// Six chart colors in a fixed order, checked to stay distinct for color-blind readers in light and dark mode.
/// A line keeps its color by slot, so hiding one lift never repaints another.
func progressColor(_ index: Int, scheme: ColorScheme) -> Color {
    let light: [UInt] = [0x2A78D6, 0xEB6834, 0x1BAF7A, 0xEDA100, 0xE87BA4, 0x6250D6]
    let dark: [UInt] = [0x3987E5, 0xD95926, 0x199E70, 0xC98500, 0xD55181, 0x9085E9]
    return Color(hex: (scheme == .dark ? dark : light)[index % light.count])
}

func progressUnit(_ metric: Metric, weightUnit: WeightUnit) -> String {
    switch metric {
    case .weight, .volume, .estimatedMax: return weightUnit.rawValue
    case .reps, .topReps: return "reps"
    case .duration: return "min"
    case .distance: return DistanceDisplay.unit.rawValue
    case .pace: return "min/\(DistanceDisplay.unit.rawValue)"
    case .rpe: return "RPE"
    }
}

/// A value with its unit: "234 lb", "12,450 lb", "5:24 /km".
func progressValue(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .pace ? "\(clockText(value)) /\(DistanceDisplay.unit.rawValue)" : "\(progressNumber(value, metric: metric)) \(progressUnit(metric, weightUnit: unit))"
}

/// Volume grouped by thousands, an estimated 1RM whole (estimates are not exact), distance to two decimals,
/// the rest to one.
func progressNumber(_ value: Double, metric: Metric) -> String {
    switch metric {
    case .volume: return grouped(value)
    case .estimatedMax: return number(value, decimals: 0)
    case .distance: return number(value, decimals: 2)
    case .pace: return clockText(value)
    default: return number(value)
    }
}

/// A core point value in the units shown: weights in the weight unit, distance in the distance unit,
/// pace in seconds per distance unit.
func displayed(_ value: Double, metric: Metric, unit: WeightUnit) -> Double {
    switch metric {
    case .weight, .volume, .estimatedMax: return unit.display(value)
    case .distance: return DistanceDisplay.value(value * 1000)
    case .pace: return value * DistanceDisplay.unit.meters / 1000
    default: return value
    }
}

/// A month and day, with the year when it is not this year: "Dec 3", "Mar 4, 2025".
func shortDate(_ date: Date) -> String {
    date.formatted(Calendar.current.isDate(date, equalTo: .now, toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year())
}

/// Axis labels: times within a day, days, or months with the year once a span passes a year, so "Mar 2025"
/// never reads as a day.
func axisDateFormat(span: TimeInterval) -> Date.FormatStyle {
    span > 366 * 86_400 ? .dateTime.month(.abbreviated).year() : .dateTime.month(.abbreviated).day()
}

/// A change as a whole percentage with a true minus sign: "+9%", "−3%", "0%".
func percentText(_ fraction: Double) -> String {
    let percent = (fraction * 100).rounded()
    return percent == 0 ? "0%" : "\(percent > 0 ? "+" : "−")\(number(abs(percent), decimals: 0))%"
}

/// A rep difference: "+2 reps", "−1 rep", "0 reps".
func repChangeText(_ value: Double) -> String {
    let reps = Int(value.rounded())
    return reps == 0 ? "0 reps" : "\(reps > 0 ? "+" : "−")\(counted(abs(reps), "rep"))"
}
