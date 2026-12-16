import Foundation

/// The sets per muscle and the volume a workout holds as planned: each set still to do as its plan has it, and each
/// one done as logged. Sets count as Progress > Muscles counts them once the workout is done (`muscleCredits`): each
/// by `SetCounting`, warm-ups left out, drop and MYO mini-sets following `Settings.clusterSets`, and a secondary
/// muscle getting the whole set here, halved where it is read (`MuscleAmount.value`).
public struct PlannedWork: Equatable, Sendable {
    /// Each muscle's sets as the primary muscle and as a secondary one, and the volume of the lifts it is the
    /// primary muscle of.
    public var muscles: [String: MuscleAmount] = [:]
    /// Weight times reps over the sets that count toward volume and have both, in kilograms. Nil when no set has both.
    public var volume: Double?
    public init() {}

    /// Every muscle's sets added up, a secondary muscle's at half when `includeSecondary`.
    public func sets(includeSecondary: Bool) -> Double {
        muscles.values.reduce(0) { $0 + $1.value(.sets(includeSecondary: includeSecondary)) }
    }

    /// Two workouts together, such as the days of a program.
    public static func + (a: PlannedWork, b: PlannedWork) -> PlannedWork {
        var sum = a
        for (name, amount) in b.muscles {
            var total = sum.muscles[name] ?? MuscleAmount()
            total.direct += amount.direct; total.secondary += amount.secondary; total.volume += amount.volume
            sum.muscles[name] = total
        }
        if let volume = b.volume { sum.volume = (sum.volume ?? 0) + volume }
        return sum
    }

    /// The muscles by area, as Progress > Muscles lists them: the area with the most sets first, each with its muscles
    /// the most first. A muscle with no sets, as one worked only as a secondary muscle while those are left out, is
    /// not listed.
    public func areas(_ placement: MuscleAreas, includeSecondary: Bool) -> [PlannedArea] {
        let measure = MuscleMeasure.sets(includeSecondary: includeSecondary)
        let rows = muscles.compactMap { name, amount -> PlannedMuscle? in
            let sets = amount.value(measure)
            return sets > 0 ? PlannedMuscle(name: name, sets: sets) : nil
        }
        func muscleFirst(_ a: PlannedMuscle, _ b: PlannedMuscle) -> Bool {
            a.sets != b.sets ? a.sets > b.sets : MuscleGroups.sorted([a.name, b.name]).first == a.name
        }
        return Dictionary(grouping: rows) { placement.area(of: $0.name) }
            .map { PlannedArea(name: $0.key, sets: $0.value.reduce(0) { $0 + $1.sets }, muscles: $0.value.sorted(by: muscleFirst)) }
            .sorted { a, b in
                if a.sets != b.sets { return a.sets > b.sets }
                let places = MuscleGroups.placements
                return (places.firstIndex(of: a.name) ?? places.count) < (places.firstIndex(of: b.name) ?? places.count)
            }
    }
}

/// A muscle's sets in a planned workout.
public struct PlannedMuscle: Identifiable, Equatable, Sendable {
    public var name: String
    public var sets: Double
    public var id: String { name }
}

/// An area's muscles in a planned workout, and their sets added up.
public struct PlannedArea: Identifiable, Equatable, Sendable {
    public var name: String
    public var sets: Double
    public var muscles: [PlannedMuscle]
    public var id: String { name }
    /// The area is one muscle of its own name, such as Chest, which Progress > Muscles lists as one row.
    public var isOneMuscle: Bool { muscles.count == 1 && muscles[0].name == name }
}

/// A program's day and its planned work.
public struct PlannedDay: Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var work: PlannedWork
}

public extension TrainingData {
    /// A day's work as a workout started on it now would lay it out (`start(routineID:)`): each set at the weight its
    /// plan resolves to, a bodyweight set at the body weight in effect now. Nil for a day that is not in the library.
    func plannedWork(day id: UUID, now: Date = Date()) -> PlannedWork? {
        guard let day = routine(id) else { return nil }
        let items = day.slots.compactMap { slot -> SessionExercise? in
            guard let variant = variant(slot.variantID), let exercise = exercise(variant.exerciseID) else { return nil }
            return SessionExercise(variant: variant, exercise: exercise, slotID: slot.id, plates: plateSet(for: exercise.id))
        }
        return plannedWork(items, bodyWeight: sessionBodyWeight(at: now))
    }

    /// A program's days in its order, each with its work.
    func plannedDays(program id: UUID, now: Date = Date()) -> [PlannedDay] {
        (program(id)?.dayIDs ?? []).compactMap { dayID in
            guard let day = routine(dayID), let work = plannedWork(day: dayID, now: now) else { return nil }
            return PlannedDay(id: dayID, name: day.name, work: work)
        }
    }

    /// A workout's work: its sets done as logged, the ones still to do as planned, and skipped ones left out.
    func plannedWork(session: Session, now: Date = Date()) -> PlannedWork {
        plannedWork(session.exercises, bodyWeight: session.bodyWeight ?? sessionBodyWeight(at: now))
    }

    /// Every set that is not skipped counts as done, as it will once the workout is. A set done adds its weight times
    /// its logged reps to the volume; one still to do, its weight times its count if one is entered, else its
    /// target's low end: the bottom of a range or an AMRAP goal. A set without a weight or a count adds no volume.
    internal func plannedWork(_ items: [SessionExercise], bodyWeight: Double?) -> PlannedWork {
        let rule = settings.clusterSets ?? .each, counting = counting
        var work = PlannedWork()
        for item in items where item.mode != .cardio {
            let planned = item.sets.map { set -> LoggedSet in
                var done = set
                if done.isPending { done.completedAt = .distantPast }
                return done
            }
            let counted = planned.countedSets(rule, counting: counting)
            var volume: Double?
            for set in item.sets where !set.isSkipped && counting.volume(set.plan) {
                let reps = set.completedAt != nil ? set.repCount : set.repCount ?? set.plan.reps.map(Double.init)
                guard let reps, let load = item.load(of: set, bodyWeight: bodyWeight) else { continue }
                volume = (volume ?? 0) + load * reps
            }
            guard counted > 0 || volume != nil else { continue }
            let muscles = muscles(of: item, exercise: exercise(item.exerciseID))
            var primary = work.muscles[muscles.primary] ?? MuscleAmount()
            primary.direct += counted; primary.volume += volume ?? 0
            work.muscles[muscles.primary] = primary
            for name in muscles.secondary { work.muscles[name, default: MuscleAmount()].secondary += counted }
            if let volume { work.volume = (work.volume ?? 0) + volume }
        }
        return work
    }
}
