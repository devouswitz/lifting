import Foundation

enum ExerciseMatching {
    static func identity(_ exercise: Exercise) -> (name: String, equipment: String) {
        var name = exercise.name.trimmingCharacters(in: .whitespacesAndNewlines), equipment = exercise.equipment.lowercased()
        for suffix in ["Barbell", "Dumbbell", "Cable", "Machine", "Smith Machine", "Bodyweight", "Kettlebell"] {
            let ending = " (\(suffix))"
            if name.lowercased().hasSuffix(ending.lowercased()) {
                name = String(name.dropLast(ending.count)); if equipment.isEmpty { equipment = suffix.lowercased() }; break
            }
        }
        return (name.lowercased().filter { $0.isLetter || $0.isNumber }, equipment)
    }
    /// The one exercise with the same name, on the same equipment when the source names one, or else naming no
    /// equipment; failing that, the one with the same movement on the same equipment, so "Bench Press (Dumbbell)"
    /// finds Dumbbell bench press.
    static func match(_ source: Exercise, among exercises: [Exercise]) -> Exercise? {
        let key = identity(source)
        let named = exercises.compactMap { value -> (exercise: Exercise, equipment: String)? in
            let other = identity(value)
            return source.mode == value.mode && key.name == other.name ? (value, other.equipment) : nil
        }
        let same = named.filter { key.equipment.isEmpty || $0.equipment == key.equipment }
        let candidates = (same.isEmpty ? named.filter { $0.equipment.isEmpty } : same).map(\.exercise)
        guard candidates.isEmpty else { return candidates.count == 1 ? candidates.first : nil }
        let movement = EquipmentFamily.movement(source), equipment = ExerciseCategory.key(EquipmentFamily.equipment(source))
        guard source.mode != .cardio, !movement.isEmpty, !equipment.isEmpty else { return nil }
        let versions = exercises.filter {
            $0.mode == source.mode && EquipmentFamily.movement($0) == movement && ExerciseCategory.key(EquipmentFamily.equipment($0)) == equipment
        }
        return versions.count == 1 ? versions.first : nil
    }
}

/// Exercises that are the same movement on different equipment, such as Barbell and Dumbbell Bench Press.
/// Grouped by name, so existing exercises join a family without any migration. Each keeps its own history.
public enum EquipmentFamily {
    static let abbreviations = ["bb": "Barbell", "db": "Dumbbell", "kb": "Kettlebell"]
    /// Equipment that can swap for one another during a lift.
    public static let choices = ["Barbell", "Dumbbell", "Cable", "Machine", "Smith Machine", "Kettlebell", "Resistance Band", "Bodyweight"]

    /// Equipment words, longest first so "Smith Machine" beats "Machine", compiled once: the picker and imports
    /// read the movement of every exercise in a library.
    private static let patterns: [(word: String, regex: NSRegularExpression)] = (choices + abbreviations.keys)
        .sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        .map { ($0, try! NSRegularExpression(pattern: "\\b" + NSRegularExpression.escapedPattern(for: $0) + "\\b", options: .caseInsensitive)) }

    /// The equipment word in a name, with its range.
    static func equipmentWord(in name: String) -> (equipment: String, range: Range<String.Index>)? {
        let whole = NSRange(name.startIndex..., in: name)
        for (word, regex) in patterns {
            if let found = regex.firstMatch(in: name, range: whole), let range = Range(found.range, in: name) {
                return (abbreviations[word] ?? word, range)
            }
        }
        return nil
    }

    /// Movements that go by two names: an incline bench press is the barbell incline press, a shoulder press is an
    /// overhead press, and a seated row is the cable row. Each pair joins one equipment menu. A seated press is not
    /// one of them: lifters keep it beside the standing overhead press, often on the same equipment, so joining the
    /// two listed Dumbbell twice in one menu.
    static let sameMovement = ["inclinebenchpress": "inclinepress", "declinebenchpress": "declinepress",
                               "shoulderpress": "overheadpress", "seatedrow": "row"]

