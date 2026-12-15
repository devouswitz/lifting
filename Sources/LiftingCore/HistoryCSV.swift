import Foundation

/// For logs without an exercise type, use all the lift's rows. The cases run from
/// weakest to strongest evidence. For example, a single assisted set identifies
/// a bodyweight lift even if its other sets have added weight.
enum ImportedMeasurements: Int {
    case empty, zeroWeight, timed, reps, weighted, assisted

    mutating func include(weight: Double?, reps: Double?, seconds: Double?, meters: Double?) {
        let row: Self
        if let weight, weight < 0 { row = .assisted }
        else if (weight ?? 0) > 0 { row = .weighted }
        else if (reps ?? 0) > 0 { row = .reps }
        else if (seconds ?? 0) > 0 || (meters ?? 0) > 0 { row = .timed }
        else { row = weight == nil ? .empty : .zeroWeight }
        if row.rawValue > rawValue { self = row }
    }

    var mode: ExerciseMode {
        switch self {
        case .empty, .reps, .assisted: return .bodyweight
        case .timed: return .cardio
        case .weighted, .zeroWeight: return .strength
        }
    }
}

/// A cell of an imported file: its column's name and its text.
public struct SourceCell: Equatable, Sendable {
    public var column: String
    public var value: String
    public init(column: String, value: String) { self.column = column; self.value = value }
}

public struct HistoryBundle: Sendable {
    public var content: TrainingData
    public var warnings: [String]
    /// Ids earlier builds gave these workouts, by their id now, so a re-import after an update still skips them.
    public var previousSessionIDs: [UUID: [UUID]]
    /// The date each workout's first row gives, as written, by the workout's id now.
    public var sourceDates: [UUID: SourceCell]
    /// Ids earlier builds gave these tracks, by their id now, so a re-import still logs to the tracks they made.
    public var previousVariantIDs: [UUID: [UUID]]
    /// Ids other imports gave these exercises, by their id now: the logged-set reader's, and, for a lift whose type
    /// the file does not name, its ids under the other types.
    public var previousExerciseIDs: [UUID: [UUID]]
    /// Exercises the file names no type for, by their id now. Their type is read from their sets, which a later
    /// export can change, so one an import already made keeps the library's type.
    public var untypedExercises: Set<UUID>
    /// Workouts the file gives by their day alone, with no time or workout number. Another app can add sets to one
    /// later that day, so a later export of it can hold sets an earlier import of it did not.
    public var dayWorkouts: Set<UUID>
    /// The notes each of the file's exercises had after none of its sets, then after each one, by the exercise's id.
    /// A later export of a day's workout is cut back to the sets the library has with these.
    public var notesBySets: [UUID: [String]]
    public init(content: TrainingData, warnings: [String] = [], previousSessionIDs: [UUID: [UUID]] = [:], sourceDates: [UUID: SourceCell] = [:],
                previousVariantIDs: [UUID: [UUID]] = [:], previousExerciseIDs: [UUID: [UUID]] = [:], untypedExercises: Set<UUID> = [],
                dayWorkouts: Set<UUID> = [], notesBySets: [UUID: [String]] = [:]) {
        self.content = content; self.warnings = warnings; self.previousSessionIDs = previousSessionIDs; self.sourceDates = sourceDates
        self.previousVariantIDs = previousVariantIDs; self.previousExerciseIDs = previousExerciseIDs; self.untypedExercises = untypedExercises
        self.dayWorkouts = dayWorkouts; self.notesBySets = notesBySets
    }
    /// The id the file gives an exercise, then the ids earlier builds gave it.
    func sourceIDs(ofExercise id: UUID) -> [UUID] { [id] + previousExerciseIDs[id, default: []] }
    /// The id the file gives a track, then the ids earlier builds gave it.
    func sourceIDs(ofTrack id: UUID) -> [UUID] { [id] + previousVariantIDs[id, default: []] }
    /// The notes the file gives `item`, one of its exercises, once its first `count` sets are logged.
    func notes(of item: SessionExercise, afterSets count: Int) -> String {
        guard let notes = notesBySets[item.id] else { return item.notes }
        return notes[min(count, notes.count - 1)]
    }

