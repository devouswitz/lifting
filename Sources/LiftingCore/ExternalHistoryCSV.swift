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
    /// The distance unit a column's name or a unit cell gives, as m, km or mi: the last of its words that names
    /// meters, kilometers or miles, in any spelling or abbreviation, as in Distance (mi); nil when none does.
    static func distanceUnit(named text: String?) -> String? {
        // A unit written onto the field's name, as in distancekm, counts as a word of its own.
        let words = Self.words(text ?? "").map { $0.hasPrefix("distance") ? String($0.dropFirst("distance".count)) : $0 }
        return words.reversed().lazy.compactMap { distanceUnits[$0] }.first
    }
    static func meters(per distanceUnit: String) -> Double { distanceUnit == "km" ? 1000 : distanceUnit == "mi" ? 1609.344 : 1 }
    private static let distanceUnits = [
        "m": "m", "meter": "m", "meters": "m", "metre": "m", "metres": "m",
        "km": "km", "kms": "km", "kilometer": "km", "kilometers": "km", "kilometre": "km", "kilometres": "km",
        "mi": "mi", "mile": "mi", "miles": "mi"
    ]
    /// A name's words, lowercased: split at anything but a letter or digit, and where a lowercase letter meets a
    /// capital, as in DistanceKm.
    private static func words(_ text: String) -> [String] {
        var words: [String] = [], word = ""
        for character in text {
            let boundary = !(character.isLetter || character.isNumber) || (character.isUppercase && word.last?.isLowercase == true)
            if boundary, !word.isEmpty { words.append(word.lowercased()); word = "" }
            if character.isLetter || character.isNumber { word.append(character) }
        }
        if !word.isEmpty { words.append(word.lowercased()) }
        return words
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
    /// A cell's text as the import reads it.
    static func cellText(_ cell: String) -> String { CSVCodec.unprotect(cell).trimmingCharacters(in: .whitespacesAndNewlines) }
    /// The column names each field is found under, in order of preference.
    static let aliases: [ImportField: [String]] = [
        .date: ["start_time", "date", "started_at", "start", "timestamp"], .workout: ["title", "workout_name", "workout", "routine", "day"],
        .exercise: ["exercise_title", "exercise_name", "exercise", "movement"], .weight: ["weight_kg", "weight_kgs", "weight_kilograms", "weight_lb", "weight_lbs", "weight_pounds", "weight", "load"],
        .mode: ["exercise_type", "exercise_mode", "mode"],
        .weightUnit: ["weight_unit", "weight_units", "unit"], .reps: ["reps", "repetitions", "rep_min", "min_reps"], .repMaximum: ["rep_max", "max_reps", "rep_ceiling"],
        .seconds: ["seconds", "time", "time_seconds", "time_sec", "set_duration", "duration_seconds", "duration_sec", "duration_secs"], .distance: ["distance_km", "distance_miles", "distance_meters", "distance_m", "distance_mi", "distance", "meters"], .distanceUnit: ["distance_unit", "distance_units"],
        .rpe: ["rpe"], .kind: ["set_type", "kind", "type", "set_order"], .setIndex: ["set_index", "set_order", "set_number", "set"],
        .notes: ["exercise_notes", "notes", "comment"], .workoutNotes: ["description", "workout_notes", "session_notes"],
        .endedAt: ["end_time", "ended_at", "end"], .workoutDuration: ["workout_duration", "duration", "duration_seconds", "duration_sec", "duration_secs"], .program: ["program", "program_name", "plan"],
        .muscle: ["muscle", "muscle_group", "category"], .equipment: ["equipment"], .group: ["superset_id", "superset", "group", "circuit"], .sessionID: ["workout_id", "session_id"]
    ]
    /// The columns a file's headers give each field, and the units their names give. A weight column whose name
    /// gives no unit, or none at all, starts in `appUnit`, so one picked by hand does too.
    public static func detect(_ headers: [String], appUnit: WeightUnit = .kg) -> ExternalCSVOptions {
        let lookup = Dictionary(headers.map { (normalized($0), $0) }, uniquingKeysWith: { first, _ in first })
        var options = ExternalCSVOptions()
        options.weightUnit = appUnit
        if lookup["exercisetitle"] != nil && lookup["starttime"] != nil { options.source = "Hevy" }
        else if lookup["workoutname"] != nil && lookup["exercisename"] != nil { options.source = "Strong" }
        else if lookup["category"] != nil && lookup["date"] != nil && lookup["exercise"] != nil { options.source = "FitNotes" }
        for (field, names) in aliases { options.map(field, to: names.compactMap { lookup[normalized($0)] }.first, appUnit: appUnit) }
        // A duration column is each set's time, unless another column gives that; then it is the workout's length.
        if options.columns[.workoutDuration] == options.columns[.seconds] { options.columns[.workoutDuration] = nil }
        return options
    }
    public static func stableID(_ value: String) -> UUID {
        let b = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }
    /// The id a workout another app numbered is given: its number with the date its first row gives, as written.
    static func numberedWorkoutID(namespace: String, number: String, date: String) -> UUID { stableID("\(namespace)|session|\(number)|\(date)") }
    /// The id Build 46 gave such a workout, from its number alone.
    static func undatedWorkoutID(namespace: String, number: String) -> UUID { stableID("\(namespace)|session|\(number)") }
    /// Workouts imported twice from one workout of another app's log that sync brought together, by Build 46 and
    /// by a later build, and not edited since: the Build 46 copies, which can be removed. Build 46 keyed a workout
    /// by the app's workout id alone, later builds add the date the workout's first row gives. Each imported set
    /// keeps its row, so a copy's first row gives the workout id and date that make both ids. Only a copy whose own
    /// row makes both, and that holds exactly what the later copy holds, is returned; an edited copy is kept, so
    /// the lifter sees both rather than losing the edit.
    static func exactDuplicateImports(in sessions: [Session]) -> Set<UUID> {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Rows of one file share their columns; the columns are read the way the file was mapped when it opened.
        var mappings: [[String]: ExternalCSVOptions] = [:]
        var copies: Set<UUID> = []
        for session in sessions {
            guard let row = session.exercises.lazy.flatMap(\.sets).compactMap(\.sourceFields).first else { continue }
            let headers = row.keys.sorted()
            let options = mappings[headers] ?? detect(headers)
            mappings[headers] = options
            guard let numberColumn = options.columns[.sessionID], let dateColumn = options.columns[.date] else { continue }
            let namespace = options.source.lowercased(), number = cellText(row[numberColumn] ?? "")
            guard !number.isEmpty, session.id == undatedWorkoutID(namespace: namespace, number: number),
                  let later = byID[numberedWorkoutID(namespace: namespace, number: number, date: cellText(row[dateColumn] ?? ""))],
                  sameImportedWorkout(session, later) else { continue }
            copies.insert(session.id)
        }
        return copies
    }
    /// Whether two imports of one workout hold the same workout: the same exercises in the same order, the same
    /// sets with the same values and completion, and the same notes and times. Only the ids each import made for
    /// the workout, its exercises, its sets and their plans are left out, with what this device keeps beside the
    /// workout rather than in it: its Apple Health link and the body weight its weigh-ins give. Exercise notes are
    /// compared without leading or trailing blank lines: earlier imports began an exercise's notes with a blank line
    /// when its first comment was on a later set.
    static func sameImportedWorkout(_ a: Session, _ b: Session) -> Bool {
        func content(_ session: Session) -> Session {
            let none = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0))
            var copy = session
            copy.id = none; copy.health = nil; copy.bodyWeight = nil
            for e in copy.exercises.indices {
                copy.exercises[e].id = none
                copy.exercises[e].notes = copy.exercises[e].notes.trimmingCharacters(in: .whitespacesAndNewlines)
                for s in copy.exercises[e].sets.indices { copy.exercises[e].sets[s].id = none; copy.exercises[e].sets[s].plan.id = none }
            }
            return copy
        }
        return content(a) == content(b)
    }
    /// The type a cell names, by any name the apps the import reads use for it; nil when it names none.
    static func exerciseMode(named text: String) -> ExerciseMode? {
        switch normalized(text) {
        case "strength", "weightreps", "weightandreps", "weightedduration", "weightduration": return .strength
        case "bodyweight", "weightedbodyweight", "assistedbodyweight", "bodyweightreps", "bodyweightassistedreps", "repsonly", "reps", "duration":
            return .bodyweight
        case "cardio", "distance", "distanceduration", "distanceandduration": return .cardio
        default: return nil
        }
    }
    /// The set type a cell names; blank, a number or a plain working set read as working, and nil for one the
    /// import does not know.
    static func setKind(named text: String) -> SetKind? {
        let tag = text.lowercased()
        switch tag {
        case "w", "warmup", "warm-up", "warm up": return .warmup
        case "d", "drop", "dropset", "drop set": return .drop
        case "f", "failure", "failure set": return .failure
        case "myoactivation", "myo activation": return .myoActivation
        case "myomini", "myo mini": return .myoMini
        case "", "normal", "working", "work", "n": return .working
        default: return Double(tag) == nil ? nil : .working
        }
    }
    /// Reads another app's log in four steps: each row's cells into typed values, the type of each lift, the ids of
    /// what each row logs, and the library they make.
    public static func decode(_ bytes: Data, options: ExternalCSVOptions) throws -> HistoryBundle {
        let table = try CSVCodec.parse(bytes), headers = table[0]
        try CSVCodec.requireDistinctColumns(headers, titles: headers)
        try requireColumnNamesFit(headers, rows: table.count - 1)
        guard options.columns[.date] != nil, options.columns[.exercise] != nil else { throw TrainingError.invalid("Map the date and exercise columns before importing.") }
        var reader = try RowReader(options: options, headers: headers)
        var rows: [ExternalRow] = [], notes: [String: [String]] = [:]
        for (offset, values) in table.dropFirst().enumerated() {
            switch try reader.read(values, number: offset + 2) {
            case .set(let row): rows.append(row)
            case .other(let place, let note): if !note.isEmpty { notes[place, default: []].append(note) }
            }
        }
        var history = HistoryAssembly(options: options, modes: ImportedModes(rows), notes: notes)
        for row in rows { try history.add(row) }
        return try history.bundle()
    }

    /// Each set keeps its row by column name, so the header is stored once per set. Rows whose column names alone
    /// pass the library's size limit could never be saved, and are refused before they are built.
    private static func requireColumnNamesFit(_ headers: [String], rows: Int) throws {
        let names = headers.reduce(0) { $0 + $1.utf8.count }
        guard names * rows <= LocalRepository.sizeLimit else { throw TrainingError.invalid("The CSV's column names are too long for this many rows. Remove unused columns and try again.") }
    }
}

