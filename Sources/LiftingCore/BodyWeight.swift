import Foundation

/// One weigh-in, stored in kilograms like every other load.
public struct BodyWeightEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var date: Date
    public var kilograms: Double
    public init(id: UUID = UUID(), date: Date, kilograms: Double) {
        self.id = id; self.date = date; self.kilograms = kilograms
    }
    public var isValid: Bool { date.isTrainingDate && kilograms.isFinite && (1...1000).contains(kilograms) }
}

/// A body weight to reach, in kilograms.
public struct BodyWeightGoal: Codable, Equatable, Sendable {
    public var kilograms: Double
    /// Set below the weight of the time, so reaching it means coming down to it.
    public var losing: Bool
    public init(kilograms: Double, losing: Bool) { self.kilograms = kilograms; self.losing = losing }
    public var isValid: Bool { kilograms.isFinite && (1...1000).contains(kilograms) }
    /// Where `current`, in kilograms, stands against the goal.
    public func progress(from current: Double) -> GoalProgress { GoalProgress(goal: kilograms, best: current, lowerIsBetter: losing) }
}

public extension TrainingData {
    /// The weight a body weight goal is read against: the latest 7-day average.
    var currentBodyWeight: Double? { bodyWeightTrend().last?.average }

    /// Sets the body weight goal, as a loss when it is below the current weight; nil takes it away. The same weight
    /// again keeps its direction, so a goal passed stays reached.
    mutating func setBodyWeightGoal(_ kilograms: Double?) throws {
        guard let kilograms else { settings.bodyWeightGoal = nil; return }
        if settings.bodyWeightGoal?.kilograms == kilograms { return }
        let goal = BodyWeightGoal(kilograms: kilograms, losing: currentBodyWeight.map { kilograms < $0 } ?? false)
        guard goal.isValid else { throw TrainingError.invalid("Enter a goal between \(Self.bodyWeightRange(settings.unit)).") }
        settings.bodyWeightGoal = goal
    }

    /// The body weight a workout's body weight ratio divides by: the weigh-in in effect when it ended, or the
    /// first weigh-in for a workout logged before any.
    func ratioBodyWeight(_ session: Session) -> Double? {
        session.bodyWeight ?? bodyWeights.min { $0.date < $1.date }?.kilograms
    }

    /// The latest weigh-in on or before a date.
    func bodyWeight(at date: Date) -> Double? {
        bodyWeights.lazy.filter { $0.date <= date }.max { $0.date < $1.date }?.kilograms
    }

    /// The body weight a workout ending at `date` is saved with: the weigh-in in effect then, or the first weigh-in
    /// for a workout before any, so its bodyweight sets have a load everywhere it is counted.
    func sessionBodyWeight(at date: Date) -> Double? {
        bodyWeight(at: date) ?? bodyWeights.min { $0.date < $1.date }?.kilograms
    }

    mutating func saveBodyWeight(_ entry: BodyWeightEntry) throws {
        guard entry.isValid else { throw TrainingError.invalid("Enter a body weight between \(Self.bodyWeightRange(settings.unit)).") }
        if let index = bodyWeights.firstIndex(where: { $0.id == entry.id }) { bodyWeights[index] = entry } else { bodyWeights.append(entry) }
        bodyWeights.sort { $0.date < $1.date }
        refreshSessionBodyWeights()
    }

    /// The 1 to 1,000 kg a weigh-in or goal takes, in `unit`. Rounded inward, so each number named is accepted:
    /// 3 and 2,204 lb.
    static func bodyWeightRange(_ unit: WeightUnit) -> String {
        let low = Int(unit.display(1).rounded(.up)), high = Int(unit.display(1000).rounded(.down))
        return "\(low.formatted()) and \(high.formatted()) \(unit.rawValue)"
    }

    mutating func removeBodyWeight(_ id: UUID) {
        bodyWeights.removeAll { $0.id == id }
        refreshSessionBodyWeights()
    }

    /// Each finished workout uses the weigh-in in effect when it ended, or the first weigh-in for one before any
    /// (`sessionBodyWeight`), so a late or corrected entry updates bodyweight volume for the workouts it covers.
    /// The weigh-ins are sorted once and searched, since a long log of both would otherwise stall a finish.
    mutating func refreshSessionBodyWeights() {
        // A stable sort keeps the order of weigh-ins on the same date, so the first of them is used, as `bodyWeight(at:)` does.
        let sorted = bodyWeights.sorted { $0.date < $1.date }
        for index in sessions.indices {
            let date = sessions[index].endedAt ?? sessions[index].startedAt
            // The first weigh-in after the date.
            var low = 0, high = sorted.count
            while low < high {
                let middle = (low + high) / 2
                if sorted[middle].date <= date { low = middle + 1 } else { high = middle }
            }
            var latest = Swift.max(low - 1, 0)
            while latest > 0, sorted[latest - 1].date == sorted[latest].date { latest -= 1 }
            let weight = sorted.isEmpty ? nil : sorted[latest].kilograms
            if sessions[index].bodyWeight != weight { sessions[index].bodyWeight = weight }
        }
    }
}
