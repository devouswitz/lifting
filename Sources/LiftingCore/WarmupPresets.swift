import Foundation

public struct WarmupPreset: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var sets: [SetPlan]
    public init(id: UUID = UUID(), name: String, sets: [SetPlan]) { self.id = id; self.name = name; self.sets = sets }
    /// The built-in preset offered before any are saved. Its id is fixed so the last-applied preset can be recognized.
    public static let standard = WarmupPreset(id: UUID(uuidString: "5E7F0A11-0000-4000-8000-000000000001")!, name: "Standard",
        sets: [(50.0, 8), (70.0, 5), (85.0, 2)].map { SetPlan(kind: .warmup, load: .percent, percent: $0.0, reps: $0.1, repCeiling: nil) })
}

public extension TrainingData {
    mutating func saveWarmupPreset(_ preset: WarmupPreset) throws {
        var copy = preset
        copy.name = copy.name.trimmingCharacters(in: .whitespacesAndNewlines)
        copy.sets = Self.warmupCopies(copy.sets)
        guard !copy.name.isEmpty, copy.name.count <= 200, !copy.sets.isEmpty else { throw TrainingError.invalid("Name the warm-up preset and add a set.") }
        if let index = warmupPresets.firstIndex(where: { $0.id == copy.id }) { warmupPresets[index] = copy }
        else { warmupPresets.append(copy) }
        _ = try validated()
    }
    static func warmupCopies(_ plans: [SetPlan]) -> [SetPlan] {
        plans.map { value in var plan = value; plan.id = UUID(); plan.kind = .warmup; return plan }
    }
    static func applyingWarmups(_ plans: [SetPlan], to existing: [SetPlan], replacing: Bool) -> [SetPlan] {
        let warmups = (replacing ? [] : existing.filter { $0.kind == .warmup }) + warmupCopies(plans)
        return warmups + existing.filter { $0.kind != .warmup }
    }
    /// The warm-ups an exercise takes when several get the same ones: a fixed weight at or above its working weight is
    /// left out, so 45 lb meant for a press does not land on a lighter raise. One with no weight yet takes them all.
    internal func warmups(_ plans: [SetPlan], fitting working: Double, exerciseID: UUID) -> [SetPlan] {
        let bodyweight = exercise(exerciseID)?.mode == .bodyweight
        guard working > 0 || bodyweight else { return plans }
        return plans.filter { $0.load != .fixed || $0.fixedWeight <= 0 || $0.fixedWeight < working - 0.01 }
    }
    /// An exercise none of the warm-ups fit keeps the ones it has.
    mutating func applyWarmups(_ plans: [SetPlan], toVariants ids: Set<UUID>, replacing: Bool = true) throws {
        guard !plans.isEmpty, plans.allSatisfy(\.isValid), !ids.isEmpty, ids.allSatisfy({ variant($0) != nil }) else { throw TrainingError.invalid("Choose valid warm-ups and exercises.") }
        for v in variants.indices where ids.contains(variants[v].id) {
            let exerciseID = variants[v].exerciseID
            let fitting = ids.count == 1 ? plans : warmups(plans, fitting: variants[v].referenceWeight(plates: plateSet(for: exerciseID)), exerciseID: exerciseID)
            if !fitting.isEmpty { variants[v].sets = Self.applyingWarmups(fitting, to: variants[v].sets, replacing: replacing) }
        }
    }
    mutating func applyWarmups(_ plans: [SetPlan], toSessionExercises ids: Set<UUID>, replacing: Bool = true, saveFuture: Bool = false) throws {
        guard !plans.isEmpty, plans.allSatisfy(\.isValid), let session = activeSession, !ids.isEmpty, ids.isSubset(of: Set(session.exercises.map(\.id))) else { throw TrainingError.invalid("Choose valid warm-ups and exercises.") }
        for e in activeSession!.exercises.indices where ids.contains(activeSession!.exercises[e].id) {
            let item = activeSession!.exercises[e]
            guard var variant = variant(item.variantID) else { throw TrainingError.invalid("Exercise unavailable.") }
            variant.workingWeight = item.workingLoad(fallback: variant.workingWeight); variant.rounding = item.roundingIncrement ?? variant.rounding
            let plans = ids.count == 1 ? plans : warmups(plans, fitting: variant.workingWeight, exerciseID: item.exerciseID)
            if plans.isEmpty { continue }
            if replacing { activeSession!.exercises[e].sets.removeAll { $0.plan.kind == .warmup && $0.completedAt == nil } }
            let plates = plateSet(for: item.exerciseID)
            activeSession!.exercises[e].sets += Self.warmupCopies(plans).map { LoggedSet(plan: $0, variant: variant, plates: plates) }
            // Laid out as every added set is: after the warm-ups there, ahead of all the work, logged sets included.
            settleSets(e, since: item.sets)
            activeSession!.exercises[e].keepExpanded = nil
            if saveFuture { try applyWarmups(plans, toVariants: [variant.id], replacing: replacing) }
        }
    }
    /// Returns the warm-ups removed from each plan, for `restoreWarmups`.
    @discardableResult mutating func removeWarmups(fromVariants ids: Set<UUID>) -> [UUID: [SetPlan]] {
        var removed: [UUID: [SetPlan]] = [:]
        for v in variants.indices where ids.contains(variants[v].id) {
            let warmups = variants[v].sets.filter { $0.kind == .warmup }
            guard !warmups.isEmpty else { continue }
            removed[variants[v].id] = warmups
            variants[v].sets.removeAll { $0.kind == .warmup }
        }
        return removed
    }
    /// Undoes `removeWarmups`: each plan gets its warm-ups back ahead of its work. A plan given new warm-ups since
    /// keeps those.
    mutating func restoreWarmups(_ removed: [UUID: [SetPlan]]) {
        for v in variants.indices {
            guard let warmups = removed[variants[v].id], !variants[v].sets.contains(where: { $0.kind == .warmup }) else { continue }
            variants[v].sets.insert(contentsOf: warmups, at: 0)
        }
    }
    /// Logged warm-ups stay; only pending ones are removed.
    mutating func removePendingWarmups(fromSessionExercises ids: Set<UUID>) {
        guard activeSession != nil else { return }
        for e in activeSession!.exercises.indices where ids.contains(activeSession!.exercises[e].id) {
            activeSession!.exercises[e].sets.removeAll { $0.plan.kind == .warmup && $0.completedAt == nil }
        }
    }
}