    /// The library workout each of the file's workouts already is, by the file's workout id: the one under its id now,
    /// or one under an id an earlier build gave it that started at the same time or was imported from rows giving
    /// the same date. Build 46 keyed another app's workout by its number alone, which a workout from another app
    /// can share. Preview, import and program building all ask this.
    public func libraryIDs(in library: TrainingData) -> [UUID: UUID] {
        let workouts = Dictionary(uniqueKeysWithValues: library.sessions.map { ($0.id, $0) })
        var found: [UUID: UUID] = [:]
        for session in content.sessions {
            if workouts[session.id] != nil { found[session.id] = session.id; continue }
            let date = sourceDates[session.id]
            found[session.id] = previousSessionIDs[session.id, default: []].first { id in
                guard let earlier = workouts[id] else { return false }
                return earlier.startedAt == session.startedAt || date.map(earlier.wasImported(from:)) == true
            }
        }
        return found
    }
}

extension Session {
    /// Whether one of the rows this workout was imported from holds `cell`.
    func wasImported(from cell: SourceCell) -> Bool {
        exercises.contains { $0.sets.contains { $0.sourceFields?[cell.column].map(ExternalHistoryCSV.cellText) == cell.value } }
    }

    /// Stands each place (`SessionExercise.place`) that stood in no day's place in the first unused slot of `slots`
    /// made from one of its cards' tracks, in order, with every card of the place, so a workout placed on a day built
    /// from workouts like it departs from the day only where it differs (`planChanges`).
    mutating func takeSlots(_ slots: [(track: UUID, slot: UUID)]) {
        var free = slots
        for e in exercises.indices where exercises[e].slotID == nil {
            let parts = placeParts(of: e)
            guard parts.first == e,
                  let next = free.firstIndex(where: { slot in parts.contains { exercises[$0].variantID == slot.track } }) else { continue }
            let slot = free.remove(at: next).slot
            for part in parts { exercises[part].slotID = slot }
        }
    }

    /// How `file`, a later export's copy of this day's workout, continues it. `track` gives the library track a
    /// file's track is, if any, and `notes` the notes the file gives one of its exercises after a number of its sets.
    func continuation(in file: Session, track: (UUID) -> UUID?, notes: (SessionExercise, Int) -> String) -> DayContinuation {
        let continues = file.exercises.map { item in
            track(item.variantID).flatMap { id in exercises.firstIndex { $0.variantID == id && $0.group == item.group } }
        }
        let pairs = zip(file.exercises, continues).compactMap { item, e in e.map { (file: item, library: exercises[$0]) } }
        let addsSets = continues.contains(nil) || pairs.contains { $0.file.sets.count > $0.library.sets.count }
        guard addsSets else { return .unchanged }
        // An exercise logged later that day comes after the ones the day has. One the file has before or between them
        // was taken out of the day since its import.
        if let last = continues.lastIndex(where: { $0 != nil }), continues[..<last].contains(nil) { return .differs }
        // The file's workout as far as this one goes, stored as an import stores it, on the day and slots it was placed on.
        var earlier = file
        earlier.id = id; earlier.routineID = routineID; earlier.programID = programID; earlier.programName = programName; earlier.advancesProgram = advancesProgram
        earlier.exercises = pairs.map { item, had in
            var cut = item.stored(exercise: had.exerciseID, track: had.variantID, mode: had.mode)
            cut.slotID = had.slotID
            cut.sets = Array(cut.sets.prefix(had.sets.count))
            cut.notes = notes(item, had.sets.count)
            return cut
        }
        // The import changes only the lift and track of an exercise it adds, so this day has the ids the import's will.
        guard ExternalHistoryCSV.sameImportedWorkout(self, earlier), pairs.allSatisfy({ $0.library.keepsSetPlaces(in: $0.file) }),
              continued(by: file, continues: continues, new: { $0 }).hasDistinctIDs else { return .differs }
        return .continues(continues)
    }

    /// This day's workout with what `file`, a later export of it, adds (`continuation`), in the file's order: the
    /// later sets of each exercise it continues, with the file's notes for it, and each exercise new to the day, as
    /// `new` stores it.
    func continued(by file: Session, continues: [Int?], new: (SessionExercise) -> SessionExercise) -> Session {
        var day = self
        day.exercises = zip(file.exercises, continues).map { item, e in
            guard let e else { return new(item) }
            var continued = exercises[e]
            if item.sets.count > continued.sets.count {
                continued.notes = item.notes
                continued.sets += item.sets.dropFirst(continued.sets.count)
            }
            return continued
        }
        return day
    }

    /// Whether no two exercises of the workout, and no two sets of one exercise, share an id, as a library requires.
    var hasDistinctIDs: Bool {
        Set(exercises.map(\.id)).count == exercises.count && exercises.allSatisfy { Set($0.sets.map(\.id)).count == $0.sets.count }
    }
}

