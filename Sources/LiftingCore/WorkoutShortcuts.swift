import Foundation

/// What Start Next Workout does with the library as it stands.
public enum NextWorkout: Equatable, Sendable {
    /// A workout is running, so it is opened instead of starting another.
    case resume
    /// The loaded program's next day, by ID.
    case start(UUID)
    /// Nothing can start; the reason says what to do first.
    case unavailable(String)
}

public extension Session {
    /// The set a Complete Set control on the Lock Screen logs: the one it named, while that set is still in the
    /// workout and to do. Nil once it is logged, skipped, or removed, so a control drawn before a change never
    /// logs another set, and never unchecks one.
    func pendingSet(exerciseID: UUID, setID: UUID) -> LoggedSet? {
        exercises.first { $0.id == exerciseID }?.sets.first { $0.id == setID && $0.isPending }
    }
}

public extension TrainingData {
    /// The Lock Screen can still show buttons for an earlier rest. Adjustments
    /// change its deadline, so identify the check that began it, including a
    /// second check of the same set. Restoring the earlier rest restores its ID.
    var currentRestID: String? {
        guard restDeadline != nil, let session = activeSession else { return nil }
        guard let owner = session.latestCompletion,
              let time = Int64(exactly: (owner.date.timeIntervalSince1970 * 1000).rounded()) else { return session.id.uuidString }
        return "\(owner.id.uuidString).\(time)"
    }

    /// The running workout, else the loaded program's next day, as Train offers them.
    var nextWorkout: NextWorkout {
        if activeSession != nil { return .resume }
        guard let program = activeProgram else { return .unavailable("Load a program in Setform first.") }
        guard let day = program.nextDayID.flatMap(routine) else { return .unavailable("Add a day to \(program.name) first.") }
        guard !day.slots.isEmpty else { return .unavailable("Add an exercise to \(day.name) first.") }
        return .start(day.id)
    }

    /// Logs a weigh-in given in the app's weight unit, as Progress > Body Weight does.
    @discardableResult mutating func logBodyWeight(_ value: Double, at date: Date = Date()) throws -> BodyWeightEntry {
        let entry = BodyWeightEntry(date: date, kilograms: settings.unit.kilograms(value))
        try saveBodyWeight(entry)
        return entry
    }
}