private func nonZero(_ value: Double) -> Double? { value == 0 ? nil : value }

extension ExternalCSVOptions {
    /// Whether the reps column holds a range's minimum rather than the count done.
    var repsAreMinimum: Bool { ["repmin", "minreps"].contains(ExternalHistoryCSV.normalized(columns[.reps] ?? "")) }
}

/// A set row of another app's log, its mapped cells read once: text trimmed, weights in kilograms, durations in
/// seconds and distances in meters. No set lasts 0 seconds or covers 0 meters, so those zeros are left out.
private struct ExternalRow {
    let number: Int
    /// Every cell by its column's name, kept with the set as its source fields.
    let cells: [String: String]
    let exercise: String, equipment: String, muscle: String
    let type: TypeCell
    let dateText: String, started: Date, ended: Date?
    /// Whether the date cell gives a time of day, not only the day.
    let timed: Bool
    /// The workout's name, "Imported workout" when the file gives none.
    let workout: String
    /// The program the file names, and the one the workout goes under: the file's, else the name typed for the import.
    let fileProgram: String, program: String
    let workoutID: String, workoutNotes: String
    let group: String, setIndex: String, notes: String
    let kind: SetKind
    /// Whether the set type cell names a type the import does not know; the set is logged as a working set.
    let unknownKind: Bool
    let weight: Double?, reps: Double?, repCeiling: Double?, seconds: Double?, meters: Double?, rpe: Double?
    /// The exercise's place in its workout as the cells give it, which Strong's note rows for it give too.
    let place: String
    /// The ids the logged-set reader gives what the row logs, when the file has that reader's columns.
    let loggedSetIDs: HistoryCSV.RowIDs?
    /// The lift the row logs, by name and equipment.
    var lift: String { "\(exercise)|\(equipment)" }
}

