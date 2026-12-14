import Foundation

public enum ExternalHistoryJSON {
    /// Supports flat set-record arrays and Hevy-style workout/exercise/set exports.
    /// Proprietary databases and encrypted backups are deliberately not guessed.
    public static func csv(_ bytes: Data) throws -> Data {
        guard bytes.count <= CSVCodec.fileByteLimit else { throw TrainingError.invalid("Import files must be under 25 MB.") }
        let object = try JSONSerialization.jsonObject(with: bytes)
        let root = object as? [String: Any]
        if root?["schemaVersion"] != nil { throw TrainingError.invalid("Use Restore Backup in Settings for a Setform backup.") }
        guard let records = object as? [[String: Any]] ?? root?["workouts"] as? [[String: Any]] ?? root?["records"] as? [[String: Any]] else { throw TrainingError.invalid("Use a set-record JSON array or a workout JSON export containing exercises and sets.") }
        // Discover the columns first. Keeping a flattened table would copy a workout's notes
        // into every set and allocate every missing cell before we could enforce the CSV limits.
        var keys = Set<String>(), count = 0
        try forEachSet(in: records) { row in
            count += 1
            guard count <= CSVCodec.rowLimit else { throw TrainingError.invalid("The JSON has more than \(CSVCodec.rowLimit.formatted()) sets.") }
            for key in row.keys {
                keys.insert(key)
                guard keys.count <= CSVCodec.columnLimit else { throw TrainingError.invalid("The JSON has too many columns.") }
            }
        }
        guard count > 0 else { throw TrainingError.invalid("The JSON has no sets.") }

        let headers = keys.sorted()
        var csv = Data()
        func appendRow(_ row: [String: Any]?) throws {
            if row != nil { csv.append(contentsOf: [13, 10]) }
            for (index, key) in headers.enumerated() {
                if index > 0 { csv.append(44) }
                let text = try row.map { try string($0[key]) } ?? key
                guard text.utf8.count <= CSVCodec.fieldByteLimit else { throw TrainingError.invalid("The JSON has oversized fields.") }
                let escaped = CSVCodec.escape(text).utf8
                guard csv.count + escaped.count <= CSVCodec.fileByteLimit else { throw TrainingError.invalid("The converted JSON exceeds 25 MB.") }
                csv.append(contentsOf: escaped)
            }
        }
        try appendRow(nil)
        try forEachSet(in: records, appendRow)
        return csv
    }

    /// An exercise's type, equipment and muscle, under any name the mapper reads, which each of its sets takes
    /// unless the set gives its own.
    private static let exerciseKeys = Set([ImportField.mode, .equipment, .muscle].flatMap { ExternalHistoryCSV.aliases[$0] ?? [] }.map(ExternalHistoryCSV.normalized))

    private static func forEachSet(in records: [[String: Any]], _ visit: ([String: Any]) throws -> Void) throws {
        // The first of a field's names that has a value: JSON null arrives as NSNull, which `??` would keep.
        func pick(_ object: [String: Any], _ keys: String...) -> Any? { keys.lazy.compactMap { object[$0] }.first { !($0 is NSNull) } }
        if records.contains(where: { $0["exercises"] != nil }) {
            for workout in records {
                guard let exercises = workout["exercises"] as? [[String: Any]] else { throw TrainingError.invalid("An imported workout has no exercise list.") }
                for exercise in exercises {
                    guard let sets = exercise["sets"] as? [[String: Any]] else { throw TrainingError.invalid("An imported exercise has no set list.") }
                    for (index, set) in sets.enumerated() {
                        var row = set
                        row["title"] = pick(workout, "title", "name")
                        row["start_time"] = pick(workout, "start_time", "started_at", "date")
                        row["end_time"] = pick(workout, "end_time", "ended_at")
                        row["description"] = pick(workout, "description", "notes")
                        row["workout_id"] = workout["id"]
                        row["exercise_title"] = pick(exercise, "title", "name")
                        row["exercise_notes"] = exercise["notes"]
                        row["superset_id"] = exercise["superset_id"]
                        for (key, value) in exercise where exerciseKeys.contains(ExternalHistoryCSV.normalized(key)) && pick(set, key) == nil { row[key] = value }
                        row["set_index"] = pick(set, "index") ?? index
                        row["set_type"] = pick(set, "type", "set_type")
                        try visit(row)
                    }
                }
            }
        } else { try records.forEach(visit) }
    }

    private static func string(_ value: Any?) throws -> String {
        guard let value, !(value is NSNull) else { return "" }
        if let text = value as? String { return text }
        if let n = value as? NSNumber { return n.stringValue }
        let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
        return String(decoding: bytes, as: UTF8.self)
    }
}
