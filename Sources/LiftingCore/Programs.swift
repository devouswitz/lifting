import Foundation

public struct TrainingProgram: Identifiable, Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var notes: String
    public var dayIDs: [UUID]
    public var nextDayIndex: Int
    public init(id: UUID = UUID(), name: String, notes: String = "", dayIDs: [UUID] = [], nextDayIndex: Int = 0) {
        self.id = id; self.name = name; self.notes = notes; self.dayIDs = dayIDs; self.nextDayIndex = nextDayIndex
    }
    public var nextDayID: UUID? { dayIDs.indices.contains(nextDayIndex) ? dayIDs[nextDayIndex] : dayIDs.first }
}

/// A day `skipNextDay` skipped, kept so the skip can be taken back.
public struct SkippedDay: Sendable {
    public let programID: UUID
    public let dayID: UUID
    /// The skipped workout as the skip recorded it.
    public let session: Session
    /// What ending the week did, when the skip ended one.
    var cycles: CycleStep? = nil
    /// The day the skip made next.
    public let nextDayID: UUID?
    public var sessionID: UUID { session.id }
}

public extension TrainingData {
    func program(_ id: UUID) -> TrainingProgram? { programs.first { $0.id == id } }
    func routine(_ id: UUID) -> Routine? { routines.first { $0.id == id } }
    var activeProgram: TrainingProgram? { activeProgramID.flatMap(program) }
    var dayTemplates: [Routine] {
        let owned = Set(programs.flatMap(\.dayIDs))
        return routines.filter { !owned.contains($0.id) }
    }
    func programForDay(_ dayID: UUID) -> TrainingProgram? { programs.first { $0.dayIDs.contains(dayID) } }

    @discardableResult mutating func createProgram(name: String, templateIDs: [UUID] = []) throws -> UUID {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.count <= 200 else { throw TrainingError.invalid("Enter a program name.") }
        guard templateIDs.allSatisfy({ routine($0) != nil }) else { throw TrainingError.invalid("A selected template is unavailable.") }
        let unique = Self.uniqueName(clean, among: programs.map(\.name))
        var program = TrainingProgram(name: unique)
        var copied: [UUID: UUID] = [:]
        for id in templateIDs { program.dayIDs.append(try copyDay(id, context: unique, owner: program.id, copied: &copied).id) }
        programs.append(program)
        return program.id
    }

    @discardableResult mutating func addDay(to programID: UUID, templateID: UUID? = nil, name: String? = nil) throws -> UUID {
        guard let p = programs.firstIndex(where: { $0.id == programID }) else { throw TrainingError.invalid("Program unavailable.") }
        let day: Routine
        var copied: [UUID: UUID] = [:]
        if let templateID { day = try copyDay(templateID, name: name, context: programs[p].name, owner: programID, copied: &copied) }
        else {
            let clean = (name ?? "New day").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { throw TrainingError.invalid("Enter a day name.") }
            day = Routine(name: clean); routines.append(day)
        }
        programs[p].dayIDs.append(day.id)
        return day.id
    }

    @discardableResult mutating func saveDayAsTemplate(_ dayID: UUID, name: String? = nil) throws -> UUID {
        guard let day = routine(dayID) else { throw TrainingError.invalid("Day unavailable.") }
        var copied: [UUID: UUID] = [:]
        return try copyDay(dayID, name: Self.uniqueName(name ?? day.name, among: dayTemplates.map(\.name)), copied: &copied).id
    }

    @discardableResult mutating func duplicateProgram(_ id: UUID) throws -> UUID {
        guard let source = program(id) else { throw TrainingError.invalid("Program unavailable.") }
        let copyID = try createProgram(name: Self.uniqueName(source.name + " copy", among: programs.map(\.name)), templateIDs: source.dayIDs)
        if let index = programs.firstIndex(where: { $0.id == copyID }) { programs[index].notes = source.notes }
        return copyID
    }

    mutating func loadProgram(_ id: UUID) throws {
        guard program(id) != nil else { throw TrainingError.invalid("Program unavailable.") }
        activeProgramID = id
    }

    mutating func selectNextDay(_ dayID: UUID, in programID: UUID) throws {
        guard let p = programs.firstIndex(where: { $0.id == programID }), let index = programs[p].dayIDs.firstIndex(of: dayID) else { throw TrainingError.invalid("Day unavailable.") }
        programs[p].nextDayIndex = index
    }

    mutating func reorderDays(_ ids: [UUID], in programID: UUID) throws {
        guard let p = programs.firstIndex(where: { $0.id == programID }), ids.count == programs[p].dayIDs.count, Set(ids) == Set(programs[p].dayIDs) else { throw TrainingError.invalid("The day order is invalid.") }
        let next = programs[p].nextDayID
        programs[p].dayIDs = ids
        programs[p].nextDayIndex = next.flatMap { ids.firstIndex(of: $0) } ?? 0
    }

    /// The program's days in the order they come up, starting with the next day and wrapping.
    func upcomingDays(_ programID: UUID) -> [UUID] {
        guard let program = program(programID), let start = program.nextDayID.flatMap(program.dayIDs.firstIndex) else { return [] }
        return Array(program.dayIDs[start...] + program.dayIDs[..<start])
    }