/// What a row's exercise type cell says.
private enum TypeCell: Equatable {
    case blank, named(ExerciseMode), unknown
}

/// A row is a set, or another of Strong's rows: an exercise's rest timer or a note, with any note's text.
private enum ReadRow {
    case set(ExternalRow)
    case other(place: String, note: String)
}

/// Reads each row's mapped cells into an `ExternalRow`.
private struct RowReader {
    private let options: ExternalCSVOptions
    private let headers: [String]
    /// The columns as the logged-set reader finds them, when the file has that reader's columns.
    private let loggedSetColumns: [String: Int]?
    private var dates: DateReader
    private let durationPattern: NSRegularExpression

    init(options: ExternalCSVOptions, headers: [String]) throws {
        self.options = options; self.headers = headers
        loggedSetColumns = try? HistoryCSV.columns(headers)
        dates = DateReader(format: options.dateFormat)
        durationPattern = try NSRegularExpression(pattern: "([0-9]+(?:[.,][0-9]+)?)\\s*([hms])", options: .caseInsensitive)
    }

    mutating func read(_ values: [String], number: Int) throws -> ReadRow {
        let cells = Dictionary(uniqueKeysWithValues: zip(headers, values))
        let row = MappedCells(cells: cells, columns: options.columns, row: number, durationPattern: durationPattern)
        let place = [ImportField.sessionID, .date, .workout, .program, .exercise, .equipment].map(row.text).joined(separator: "|")
        // Strong gives an exercise's rest timer and its note rows of their own, named in the set type column.
        guard !["resttimer", "note"].contains(ExternalHistoryCSV.normalized(row.text(.kind))) else { return .other(place: place, note: row.text(.notes)) }
        let exercise = row.text(.exercise)
        guard !exercise.isEmpty else { throw TrainingError.invalid("Missing exercise on row \(number).") }
        let started = try dates.date(row.text(.date), row: number)
        let ended = try row.text(.endedAt).isEmpty ? try row.duration(.workoutDuration, unit: "s").map(started.addingTimeInterval) : dates.date(row.text(.endedAt), row: number)
        let type: TypeCell = row.text(.mode).isEmpty ? .blank : ExternalHistoryCSV.exerciseMode(named: row.text(.mode)).map(TypeCell.named) ?? .unknown
        let weightUnit = row.text(.weightUnit).isEmpty ? options.weightUnit.rawValue : row.text(.weightUnit).lowercased()
        guard ["kg", "kgs", "kilograms", "lb", "lbs", "pounds"].contains(weightUnit) else { throw TrainingError.invalid("Unknown weight unit on row \(number).") }
        // Assisted bodyweight sets record the assistance as a negative load.
        let weight = try row.number(.weight, minimum: -10_000_000).map { weightUnit.hasPrefix("lb") || weightUnit == "pounds" ? WeightUnit.lb.kilograms($0) : $0 }
        let seconds = try row.duration(.seconds, unit: options.timeUnit).flatMap(nonZero)
        guard let distanceUnit = row.text(.distanceUnit).isEmpty ? options.distanceUnit : ExternalCSVOptions.distanceUnit(named: row.text(.distanceUnit)) else { throw TrainingError.invalid("Unknown distance unit on row \(number).") }
        let meters = try row.number(.distance).map { $0 * ExternalCSVOptions.meters(per: distanceUnit) }.flatMap(nonZero)
        let reps = try row.number(.reps), ceiling = try row.number(.repMaximum)
        // A logged count can hold a part rep; a range's bounds are whole.
        guard [options.repsAreMinimum ? reps : nil, ceiling].compactMap({ $0 }).allSatisfy({ $0.rounded() == $0 }),
              [reps, ceiling].compactMap({ $0 }).allSatisfy({ $0 <= 10000 }) else { throw TrainingError.invalid("Reps must be whole numbers on row \(number).") }
        let rpe = try row.number(.rpe, maximum: 10)
        let kind = ExternalHistoryCSV.setKind(named: row.text(.kind))
        let fileProgram = row.text(.program)
        return .set(ExternalRow(
            number: number, cells: cells, exercise: exercise, equipment: row.text(.equipment), muscle: row.text(.muscle), type: type,
            dateText: row.text(.date), started: started, ended: ended, timed: !dates.isDay(row.text(.date)), workout: row.text(.workout).isEmpty ? "Imported workout" : row.text(.workout),
            fileProgram: fileProgram, program: fileProgram.isEmpty ? options.programName : fileProgram,
            workoutID: row.text(.sessionID), workoutNotes: row.text(.workoutNotes), group: row.text(.group), setIndex: row.text(.setIndex), notes: row.text(.notes),
            kind: kind ?? .working, unknownKind: kind == nil, weight: weight, reps: reps, repCeiling: ceiling, seconds: seconds, meters: meters, rpe: rpe, place: place,
            loggedSetIDs: loggedSetColumns.flatMap { try? HistoryCSV.RowIDs(CSVRow(columns: $0, fields: values, number: number)) }))
    }
}

