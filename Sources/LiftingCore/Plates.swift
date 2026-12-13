import Foundation

/// The bar and plate sizes a lifter loads a barbell or Smith machine with (Settings > Plates and Bar Weight),
/// and the weights they can make: the bar plus a matching set of plates on each side.
public struct PlateSet: Equatable, Sendable {
    /// Kilograms, as weights are stored.
    public var bar: Double
    /// One plate of each size, in `unit`. Any number of each can go on.
    public var plates: [Double]
    public var unit: WeightUnit

    public init(bar: Double, plates: [Double], unit: WeightUnit) {
        self.bar = bar; self.plates = plates; self.unit = unit
    }

    /// What one side of the bar carries for a weight: the plates, heaviest first, and how much of the weight
    /// they leave out because the plates cannot make it exactly. Both in `unit`.
    public struct Loading: Equatable, Sendable {
        public var plates: [Double]
        public var short: Double
        public var exact: Bool { short < 0.0005 }
    }

    /// The heaviest weight at or below `kilograms` the plates make on the bar. A weight under the bar is the bar,
    /// the lightest anything on it can be.
    public func loadable(atMost kilograms: Double) -> Double {
        guard let side = bestSide(kilograms, listPlates: false) else { return bar }
        return unit.kilograms(unit.display(bar) + 2 * Double(side.load) / Self.scale)
    }

    /// Percentage sets below the bar keep their own load. Rounding never needs a list of individual plates.
    func roundedPercentage(_ kilograms: Double) -> Double {
        guard kilograms > 0, unit.display(kilograms) >= unit.display(bar) - Self.tolerance else { return kilograms }
        return loadable(atMost: kilograms)
    }

    /// The plates on each side for `kilograms`, or the nearest lighter weight when it cannot be made, with what
    /// that leaves out. Nil under the bar or if the list is too large to display.
    public func loading(_ kilograms: Double) -> Loading? {
        guard let side = bestSide(kilograms, listPlates: true) else { return nil }
        let total = unit.display(kilograms), made = unit.display(bar) + 2 * Double(side.load) / Self.scale
        return Loading(plates: side.plates.map { Double($0) / Self.scale }, short: max(0, total - made))
    }

    /// Weights are worked in thousandths of the unit, so 1.25 and 2.5, and plates as small as 0.625 or 0.125,
    /// add up exactly.
    private static let scale = 1000.0
    private static let tolerance = 0.000001

    /// The heaviest per-side load up to the target, in thousandths, with its plates. Of the ways to make it, the one
    /// with the heaviest plates first, as a lifter loads a bar: 45 + 10 + 5 rather than 35 + 25.
    private func bestSide(_ kilograms: Double, listPlates: Bool) -> (load: Int, plates: [Int])? {
        let total = unit.display(kilograms), barWeight = unit.display(bar)
        guard total.isFinite, barWeight.isFinite, total >= barWeight - Self.tolerance else { return nil }
        // Allow a unit conversion's rounding error, less than the smallest plate.
        guard let target = Int(exactly: ((total - barWeight + Self.tolerance) / 2 * Self.scale).rounded(.down)) else { return nil }
        let sizes = Set(plates.compactMap { Int(exactly: ($0 * Self.scale).rounded()) }
            .filter { $0 > 0 && $0 <= target }).sorted(by: >)
        guard target > 0, let smallest = sizes.last else { return (0, []) }
        // Every per-side load is a multiple of the sizes' common divisor.
        let step = sizes.reduce(0) { gcd($0, $1) }
        // Ordinary plate sets reach the best multiple greedily. Count repeated plates in one division:
        // an unfinished entry or tiny custom size can imply millions of plates.
        let previewLimit = 128
        var rest = target, chosen: [Int] = []
        for size in sizes {
            let count = rest / size
            rest %= size
            if listPlates && chosen.count <= previewLimit {
                chosen.append(contentsOf: repeatElement(size, count: min(count, previewLimit + 1 - chosen.count)))
            }
        }
        let greedy = chosen.count <= previewLimit ? (target - rest, chosen) : nil
        if rest < step { return greedy }

        // A greedy choice can leave a gap (25 and 20 for a target of 40). For each
        // remainder modulo the smallest plate we only need the lightest combination:
        // adding copies of that plate reaches every heavier load with the same remainder.
        // This keeps the search independent of the number of thousandths in a normal load.
        var lightest = [0: 0], queue = [0], index = 0
        var budget = 500_000
        while index < queue.count {
            let load = queue[index]
            index += 1
            guard lightest[load % smallest] == load else { continue }
            for plate in sizes.dropLast().reversed() {
                guard plate <= target - load else { break }
                // Bound work on pathological imported plate lists and extreme targets.
                guard budget > 0 else { return greedy }
                budget -= 1
                let next = load + plate, remainder = next % smallest
                if let old = lightest[remainder], old <= next { continue }
                lightest[remainder] = next
                queue.append(next)
            }
        }
        let load = lightest.values.reduce(0) { max($0, target - (target - $1) % smallest) }
        guard listPlates else { return (load, []) }
        var remaining = load
        chosen.removeAll(keepingCapacity: true)
        while remaining > 0 {
            guard chosen.count < previewLimit, let plate = sizes.first(where: {
                let rest = remaining - $0
                return rest >= 0 && (lightest[rest % smallest] ?? Int.max) <= rest
            }) else { return nil }
            chosen.append(plate)
            remaining -= plate
        }
        return (load, chosen)
    }

    private func gcd(_ a: Int, _ b: Int) -> Int { b == 0 ? a : gcd(b, a % b) }
}

public extension TrainingData {
    /// The lifter's bar and plates for an exercise loaded on a bar: a barbell or Smith machine strength lift.
    /// Nil for anything else, and when no plate sizes are set. They are in the app's unit.
    func plateSet(for exerciseID: UUID) -> PlateSet? {
        guard let exercise = exercise(exerciseID), exercise.mode == .strength, Self.usesBar(exercise.equipment) else { return nil }
        let unit = settings.unit
        let plates = settings.plates(in: unit)
        guard plates.contains(where: { $0 > 0 }) else { return nil }
        return PlateSet(bar: exercise.bar ?? settings.bar(in: unit), plates: plates, unit: unit)
    }

    /// Barbell and Smith machine lifts are loaded with plates on a bar.
    static func usesBar(_ equipment: String) -> Bool {
        let name = equipment.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "barbell" || name.hasPrefix("smith")
    }
}

public extension Settings {
    /// Settings' plate sizes for a unit, in that unit.
    func plates(in unit: WeightUnit) -> [Double] { unit == .lb ? platesLB : platesKG }
    /// The bar, in kilograms, for a lift weighed in `unit`. Settings has one bar weight, in the app's unit; a lift in
    /// the other unit uses that unit's standard bar, 20 kg or 45 lb.
    func bar(in unit: WeightUnit) -> Double { unit == self.unit ? barWeight : unit.defaultBar }
}
