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
        public var exact: Bool { short < 0.005 }
    }

    /// The heaviest weight at or below `kilograms` the plates make on the bar. A weight under the bar is the bar,
    /// the lightest anything on it can be.
    public func loadable(atMost kilograms: Double) -> Double {
        guard let side = bestSide(kilograms) else { return bar }
        return unit.kilograms(unit.display(bar) + 2 * Double(side.load) / Self.scale)
    }

    /// The plates on each side for `kilograms`, or the nearest lighter weight when it cannot be made, with what
    /// that leaves out. Nil under the bar.
    public func loading(_ kilograms: Double) -> Loading? {
        guard let side = bestSide(kilograms) else { return nil }
        let total = unit.display(kilograms), made = unit.display(bar) + 2 * Double(side.load) / Self.scale
        return Loading(plates: side.plates.map { Double($0) / Self.scale }, short: max(0, total - made))
    }

    /// Weights are worked in thousandths of the unit, so 1.25 and 2.5, and plates as small as 0.625 or 0.125,
    /// add up exactly.
    private static let scale = 1000.0

    /// The heaviest per-side load up to the target, in thousandths, with its plates. Of the ways to make it, the one
    /// with the heaviest plates first, as a lifter loads a bar: 45 + 10 + 5 rather than 35 + 25.
    private func bestSide(_ kilograms: Double) -> (load: Int, plates: [Int])? {
        let total = unit.display(kilograms), barWeight = unit.display(bar)
        guard total.isFinite, barWeight.isFinite, total >= barWeight - 0.005 else { return nil }
        let sizes = Array(Set(plates.filter { $0.isFinite && $0 > 0 }.map { Int(($0 * Self.scale).rounded()) }.filter { $0 > 0 })).sorted(by: >)
        // A little allowance, half a hundredth, so a pound weight stored in kilograms still reaches the plates that make it.
        let target = Int(((total - barWeight) / 2 * Self.scale + Self.scale / 200).rounded(.down))
        guard target > 0, !sizes.isEmpty else { return (0, []) }
        // Every per-side load is a multiple of the sizes' common divisor, so the table counts in those steps.
        let step = sizes.reduce(0) { gcd($0, $1) }
        let limit = target / step
        guard limit < 200_000 else {
            // A table this long means odd plate sizes and an extreme weight: heaviest plates first, without it.
            var rest = target, chosen: [Int] = []
            for size in sizes { while rest >= size { chosen.append(size); rest -= size } }
            return (target - rest, chosen)
        }
        let units = sizes.map { $0 / step }
        var reachable = [Bool](repeating: false, count: limit + 1)
        reachable[0] = true
        if limit > 0 {
            for value in 1...limit { reachable[value] = units.contains { $0 <= value && reachable[value - $0] } }
        }
        guard var remaining = (0...limit).last(where: { reachable[$0] }) else { return (0, []) }
        let load = remaining * step
        var chosen: [Int] = []
        while remaining > 0, let plate = units.first(where: { $0 <= remaining && reachable[remaining - $0] }) {
            chosen.append(plate * step); remaining -= plate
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