/// A row's cells, read by the field each column is mapped to.
private struct MappedCells {
    let cells: [String: String], columns: [ImportField: String], row: Int, durationPattern: NSRegularExpression

    func text(_ field: ImportField) -> String {
        guard let column = columns[field] else { return "" }
        return ExternalHistoryCSV.cellText(cells[column] ?? "")
    }
    func number(_ field: ImportField, minimum: Double = 0, maximum: Double = 10_000_000) throws -> Double? {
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
        return try number(field).map { $0 * (unit == "min" ? 60 : 1) }
    }
}

/// Reads the file's dates. Every set of a workout repeats its date, so each is read once.
private struct DateReader {
    private var parsed: [String: Date] = [:]
    /// The texts read as a day with no time.
    private var dayTexts: Set<String> = []
    private let formatter = ISO8601DateFormatter(), fractional = ISO8601DateFormatter()
    private let dates = DateFormatter(), days = DateFormatter()
    private var utc = Calendar(identifier: .gregorian), local = Calendar(identifier: .gregorian)
    private let formats: [String]

    init(format: String) {
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        dates.locale = Locale(identifier: "en_US_POSIX"); dates.isLenient = false
        // A date with no time is read in UTC and placed at the start of that day here: where a clock change skips
        // midnight, the day has no midnight for the formatter to find.
        days.locale = dates.locale; days.isLenient = false; days.timeZone = TimeZone(secondsFromGMT: 0)
        utc.timeZone = days.timeZone; local.timeZone = dates.timeZone
        // A chosen date order also reads times with or without seconds, or in 12-hour time, as a spreadsheet saves them.
        let chosen = format.range(of: " HH").map { String(format[..<$0.lowerBound]) } ?? format
        formats = format.isEmpty ? ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd", "dd MMM yyyy, HH:mm", "dd MMM yyyy, HH:mm:ss", "dd MMM yyyy HH:mm", "MMM d, yyyy h:mm a", "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm"]
            : [chosen, chosen + " HH:mm", chosen + " HH:mm:ss", chosen + " h:mm a", chosen + " h:mm:ss a"]
    }

