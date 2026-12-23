import Foundation

/// A place workouts are done. The one chosen last is the current gym, so every synced device agrees on it and on whose
/// weights the plans hold.
public struct Gym: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    var chosenAt: Date
    /// Holds the workouts saved with no gym, or with one since deleted: true of the first gym made.
    var takesOlder: Bool?
    public init(id: UUID = UUID(), name: String, chosenAt: Date = Date()) { self.id = id; self.name = name; self.chosenAt = chosenAt }
    var isValid: Bool { !name.isEmpty && name.count <= 200 && chosenAt.timeIntervalSinceReferenceDate.isFinite }
}

/// A plan's weights at a gym other than the current one, put back when that gym is chosen again.
public struct GymWeights: Identifiable, Codable, Equatable, Sendable {
    struct Load: Codable, Equatable, Sendable {
        var id: UUID
        var fixed: Double
        var own: Double?
        var bodyweight: Bool?
        /// How a bodyweight set is loaded: with nothing, or with a weight added or taken off. Nil in earlier files.
        var rule: LoadRule?
    }
    public var id: UUID
    var gymID: UUID
    var variantID: UUID
    var workingWeight: Double
    var sets: [Load]
    static func id(_ gym: UUID, _ variant: UUID) -> UUID { ExternalHistoryCSV.stableID("gym|\(gym)|\(variant)") }
    var isValid: Bool { ([workingWeight] + sets.flatMap { [$0.fixed, $0.own ?? 0] }).allSatisfy { $0.isFinite && abs($0) <= 100_000 } }
}

public enum GymSpread: Sendable { case one, earlier, later }

public extension TrainingData {
    var currentGym: Gym? { gyms.max { ($0.chosenAt, $0.id.uuidString) < ($1.chosenAt, $1.id.uuidString) } }
    func gym(_ id: UUID?) -> Gym? { id.flatMap { id in gyms.first { $0.id == id } } }
    /// Where a workout was done.
    func gym(of session: Session) -> Gym? { gym(session.gymID) ?? olderGym }
    /// Two devices can each make a first gym before they sync; the lower id is the one both settle on.
    private var olderGym: Gym? { gyms.filter { $0.takesOlder == true }.min { $0.id.uuidString < $1.id.uuidString } }
    /// The gym a deleted one's workouts go to.
    func gym(afterDeleting id: UUID) -> Gym? {
        let left = gyms.filter { $0.id != id }
        return (left.filter { $0.takesOlder == true }.isEmpty ? left : left.filter { $0.takesOlder == true }).min { $0.id.uuidString < $1.id.uuidString }
    }

    /// Whether an exercise's history is kept apart at each gym: every exercise's, or with `Settings.gymsShareFreeWeights`
    /// those done on a machine or cable, which differ from gym to gym.
    func separatesGyms(_ exerciseID: UUID) -> Bool {
        guard !gyms.isEmpty else { return false }
        guard settings.sharesFreeWeightsBetweenGyms else { return true }
        return ["Machine", "Cable", "Smith Machine"].contains(exercise(exerciseID)?.equipment ?? "")
    }
    /// The gym an exercise's sets in a workout are compared within. Nil compares every gym's.
    internal func gymKey(_ exerciseID: UUID, in session: Session) -> UUID? { separatesGyms(exerciseID) ? gym(of: session)?.id : nil }

    /// Last time's sets as the running workout reads them, at its gym for the exercises kept apart.
    var previousSets: PreviousSets {
        guard !gyms.isEmpty else { return PreviousSets(sessions: sessions) }
        let here = activeSession.flatMap(gym(of:)) ?? currentGym
        let apart = Set(exercises.map(\.id).filter(separatesGyms))
        return PreviousSets(sessions: sessions.map { session in
            guard gym(of: session)?.id != here?.id else { return session }
            var copy = session
            copy.exercises.removeAll { apart.contains($0.exerciseID) }
            return copy
        })
    }