    /// Moves a day one place earlier or later in the upcoming order. The next workout is a position
    /// in the rotation, so moving the next day later makes the following day next.
    mutating func moveUpcomingDay(_ dayID: UUID, by delta: Int, in programID: UUID) throws {
        guard let p = programs.firstIndex(where: { $0.id == programID }), let start = programs[p].nextDayID.flatMap(programs[p].dayIDs.firstIndex) else { throw TrainingError.invalid("Program unavailable.") }
        var queue = upcomingDays(programID)
        guard let i = queue.firstIndex(of: dayID), queue.indices.contains(i + delta) else { throw TrainingError.invalid("That day cannot move further.") }
        queue.swapAt(i, i + delta)
        let count = queue.count
        var ids = programs[p].dayIDs
        for k in 0..<count { ids[(start + k) % count] = queue[k] }
        programs[p].dayIDs = ids
        programs[p].nextDayIndex = start
    }

    /// Reorders day templates; program days keep their own order.
    mutating func reorderTemplates(_ ids: [UUID]) throws {
        guard Set(ids) == Set(dayTemplates.map(\.id)), ids.count == dayTemplates.count else { throw TrainingError.invalid("The template order is invalid.") }
        routines = routines.filter { !ids.contains($0.id) } + ids.compactMap(routine)
    }

    /// Records the program's next day as skipped (every set unchecked) and moves Next to the following day.
    @discardableResult mutating func skipNextDay(in programID: UUID, now: Date = Date()) throws -> SkippedDay {
        guard let p = programs.firstIndex(where: { $0.id == programID }), let dayID = programs[p].nextDayID,
              let day = routine(dayID), let index = programs[p].dayIDs.firstIndex(of: dayID) else { throw TrainingError.invalid("There is no next workout to skip.") }
        guard activeSession?.routineID != dayID else { throw TrainingError.invalid("Finish or cancel this workout before skipping it.") }
        var session = Session(routineID: dayID, name: day.name, startedAt: now, endedAt: now)
        session.gymID = currentGym?.id
        session.exercises = try day.slots.filter { !restsThisWeek($0.variantID) }.map { slot in
            guard let variant = variant(slot.variantID), let exercise = exercise(variant.exerciseID) else { throw TrainingError.invalid("An exercise is missing.") }
            var item = SessionExercise(variant: variant, exercise: exercise, slotID: slot.id)
            item.group = slot.group.isEmpty ? nil : slot.group; item.progressionEligible = false
            return item
        }
        session.programID = programID; session.programName = programs[p].name; session.skipped = true
        sessions.append(session)
        let before = cycles
        moveOn(program: p, from: index)
        settleCycles()
        return SkippedDay(programID: programID, dayID: dayID, session: session, cycles: before == cycles ? nil : CycleStep(before: before, after: cycles), nextDayID: programs[p].nextDayID)
    }

    /// Takes back a skip: removes its workout and makes the skipped day next again, unless Next has changed since,
    /// as by Make Next Workout, and that later choice stands. A skipped workout changed or deleted since, as by a
    /// set logged on it in History or on another device, stays, and so does Next: the skip is not taken back.
    mutating func undoSkip(_ skip: SkippedDay) throws {
        // Its body weight is filled in from the weigh-ins after every edit, so a new one is no change to the workout.
        var current = sessions.first { $0.id == skip.sessionID }
        current?.bodyWeight = skip.session.bodyWeight
        guard current == skip.session else {
            throw TrainingError.invalid("The skipped workout has been changed since, so this can't be undone.")
        }
        sessions.removeAll { $0.id == skip.sessionID }
        guard let p = programs.firstIndex(where: { $0.id == skip.programID }), programs[p].nextDayID == skip.nextDayID,
              let index = programs[p].dayIDs.firstIndex(of: skip.dayID) else { return }
        programs[p].nextDayIndex = index
        // Weeks edited since the skip stay as they were edited.
        if let step = skip.cycles, cycles == step.after { cycles = step.before; settleCycles() }
    }

    mutating func removeDay(_ dayID: UUID) {
        for p in programs.indices where programs[p].dayIDs.contains(dayID) {
            let next = programs[p].nextDayID
            let oldIndex = programs[p].nextDayIndex
            programs[p].dayIDs.removeAll { $0 == dayID }
            programs[p].nextDayIndex = next.flatMap { programs[p].dayIDs.firstIndex(of: $0) } ?? (programs[p].dayIDs.isEmpty ? 0 : oldIndex % programs[p].dayIDs.count)
        }
        routines.removeAll { $0.id == dayID }
        pruneDayChanges()
    }

    mutating func removeProgram(_ id: UUID) {
        let owned = Set(program(id)?.dayIDs ?? [])
        programs.removeAll { $0.id == id }
        routines.removeAll { owned.contains($0.id) }
        pruneDayChanges()
        if activeProgramID == id { activeProgramID = programs.first?.id }
    }

    static func uniqueName(_ base: String, among values: [String]) -> String {
        var taken = Set(values.map { $0.lowercased() })
        return reserveName(base, in: &taken)
    }

