import Foundation
import CryptoKit

public enum ImportField: String, CaseIterable, Identifiable, Sendable {
    case date, workout, exercise, mode, weight, weightUnit, reps, repMaximum, seconds, distance, distanceUnit, rpe, kind, setIndex, notes, workoutNotes, endedAt, workoutDuration, program, muscle, equipment, group, sessionID
    public var id: Self { self }
    public var title: String {
        switch self {
        case .date: return "Date / start time"
        case .workout: return "Workout name"
        case .exercise: return "Exercise"
        case .mode: return "Exercise type"
        case .rpe: return "RPE"
        case .weightUnit: return "Weight unit"
        case .repMaximum: return "Maximum reps"
        case .seconds: return "Set duration"
        case .distanceUnit: return "Distance unit"
        case .kind: return "Set type"
        case .setIndex: return "Set number"
        case .notes: return "Exercise notes"
        case .workoutNotes: return "Workout notes"
        case .endedAt: return "End time"
        case .workoutDuration: return "Workout duration"
        case .sessionID: return "Workout ID"
        default: return rawValue.capitalized
        }
    }
}

public struct ExternalCSVOptions: Sendable {
    public var source: String
    public var columns: [ImportField: String]
    public var weightUnit: WeightUnit = .kg
    public var distanceUnit: String = "m"
    public var timeUnit: String = "s"
    public var dateFormat: String = ""
    public var programName: String = ""
    public init(source: String = "CSV", columns: [ImportField: String] = [:]) { self.source = source; self.columns = columns }

    /// Maps a field to a column. A weight or distance unit read from a column's name follows the column when it
    /// changes, as it was read when the file opened; a unit chosen for a column whose name gives none stays.
    public mutating func map(_ field: ImportField, to column: String?, appUnit: WeightUnit) {
        let previous = columns[field]
        columns[field] = column
        switch field {
        case .weight:
            if let unit = Self.weightUnit(named: column) { weightUnit = unit }
            else if Self.weightUnit(named: previous) != nil { weightUnit = appUnit }
        case .distance:
            if let unit = Self.distanceUnit(named: column) { distanceUnit = unit }
            else if Self.distanceUnit(named: previous) != nil { distanceUnit = "m" }
        default: break
        }
    }

    /// The unit a column's name gives, as in Weight (lb); nil when it gives none.
    public static func weightUnit(named column: String?) -> WeightUnit? {
        let name = ExternalHistoryCSV.normalized(column ?? "")
        return name.contains("lb") || name.contains("pound") ? .lb : name.contains("kg") || name.contains("kilogram") ? .kg : nil
    }
    static func distanceUnit(named column: String?) -> String? {
        let name = ExternalHistoryCSV.normalized(column ?? "")
        return name.contains("km") ? "km" : name.contains("mile") ? "mi" : nil
    }
}