    /// Adds a gym. The first holds every workout so far and is the current one.
    @discardableResult mutating func addGym(named name: String, choose: Bool = false, now: Date = Date()) throws -> UUID {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 200 else { throw TrainingError.invalid("Name the gym.") }
        guard !gyms.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw TrainingError.invalid("There is already a gym named \(name).") }
        var gym = Gym(name: name, chosenAt: Date(timeIntervalSince1970: 0))
        if gyms.isEmpty { gym.takesOlder = true; gym.chosenAt = now }
        gyms.append(gym)
        if choose, gyms.count > 1 { chooseGym(gym.id, now: now) }
        return gym.id
    }
    mutating func renameGym(_ id: UUID, to name: String) throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = gyms.firstIndex(where: { $0.id == id }), !name.isEmpty, name.count <= 200 else { throw TrainingError.invalid("Name the gym.") }
        guard !gyms.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { throw TrainingError.invalid("There is already a gym named \(name).") }
        gyms[index].name = name
    }
    /// Deletes a gym, whose workouts then count as the first gym's. The last chosen of the rest becomes current.
    mutating func deleteGym(_ id: UUID) {
        guard let index = gyms.firstIndex(where: { $0.id == id }) else { return }
        let wasCurrent = currentGym?.id == id, heir = gym(afterDeleting: id)?.id
        gyms.remove(at: index)
        gymWeights.removeAll { $0.gymID == id }
        if let heir, let index = gyms.firstIndex(where: { $0.id == heir }) { gyms[index].takesOlder = true }
        if wasCurrent, let next = currentGym { move(from: nil, to: next.id) }
    }

    /// Makes a gym current. The plans keep the weights of the gym left and take the ones they had at this one, and the
    /// running workout moves with them. A plan not done here yet keeps its weights.
    mutating func chooseGym(_ id: UUID, now: Date = Date()) {
        guard let index = gyms.firstIndex(where: { $0.id == id }), let old = currentGym, old.id != id else { return }
        gyms[index].chosenAt = Swift.max(now, old.chosenAt.addingTimeInterval(1))
        move(from: old.id, to: id)
    }
    private mutating func move(from old: UUID?, to new: UUID) {
        let running = Set(activeSession?.exercises.map(\.variantID) ?? [])
        let used = Set(routines.flatMap(\.slots).map(\.variantID)).union(running)
        gymWeights.removeAll { weights in !variants.contains { $0.id == weights.variantID } }
        // The plans the workout runs on, with today's changes.
        func plansRunning() -> [UUID: Variant] {
            Dictionary((activeSession?.dayChanges?.plans ?? []).filter { running.contains($0.id) }.map { ($0.id, $0) } + variants.filter { running.contains($0.id) }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let before = plansRunning()
        for v in variants.indices where used.contains(variants[v].id) && separatesGyms(variants[v].exerciseID) && cycle(for: variants[v].id) == nil {
            let plan = variants[v]
            if let old {
                let left = GymWeights(id: GymWeights.id(old, plan.id), gymID: old, variantID: plan.id, workingWeight: plan.workingWeight,
                                      sets: plan.sets.map { .init(id: $0.id, fixed: $0.fixedWeight, own: $0.weightOverride, bodyweight: $0.bodyweightEntry, rule: $0.load) })
                if let index = gymWeights.firstIndex(where: { $0.id == left.id }) { gymWeights[index] = left } else { gymWeights.append(left) }
            }
            guard let held = gymWeights.first(where: { $0.id == GymWeights.id(new, plan.id) }) else { continue }
            variants[v].workingWeight = held.workingWeight
            let loads = Dictionary(held.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            // Build 51 kept no rule: a set done here with that load had it, and one cleared since kept only the figure.
            let logged = held.sets.contains { $0.rule == nil } ? sessions.last { gym(of: $0)?.id == new && $0.exercises.contains { $0.variantID == plan.id && $0.sets.contains { $0.completedAt != nil } } }?.exercises.filter { $0.variantID == plan.id }.flatMap(\.sets).filter { $0.completedAt != nil } ?? [] : []
            for s in variants[v].sets.indices {
                guard let load = loads[variants[v].sets[s].id] else { continue }
                variants[v].sets[s].fixedWeight = load.fixed; variants[v].sets[s].weightOverride = load.own; variants[v].sets[s].bodyweightEntry = load.bodyweight
                // Earlier files hold the weight alone, which a set cleared to bodyweight kept too.
                let rule = load.rule ?? (load.fixed == 0 && load.own == nil && variants[v].sets[s].load == .fixed ? LoadRule.none : nil)
                    ?? (logged.contains { $0.plan.id == load.id && load.fixed != 0 && $0.weight == load.fixed } ? .fixed : nil)
                if let rule, rule != .percent, variants[v].sets[s].load != .percent, exercise(plan.exerciseID)?.mode == .bodyweight { variants[v].sets[s].load = rule }
            }
            carryDayChanges(from: plan, to: variants[v])
        }
        pruneDayChanges()
        guard activeSession != nil else { return }
        activeSession!.gymID = new
        let after = plansRunning()
        // Sets still to do take this gym's weights where they stood at the plan's. Drops and MYO mini-sets go with the set before them.
        for e in activeSession!.exercises.indices {
            let item = activeSession!.exercises[e], plates = plateSet(for: item.exerciseID)
            guard let was = before[item.variantID], let now = after[item.variantID], was != now, let exercise = exercise(item.exerciseID) else { continue }
            func planned(_ plan: Variant) -> [UUID: LoggedSet] { Dictionary(SessionExercise(variant: plan, exercise: exercise, plates: plates).sets.map { ($0.plan.id, $0) }, uniquingKeysWith: { first, _ in first }) }
            let old = planned(was), new = planned(now)
            if item.sets.first(where: { $0.plan.kind != .warmup })?.completedAt == nil { activeSession!.exercises[e].rememberStart(of: now) }
            if item.workingWeight == was.workingWeight { activeSession!.exercises[e].workingWeight = now.workingWeight }
            var leadIsDone = false
            for s in item.sets.indices {
                let id = item.sets[s].plan.id
                if !item.sets[s].plan.isReduction, !item.sets[s].plan.kind.isFatigued { leadIsDone = item.sets[s].completedAt != nil }
                guard item.sets[s].completedAt == nil, !leadIsDone else { continue }
                // A drop after one whose weight was typed goes on from that.
                if item.sets[s].plan.isReduction, item.sets[s].weightIsEdited != true, item.sets.prefix(s).reversed().prefix(while: { $0.plan.isReduction }).contains(where: { $0.weightIsEdited == true }) {
                    activeSession!.exercises[e].sets[s].weight = activeSession!.exercises[e].plannedWeight(for: item.sets[s].plan, at: s, fallback: now.workingWeight, increment: now.rounding, plates: plates)
                    continue
                }
                if old[id] == nil, item.sets[s].weightIsEdited != true, item.sets[s].plan.kind != .warmup {
                    // One added in the workout is at the weight of the set it was made from, the nearest before it.
                    func isSource(_ plan: SetPlan) -> Bool { plan.load == item.sets[s].plan.load && plan.kind != .warmup && old[plan.id].map { $0.weight == item.sets[s].weight } == true }
                    if item.sets[s].plan.load != .percent, let match = item.sets.prefix(s).map(\.plan).last(where: isSource) ?? was.sets.first(where: isSource) {
                        activeSession!.exercises[e].sets[s].weight = new[match.id]?.weight
                        if match.load != .working, let load = new[match.id]?.plan { activeSession!.exercises[e].sets[s].plan.takeLoad(of: load) }
                    } else if item.sets[s].plan.load == .percent {
                        // Of the working set before it, or where that was done at the last gym, of this one's working weight.
                        let base = activeSession!.exercises[e].sets.prefix(s).last { $0.plan.kind != .warmup && $0.plan.load == .working && !$0.plan.isReduction }
                        let plan = item.sets[s].plan, weight = base.flatMap { $0.completedAt == nil ? $0.weight : nil } ?? now.workingSetWeight
                        activeSession!.exercises[e].sets[s].weight = plan.initialWeight(plan.resolvedWeight(working: weight, increment: now.rounding, plates: plates))
                    }
                }
                // A weight typed stays, the plan's own figure too.
                if item.sets[s].weightIsEdited == true, old[id]?.weightIsEdited != true { continue }
                guard let from = old[id], let to = new[id], from.weight == item.sets[s].weight || (from.weight ?? 0) == 0 && (item.sets[s].weight ?? 0) == 0 else { continue }
                activeSession!.exercises[e].sets[s].weight = to.weight
                // Which sets have a weight of their own comes along too.
                activeSession!.exercises[e].sets[s].weightIsEdited = to.weightIsEdited
                if item.sets[s].plan.hasSameLoad(as: from.plan) { activeSession!.exercises[e].sets[s].plan.takeLoad(of: to.plan) }
            }
            // Warm-ups added in the workout are a share of the working sets.
            for s in item.sets.indices where item.sets[s].plan.kind == .warmup && item.sets[s].plan.load == .percent && old[item.sets[s].plan.id] == nil && item.sets[s].completedAt == nil && item.sets[s].weightIsEdited != true {
                activeSession!.exercises[e].sets[s].weight = activeSession!.exercises[e].plannedWeight(for: item.sets[s].plan, at: s, fallback: now.workingSetWeight, increment: now.rounding, plates: plates)
            }
        }
    }

    /// Sets where a saved workout was done, and with a spread, every workout before or after it too.
    mutating func setGym(_ id: UUID, for sessionID: UUID, spread: GymSpread = .one) {
        guard gym(id) != nil, let date = sessions.first(where: { $0.id == sessionID })?.startedAt else { return }
        for s in sessions.indices {
            let included = switch spread {
            case .one: sessions[s].id == sessionID
            case .earlier: sessions[s].startedAt <= date
            case .later: sessions[s].startedAt >= date
            }
            if included, sessions[s].gymID != id { sessions[s].gymID = id }
        }
    }
}