    /// A batch of new days or tracks can reuse one set of lowercased names.
    internal static func reserveName(_ base: String, in taken: inout Set<String>) -> String {
        let clean = String(base.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if taken.insert(clean.lowercased()).inserted { return clean }
        var count = 2
        while true {
            let suffix = " (\(count))"
            let candidate = String(clean.prefix(200 - suffix.count)) + suffix
            if taken.insert(candidate.lowercased()).inserted { return candidate }
            count += 1
        }
    }

    /// `owner` is the program the copy joins; its plans' weeks go with them (`copyWeeks`).
    private mutating func copyDay(_ id: UUID, name: String? = nil, context: String? = nil, owner: UUID? = nil, copied: inout [UUID: UUID]) throws -> Routine {
        guard let source = routine(id) else { throw TrainingError.invalid("Day unavailable.") }
        let clean = (name ?? source.name).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { throw TrainingError.invalid("Enter a day name.") }
        var copy = Routine(name: clean, notes: source.notes)
        for slot in source.slots {
            guard let variant = variant(slot.variantID) else { throw TrainingError.invalid("Exercise unavailable.") }
            var linkedSlot = slot; linkedSlot.id = UUID()
            linkedSlot.variantID = copyPlan(variant, label: [context, clean].compactMap { $0 }.joined(separator: " · ")) { $0.progression.failures = 0 }
            copyWeeks(from: variant.id, to: linkedSlot.variantID, owner: owner ?? copy.id, copied: &copied)
            copy.slots.append(linkedSlot)
        }
        routines.append(copy)
        return copy
    }

    /// Adds a copy of an exercise plan for another day to own, with its own track name and substitutions,
    /// and returns its id. A given id makes the copy the same on every device.
    @discardableResult mutating func copyPlan(_ source: Variant, id: UUID? = nil, label: String, change: (inout Variant) -> Void = { _ in }) -> UUID {
        var copy = source
        copy.id = id ?? UUID(); copy.substitutionSourceID = nil
        copy.label = Self.uniqueName(label, among: variants.filter { $0.exerciseID == source.exerciseID }.map(\.label))
        for index in copy.sets.indices { copy.sets[index].id = id == nil ? UUID() : ExternalHistoryCSV.stableID("\(copy.id)|\(index)") }
        change(&copy)
        variants.append(copy)
        return copy.id
    }

    /// No two days share an exercise plan, so an edit to one day never reaches another. Libraries from
    /// earlier builds could hold one; the day that logged the plan last keeps it and the others get a copy.
    mutating func separateSharedPlans() {
        let uses = Dictionary(grouping: routines.flatMap { day in day.slots.map { (day: day.id, slot: $0.id, plan: $0.variantID) } }, by: \.plan)
        for (planID, uses) in uses.filter({ $0.value.count > 1 }).sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let source = variant(planID) else { continue }
            let logged = uses.map { use in sessions.filter { $0.routineID == use.day && $0.exercises.contains { $0.variantID == planID } }.map(\.startedAt).max() ?? .distantPast }
            let keeper = logged.firstIndex(of: logged.max()!)
            for (index, use) in uses.enumerated() where index != keeper {
                guard let r = routines.firstIndex(where: { $0.id == use.day }), let s = routines[r].slots.firstIndex(where: { $0.id == use.slot }) else { continue }
                let id = ExternalHistoryCSV.stableID("plan|\(use.slot)|\(planID)")
                let label = [programForDay(use.day)?.name, routines[r].name].compactMap { $0 }.joined(separator: " · ")
                routines[r].slots[s].variantID = variant(id)?.id ?? copyPlan(source, id: id, label: label)
                if activeSession?.routineID == use.day, let e = activeSession?.exercises.firstIndex(where: { $0.slotID == use.slot && $0.variantID == planID }) { activeSession!.exercises[e].variantID = id }
            }
        }
    }
}

public struct RecordedProgram: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let name: String
}

public extension TrainingData {
    var recordedPrograms: [RecordedProgram] {
        var names = Dictionary(uniqueKeysWithValues: programs.map { ($0.id, $0.name) })
        for session in sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            if let id = session.programID, names[id] == nil { names[id] = session.programName ?? "Archived program" }
        }
        return names.map { RecordedProgram(id: $0.key, name: $0.value) }.sorted {
            $0.name == $1.name ? $0.id.uuidString < $1.id.uuidString : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    /// The workouts of a program, or of a gym when the id is one.
    func sessions(inProgram id: UUID?) -> [Session] {
        guard let id else { return sessions }
        if gym(id) != nil { return sessions.filter { gym(of: $0)?.id == id } }
        let days = Set(program(id)?.dayIDs ?? [])
        return sessions.filter { $0.programID == id || ($0.programID == nil && $0.routineID.map(days.contains) == true) }
    }
    func title(for session: Session) -> String {
        let name = session.programName ?? session.programID.flatMap(program)?.name ?? session.routineID.flatMap(programForDay)?.name
        return name.map { "\($0) - \(session.name)" } ?? session.name
    }
}
