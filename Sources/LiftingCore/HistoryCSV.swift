import Foundation
import CryptoKit

public struct HistoryBundle: Sendable {
    public var content: TrainingData
    public var warnings: [String]
    /// Ids earlier builds gave these workouts, by their id now, so a re-import after an update still skips them.
    public var previousSessionIDs: [UUID: [UUID]]
    /// Ids earlier builds gave these tracks, by their id now, so a re-import still logs to the tracks they made.
    public var previousVariantIDs: [UUID: [UUID]]
    public init(content: TrainingData, warnings: [String] = [], previousSessionIDs: [UUID: [UUID]] = [:], previousVariantIDs: [UUID: [UUID]] = [:]) {
        self.content = content; self.warnings = warnings; self.previousSessionIDs = previousSessionIDs; self.previousVariantIDs = previousVariantIDs
    }
    /// Whether a library holding these workout ids already has this workout, under its id now or an earlier build's.
    public func isImported(_ sessionID: UUID, in known: Set<UUID>) -> Bool {
        known.contains(sessionID) || (previousSessionIDs[sessionID] ?? []).contains(where: known.contains)
    }
}

public enum HistoryCSV {
    public static let headers = ["date", "workout", "exercise", "variant", "variant_id", "kind", "weight_kg", "reps", "seconds", "meters", "rpe", "notes", "session_id", "ended_at", "workout_notes", "exercise_id", "mode", "muscle", "equipment", "session_exercise_id", "set_id", "recurring_notes", "rest_seconds", "exercise_rest_seconds", "completed_at", "program_id", "program_name", "target_reps", "target_rep_ceiling", "group", "group_rest_seconds", "transition_seconds", "secondary_muscles", "source_fields", "set_type_name", "set_type_badge", "active_kcal", "average_heart_rate", "health_source", "pause_intervals", "target_amrap", "weight_unit"]
    public static func export(_ data: TrainingData) -> Data {
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        var rows = [headers]
        for session in data.sessions.sorted(by: { $0.startedAt < $1.startedAt }) {
            // CSV dates have millisecond precision. Keep pause boundaries at that same
            // precision so a pause ending with the workout cannot extend beyond it.
            let intervals = session.pauses?.map { interval in
                let start = format.date(from: format.string(from: interval.start)) ?? interval.start
                let end = format.date(from: format.string(from: interval.end)) ?? interval.end
                return DateInterval(start: start, end: max(start, end))
            }
            let pauses = intervals.flatMap { try? encoder.encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            for exercise in session.exercises {
                for set in exercise.sets where set.completedAt != nil {
                    var row: [String] = [format.string(from: session.startedAt), session.name, exercise.name, exercise.label, exercise.variantID.uuidString, set.plan.kind.rawValue]
                    row += [set.weight.map { String($0) } ?? "", set.reps.map { String($0) } ?? "", set.seconds.map { String($0) } ?? "", set.meters.map { String($0) } ?? "", set.rpe.map { String($0) } ?? "", exercise.notes]
                    row += [session.id.uuidString, session.endedAt.map(format.string) ?? "", session.notes, exercise.exerciseID.uuidString, exercise.mode.rawValue, exercise.muscle ?? data.exercise(exercise.exerciseID)?.muscle ?? "", data.exercise(exercise.exerciseID)?.equipment ?? "", exercise.id.uuidString, set.id.uuidString, exercise.recurringNotes]
                    row += [set.plan.restSeconds.map { String($0) } ?? "", String(exercise.restSeconds), set.completedAt.map(format.string) ?? ""]
                    row += [session.programID?.uuidString ?? "", session.programName ?? session.programID.flatMap(data.program)?.name ?? "", set.plan.reps.map(String.init) ?? "", set.plan.repCeiling.map(String.init) ?? ""]
                    let sourceFields = set.sourceFields.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    row += [exercise.group ?? "", exercise.groupRestSeconds.map(String.init) ?? "", exercise.transitionSeconds.map(String.init) ?? "", exercise.secondaryMuscles?.map(CSVCodec.muscleName).joined(separator: "|") ?? "", sourceFields]
                    row += [data.setType(set.plan.customTypeID)?.name ?? "", data.setType(set.plan.customTypeID)?.badge ?? ""]
                    row += [session.health?.activeKcal.map { String($0) } ?? "", session.health?.averageHeartRate.map { String($0) } ?? "", session.health?.hasData == true ? session.health!.sourceName : ""]
                    row.append(pauses)
                    row.append(String(set.plan.amrap))
                    row.append(data.exercise(exercise.exerciseID)?.unit?.rawValue ?? "")
                    rows.append(row)
                }
            }
        }
        return CSVCodec.byteOrderMark + CSVCodec.render(rows)
    }

    public static func decode(_ bytes: Data) throws -> HistoryBundle {
        let table = try CSVCodec.parse(bytes)
        let header = table[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_") }
        try CSVCodec.requireDistinctColumns(header, titles: table[0])
        guard ["date", "workout", "exercise", "weight_kg"].allSatisfy(header.contains) else { throw TrainingError.invalid("Use a Setform day/program CSV or logged-set CSV with date, workout, exercise, and weight_kg columns.") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        let formatter = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter(); fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fastFractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true), fastPlain = Date.ISO8601FormatStyle()
        func date(_ value: String, row: Int) throws -> Date {
            // The format style reads a date about 40 times faster than the formatter. Rounded to the millisecond it
            // is the same value the formatter gives and that pause intervals decode to, so a pause that ends with
            // the workout still ends exactly at its finish.
            if let parsed = (try? fastFractional.parse(value)) ?? (try? fastPlain.parse(value)) {
                return Date(timeIntervalSince1970: (parsed.timeIntervalSince1970 * 1000).rounded() / 1000)
            }
            guard let date = fractional.date(from: value) ?? formatter.date(from: value) else { throw TrainingError.invalid("Invalid date on CSV row \(row).") }
            return date
        }
        let rows = table.dropFirst().enumerated().map { CSVRow(values: Dictionary(uniqueKeysWithValues: zip(header, $0.element)), number: $0.offset + 2) }
        var modes: [String: ExerciseMode] = [:]
        for row in rows {
            let name = row.text("exercise")
            if !row.text("weight_kg").isEmpty { modes[name] = .strength }
            else if modes[name] != .strength, !row.text("seconds").isEmpty || !row.text("meters").isEmpty { modes[name] = .cardio }
            else if modes[name] == nil { modes[name] = .bodyweight }
        }
        var data = TrainingData()
        for r in rows {
            let name = r.text("exercise"), workout = r.text("workout")
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !workout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TrainingError.invalid("Missing exercise or workout on row \(r.number).") }
            let started = try date(r.text("date"), row: r.number)
            let ended = r.text("ended_at").isEmpty ? started : try date(r.text("ended_at"), row: r.number)
            let pauses = r.text("pause_intervals").isEmpty ? nil : try decoder.decode([DateInterval].self, from: Data(r.text("pause_intervals").utf8))
            let sessionID = try r.uuid("session_id") ?? stableID("session|\(r.text("date"))|\(workout)")
            let mode: ExerciseMode
            if r.text("mode").isEmpty { mode = modes[name] ?? .strength }
            else { guard let parsed = ExerciseMode(rawValue: r.text("mode")) else { throw TrainingError.invalid("Invalid mode on row \(r.number).") }; mode = parsed }
            let exerciseID = try r.uuid("exercise_id") ?? stableID("exercise|\(name)|\(r.text("equipment"))")
            if data.exercise(exerciseID) == nil {
                let exercise = Exercise(id: exerciseID, name: name, muscle: r.text("muscle", default: "Other"), equipment: r.text("equipment"), mode: mode)
                // Files from builds 27 and 28 may name a lift's own unit; every lift now reads in the app's.
                _ = try r.weightUnit("weight_unit")
                data.exercises.append(exercise)
            }
            let label = r.text("variant").isEmpty ? workout : r.text("variant")
            let variantID = try r.uuid("variant_id") ?? stableID("variant|\(exerciseID)|\(label)")
            if let existing = data.variant(variantID) { guard existing.exerciseID == exerciseID else { throw TrainingError.invalid("Conflicting variant on row \(r.number).") } }
            else { data.variants.append(Variant(id: variantID, exerciseID: exerciseID, label: label, restSeconds: try r.int("exercise_rest_seconds", default: 90)!, notes: r.text("recurring_notes"), sets: [])) }
            let programID = try r.uuid("program_id")
            let programName = r.text("program_name").isEmpty ? nil : r.text("program_name")
            if let existing = data.sessions.first(where: { $0.id == sessionID }) {
                guard existing.name == workout, existing.startedAt == started, existing.endedAt == ended, existing.notes == r.text("workout_notes"), existing.programID == programID, existing.programName == programName, existing.pauses == pauses else { throw TrainingError.invalid("Conflicting workout details on row \(r.number).") }
            } else {
                var session = Session(id: sessionID, name: workout, startedAt: started, endedAt: ended); session.notes = r.text("workout_notes"); session.programID = programID; session.programName = programName
                session.pauses = pauses
                let kcal = try r.double("active_kcal", maximum: 100_000), heartRate = try r.double("average_heart_rate", maximum: 300)
                if kcal != nil || heartRate != nil { session.health = HealthLink(sourceName: String(r.text("health_source").prefix(200)), activeKcal: kcal, averageHeartRate: heartRate.flatMap { (20...300).contains($0) ? $0 : nil }) }
                data.sessions.append(session)
            }
            let s = data.sessions.firstIndex { $0.id == sessionID }!
            let sessionExerciseID = try r.uuid("session_exercise_id") ?? stableID("session-exercise|\(sessionID)|\(variantID)")
            if let existing = data.sessions[s].exercises.first(where: { $0.id == sessionExerciseID }) {
                guard existing.exerciseID == exerciseID, existing.variantID == variantID, existing.name == name, existing.notes == r.text("notes"), existing.recurringNotes == r.text("recurring_notes") else { throw TrainingError.invalid("Conflicting exercise details on row \(r.number).") }
            } else {
                var item = SessionExercise(variant: data.variant(variantID)!, exercise: data.exercise(exerciseID)!)
                item.id = sessionExerciseID; item.name = name; item.mode = mode; item.label = label; item.notes = r.text("notes"); item.sets = []
                item.group = r.text("group").isEmpty ? nil : r.text("group"); item.groupRestSeconds = try r.int("group_rest_seconds"); item.transitionSeconds = try r.int("transition_seconds")
                item.muscle = r.text("muscle", default: "Other"); item.secondaryMuscles = r.list("secondary_muscles")
                data.sessions[s].exercises.append(item)
            }
            let e = data.sessions[s].exercises.firstIndex { $0.id == sessionExerciseID }!
            guard let kind = SetKind(rawValue: r.choice("kind", default: "working")) else { throw TrainingError.invalid("Invalid kind on row \(r.number).") }
            let weight = try r.double("weight_kg", minimum: -10_000_000), reps = try r.int("reps")
            let targetReps = header.contains("target_reps") ? try r.int("target_reps") : reps
            let plan = SetPlan(kind: kind, load: weight == nil ? .none : .fixed, fixedWeight: weight ?? 0, reps: targetReps, repCeiling: try r.int("target_rep_ceiling"), seconds: try r.double("seconds"), meters: try r.double("meters"), rpe: try r.double("rpe", maximum: 10), restSeconds: try r.int("rest_seconds"))
            var typedPlan = plan
            // AMRAP and Failure goals ("5+", "8+"); files from earlier builds have no column and read as plain targets.
            typedPlan.amrap = try r.bool("target_amrap")
            typedPlan.customTypeID = data.csvSetType(name: r.text("set_type_name"), badge: r.text("set_type_badge"), color: "", countsAs: kind)
            var logged = LoggedSet(plan: typedPlan, variant: data.variant(variantID)!)
            logged.reps = reps; logged.rpe = plan.rpe
            if !r.text("source_fields").isEmpty {
                logged.sourceFields = try decoder.decode([String: String].self, from: Data(r.text("source_fields").utf8))
            }
            logged.id = try r.uuid("set_id") ?? stableID("set|\(sessionExerciseID)|\(data.sessions[s].exercises[e].sets.count)")
            logged.completedAt = r.text("completed_at").isEmpty ? started : try date(r.text("completed_at"), row: r.number)
            data.sessions[s].exercises[e].sets.append(logged)
        }
        for v in data.variants.indices {
            let id = data.variants[v].id
            data.variants[v].sets = data.sessions.flatMap(\.exercises).first(where: { $0.variantID == id })?.sets.map(\.plan) ?? []
        }
        guard !data.sessions.isEmpty else { throw TrainingError.invalid("The CSV has no logged sets.") }
        let warnings = header.contains("ended_at") ? [] : ["Legacy CSV has no workout duration. Exercise types were inferred."]
        return HistoryBundle(content: try data.validated(), warnings: warnings)
    }

    private static func stableID(_ text: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(text.utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
}

public extension TrainingData {
    mutating func createProgramFromHistory(_ bundle: HistoryBundle, name: String) throws {
        let programID = try createProgram(name: name)
        let latest = Dictionary(grouping: bundle.content.sessions, by: { "\($0.programName ?? "")|\($0.name)" }).values.compactMap { $0.max { $0.startedAt < $1.startedAt } }.sorted { $0.name < $1.name }
        var dayMap: [String: UUID] = [:]
        for session in latest {
            let existingNames = program(programID)!.dayIDs.compactMap(routine).map(\.name)
            let dayID = try addDay(to: programID, name: Self.uniqueName(session.name, among: existingNames))
            dayMap["\(session.programName ?? "")|\(session.name)"] = dayID
            let r = routines.firstIndex { $0.id == dayID }!
            routines[r].notes = session.notes
            for item in session.exercises {
                let sourceIDs = [item.variantID] + (bundle.previousVariantIDs[item.variantID] ?? [])
                let mapped = sourceIDs.compactMap { id in historyImports.first { $0.sourceVariantID == id }?.variantID }.first ?? item.variantID
                guard let track = variant(mapped) else { throw TrainingError.invalid("Import the workout history before building its program.") }
                // A plan that a day already uses stays that day's; this day gets its own.
                let taken = routines.contains { $0.slots.contains { $0.variantID == track.id } }
                let planID = taken ? copyPlan(track, label: [program(programID)?.name, routines[r].name].compactMap { $0 }.joined(separator: " · ")) : track.id
                if let index = variants.firstIndex(where: { $0.id == planID }) {
                    // A bodyweight exercise's logged weight is added or assisted load, kept as each set's fixed load.
                    let base = item.mode == .bodyweight ? 0 : item.sets.first(where: { $0.plan.kind == .working || $0.plan.kind == .failure || $0.plan.kind == .myoActivation })?.weight ?? item.sets.first(where: { $0.plan.kind != .warmup })?.weight ?? 0
                    variants[index].workingWeight = base
                    variants[index].sets = item.sets.map { logged in
                        var plan = logged.plan; plan.id = UUID()
                        if let weight = logged.weight, base > 0, plan.load == .fixed {
                            if plan.kind == .warmup || plan.kind == .drop { plan.load = .percent; plan.percent = weight / base * 100 }
                            else if abs(weight - base) < 0.000001 { plan.load = .working }
                        }
                        return plan
                    }
                    for s in variants[index].sets.indices.dropLast() where variants[index].sets[s + 1].kind == .drop { variants[index].sets[s].restSeconds = 0 }
                }
                var slot = RoutineSlot(variantID: planID, group: item.group ?? "")
                slot.groupRestSeconds = item.groupRestSeconds; slot.transitionSeconds = item.transitionSeconds
                routines[r].slots.append(slot)
            }
        }
        // Workouts an earlier build imported are found by the ids it gave them.
        var sourceSessions: [UUID: Session] = [:]
        for session in bundle.content.sessions { for id in bundle.previousSessionIDs[session.id] ?? [] { sourceSessions[id] = session } }
        for session in bundle.content.sessions { sourceSessions[session.id] = session }
        for s in sessions.indices {
            // Workouts that already belong to a day stay with it.
            guard let source = sourceSessions[sessions[s].id], sessions[s].routineID.flatMap(routine) == nil else { continue }
            sessions[s].routineID = dayMap["\(source.programName ?? "")|\(source.name)"]
            sessions[s].programID = programID; sessions[s].programName = program(programID)?.name
        }
        activeProgramID = programID
    }
    /// The bundle's workouts this library does not have yet, under their id now or the id an earlier build gave them.
    func newSessions(in bundle: HistoryBundle) -> [Session] {
        let known = Set(sessions.map(\.id))
        return bundle.content.sessions.filter { !bundle.isImported($0.id, in: known) }
    }

    @discardableResult mutating func importHistory(_ bundle: HistoryBundle) throws -> Int {
        let source = try bundle.content.validated()
        let known = Set(sessions.map(\.id))
        let incoming = source.sessions.filter { !bundle.isImported($0.id, in: known) }
        guard !incoming.isEmpty else { return 0 }
        var next = self
        let priorVariants = Set(next.variants.map(\.id)), priorSessions = Set(next.sessions.map(\.id))
        // Recover identities for CSVs imported before import links were stored.
        let existingSessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        for session in source.sessions where known.contains(session.id) {
            guard let existing = existingSessions[session.id] else { continue }
            for item in session.exercises {
                guard !next.historyImports.contains(where: { $0.sourceVariantID == item.variantID }),
                      let old = existing.exercises.first(where: { $0.id == item.id }) else { continue }
                next.historyImports.append(HistoryImportLink(sourceVariantID: item.variantID, variantID: old.variantID, sourceExerciseID: item.exerciseID, exerciseID: old.exerciseID))
            }
        }
        let neededVariants = Set(incoming.flatMap(\.exercises).map(\.variantID))
        let neededExercises = Set(incoming.flatMap(\.exercises).map(\.exerciseID))
        var exerciseMap: [UUID: UUID] = [:], variantMap: [UUID: UUID] = [:]
        var catalog = next.catalogExercisesNotInLibrary()
        for exercise in source.exercises where neededExercises.contains(exercise.id) {
            let linkedID = next.historyImports.first(where: { $0.sourceExerciseID == exercise.id })?.exerciseID
            if let existing = linkedID.flatMap(next.exercise) ?? next.exercise(exercise.id) ?? ExerciseMatching.match(exercise, among: next.exercises) { exerciseMap[exercise.id] = existing.id }
            // A catalog exercise joins the library with its own id, as it does when picked.
            else if let entry = ExerciseMatching.match(exercise, among: catalog) {
                next.exercises.append(entry); exerciseMap[exercise.id] = entry.id; catalog.removeAll { $0.id == entry.id }
            } else {
                // An id made from the source's, so two devices that import the same file make one exercise for sync.
                let stable = ExternalHistoryCSV.stableID("import|exercise|\(exercise.id)")
                var copy = exercise; copy.id = next.exercise(stable) == nil ? stable : UUID(); next.exercises.append(copy); exerciseMap[exercise.id] = copy.id
                let key = ExerciseCatalog.Key(copy)
                catalog.removeAll { key.covers(ExerciseCatalog.Key($0)) }
            }
        }
        for variant in source.variants where neededVariants.contains(variant.id) {
            let sourceIDs = [variant.id] + (bundle.previousVariantIDs[variant.id] ?? [])
            let link = sourceIDs.compactMap { id in next.historyImports.first { $0.sourceVariantID == id } }.first
            if let link {
                guard link.sourceExerciseID == variant.exerciseID, link.exerciseID == exerciseMap[variant.exerciseID] else { throw TrainingError.invalid("An imported track refers to a different exercise than its previous import.") }
                variantMap[variant.id] = link.variantID
            }
            else if let existing = next.variant(variant.id), existing.exerciseID == exerciseMap[variant.exerciseID] { variantMap[variant.id] = existing.id }
            else {
                let stable = ExternalHistoryCSV.stableID("import|variant|\(variant.id)")
                var copy = variant; copy.id = next.variant(stable) == nil ? stable : UUID(); copy.exerciseID = exerciseMap[variant.exerciseID]!
                copy.substitutionSourceID = nil
                // Logged history carries no rounding or progression step; start from the exercise's unit.
                let unit = next.unit(for: copy.exerciseID)
                copy.rounding = unit.defaultRounding; copy.progression.increment = unit.defaultIncrement
                copy.label = Self.uniqueName(copy.label, among: next.variants.filter { $0.exerciseID == copy.exerciseID }.map(\.label))
                copy.sets = copy.sets.map { value in var plan = value; plan.id = UUID(); return plan }
                next.variants.append(copy); variantMap[variant.id] = copy.id
            }
            if link?.sourceVariantID != variant.id { next.historyImports.append(HistoryImportLink(sourceVariantID: variant.id, variantID: variantMap[variant.id]!, sourceExerciseID: variant.exerciseID, exerciseID: exerciseMap[variant.exerciseID]!)) }
        }
        for var session in incoming {
            session.routineID = nil; session.advancesProgram = nil
            for e in session.exercises.indices {
                session.exercises[e].exerciseID = exerciseMap[session.exercises[e].exerciseID]!; session.exercises[e].variantID = variantMap[session.exercises[e].variantID]!
                if session.exercises[e].muscle?.lowercased() == "other" { session.exercises[e].muscle = nil }
            }
            next.sessions.append(session)
        }
        next.sessions.sort { $0.startedAt < $1.startedAt }
        next.adoptSetTypes(from: source, existingVariants: priorVariants, existingSessions: priorSessions)
        self = try next.validated()
        return incoming.count
    }
}