/// How a file's copy of a day's workout stands against the library's.
enum DayContinuation {
    /// It holds no set the library's lacks.
    case unchanged
    /// The library's is the file's with its later sets taken out. For each of the file's exercises, the index of the
    /// library workout's exercise it continues; nil for one new to the workout.
    case continues([Int?])
    /// It holds sets the library's lacks, but the library's is not the file's with those taken out, as when it was
    /// edited since its import.
    case differs
}

/// What importing a file adds to a library.
public struct HistoryAdditions {
    /// The file's workouts the library does not have yet (`HistoryBundle.libraryIDs(in:)`).
    public let workouts: [Session]
    /// A day's workout the library has that a later export continues (`HistoryBundle.dayWorkouts`): the library's id,
    /// the file's copy, and the exercise each of its exercises continues.
    typealias Day = (libraryID: UUID, file: Session, continues: [Int?])
    let days: [Day]
    /// The sets the file adds to day workouts the library has.
    public let daySets: Int
    /// Day workouts the library has whose later sets the import leaves out, because the library's copy differs.
    public let daysLeftOut: Int
    /// Links for tracks imported before links were stored, recovered from their workouts.
    let recoveredLinks: [HistoryImportLink]
    /// The link of each source track: the stored ones, then the recovered ones.
    let links: [UUID: HistoryImportLink]
    public var isEmpty: Bool { workouts.isEmpty && days.isEmpty }
}

