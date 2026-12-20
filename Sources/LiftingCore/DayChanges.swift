import Foundation

/// A program day as it was saved, kept while the day has changes for its next workout only (`holdingChanges`).
/// Starting the day uses the changes and puts this back; Save Day keeps the changes; Discard Changes puts this back.
public struct HeldDay: Codable, Equatable, Sendable {
    public var day: Routine
    public var plans: [Variant]
    init(_ day: Routine, in data: TrainingData) { self.day = day; plans = day.slots.compactMap { data.variant($0.variantID) } }
    /// Whether the day reads as saved here. Its name is not held: a rename is kept at once.
    func matches(_ current: Routine, in data: TrainingData) -> Bool {
        current.slots == day.slots && current.notes == day.notes && plans.allSatisfy { data.variant($0.id) == $0 }
    }
}

public extension TrainingData {
    /// The day as saved, while its changes for the next workout differ from it.
    func savedVersion(of dayID: UUID) -> HeldDay? {
        guard let held = heldDays?.first(where: { $0.day.id == dayID }), let day = routine(dayID), !held.matches(day, in: self) else { return nil }
        return held
    }
    func hasUnsavedChanges(_ dayID: UUID) -> Bool { savedVersion(of: dayID) != nil }

    /// Makes a change while the days in `dayIDs` keep their saved versions: a day the change alters keeps the version
    /// from before it until the day is started, saved or put back. An empty day is being built, so it is not held, nor
    /// is a day whose workout is running, so what that workout teaches its plans is never undone.
    mutating func holdingChanges(to dayIDs: Set<UUID>, _ change: (inout TrainingData) throws -> Void) rethrows {
        var held = heldDays ?? []
        for id in dayIDs where activeSession?.routineID != id && !held.contains(where: { $0.day.id == id }) {
            if let day = routine(id), !day.slots.isEmpty { held.append(HeldDay(day, in: self)) }
        }
        heldDays = held.isEmpty ? nil : held
        try change(&self)
        pruneHeldDays()
    }

    /// Keeps the day's changes for every workout after this one too.
    mutating func saveDayChanges(_ dayID: UUID) {
        heldDays?.removeAll { $0.day.id == dayID }
        pruneHeldDays()
    }

    /// Puts the day back as saved and returns its changes, for an undo (`restoreDayChanges`).
    @discardableResult mutating func discardDayChanges(_ dayID: UUID) -> HeldDay? {
        guard let saved = savedVersion(of: dayID), let day = routine(dayID) else { return nil }
        let changed = HeldDay(day, in: self)
        putBack(saved)
        dropUnusedPlans(Set(changed.plans.map(\.id)).subtracting(saved.plans.map(\.id)))
        return changed
    }

    /// Undoes Discard Changes: the changes come back, held over the saved day.
    mutating func restoreDayChanges(_ changed: HeldDay, over saved: HeldDay) throws {
        guard routine(changed.day.id) != nil else { throw TrainingError.invalid("The day has been deleted since, so this can't be undone.") }
        putBack(changed)
        heldDays = (heldDays ?? []).filter { $0.day.id != saved.day.id } + [saved]
        pruneHeldDays()
    }

    /// Ends the hold on a day being started: the workout has its changes, and the day goes back as saved. Plans the
    /// changes made go with the workout, so cancelling it takes them away (`Session.createdPlans`).
    internal mutating func releaseHeldDay(started dayID: UUID) {
        guard let held = heldDays?.first(where: { $0.day.id == dayID }) else { return }
        let made = Set(routine(dayID)?.slots.map(\.variantID) ?? []).subtracting(held.plans.map(\.id))
        putBack(held)
        heldDays?.removeAll { $0.day.id == dayID }
        pruneHeldDays()
        let unheld = made.subtracting(routines.flatMap { $0.slots.map(\.variantID) })
        guard !unheld.isEmpty else { return }
        let created = activeSession?.createdPlans ?? []
        activeSession?.createdPlans = created + unheld.sorted { $0.uuidString < $1.uuidString }
    }

    /// Drops the saved versions of days deleted since, or back as saved.
    internal mutating func pruneHeldDays() {
        let kept = (heldDays ?? []).filter { held in routine(held.day.id).map { !held.matches($0, in: self) } ?? false }
        heldDays = kept.isEmpty ? nil : kept
    }

    /// Puts a day's exercises, note and plans back as `held` has them, keeping its name. An exercise deleted since
    /// stays out.
    private mutating func putBack(_ held: HeldDay) {
        guard let r = routines.firstIndex(where: { $0.id == held.day.id }) else { return }
        var kept = Set<UUID>()
        for plan in held.plans where exercise(plan.exerciseID) != nil {
            if let v = variants.firstIndex(where: { $0.id == plan.id }) { variants[v] = plan } else { variants.append(plan) }
            kept.insert(plan.id)
        }
        routines[r].notes = held.day.notes
        routines[r].slots = held.day.slots.filter { kept.contains($0.variantID) }
    }
}