    mutating func date(_ text: String, row: Int) throws -> Date {
        if let value = parsed[text] { return value }
        if let value = fractional.date(from: text) ?? formatter.date(from: text) { parsed[text] = value; return value }
        for format in formats {
            if format.contains(where: { "Hhm".contains($0) }) { dates.dateFormat = format; if let value = dates.date(from: text) { parsed[text] = value; return value } }
            else {
                days.dateFormat = format
                if let day = days.date(from: text), let value = local.date(from: utc.dateComponents([.year, .month, .day], from: day)) {
                    parsed[text] = value; dayTexts.insert(text); return value
                }
            }
        }
        throw TrainingError.invalid("Unrecognized date on row \(row). Choose its date format in Import options.")
    }
    /// Whether `text`, already read, gives a day with no time.
    func isDay(_ text: String) -> Bool { dayTexts.contains(text) }
}

/// The type each set row is read as: the one it names, else its lift's.
private struct ImportedModes {
    /// The type of each lift whose type cells are blank, by `ExternalRow.lift`.
    private var lifts: [String: ExerciseMode] = [:]

    init(_ rows: [ExternalRow]) {
        var measured: [String: ImportedMeasurements] = [:]
        for row in rows where row.type == .blank {
            measured[row.lift, default: .empty].include(weight: row.weight, reps: row.reps, seconds: row.seconds, meters: row.meters)
        }
        let catalog = ExerciseCatalog.exercises.map { (identity: ExerciseMatching.identity($0), exercise: $0) }
        for row in rows where row.type == .blank && lifts[row.lift] == nil {
            // A lift the catalog knows keeps the catalog's type, so one negative load cannot move it to a new
            // exercise, and a file imported by an earlier build lands on the same exercise again.
            let identity = ExerciseMatching.identity(Exercise(name: row.exercise, equipment: row.equipment))
            if let known = catalog.first(where: { $0.identity.name == identity.name && (identity.equipment.isEmpty || identity.equipment == $0.identity.equipment) }) {
                lifts[row.lift] = known.exercise.mode; continue
            }
            lifts[row.lift] = measured[row.lift, default: .empty].mode
        }
    }