public enum HistoryCSV {
    public static let headers = ["date", "workout", "exercise", "variant", "variant_id", "kind", "weight_kg", "reps", "seconds", "meters", "rpe", "notes", "session_id", "ended_at", "workout_notes", "exercise_id", "mode", "muscle", "equipment", "session_exercise_id", "set_id", "recurring_notes", "rest_seconds", "exercise_rest_seconds", "completed_at", "program_id", "program_name", "target_reps", "target_rep_ceiling", "group", "group_rest_seconds", "transition_seconds", "secondary_muscles", "source_fields", "set_type_name", "set_type_badge", "active_kcal", "average_heart_rate", "health_source", "pause_intervals", "target_amrap", "weight_unit", "out_of_group", "target_rpe"]
    public static func export(_ data: TrainingData) -> Data {
        // Times are written with this device's offset, so a spreadsheet shows the day a workout was done on.
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; format.timeZone = .current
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
                    row += [set.weight.map { String($0) } ?? "", set.repCount.map { $0.rounded(.down) == $0 && abs($0) < 1e9 ? String(Int($0)) : String($0) } ?? "", set.seconds.map { String($0) } ?? "", set.meters.map { String($0) } ?? "", set.rpe.map { String($0) } ?? "", exercise.notes]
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
                    row.append(set.plan.outOfGroup == true ? "true" : "")
                    row.append(set.plan.rpe.map { String($0) } ?? "")
                    rows.append(row)
                }
            }
        }
        return CSVCodec.byteOrderMark + CSVCodec.render(rows)
    }

    /// The columns every logged-set CSV has.
    static let requiredColumns: Set<String> = ["date", "workout", "exercise", "weight_kg"]

    /// A file's columns by the names this reader reads them under; it refuses a file without the required columns.
    static func columns(_ titles: [String]) throws -> [String: Int] {
        let header = titles.map(CSVImport.columnKey)
        try CSVCodec.requireDistinctColumns(header, titles: titles)
        guard requiredColumns.isSubset(of: header) else { throw TrainingError.invalid("Use a Setform day/program CSV or logged-set CSV with date, workout, exercise, and weight_kg columns.") }
        return Dictionary(uniqueKeysWithValues: zip(header, header.indices))
    }

    /// The ids this reader gives what a row logs: the ones its id columns give, else ones made from its cells as
    /// written. Build 46 read a file with the required columns with this reader when it could, so the column mapper
    /// gives these as earlier ids.
    struct RowIDs {
        let session: UUID, exercise: UUID, variant: UUID
        init(_ row: CSVRow) throws {
            session = try row.uuid("session_id") ?? ExternalHistoryCSV.stableID("session|\(row.text("date"))|\(row.text("workout"))")
            exercise = try HistoryCSV.exerciseID(of: row)
            variant = try row.uuid("variant_id") ?? ExternalHistoryCSV.stableID("variant|\(exercise)|\(HistoryCSV.label(of: row))")
        }
    }
    /// The row's lift alone, for inferring each lift's type before the rows are read.
    static func exerciseID(of row: CSVRow) throws -> UUID {
        try row.uuid("exercise_id") ?? ExternalHistoryCSV.stableID("exercise|\(row.text("exercise"))|\(row.text("equipment"))")
    }
    /// A track's name: the row's variant, else its workout.
    static func label(of row: CSVRow) -> String { row.text("variant").isEmpty ? row.text("workout") : row.text("variant") }

    public static func decode(_ bytes: Data) throws -> HistoryBundle {
        let table = try CSVCodec.parse(bytes)
        let columns = try Self.columns(table[0])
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
        let rows = table.dropFirst().enumerated().lazy.map { CSVRow(columns: columns, fields: $0.element, number: $0.offset + 2) }
        var inferred: [UUID: ImportedMeasurements] = [:]
        for row in rows where row.text("mode").isEmpty {
            try inferred[Self.exerciseID(of: row), default: .empty].include(
                weight: row.double("weight_kg", minimum: -10_000_000), reps: row.double("reps"),
                seconds: row.double("seconds"), meters: row.double("meters"))
        }
        var data = TrainingData()
        // A file may interleave workouts. Resolve each row by id without
        // scanning all earlier workouts twice for every set.
        var sessionIndices: [UUID: Int] = [:]
        var variantIndices: [UUID: Int] = [:]
        var exerciseIndices: [UUID: Int] = [:]
        for r in rows {
            let name = r.text("exercise"), workout = r.text("workout")
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !workout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TrainingError.invalid("Missing exercise or workout on row \(r.number).") }
            let started = try date(r.text("date"), row: r.number)
            let ended = r.text("ended_at").isEmpty ? started : try date(r.text("ended_at"), row: r.number)
            let pauses = r.text("pause_intervals").isEmpty ? nil : try decoder.decode([PauseInterval].self, from: Data(r.text("pause_intervals").utf8)).map(\.interval)
            let ids = try RowIDs(r)
            let sessionID = ids.session, exerciseID = ids.exercise
            let mode: ExerciseMode
            if r.text("mode").isEmpty { mode = inferred[exerciseID]?.mode ?? .strength }
            else { guard let parsed = ExerciseMode(rawValue: r.text("mode")) else { throw TrainingError.invalid("Invalid mode on row \(r.number).") }; mode = parsed }
            let lift: Int
            if let index = exerciseIndices[exerciseID] {
                lift = index
            } else {
                let exercise = Exercise(id: exerciseID, name: name, muscle: r.choice("muscle", default: "Other"), equipment: r.text("equipment"), mode: mode)
                // Files from builds 27 and 28 may name a lift's own unit; every lift now reads in the app's.
                _ = try r.weightUnit("weight_unit")
                lift = data.exercises.count
                exerciseIndices[exerciseID] = lift
                data.exercises.append(exercise)
            }
            let label = Self.label(of: r), variantID = ids.variant
            let recurring = r.text("recurring_notes")
            let rest = try r.int("exercise_rest_seconds") ?? 90
            let v: Int
            if let index = variantIndices[variantID] {
                v = index
                guard data.variants[v].exerciseID == exerciseID else { throw TrainingError.invalid("Conflicting variant on row \(r.number).") }
            } else {
                v = data.variants.count
                variantIndices[variantID] = v
                data.variants.append(Variant(id: variantID, exerciseID: exerciseID, label: label, restSeconds: rest, notes: recurring, sets: []))
            }
            let programID = try r.uuid("program_id")
            let programName = r.text("program_name").isEmpty ? nil : r.text("program_name")
            let s: Int
            if let index = sessionIndices[sessionID] {
                s = index
                let existing = data.sessions[s]
                guard existing.name == workout, existing.startedAt == started, existing.endedAt == ended, existing.notes == r.text("workout_notes"), existing.programID == programID, existing.programName == programName, existing.pauses == pauses else { throw TrainingError.invalid("Conflicting workout details on row \(r.number).") }
            } else {
                var session = Session(id: sessionID, name: workout, startedAt: started, endedAt: ended); session.notes = r.text("workout_notes"); session.programID = programID; session.programName = programName
                session.pauses = pauses
                let kcal = try r.double("active_kcal", maximum: 100_000), heartRate = try r.double("average_heart_rate", maximum: 300)
                if kcal != nil || heartRate != nil { session.health = HealthLink(sourceName: String(r.text("health_source").prefix(200)), activeKcal: kcal, averageHeartRate: heartRate.flatMap { (20...300).contains($0) ? $0 : nil }) }
                s = data.sessions.count
                sessionIndices[sessionID] = s
                data.sessions.append(session)
            }
            let sessionExerciseID = try r.uuid("session_exercise_id") ?? ExternalHistoryCSV.stableID("session-exercise|\(sessionID)|\(variantID)")
            let e: Int
            if let index = data.sessions[s].exercises.firstIndex(where: { $0.id == sessionExerciseID }) {
                e = index
                let existing = data.sessions[s].exercises[e]
                guard existing.exerciseID == exerciseID, existing.variantID == variantID, existing.name == name, existing.mode == mode,
                      existing.label == label, existing.notes == r.text("notes"), existing.recurringNotes == recurring,
                      existing.restSeconds == rest else { throw TrainingError.invalid("Conflicting exercise details on row \(r.number).") }
            } else {
                var item = SessionExercise(variant: data.variants[v], exercise: data.exercises[lift])
                item.id = sessionExerciseID; item.name = name; item.mode = mode; item.label = label; item.notes = r.text("notes"); item.sets = []
                item.recurringNotes = recurring; item.restSeconds = rest
                item.group = r.text("group").isEmpty ? nil : r.text("group"); item.groupRestSeconds = try r.int("group_rest_seconds"); item.transitionSeconds = try r.int("transition_seconds")
                item.muscle = r.choice("muscle", default: "Other"); item.secondaryMuscles = r.list("secondary_muscles")
                e = data.sessions[s].exercises.count
                data.sessions[s].exercises.append(item)
            }
            guard let kind = SetKind(rawValue: r.choice("kind", default: "working")) else { throw TrainingError.invalid("Invalid kind on row \(r.number).") }
            let weight = try r.double("weight_kg", minimum: -10_000_000), reps = try r.double("reps")
            let targetReps = columns["target_reps"] != nil ? try r.int("target_reps") : reps.map { Int($0.rounded(.down)) }
            // Files from earlier builds have one RPE column, read as both the target and the RPE logged.
            let rpe = try r.double("rpe", maximum: 10), targetRPE = columns["target_rpe"] != nil ? try r.double("target_rpe", maximum: 10) : rpe
            let plan = SetPlan(kind: kind, load: weight == nil ? .none : .fixed, fixedWeight: weight ?? 0, reps: targetReps, repCeiling: try r.int("target_rep_ceiling"), seconds: try r.double("seconds"), meters: try r.double("meters"), rpe: targetRPE, restSeconds: try r.int("rest_seconds"))
            var typedPlan = plan
            // AMRAP and Failure goals ("5+", "8+"); files from earlier builds have no column and read as plain targets.
            typedPlan.amrap = try r.bool("target_amrap")
            // A set done on its own in a superset or circuit; files from earlier builds have no column.
            if try r.bool("out_of_group") { typedPlan.outOfGroup = true }
            typedPlan.customTypeID = data.csvSetType(name: r.text("set_type_name"), badge: r.text("set_type_badge"), color: "", countsAs: kind)
            var logged = LoggedSet(plan: typedPlan, variant: data.variants[v])
            logged.repCount = reps; logged.rpe = rpe
            if !r.text("source_fields").isEmpty {
                logged.sourceFields = try decoder.decode([String: String].self, from: Data(r.text("source_fields").utf8))
            }
            logged.id = try r.uuid("set_id") ?? ExternalHistoryCSV.stableID("set|\(sessionExerciseID)|\(data.sessions[s].exercises[e].sets.count)")
            logged.completedAt = r.text("completed_at").isEmpty ? started : try date(r.text("completed_at"), row: r.number)
            data.sessions[s].exercises[e].sets.append(logged)
        }
        // History keeps the snapshot from each workout. A new library or program starts
        // from the latest settings, even when the file was sorted oldest first.
        var latestLifts: [UUID: Date] = [:]
        var latestTracks: [UUID: Date] = [:]
        for session in data.sessions {
            for item in session.exercises {
                if let lift = exerciseIndices[item.exerciseID], session.startedAt > latestLifts[item.exerciseID] ?? .distantPast {
                    latestLifts[item.exerciseID] = session.startedAt
                    data.exercises[lift].name = item.name
                    data.exercises[lift].mode = item.mode
                    data.exercises[lift].muscle = item.muscle ?? "Other"
                    data.exercises[lift].secondaryMuscles = item.secondaryMuscles
                }
                if let v = variantIndices[item.variantID], session.startedAt > latestTracks[item.variantID] ?? .distantPast {
                    latestTracks[item.variantID] = session.startedAt
                    data.variants[v].label = item.label
                    data.variants[v].notes = item.recurringNotes
                    data.variants[v].restSeconds = item.restSeconds
                    data.variants[v].sets = item.sets.map(\.plan)
                    data.variants[v].workingWeight = item.importedWorkingWeight
                }
            }
        }
        guard !data.sessions.isEmpty else { throw TrainingError.invalid("The CSV has no logged sets.") }
        let warnings = columns["ended_at"] != nil ? [] : ["Legacy CSV has no workout duration. Exercise types were inferred."]
        return HistoryBundle(content: try data.validated(), warnings: warnings, untypedExercises: Set(inferred.keys))
    }
}