    /// "benchpress" for "Dumbbell Bench Press", "Bench Press (Barbell)", or "DB bench press".
    public static func movement(_ exercise: Exercise) -> String {
        var name = exercise.name
        while let match = equipmentWord(in: name) { name.removeSubrange(match.range) }
        let key = name.lowercased().filter { $0.isLetter || $0.isNumber }
        return sameMovement[key] ?? key
    }

    public static func equipment(_ exercise: Exercise) -> String {
        let field = ExerciseCategory.clean(exercise.equipment)
        if !field.isEmpty { return field }
        return equipmentWord(in: exercise.name)?.equipment ?? (exercise.mode == .bodyweight ? "Bodyweight" : "")
    }

    /// Each member's title in a family's equipment menu: its equipment, or its name where another member is on the
    /// same equipment, such as a lifter's own version beside the catalog's, so no two read the same. Members that
    /// share a name too are numbered in menu order.
    public static func titles(_ family: [Exercise]) -> [String] {
        let keys = family.map { ExerciseCategory.key(equipment($0)) }
        var onEquipment: [String: Int] = [:]
        for key in keys { onEquipment[key, default: 0] += 1 }
        let named = zip(family, keys).map { member, key in
            onEquipment[key, default: 0] > 1 ? member.name : equipment(member).isEmpty ? "Equipment" : equipment(member)
        }
        var seen: [String: Int] = [:]
        let repeated = Set(named.filter { title in named.filter { $0 == title }.count > 1 })
        return named.map { title in
            guard repeated.contains(title) else { return title }
            seen[title, default: 0] += 1
            return "\(title) \(seen[title]!)"
        }
    }

    /// The name for the same movement on other equipment, keeping the original's wording and case.
    public static func name(for exercise: Exercise, equipment: String) -> String {
        var name = exercise.name
        if let match = equipmentWord(in: name) {
            let original = String(name[match.range])
            name.replaceSubrange(match.range, with: original.first?.isUppercase == false ? equipment.lowercased() : equipment)
            return name
        }
        let words = name.split(separator: " ")
        let sentenceCase = words.dropFirst().allSatisfy { $0.first?.isLowercase == true }
        return "\(equipment) \(sentenceCase && words.count > 1 ? name.prefix(1).lowercased() + name.dropFirst() : name)"
    }
}

public extension TrainingData {
    /// Every exercise for the same movement, including this one, ordered by equipment.
    func equipmentFamily(of exerciseID: UUID) -> [Exercise] {
        guard let exercise = exerciseOrCatalog(exerciseID), exercise.mode != .cardio else { return [] }
        let movement = EquipmentFamily.movement(exercise)
        guard !movement.isEmpty else { return [exercise] }
        return (exercises + (self.exercise(exerciseID) == nil ? [exercise] : [])).filter { $0.mode != .cardio && EquipmentFamily.movement($0) == movement }
            .sorted { EquipmentFamily.equipment($0).localizedStandardCompare(EquipmentFamily.equipment($1)) == .orderedAscending }
    }

    /// The family member on the given equipment, created from this exercise when there is none yet.
    mutating func equipmentVersion(of exerciseID: UUID, equipment: String) throws -> Exercise {
        guard let source = exerciseOrCatalog(exerciseID) else { throw TrainingError.invalid("Exercise unavailable.") }
        if let existing = equipmentFamily(of: exerciseID).first(where: { ExerciseCategory.key(EquipmentFamily.equipment($0)) == ExerciseCategory.key(equipment) }) { return existing }
        // The catalog's version keeps one id on every device, so the same choice on two devices makes one exercise.
        if source.mode != .cardio, let entry = ExerciseCatalog.version(movement: EquipmentFamily.movement(source), equipment: equipment), exercise(entry.id) == nil {
            exercises.append(entry)
            return entry
        }
        var created = Exercise(name: EquipmentFamily.name(for: source, equipment: equipment), muscle: source.muscle, equipment: equipment,
                               mode: equipment == "Bodyweight" ? .bodyweight : source.mode == .bodyweight ? .strength : source.mode)
        created.secondaryMuscles = source.secondaryMuscles
        created.techniques = source.techniques
        exercises.append(created)
        return created
    }
}