    /// The row's type; nil when its cell names one the import does not know.
    func mode(of row: ExternalRow) -> ExerciseMode? {
        switch row.type {
        case .named(let mode): return mode
        case .blank: return lifts[row.lift]!
        case .unknown: return nil
        }
    }
}

/// The ids an import gives what a row logs. They are made from the file's own cells, so the same file imported again,
/// on this device or another, gives the same ids.
private struct ExternalIdentity {
    private let namespace: String
    /// The date the first row of each workout id gives.
    private var workoutDates: [String: String] = [:]
    /// The sets so far under each workout, track, set number and group.
    private var occurrences: [String: Int] = [:]

    init(source: String) { namespace = source.lowercased() }

    /// Without a workout id, the date as written identifies the workout: the parsed time depends on the device's
    /// time zone, so the same file would read as new workouts after travelling. Another app's workout id is its own
    /// numbering, so the date the workout's first row gives goes with it: two apps that both number workouts from 1
    /// do not share workouts.
    mutating func session(of row: ExternalRow) -> UUID {
        guard !row.workoutID.isEmpty else { return id("session|\(row.dateText)|\(row.workout)|\(row.fileProgram)") }
        if workoutDates[row.workoutID] == nil { workoutDates[row.workoutID] = row.dateText }
        return ExternalHistoryCSV.numberedWorkoutID(namespace: namespace, number: row.workoutID, date: firstDate(of: row))
    }
    /// The date the first row of the row's workout gives, as written.
    func firstDate(of row: ExternalRow) -> String { workoutDates[row.workoutID] ?? row.dateText }
    /// Ids earlier builds gave the workout: the logged-set reader's, and one keyed by its workout id alone, or ones
    /// keyed by its parsed time and by a typed program name.
    func earlierSessions(of row: ExternalRow) -> [UUID] {
        let loggedSet = row.loggedSetIDs.map { [$0.session] } ?? []
        guard row.workoutID.isEmpty else { return loggedSet + [ExternalHistoryCSV.undatedWorkoutID(namespace: namespace, number: row.workoutID)] }
        var earlier = loggedSet + [id("session|\(row.started.timeIntervalSince1970)|\(row.workout)|\(row.program)")]
        if row.program != row.fileProgram {
            earlier += [id("session|\(row.dateText)|\(row.workout)|\(row.program)"), id("session|\(row.started.timeIntervalSince1970)|\(row.workout)|\(row.fileProgram)")]
        }
        return earlier
    }
    func exercise(of row: ExternalRow, mode: ExerciseMode) -> UUID { id("exercise|\(row.exercise)|\(row.equipment)|\(mode.rawValue)") }
    /// The typed program name labels workouts from a file without one; it is not part of their identity, so
    /// importing the file again with another name, or none, still finds them.
    func variant(of row: ExternalRow, exercise: UUID) -> UUID { id("variant|\(exercise)|\(row.workout)|\(row.fileProgram)") }
    /// The lift's ids under the other types, when the file names none: its type is read from its sets, so an
    /// export with other sets, or an import that read other columns, gives it another.
    private func otherTypeExercises(of row: ExternalRow, mode: ExerciseMode) -> [UUID] {
        guard row.type == .blank else { return [] }
        return ExerciseMode.allCases.filter { $0 != mode }.map { exercise(of: row, mode: $0) }
    }
    /// Ids other imports gave the lift: under the other types, and the logged-set reader's.
    func earlierExercises(of row: ExternalRow, mode: ExerciseMode) -> [UUID] {
        otherTypeExercises(of: row, mode: mode) + [row.loggedSetIDs?.exercise].compactMap { $0 }
    }
    /// Ids other imports gave the track: keyed by a typed program name, under the lift's ids for the other types,
    /// and the logged-set reader's.
    func earlierVariants(of row: ExternalRow, mode: ExerciseMode) -> [UUID] {
        let others = otherTypeExercises(of: row, mode: mode), exercises = [exercise(of: row, mode: mode)] + others
        let typed = row.program == row.fileProgram ? [] : exercises.map { id("variant|\($0)|\(row.workout)|\(row.program)") }
        return typed + others.map { variant(of: row, exercise: $0) } + [row.loggedSetIDs?.variant].compactMap { $0 }
    }
    func item(of row: ExternalRow, session: UUID, variant: UUID) -> UUID { id("item|\(session)|\(variant)|\(row.group)") }
    mutating func set(of row: ExternalRow, session: UUID, variant: UUID) -> UUID {
        let key = "\(session)|\(variant)|\(row.setIndex)|\(row.group)"
        let ordinal = occurrences[key, default: 0]; occurrences[key] = ordinal + 1
        return id("set|\(key)|\(ordinal)")
    }
    func program(named name: String) -> UUID { id("program|\(name)") }
    private func id(_ key: String) -> UUID { ExternalHistoryCSV.stableID("\(namespace)|\(key)") }
}