extension SessionExercise {
    /// The working weight an imported workout gives its track: its first weighted working, failure or MYO
    /// activation set's weight, not a back-off or drop after it, else its first weighted set that is not a warm-up,
    /// and never below zero. A bodyweight lift's logged weight is added or assisted load, kept on each set, so its
    /// track has none.
    var importedWorkingWeight: Double {
        guard mode != .bodyweight else { return 0 }
        let weighted = sets.filter { $0.weight != nil }
        let weight = weighted.first { [.working, .failure, .myoActivation].contains($0.plan.kind) }?.weight ?? weighted.first { $0.plan.kind != .warmup }?.weight
        return max(0, weight ?? 0)
    }
}

private extension Variant {
    /// Keep the logged load if a percentage would round to a different weight with this
    /// library's units, increment or plates. A drop is a percentage of the working weight. `setTypes` gives this
    /// library's custom type for each of the file's.
    mutating func takeImportedSets(_ item: SessionExercise, plates: PlateSet?, setTypes: [UUID: UUID]) {
        let first = item.sets.first { $0.plan.kind != .warmup && $0.weight != nil }?.weight
        workingWeight = item.importedWorkingWeight
        sets = item.sets.map { logged in
            var plan = logged.plan
            plan.id = UUID(); plan.customTypeID = plan.customTypeID.flatMap { setTypes[$0] }
            if let weight = logged.weight, plan.load == .fixed, workingWeight > 0 {
                if plan.kind == .warmup || plan.kind == .drop {
                    let base = plan.kind == .warmup ? first ?? workingWeight : workingWeight
                    if weight > 0, base > 0 {
                        var relative = plan
                        relative.load = .percent
                        relative.percent = weight / base * 100
                        if relative.isValid, let resolved = relative.resolvedWeight(working: base, increment: rounding, plates: plates),
                           abs(resolved - weight) < 0.000001 { plan = relative }
                    }
                } else if abs(weight - workingWeight) < 0.000001 { plan.load = .working }
            }
            return plan
        }
        for s in sets.indices.dropLast() where sets[s + 1].kind == .drop { sets[s].restSeconds = 0 }
    }
}

