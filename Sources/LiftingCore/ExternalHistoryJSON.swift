import Foundation

public enum ExternalHistoryJSON {
    /// Supports flat set-record arrays and Hevy-style workout/exercise/set exports.
    /// Proprietary databases and encrypted backups are deliberately not guessed.
    public static func csv(_ bytes: Data) throws -> Data {
        guard bytes.count <= 25_000_000 else { throw TrainingError.invalid("Import files must be under 25 MB.") }
        let object = try JSONSerialization.jsonObject(with: bytes)
        let root = object as? [String: Any]
        if root?["schemaVersion"] != nil { throw TrainingError.invalid("Use Restore Backup in Settings for a Setform backup.") }
        guard let records = object as? [[String: Any]] ?? root?["workouts"] as? [[String: Any]] ?? root?["records"] as? [[String: Any]] else { throw TrainingError.invalid("Use a set-record JSON array or a workout JSON export containing exercises and sets.") }
        var rows: [[String: Any]] = []
        // The first of a field's names that has a value: JSON null arrives as NSNull, which `??` would keep.
        func pick(_ object: [String: Any], _ keys: String...) -> Any? { keys.lazy.compactMap { object[$0] }.first { !($0 is NSNull) } }
        if records.first?["exercises"] != nil {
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
                        row["set_index"] = pick(set, "index") ?? index
                        row["set_type"] = pick(set, "type", "set_type")
                        rows.append(row)
                    }
                }
            }
        } else { rows = records }
        guard !rows.isEmpty else { throw TrainingError.invalid("The JSON has no sets.") }
        guard rows.count <= CSVCodec.rowLimit else { throw TrainingError.invalid("The JSON has more than \(CSVCodec.rowLimit.formatted()) sets.") }
        let headers = Set(rows.flatMap { $0.keys }).sorted()
        func string(_ value: Any?) throws -> String {
            guard let value, !(value is NSNull) else { return "" }
            if let text = value as? String { return text }
            if let n = value as? NSNumber { return n.stringValue }
            let bytes = try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed])
            return String(decoding: bytes, as: UTF8.self)
        }
        return try CSVCodec.render([headers] + rows.map { row in try headers.map { try string(row[$0]) } })
    }
}