/// Builds the library a file's set rows log, in file order.
private struct HistoryAssembly {
    private let options: ExternalCSVOptions
    private let modes: ImportedModes
    /// The text of Strong's note rows, by the place of the exercise they belong to.
    private let notes: [String: [String]]
    private var identity: ExternalIdentity
    private var data = TrainingData()
    // A title can be different for every workout, giving each lift thousands of tracks.
    private var exerciseIndices: [UUID: Int] = [:], variantIndices: [UUID: Int] = [:], sessionIndices: [UUID: Int] = [:]
    /// Workouts whose rows so far leave the end time and duration blank: an end another of their rows gives is kept.
    private var unknownEnds: Set<UUID> = []
    private var previousSessions: [UUID: [UUID]] = [:], sourceDates: [UUID: SourceCell] = [:]
    private var previousVariants: [UUID: [UUID]] = [:], previousExercises: [UUID: [UUID]] = [:]
    /// Lifts whose type the file does not name.
    private var untyped: Set<UUID> = []
    private var dayWorkouts: Set<UUID> = []
    private var notesBySets: [UUID: [String]] = [:]
    private var skipped = 0
    private var warnings: Set<String> = ["Workout history only. Exported files may not contain saved routines or progression rules."]

    init(options: ExternalCSVOptions, modes: ImportedModes, notes: [String: [String]]) {
        self.options = options; self.modes = modes; self.notes = notes
        identity = ExternalIdentity(source: options.source)
    }