public extension TrainingData {
    mutating func createProgramFromHistory(_ bundle: HistoryBundle, name: String) throws {
        let programID = try createProgram(name: name)
        let latest = Dictionary(grouping: bundle.content.sessions, by: { "\($0.programName ?? "")|\($0.name)" }).values.compactMap { $0.max { $0.startedAt < $1.startedAt } }.sorted { $0.name < $1.name }
        var dayMap: [String: UUID] = [:], dayNames = Set<String>()
        // Each day's slots in order, with the library track each was built from.
        var daySlots: [UUID: [(track: UUID, slot: UUID)]] = [:]
        let links = Dictionary(historyImports.map { ($0.sourceVariantID, $0.variantID) }, uniquingKeysWith: { first, _ in first })
        let tracks = Dictionary(variants.indices.map { (variants[$0].id, $0) }, uniquingKeysWith: { first, _ in first })
        let setTypes = localSetTypes(for: bundle.content)
        var used = Set(routines.flatMap(\.slots).map(\.variantID))
        for session in latest {
            let dayID = try addDay(to: programID, name: Self.reserveName(session.name, in: &dayNames))
            dayMap["\(session.programName ?? "")|\(session.name)"] = dayID
            let r = routines.firstIndex { $0.id == dayID }!
            routines[r].notes = session.notes
            for item in session.exercises {
                let mapped = bundle.sourceIDs(ofTrack: item.variantID).compactMap { links[$0] }.first ?? item.variantID
                guard let original = tracks[mapped] else { throw TrainingError.invalid("Import the workout history before building its program.") }
                // A plan that a day already uses stays that day's; this day gets its own.
                let index: Int
                if used.insert(mapped).inserted { index = original }
                else {
                    index = variants.endIndex
                    copyPlan(variants[original], label: [program(programID)?.name, routines[r].name].compactMap { $0 }.joined(separator: " · "))
                }
                let plates = plateSet(for: variants[index].exerciseID)
                variants[index].takeImportedSets(item, plates: plates, setTypes: setTypes)
                var slot = RoutineSlot(variantID: variants[index].id, group: item.group ?? "")
                slot.groupRestSeconds = item.groupRestSeconds; slot.transitionSeconds = item.transitionSeconds
                routines[r].slots.append(slot)
                daySlots[dayID, default: []].append((mapped, slot.id))
            }
        }
        // The file's workout each library workout is, an earlier build's import of it included.
        let found = bundle.libraryIDs(in: self)
        var sourceSessions: [UUID: Session] = [:]
        for session in bundle.content.sessions { if let id = found[session.id] { sourceSessions[id] = session } }
        for s in sessions.indices {
            // Workouts that already belong to a day stay with it.
            guard let source = sourceSessions[sessions[s].id], sessions[s].routineID.flatMap(routine) == nil,
                  let dayID = dayMap["\(source.programName ?? "")|\(source.name)"] else { continue }
            sessions[s].routineID = dayID
            sessions[s].takeSlots(daySlots[dayID] ?? [])
            sessions[s].programID = programID; sessions[s].programName = program(programID)?.name
        }
        activeProgramID = programID
    }
    /// What importing `bundle` adds: the workouts this library does not have, and the sets a later export adds to a
    /// day's workout it has, while that workout is still as an import left it. Preview and import both ask this.
    func historyAdditions(in bundle: HistoryBundle) -> HistoryAdditions {
        let found = bundle.libraryIDs(in: self)
        let existing = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
        var links = Dictionary(historyImports.map { ($0.sourceVariantID, $0) }, uniquingKeysWith: { first, _ in first })
        // Recover identities for CSVs imported before import links were stored.
        var recovered: [HistoryImportLink] = []
        for session in bundle.content.sessions {
            guard let library = existing[session.id] else { continue }
            for item in session.exercises {
                guard links[item.variantID] == nil, let old = library.exercises.first(where: { $0.id == item.id }) else { continue }
                let link = HistoryImportLink(sourceVariantID: item.variantID, variantID: old.variantID, sourceExerciseID: item.exerciseID, exerciseID: old.exerciseID)
                recovered.append(link); links[link.sourceVariantID] = link
            }
        }
        var days: [HistoryAdditions.Day] = [], daySets = 0, daysLeftOut = 0
        for file in bundle.content.sessions where bundle.dayWorkouts.contains(file.id) {
            guard let id = found[file.id], let library = existing[id] else { continue }
            switch library.continuation(in: file, track: { bundle.sourceIDs(ofTrack: $0).lazy.compactMap { links[$0]?.variantID }.first },
                                        notes: bundle.notes(of:afterSets:)) {
            case .unchanged: break
            case .continues(let continues):
                days.append((id, file, continues))
                daySets += file.exercises.flatMap(\.sets).count - library.exercises.flatMap(\.sets).count
            case .differs: daysLeftOut += 1
            }
        }
        return HistoryAdditions(workouts: bundle.content.sessions.filter { found[$0.id] == nil }, days: days, daySets: daySets,
                                daysLeftOut: daysLeftOut, recoveredLinks: recovered, links: links)
    }