public enum ExternalHistoryCSV {
    /// Show exactly the columns the decoder will use. A blank spreadsheet
    /// header needs its rows to distinguish padding from an unnamed column.
    public static func mappingHeaders(_ bytes: Data) throws -> [String] {
        var names = try CSVCodec.header(bytes)
        if names.contains(where: { $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            names = try CSVCodec.parse(bytes)[0]
        }
        try CSVCodec.requireDistinctColumns(names, titles: names)
        return names
    }

    public static func normalized(_ value: String) -> String { value.lowercased().filter { $0.isLetter || $0.isNumber } }
    /// The column names each field is found under, in order of preference.
    static let aliases: [ImportField: [String]] = [
        .date: ["start_time", "date", "started_at", "start", "timestamp"], .workout: ["title", "workout_name", "workout", "routine", "day"],
        .exercise: ["exercise_title", "exercise_name", "exercise", "movement"], .weight: ["weight_kg", "weight_kgs", "weight_kilograms", "weight_lb", "weight_lbs", "weight_pounds", "weight", "load"],
        .mode: ["exercise_type", "exercise_mode", "mode"],
        .weightUnit: ["weight_unit", "weight_units", "unit"], .reps: ["reps", "repetitions", "rep_min", "min_reps"], .repMaximum: ["rep_max", "max_reps", "rep_ceiling"],
        .seconds: ["duration_seconds", "duration_sec", "duration_secs", "seconds", "time", "time_seconds", "time_sec", "set_duration"], .distance: ["distance_km", "distance_miles", "distance_meters", "distance_m", "distance", "meters"], .distanceUnit: ["distance_unit", "distance_units"],
        .rpe: ["rpe"], .kind: ["set_type", "kind", "type", "set_order"], .setIndex: ["set_index", "set_order", "set_number", "set"],
        .notes: ["exercise_notes", "notes", "comment"], .workoutNotes: ["description", "workout_notes", "session_notes"],
        .endedAt: ["end_time", "ended_at", "end"], .workoutDuration: ["workout_duration", "duration"], .program: ["program", "program_name", "plan"],
        .muscle: ["muscle", "muscle_group", "category"], .equipment: ["equipment"], .group: ["superset_id", "superset", "group", "circuit"], .sessionID: ["workout_id", "session_id"]
    ]
    public static func detect(_ headers: [String]) -> ExternalCSVOptions {
        let lookup = Dictionary(headers.map { (normalized($0), $0) }, uniquingKeysWith: { first, _ in first })
        var options = ExternalCSVOptions()
        if lookup["exercisetitle"] != nil && lookup["starttime"] != nil { options.source = "Hevy" }
        else if lookup["workoutname"] != nil && lookup["exercisename"] != nil { options.source = "Strong" }
        else if lookup["category"] != nil && lookup["date"] != nil && lookup["exercise"] != nil { options.source = "FitNotes" }
        for (field, names) in aliases { options.columns[field] = names.compactMap { lookup[normalized($0)] }.first }
        if let unit = ExternalCSVOptions.weightUnit(named: options.columns[.weight]) { options.weightUnit = unit }
        if let unit = ExternalCSVOptions.distanceUnit(named: options.columns[.distance]) { options.distanceUnit = unit }
        return options
    }
    public static func stableID(_ value: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
    public static func decode(_ bytes: Data, options: ExternalCSVOptions) throws -> HistoryBundle {
        let table = try CSVCodec.parse(bytes), headers = table[0]
        try CSVCodec.requireDistinctColumns(headers, titles: headers)
        try requireColumnNamesFit(headers, rows: table.count - 1)
        guard options.columns[.date] != nil, options.columns[.exercise] != nil else { throw TrainingError.invalid("Map the date and exercise columns before importing.") }
        var data = TrainingData(), occurrences: [String: Int] = [:], previousIDs: [UUID: [UUID]] = [:], previousVariants: [UUID: [UUID]] = [:], skipped = 0
        // A title can be different for every workout, giving each lift thousands of tracks.
        var exerciseIndices: [UUID: Int] = [:], variantIndices: [UUID: Int] = [:]
        // Worked out once rather than on every row: a long history has tens of thousands of rows.
        let catalog = ExerciseCatalog.exercises.map { (identity: ExerciseMatching.identity($0), exercise: $0) }
        let durationPattern = try NSRegularExpression(pattern: "([0-9]+(?:[.,][0-9]+)?)\\s*([hms])", options: .caseInsensitive)
        var sessionIndex: [UUID: Int] = [:], parsedDates: [String: Date] = [:], workoutIDDates: [String: String] = [:]
        // Workouts whose rows so far leave the end time and duration blank: an end another of their rows gives is kept.
        var unknownEnds: Set<UUID> = []
        var warnings: Set<String> = ["Workout history only. Exported files may not contain saved routines or progression rules."]
        let formatter = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let dates = DateFormatter(); dates.locale = Locale(identifier: "en_US_POSIX"); dates.isLenient = false
        // A date with no time is read in UTC and placed at the start of that day here: where a clock change skips
        // midnight, the day has no midnight for the formatter to find.
        let days = DateFormatter(); days.locale = dates.locale; days.isLenient = false; days.timeZone = TimeZone(secondsFromGMT: 0)
        var utc = Calendar(identifier: .gregorian), local = Calendar(identifier: .gregorian)
        utc.timeZone = days.timeZone; local.timeZone = dates.timeZone
        // A chosen date order also reads times with or without seconds, or in 12-hour time, as a spreadsheet saves them.
        let chosen = options.dateFormat.range(of: " HH").map { String(options.dateFormat[..<$0.lowerBound]) } ?? options.dateFormat
        let formats = options.dateFormat.isEmpty ? ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "dd MMM yyyy, HH:mm", "dd MMM yyyy, HH:mm:ss", "dd MMM yyyy HH:mm", "MMM d, yyyy h:mm a", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"]
            : [chosen, chosen + " HH:mm", chosen + " HH:mm:ss", chosen + " h:mm a", chosen + " h:mm:ss a"]
        func parseDate(_ text: String, row: Int) throws -> Date {
            // Every set of a workout repeats its date, so each is read once.
            if let value = parsedDates[text] { return value }
            if let value = fractional.date(from: text) ?? formatter.date(from: text) { parsedDates[text] = value; return value }
            for format in formats {
                if format.contains(where: { "Hhm".contains($0) }) { dates.dateFormat = format; if let value = dates.date(from: text) { parsedDates[text] = value; return value } }
                else {
                    days.dateFormat = format
                    if let day = days.date(from: text), let value = local.date(from: utc.dateComponents([.year, .month, .day], from: day)) { parsedDates[text] = value; return value }
                }
            }
            throw TrainingError.invalid("Unrecognized date on row \(row). Choose its date format in Import options.")
        }
        var row = 0, raw: [String: String] = [:]
        func text(_ field: ImportField) -> String { CSVCodec.unprotect(raw[options.columns[field] ?? ""] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        func numeric(_ field: ImportField, minimum: Double = 0, maximum: Double = 10_000_000) throws -> Double? {
            let input = text(field); if input.isEmpty { return nil }
            guard let value = CSVCodec.number(input), value.isFinite, value >= minimum, value <= maximum else {
                throw TrainingError.invalid("Invalid \(field.title.lowercased()) on row \(row).\(CSVCodec.groupsThousands(input) ? " Remove the thousands separators." : "")")
            }
            return value
        }
        func duration(_ field: ImportField, unit: String) throws -> Double? {
            let value = text(field); if value.isEmpty { return nil }
            if value.contains(":") {
                let parts = value.split(separator: ":", omittingEmptySubsequences: false).map { Double($0) }
                guard (2...3).contains(parts.count), parts.allSatisfy({ $0 != nil && $0! >= 0 && $0!.isFinite }), parts.dropFirst().allSatisfy({ $0! < 60 }) else { throw TrainingError.invalid("Invalid duration on row \(row).") }
                return parts.reduce(0) { $0 * 60 + $1! }
            }
            // Strong also exports durations such as 1h 12m 3s.
            if value.contains(where: { $0.isLetter }) {
                let source = value as NSString, matches = durationPattern.matches(in: value, range: NSRange(location: 0, length: source.length))
                let remainder = durationPattern.stringByReplacingMatches(in: value, range: NSRange(location: 0, length: source.length), withTemplate: "").trimmingCharacters(in: .whitespaces)
                guard !matches.isEmpty, remainder.isEmpty else { throw TrainingError.invalid("Invalid duration on row \(row).") }
                return try matches.reduce(0) { total, match in
                    guard let n = CSVCodec.number(source.substring(with: match.range(at: 1))) else { throw TrainingError.invalid("Invalid duration on row \(row).") }
                    let suffix = source.substring(with: match.range(at: 2)).lowercased()
                    return total + n * (suffix == "h" ? 3600 : suffix == "m" ? 60 : 1)
                }
            }
            return try numeric(field).map { $0 * (unit == "min" ? 60 : 1) }
        }
        // Strong gives an exercise's rest timer and its note rows of their own, named in the set type column. Neither
        // is a set; a note's text is kept with its exercise in that workout, wherever its row is.
        func isSet() -> Bool { !["resttimer", "note"].contains(normalized(text(.kind))) }
        func exerciseInWorkout() -> String { [ImportField.sessionID, .date, .workout, .program, .exercise, .equipment].map(text).joined(separator: "|") }
        var inferred: [String: ImportedMeasurements] = [:], noteRows: [String: [String]] = [:]
        for (offset, values) in table.dropFirst().enumerated() {
            row = offset + 2; raw = Dictionary(uniqueKeysWithValues: zip(headers, values))
            guard isSet() else {
                if !text(.notes).isEmpty { noteRows[exerciseInWorkout(), default: []].append(text(.notes)) }
                continue
            }
            guard !text(.exercise).isEmpty, text(.mode).isEmpty else { continue }
            let weight = try numeric(.weight, minimum: -10_000_000), reps = try numeric(.reps), seconds = try duration(.seconds, unit: options.timeUnit), meters = try numeric(.distance)
            let key = "\(text(.exercise))|\(text(.equipment))"
            inferred[key, default: .empty].include(weight: weight, reps: reps, seconds: seconds, meters: meters)
        }
        func exerciseMode(_ name: String) throws -> ExerciseMode {
            if !text(.mode).isEmpty {
                switch normalized(text(.mode)) {
                case "strength", "weightreps", "weightandreps", "weightedduration": return .strength
                case "bodyweight", "weightedbodyweight", "assistedbodyweight", "repsonly", "reps", "duration": return .bodyweight
                case "cardio", "distance", "distanceduration", "distanceandduration": return .cardio
                default: throw TrainingError.invalid("Unknown exercise type on row \(row).")
                }
            }
            // A lift the catalog knows keeps the catalog's type, so one negative load cannot move it to a new
            // exercise, and a file imported by an earlier build lands on the same exercise again.
            let identity = ExerciseMatching.identity(Exercise(name: name, equipment: text(.equipment)))
            if let known = catalog.first(where: { $0.identity.name == identity.name && (identity.equipment.isEmpty || identity.equipment == $0.identity.equipment) }) { return known.exercise.mode }
            return (inferred["\(name)|\(text(.equipment))"] ?? .empty).mode
        }
        func nonZero(_ value: Double) -> Double? { value == 0 ? nil : value }
        for (offset, values) in table.dropFirst().enumerated() {
            row = offset + 2; raw = Dictionary(uniqueKeysWithValues: zip(headers, values))
            guard isSet() else { continue }
            let name = text(.exercise)
            guard !name.isEmpty else { throw TrainingError.invalid("Missing exercise on row \(row).") }
            let started = try parseDate(text(.date), row: row)
            let workout = text(.workout).isEmpty ? "Imported workout" : text(.workout)
            let ended = try text(.endedAt).isEmpty ? try duration(.workoutDuration, unit: "s").map(started.addingTimeInterval) : parseDate(text(.endedAt), row: row)
            // The typed program name labels workouts from a file without one; it is not part of their identity, so
            // importing the file again with another name, or none, still finds them.
            let fileProgram = text(.program), program = fileProgram.isEmpty ? options.programName : fileProgram
            let namespace = options.source.lowercased()
            // Without a workout id, the date as written identifies the workout: the parsed time depends on the
            // device's time zone, so the same file would read as new workouts after travelling. Another app's workout
            // id is its own numbering, so the date the workout's first row gives goes with it: two apps that both
            // number workouts from 1 do not share workouts.
            let workoutID = text(.sessionID), sessionKey: String
            if workoutID.isEmpty { sessionKey = "\(text(.date))|\(workout)|\(fileProgram)" }
            else {
                let firstDate = workoutIDDates[workoutID] ?? text(.date)
                workoutIDDates[workoutID] = firstDate
                sessionKey = "\(workoutID)|\(firstDate)"
            }
            let sessionID = stableID("\(namespace)|session|\(sessionKey)")
            let mode = try exerciseMode(name)
            // Strong writes 0 in every column a set does not use. No set lasts 0 seconds or covers 0 meters, and a
            // cardio set has no weight or reps, so those zeros are nothing logged.
            let cardio = mode == .cardio
            let weightUnit = text(.weightUnit).isEmpty ? options.weightUnit.rawValue : text(.weightUnit).lowercased()
            guard ["kg", "kgs", "kilograms", "lb", "lbs", "pounds"].contains(weightUnit) else { throw TrainingError.invalid("Unknown weight unit on row \(row).") }
            // Assisted bodyweight sets record the assistance as a negative load.
            let weight = try numeric(.weight, minimum: -10_000_000).map { weightUnit.hasPrefix("lb") || weightUnit == "pounds" ? WeightUnit.lb.kilograms($0) : $0 }.flatMap { cardio ? nonZero($0) : $0 }
            let seconds = try duration(.seconds, unit: options.timeUnit).flatMap(nonZero)
            let distanceUnit = text(.distanceUnit).isEmpty ? options.distanceUnit : text(.distanceUnit).lowercased()
            guard ["m", "meter", "meters", "km", "kilometers", "mi", "mile", "miles"].contains(distanceUnit) else { throw TrainingError.invalid("Unknown distance unit on row \(row).") }
            let meters = try numeric(.distance).map { $0 * (distanceUnit == "km" || distanceUnit == "kilometers" ? 1000 : ["mi", "mile", "miles"].contains(distanceUnit) ? 1609.344 : 1) }.flatMap(nonZero)
            let repValue = try numeric(.reps).flatMap { cardio ? nonZero($0) : $0 }, ceiling = try numeric(.repMaximum)
            // A logged count can hold a part rep; a range's bounds are whole.
            let repsAreMinimum = ["repmin", "minreps"].contains(normalized(options.columns[.reps] ?? ""))
            guard [repsAreMinimum ? repValue : nil, ceiling].compactMap({ $0 }).allSatisfy({ $0.rounded() == $0 }),
                  [repValue, ceiling].compactMap({ $0 }).allSatisfy({ $0 <= 10000 }) else { throw TrainingError.invalid("Reps must be whole numbers on row \(row).") }
            let reps = repValue.map { Int($0.rounded(.down)) }, rpe = try numeric(.rpe, maximum: 10)
            // A row with nothing logged (a planned or skipped line) is left out rather than failing the file. Maximum
            // reps alone is a target, not a logged value.
            guard weight != nil || reps != nil || seconds != nil || meters != nil || rpe != nil else { skipped += 1; continue }
            let exerciseID = stableID("\(namespace)|exercise|\(name)|\(text(.equipment))|\(mode.rawValue)")
            let lift = exerciseIndices[exerciseID] ?? data.exercises.count
            if lift == data.exercises.count {
                exerciseIndices[exerciseID] = lift
                data.exercises.append(Exercise(id: exerciseID, name: name, muscle: text(.muscle).isEmpty ? "Other" : text(.muscle), equipment: text(.equipment), mode: mode))
            }
            let variantID = stableID("\(namespace)|variant|\(exerciseID)|\(workout)|\(fileProgram)")
            let track = variantIndices[variantID] ?? data.variants.count
            if track == data.variants.count {
                variantIndices[variantID] = track
                data.variants.append(Variant(id: variantID, exerciseID: exerciseID, label: [program, workout].filter { !$0.isEmpty }.joined(separator: " · ")))
            }
            if sessionIndex[sessionID] == nil {
                var session = Session(id: sessionID, name: workout, startedAt: started, endedAt: ended ?? started)
                if ended == nil { unknownEnds.insert(sessionID) }
                session.notes = text(.workoutNotes); session.programName = program.isEmpty ? nil : program
                session.programID = program.isEmpty ? nil : stableID("\(namespace)|program|\(program)")
                sessionIndex[sessionID] = data.sessions.count; data.sessions.append(session)
                // Ids earlier builds gave the workout: keyed by its workout id alone, or by its parsed time and by a
                // typed program name.
                if !workoutID.isEmpty { previousIDs[sessionID] = [stableID("\(namespace)|session|\(workoutID)")] }
                else {
                    var earlier = [stableID("\(namespace)|session|\(started.timeIntervalSince1970)|\(workout)|\(program)")]
                    if program != fileProgram {
                        earlier += [stableID("\(namespace)|session|\(text(.date))|\(workout)|\(program)"), stableID("\(namespace)|session|\(started.timeIntervalSince1970)|\(workout)|\(fileProgram)")]
                    }
                    previousIDs[sessionID] = earlier
                }
            }
            if program != fileProgram { previousVariants[variantID] = [stableID("\(namespace)|variant|\(exerciseID)|\(workout)|\(program)")] }
            let s = sessionIndex[sessionID]!
            if let ended, unknownEnds.remove(sessionID) != nil { data.sessions[s].endedAt = ended }
            guard data.sessions[s].startedAt == started, ended == nil || data.sessions[s].endedAt == ended else { throw TrainingError.invalid("Conflicting workout times on row \(row).") }
            let e: Int
            if let index = data.sessions[s].exercises.firstIndex(where: { $0.variantID == variantID && $0.group == (text(.group).isEmpty ? nil : text(.group)) }) { e = index }
            else {
                var item = SessionExercise(variant: data.variants[track], exercise: data.exercises[lift])
                item.id = stableID("\(namespace)|item|\(sessionID)|\(variantID)|\(text(.group))")
                item.group = text(.group).isEmpty ? nil : text(.group); item.sets = []
                item.notes = noteRows[exerciseInWorkout()]?.joined(separator: "\n") ?? text(.notes)
                data.sessions[s].exercises.append(item); e = data.sessions[s].exercises.count - 1
            }
            let tag = text(.kind).lowercased()
            let kind: SetKind
            switch tag {
            case "w", "warmup", "warm-up", "warm up": kind = .warmup
            case "d", "drop", "dropset", "drop set": kind = .drop
            case "f", "failure", "failure set": kind = .failure
            case "myoactivation", "myo activation": kind = .myoActivation
            case "myomini", "myo mini": kind = .myoMini
            default:
                kind = .working
                if !tag.isEmpty && !["normal", "working", "work", "n"].contains(tag) && Double(tag) == nil { warnings.insert("Unrecognized set types retained in source fields and logged as working sets.") }
            }
            // A count past the top of its range was beaten, so the range no longer applies.
            let plan = SetPlan(kind: kind, load: weight == nil ? .none : .fixed, fixedWeight: weight ?? 0, reps: reps, repCeiling: ceiling.map(Int.init).flatMap { $0 >= (reps ?? 0) ? $0 : nil }, seconds: seconds, meters: meters, rpe: rpe)
            var set = LoggedSet(plan: plan, variant: data.variants[track])
            set.rpe = rpe
            // A range starts a set with no count; the reps column is the count done unless it holds the range's minimum.
            if !repsAreMinimum { set.repCount = repValue }
            let key = "\(sessionID)|\(variantID)|\(text(.setIndex))|\(text(.group))"
            let ordinal = occurrences[key, default: 0]; occurrences[key] = ordinal + 1
            set.id = stableID("\(namespace)|set|\(key)|\(ordinal)"); set.completedAt = started; set.sourceFields = raw
            data.sessions[s].exercises[e].sets.append(set)
            if !text(.notes).isEmpty && !data.sessions[s].exercises[e].notes.contains(text(.notes)) { data.sessions[s].exercises[e].notes += "\n" + text(.notes) }
        }
        // Each track takes its latest workout once, even if the file was in ascending order.
        for session in data.sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            for latest in session.exercises {
                guard let v = variantIndices.removeValue(forKey: latest.variantID) else { continue }
                // An assisted lift's negative load stays on its sets; a working weight is never below zero.
                data.variants[v].sets = latest.sets.map(\.plan); data.variants[v].workingWeight = max(0, latest.loggedWorkingWeight ?? 0)
            }
            if variantIndices.isEmpty { break }
        }
        guard !data.sessions.isEmpty else { throw TrainingError.invalid("The file has no logged sets.") }
        if options.columns[.endedAt] == nil && options.columns[.workoutDuration] == nil { warnings.insert("Workout duration is unavailable in this export.") }
        if options.columns[.weight] == nil { warnings.insert("No column is mapped to Weight, so the sets have no weights.") }
        if skipped > 0 { warnings.insert(skipped == 1 ? "1 row with no values was left out." : "\(skipped) rows with no values were left out.") }
        return HistoryBundle(content: try data.validated(), warnings: warnings.sorted(), previousSessionIDs: previousIDs, previousVariantIDs: previousVariants)
    }

    /// Each set keeps its row by column name, so the header is stored once per set. Rows whose column names alone
    /// pass the library's size limit could never be saved, and are refused before they are built.
    private static func requireColumnNamesFit(_ headers: [String], rows: Int) throws {
        let names = headers.reduce(0) { $0 + $1.utf8.count }
        guard names * rows <= LocalRepository.sizeLimit else { throw TrainingError.invalid("The CSV's column names are too long for this many rows. Remove unused columns and try again.") }
    }
}