    mutating func add(_ row: ExternalRow) throws {
        let sessionID = identity.session(of: row)
        let mode = modes.mode(of: row)
        // Strong writes 0 in every column a set does not use. A cardio set has no weight or reps, so those zeros are
        // nothing logged.
        let cardio = mode == .cardio
        let weight = cardio ? row.weight.flatMap(nonZero) : row.weight, repValue = cardio ? row.reps.flatMap(nonZero) : row.reps
        // A row with nothing logged (a planned or skipped line) is left out rather than failing the file, whatever
        // its type cell says. Maximum reps alone is a target, not a logged value.
        guard weight != nil || repValue != nil || row.seconds != nil || row.meters != nil || row.rpe != nil else { skipped += 1; return }
        guard let mode else { throw TrainingError.invalid("Unknown exercise type on row \(row.number).") }
        let exerciseID = identity.exercise(of: row, mode: mode)
        if row.type == .blank { untyped.insert(exerciseID) }
        let lift = exerciseIndices[exerciseID] ?? data.exercises.count
        if lift == data.exercises.count {
            exerciseIndices[exerciseID] = lift
            data.exercises.append(Exercise(id: exerciseID, name: row.exercise, muscle: row.muscle.isEmpty ? "Other" : row.muscle, equipment: row.equipment, mode: mode))
            let earlierExercises = identity.earlierExercises(of: row, mode: mode)
            if !earlierExercises.isEmpty { previousExercises[exerciseID] = earlierExercises }
        }
        let variantID = identity.variant(of: row, exercise: exerciseID)
        let track = variantIndices[variantID] ?? data.variants.count
        if track == data.variants.count {
            variantIndices[variantID] = track
            data.variants.append(Variant(id: variantID, exerciseID: exerciseID, label: [row.program, row.workout].filter { !$0.isEmpty }.joined(separator: " · ")))
        }
        if sessionIndices[sessionID] == nil {
            var session = Session(id: sessionID, name: row.workout, startedAt: row.started, endedAt: row.ended ?? row.started)
            if row.ended == nil { unknownEnds.insert(sessionID) }
            if row.workoutID.isEmpty && !row.timed { dayWorkouts.insert(sessionID) }
            session.notes = row.workoutNotes; session.programName = row.program.isEmpty ? nil : row.program
            session.programID = row.program.isEmpty ? nil : identity.program(named: row.program)
            sessionIndices[sessionID] = data.sessions.count; data.sessions.append(session)
            previousSessions[sessionID] = identity.earlierSessions(of: row)
            sourceDates[sessionID] = SourceCell(column: options.columns[.date] ?? "", value: identity.firstDate(of: row))
        }
        let earlierVariants = identity.earlierVariants(of: row, mode: mode)
        if !earlierVariants.isEmpty { previousVariants[variantID] = earlierVariants }
        let s = sessionIndices[sessionID]!
        if let ended = row.ended, unknownEnds.remove(sessionID) != nil { data.sessions[s].endedAt = ended }
        guard data.sessions[s].startedAt == row.started, row.ended == nil || data.sessions[s].endedAt == row.ended else { throw TrainingError.invalid("Conflicting workout times on row \(row.number).") }
        let group = row.group.isEmpty ? nil : row.group
        let e: Int
        if let index = data.sessions[s].exercises.firstIndex(where: { $0.variantID == variantID && $0.group == group }) { e = index }
        else {
            var item = SessionExercise(variant: data.variants[track], exercise: data.exercises[lift])
            item.id = identity.item(of: row, session: sessionID, variant: variantID)
            item.group = group; item.sets = []
            item.notes = notes[row.place]?.joined(separator: "\n") ?? ""
            notesBySets[item.id] = [item.notes]
            data.sessions[s].exercises.append(item); e = data.sessions[s].exercises.count - 1
        }
        if row.unknownKind { warnings.insert("Unrecognized set types retained in source fields and logged as working sets.") }
        let reps = repValue.map { Int($0.rounded(.down)) }
        // A count past the top of its range was beaten, so the range no longer applies.
        let plan = SetPlan(kind: row.kind, load: weight == nil ? .none : .fixed, fixedWeight: weight ?? 0, reps: reps, repCeiling: row.repCeiling.map(Int.init).flatMap { $0 >= (reps ?? 0) ? $0 : nil }, seconds: row.seconds, meters: row.meters, rpe: row.rpe)
        var set = LoggedSet(plan: plan, variant: data.variants[track])
        set.rpe = row.rpe
        // A range starts a set with no count; the reps column is the count done unless it holds the range's minimum.
        if !options.repsAreMinimum { set.repCount = repValue }
        set.id = identity.set(of: row, session: sessionID, variant: variantID); set.completedAt = row.started; set.sourceFields = row.cells
        data.sessions[s].exercises[e].sets.append(set)
        // A set's comment joins its exercise's notes on a line of its own, unless the notes already hold it.
        let held = data.sessions[s].exercises[e].notes
        if !row.notes.isEmpty && !held.contains(row.notes) { data.sessions[s].exercises[e].notes = held.isEmpty ? row.notes : held + "\n" + row.notes }
        notesBySets[data.sessions[s].exercises[e].id, default: []].append(data.sessions[s].exercises[e].notes)
    }

    mutating func bundle() throws -> HistoryBundle {
        // Each track takes its latest workout once, even if the file was in ascending order.
        var unplanned = variantIndices
        for session in data.sessions.sorted(by: { $0.startedAt > $1.startedAt }) {
            for latest in session.exercises {
                guard let v = unplanned.removeValue(forKey: latest.variantID) else { continue }
                data.variants[v].sets = latest.sets.map(\.plan); data.variants[v].workingWeight = latest.importedWorkingWeight
            }
            if unplanned.isEmpty { break }
        }
        guard !data.sessions.isEmpty else { throw TrainingError.invalid("The file has no logged sets.") }
        if options.columns[.endedAt] == nil && options.columns[.workoutDuration] == nil { warnings.insert("Workout duration is unavailable in this export.") }
        if options.columns[.weight] == nil { warnings.insert("No column is mapped to Weight, so the sets have no weights.") }
        if skipped > 0 { warnings.insert(skipped == 1 ? "1 row with no values was left out." : "\(skipped) rows with no values were left out.") }
        return HistoryBundle(content: try data.validated(), warnings: warnings.sorted(), previousSessionIDs: previousSessions, sourceDates: sourceDates,
                             previousVariantIDs: previousVariants, previousExerciseIDs: previousExercises, untypedExercises: untyped, dayWorkouts: dayWorkouts,
                             notesBySets: notesBySets)
    }
}