    /// Adds `historyAdditions(in:)` to the library and returns the number of workouts it added.
    @discardableResult mutating func importHistory(_ bundle: HistoryBundle) throws -> Int {
        let source = try bundle.content.validated()
        let additions = historyAdditions(in: bundle), incoming = additions.workouts
        guard !additions.isEmpty else { return 0 }
        let known = Set(sessions.map(\.id))
        var next = self
        let priorVariants = Set(next.variants.map(\.id))
        next.historyImports += additions.recoveredLinks
        var links = additions.links
        func addLink(_ link: HistoryImportLink) {
            next.historyImports.append(link)
            links[link.sourceVariantID] = link
        }
        // The file's exercises the import stores whole: every one of a new workout, and those new to a day's workout.
        let whole = incoming.flatMap(\.exercises) + additions.days.flatMap { day in zip(day.file.exercises, day.continues).filter { $0.1 == nil }.map(\.0) }
        let neededVariants = Set(whole.map(\.variantID))
        let neededExercises = Set(whole.map(\.exerciseID))
        var exerciseMap: [UUID: UUID] = [:], variantMap: [UUID: UUID] = [:]
        // An exercise whose type the file does not name keeps the type the library has for the exercise an import of
        // it made, under any type: the new workouts take that type.
        var keptTypes: [UUID: ExerciseMode] = [:]
        var catalog = next.catalogExercisesNotInLibrary()
        for exercise in source.exercises where neededExercises.contains(exercise.id) {
            let made = bundle.sourceIDs(ofExercise: exercise.id).lazy.compactMap(next.importedExercise).first
            if bundle.untypedExercises.contains(exercise.id), let made { keptTypes[exercise.id] = made.mode }
            if let existing = made ?? ExerciseMatching.match(exercise, among: next.exercises) { exerciseMap[exercise.id] = existing.id }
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
        var trackOwners: [UUID: UUID] = [:], labels: [UUID: Set<String>] = [:]
        for track in next.variants {
            trackOwners[track.id] = track.exerciseID
            labels[track.exerciseID, default: []].insert(track.label.lowercased())
        }
        for variant in source.variants where neededVariants.contains(variant.id) {
            let link = bundle.sourceIDs(ofTrack: variant.id).compactMap { links[$0] }.first
            if let link {
                guard bundle.sourceIDs(ofExercise: variant.exerciseID).contains(link.sourceExerciseID), link.exerciseID == exerciseMap[variant.exerciseID] else { throw TrainingError.invalid("An imported track refers to a different exercise than its previous import.") }
                variantMap[variant.id] = link.variantID
            }
            else if let owner = trackOwners[variant.id], owner == exerciseMap[variant.exerciseID] { variantMap[variant.id] = variant.id }
            else {
                let stable = ExternalHistoryCSV.stableID("import|variant|\(variant.id)")
                var copy = variant; copy.id = trackOwners[stable] == nil ? stable : UUID(); copy.exerciseID = exerciseMap[variant.exerciseID]!
                copy.substitutionSourceID = nil
                // Logged history carries no rounding or progression step; start from the exercise's unit.
                let unit = next.unit(for: copy.exerciseID)
                copy.rounding = unit.defaultRounding; copy.progression.increment = unit.defaultIncrement
                copy.label = Self.reserveName(copy.label, in: &labels[copy.exerciseID, default: []])
                copy.sets = copy.sets.map { value in var plan = value; plan.id = UUID(); return plan }
                trackOwners[copy.id] = copy.exerciseID
                next.variants.append(copy); variantMap[variant.id] = copy.id
            }
            if link?.sourceVariantID != variant.id { addLink(HistoryImportLink(sourceVariantID: variant.id, variantID: variantMap[variant.id]!, sourceExerciseID: variant.exerciseID, exerciseID: exerciseMap[variant.exerciseID]!)) }
        }
        func mapped(_ item: SessionExercise) -> SessionExercise {
            item.stored(exercise: exerciseMap[item.exerciseID]!, track: variantMap[item.variantID]!, mode: keptTypes[item.exerciseID])
        }
        for var session in incoming {
            session.routineID = nil; session.advancesProgram = nil
            session.exercises = session.exercises.map(mapped)
            next.sessions.append(session)
        }
        for day in additions.days {
            let s = next.sessions.firstIndex { $0.id == day.libraryID }!
            next.sessions[s] = next.sessions[s].continued(by: day.file, continues: day.continues, new: mapped)
        }
        next.sessions.sort { $0.startedAt < $1.startedAt }
        next.adoptSetTypes(from: source, existingVariants: priorVariants, existingSessions: known)
        self = try next.validated()
        return incoming.count
    }

    /// The exercise an import of the source exercise `id` made: the one its link names, else one with that id.
    private func importedExercise(_ id: UUID) -> Exercise? {
        historyImports.first { $0.sourceExerciseID == id }.flatMap { exercise($0.exerciseID) } ?? exercise(id)
    }
}

private extension SessionExercise {
    /// The exercise as an import stores it: under the library's exercise and track, in the type the library keeps
    /// for it if any. A muscle of Other is none of its own, so the exercise's shows.
    func stored(exercise: UUID, track: UUID, mode: ExerciseMode?) -> SessionExercise {
        var copy = self
        copy.exerciseID = exercise; copy.variantID = track
        if let mode { copy.mode = mode }
        if copy.muscle?.lowercased() == "other" { copy.muscle = nil }
        return copy
    }

    /// Whether each set this exercise shares with `file`, a later export's copy of it, is where the file has it. A set
    /// deleted since the import moves the sets after it, so the file's sets past this exercise's are not all new. A
    /// file that gives the sets other ids, as after the lift's type changed, shares none, and their values decide.
    func keepsSetPlaces(in file: SessionExercise) -> Bool {
        let places = Dictionary(file.sets.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return sets.indices.allSatisfy { i in places[sets[i].id].map { $0 == i } ?? true }
    }
}
