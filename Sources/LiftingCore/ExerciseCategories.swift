import Foundation

/// Categories stay in exercise records, so custom labels travel with existing backups and sync.
public enum ExerciseCategory: String, CaseIterable {
    case equipment, muscle

    public var defaults: [String] {
        switch self {
        case .equipment:
            return ["Barbell", "Dumbbell", "Cable", "Machine", "Smith Machine", "Bodyweight", "Kettlebell", "Resistance Band", "Suspension Trainer", "Plate", "Bike", "Rower", "Treadmill", "Other"]
        case .muscle:
            return ["Chest", "Back", "Lats", "Upper Back", "Lower Back", "Shoulders", "Front Delts", "Side Delts", "Rear Delts", "Arms", "Biceps", "Triceps", "Forearms", "Core", "Legs", "Quadriceps", "Hamstrings", "Glutes", "Calves", "Adductors", "Abductors", "Traps", "Cardio", "Full Body", "Other"]
        }
    }

    public func choices(in exercises: [Exercise]) -> [String] {
        let existing = exercises.flatMap { exercise in
            self == .equipment ? [exercise.equipment] : [exercise.muscle] + (exercise.secondaryMuscles ?? [])
        }
        var seen = Set<String>()
        return (defaults + existing).map(Self.clean).filter {
            !$0.isEmpty && seen.insert(Self.key($0)).inserted
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// Without invisible characters such as a zero-width space pasted from a web page, which would make a second
    /// category that looks the same.
    public static func clean(_ name: String) -> String {
        let visible = String(String.UnicodeScalarView(name.unicodeScalars.filter { $0.properties.generalCategory != .format }))
        return visible.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func key(_ name: String) -> String {
        clean(name).folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Reuse a category rather than creating a second spelling of the same name.
    /// A `|` becomes `/`, since CSV files list muscles between `|` separators.
    public static func resolve(_ name: String, choices: [String]) -> String? {
        let clean = clean(name.replacingOccurrences(of: "|", with: "/"))
        guard !clean.isEmpty, clean.count <= 200 else { return nil }
        return choices.first { key($0) == key(clean) } ?? clean
    }
}
