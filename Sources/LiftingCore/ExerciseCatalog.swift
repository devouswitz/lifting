import Foundation

/// The built-in exercises. A library holds only what its lifter uses: a catalog exercise joins it when first
/// picked, chosen as another equipment version, or matched by an import, with the same id on every device,
/// so two devices that add the same one share one record when they sync. The starter exercises come first.
public enum ExerciseCatalog {
    /// The id an exercise of this name has on every device, the scheme the starter library has always used.
    public static func id(named name: String) -> UUID { ExternalHistoryCSV.stableID("starter|exercise|\(name)") }

    public static let exercises: [Exercise] = starters + added.map { entry in
        var exercise = Exercise(id: id(named: entry.name), name: entry.name, muscle: entry.muscle, equipment: entry.equipment, mode: entry.mode)
        if !entry.secondary.isEmpty { exercise.secondaryMuscles = entry.secondary }
        return exercise
    }

    private static let byID = Dictionary(exercises.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    public static func exercise(_ id: UUID) -> Exercise? { byID[id] }

    /// Other names lifters search by, such as RDL or pec deck.
    public static func otherNames(of id: UUID) -> String? { otherNameIndex[id] }
    private static let otherNameIndex = Dictionary(added.filter { !$0.also.isEmpty }.map { (id(named: $0.name), $0.also) } + starterOtherNames.map { (id(named: $0.0), $0.1) },
                                                   uniquingKeysWith: { first, _ in first })
    private static let starterOtherNames = [("Romanian deadlift", "RDL"), ("Overhead press", "OHP, military press"), ("Triceps pressdown", "pushdown"),
                                            ("Seated dumbbell press", "shoulder press"), ("Seated cable row", "cable row"),
                                            ("Row", "rowing machine, erg"), ("Bike", "cycling"), ("Stair climber", "stairmaster")]

    /// The starter exercises with the muscles `refineStarterMuscles` gives them, so a starter exercise added back
    /// from the catalog matches the copy other devices hold.
    private static let starters: [Exercise] = {
        var data = TrainingData()
        data.exercises = StarterExercises.list.map { Exercise(id: id(named: $0.0), name: $0.0, muscle: $0.1, equipment: $0.2, mode: $0.3) }
        data.refineStarterMuscles()
        return data.exercises
    }()

    /// The catalog exercise of this name, its case, spaces, and punctuation aside.
    static func exercise(named name: String) -> Exercise? { byName[ExternalHistoryCSV.normalized(name)] }
    private static let byName = Dictionary(exercises.map { (ExternalHistoryCSV.normalized($0.name), $0) }, uniquingKeysWith: { first, _ in first })

    /// The muscles these catalog exercises had through Build 44, each naming Back or Shoulders, which the catalog now
    /// splits into their parts. A library exercise still on exactly these takes the catalog's (`splitBackAndShoulders`).
    static let beforeSplit: [String: (muscle: String, secondary: [String])] = [
        "Bench press": ("Chest", ["Triceps", "Shoulders"]), "Incline dumbbell press": ("Chest", ["Shoulders", "Triceps"]),
        "Cable lateral raise": ("Shoulders", []), "Dumbbell lateral raise": ("Shoulders", []),
        "Overhead press": ("Shoulders", ["Triceps"]), "Seated dumbbell press": ("Shoulders", ["Triceps"]),
        "Barbell row": ("Back", ["Biceps"]), "Chest-supported row": ("Back", ["Biceps"]), "Lat pulldown": ("Back", ["Biceps"]),
        "Seated cable row": ("Back", ["Biceps"]), "Pull-up": ("Back", ["Biceps"]), "Chin-up": ("Back", ["Biceps"]),
        "Deadlift": ("Hamstrings", ["Glutes", "Back"]), "Face pull": ("Shoulders", ["Back"]),
        "Push-up": ("Chest", ["Triceps", "Shoulders"]), "Dip": ("Chest", ["Triceps", "Shoulders"]),
        "Dumbbell bench press": ("Chest", ["Triceps", "Shoulders"]), "Smith machine bench press": ("Chest", ["Triceps", "Shoulders"]),
        "Incline bench press": ("Chest", ["Shoulders", "Triceps"]), "Smith machine incline press": ("Chest", ["Shoulders", "Triceps"]),
        "Decline bench press": ("Chest", ["Triceps", "Shoulders"]), "Decline dumbbell press": ("Chest", ["Triceps", "Shoulders"]),
        "Close-grip bench press": ("Triceps", ["Chest", "Shoulders"]), "Machine chest press": ("Chest", ["Triceps", "Shoulders"]),
        "Dumbbell fly": ("Chest", ["Shoulders"]), "Cable fly": ("Chest", ["Shoulders"]), "Machine fly": ("Chest", ["Shoulders"]),
        "Incline dumbbell fly": ("Chest", ["Shoulders"]), "Incline cable fly": ("Chest", ["Shoulders"]),
        "Dumbbell pullover": ("Chest", ["Back"]), "Incline push-up": ("Chest", ["Triceps", "Shoulders"]),
        "Decline push-up": ("Chest", ["Shoulders", "Triceps"]), "Diamond push-up": ("Triceps", ["Chest", "Shoulders"]),
        "Assisted dip": ("Chest", ["Triceps", "Shoulders"]), "Machine dip": ("Triceps", ["Chest", "Shoulders"]),
        "Bench dip": ("Triceps", ["Chest", "Shoulders"]), "Machine shoulder press": ("Shoulders", ["Triceps"]),
        "Smith machine shoulder press": ("Shoulders", ["Triceps"]), "Kettlebell overhead press": ("Shoulders", ["Triceps"]),
        "Arnold press": ("Shoulders", ["Triceps"]), "Push press": ("Shoulders", ["Triceps", "Quadriceps"]),
        "Landmine press": ("Shoulders", ["Chest", "Triceps"]), "Machine lateral raise": ("Shoulders", []),
        "Dumbbell front raise": ("Shoulders", []), "Cable front raise": ("Shoulders", []),
        "Dumbbell reverse fly": ("Shoulders", ["Back"]), "Cable reverse fly": ("Shoulders", ["Back"]),
        "Machine reverse fly": ("Shoulders", ["Back"]), "Barbell upright row": ("Shoulders", ["Traps"]),
        "Cable upright row": ("Shoulders", ["Traps"]), "Band pull-apart": ("Shoulders", ["Back"]),
        "Pike push-up": ("Shoulders", ["Triceps"]), "Handstand push-up": ("Shoulders", ["Triceps"]),
        "Dumbbell row": ("Back", ["Biceps"]), "Machine row": ("Back", ["Biceps"]), "T-bar row": ("Back", ["Biceps"]),
        "Pendlay row": ("Back", ["Biceps"]), "Inverted row": ("Back", ["Biceps"]), "Close-grip lat pulldown": ("Back", ["Biceps"]),
        "Straight-arm pulldown": ("Back", []), "Assisted pull-up": ("Back", ["Biceps"]), "Band-assisted pull-up": ("Back", ["Biceps"]),
        "Muscle-up": ("Back", ["Triceps", "Chest"]), "Rack pull": ("Back", ["Glutes", "Hamstrings", "Traps"]),
        "Back extension": ("Back", ["Glutes", "Hamstrings"]), "Dead hang": ("Forearms", ["Back"]),
        "Trap bar deadlift": ("Quadriceps", ["Glutes", "Hamstrings", "Back"]), "Stiff-leg deadlift": ("Hamstrings", ["Glutes", "Back"]),
        "Good morning": ("Hamstrings", ["Glutes", "Back"]), "Kettlebell swing": ("Glutes", ["Hamstrings", "Back"]),
        "Clean and jerk": ("Full Body", ["Quadriceps", "Glutes", "Shoulders"]),
        "Snatch": ("Full Body", ["Quadriceps", "Glutes", "Shoulders"]), "Thruster": ("Full Body", ["Quadriceps", "Shoulders"]),
        "Turkish get-up": ("Full Body", ["Shoulders", "Core"])
    ]

    // MARK: Matching a library

    /// What tells whether a library already has a catalog exercise under another name.
    struct Key: Equatable {
        var name: String, equipment: String, movement: String, family: String, cardio: Bool
        init(_ exercise: Exercise) {
            let identity = ExerciseMatching.identity(exercise)
            cardio = exercise.mode == .cardio
            name = identity.name; equipment = identity.equipment
            movement = cardio ? "" : EquipmentFamily.movement(exercise)
            family = cardio ? "" : ExerciseCategory.key(EquipmentFamily.equipment(exercise))
        }
        /// The same name, on the same equipment or with none given; or the same movement on the same equipment.
        func covers(_ other: Key) -> Bool {
            guard cardio == other.cardio else { return false }
            if name == other.name && (equipment.isEmpty || other.equipment.isEmpty || equipment == other.equipment) { return true }
            return !cardio && !movement.isEmpty && movement == other.movement && !family.isEmpty && family == other.family
        }
    }
    static let keys = exercises.map(Key.init)

    /// The catalog exercise for a movement on the given equipment.
    static func version(movement: String, equipment: String) -> Exercise? {
        let family = ExerciseCategory.key(equipment)
        guard !movement.isEmpty, !family.isEmpty else { return nil }
        return zip(exercises, keys).first { !$0.1.cardio && $0.1.movement == movement && $0.1.family == family }?.0
    }

    // MARK: The list

    private typealias Entry = (name: String, equipment: String, mode: ExerciseMode, muscle: String, secondary: [String], also: String)
    private static func lift(_ name: String, _ equipment: String, _ muscle: String, _ secondary: [String] = [], also: String = "") -> Entry {
        (name, equipment, .strength, muscle, secondary, also)
    }
    private static func bodyweight(_ name: String, _ muscle: String, _ secondary: [String] = [], equipment: String = "Bodyweight", also: String = "") -> Entry {
        (name, equipment, .bodyweight, muscle, secondary, also)
    }
    private static func cardio(_ name: String, _ equipment: String = "", also: String = "") -> Entry {
        (name, equipment, .cardio, "Cardio", [], also)
    }

    /// Names follow the starter library: sentence case, equipment first ("Dumbbell row"), so versions of one
    /// movement share a name once the equipment word is taken out and join one equipment menu.
    private static let added: [Entry] = [
        // Chest
        lift("Dumbbell bench press", "Dumbbell", "Chest", ["Triceps", "Front Delts"]),
        lift("Smith machine bench press", "Smith Machine", "Chest", ["Triceps", "Front Delts"]),
        lift("Incline bench press", "Barbell", "Chest", ["Front Delts", "Triceps"]),
        lift("Smith machine incline press", "Smith Machine", "Chest", ["Front Delts", "Triceps"]),
        lift("Decline bench press", "Barbell", "Chest", ["Triceps", "Front Delts"]),
        lift("Decline dumbbell press", "Dumbbell", "Chest", ["Triceps", "Front Delts"]),
        lift("Close-grip bench press", "Barbell", "Triceps", ["Chest", "Front Delts"]),
        lift("Machine chest press", "Machine", "Chest", ["Triceps", "Front Delts"]),
        lift("Dumbbell fly", "Dumbbell", "Chest", ["Front Delts"]),
        lift("Cable fly", "Cable", "Chest", ["Front Delts"], also: "crossover"),
        lift("Machine fly", "Machine", "Chest", ["Front Delts"], also: "pec deck"),
        lift("Incline dumbbell fly", "Dumbbell", "Chest", ["Front Delts"]),
        lift("Incline cable fly", "Cable", "Chest", ["Front Delts"]),
        lift("Dumbbell pullover", "Dumbbell", "Chest", ["Lats"]),
        bodyweight("Incline push-up", "Chest", ["Triceps", "Front Delts"]),
        bodyweight("Decline push-up", "Chest", ["Front Delts", "Triceps"]),
        bodyweight("Diamond push-up", "Triceps", ["Chest", "Front Delts"]),
        bodyweight("Assisted dip", "Chest", ["Triceps", "Front Delts"], equipment: "Machine"),
        lift("Machine dip", "Machine", "Triceps", ["Chest", "Front Delts"]),
        bodyweight("Bench dip", "Triceps", ["Chest", "Front Delts"]),

        // Shoulders
        lift("Machine shoulder press", "Machine", "Front Delts", ["Triceps"]),
        lift("Smith machine shoulder press", "Smith Machine", "Front Delts", ["Triceps"]),
        lift("Kettlebell overhead press", "Kettlebell", "Front Delts", ["Triceps"]),
        lift("Arnold press", "Dumbbell", "Front Delts", ["Triceps"]),
        lift("Push press", "Barbell", "Front Delts", ["Triceps", "Quadriceps"]),
        lift("Landmine press", "Barbell", "Front Delts", ["Chest", "Triceps"]),
        lift("Machine lateral raise", "Machine", "Side Delts"),
        lift("Dumbbell front raise", "Dumbbell", "Front Delts"),
        lift("Cable front raise", "Cable", "Front Delts"),
        lift("Dumbbell reverse fly", "Dumbbell", "Rear Delts", ["Upper Back"], also: "rear delt"),
        lift("Cable reverse fly", "Cable", "Rear Delts", ["Upper Back"], also: "rear delt"),
        lift("Machine reverse fly", "Machine", "Rear Delts", ["Upper Back"], also: "rear delt, reverse pec deck"),
        lift("Barbell upright row", "Barbell", "Side Delts", ["Traps"]),
        lift("Cable upright row", "Cable", "Side Delts", ["Traps"]),
        lift("Barbell shrug", "Barbell", "Traps"),
        lift("Dumbbell shrug", "Dumbbell", "Traps"),
        lift("Band pull-apart", "Resistance Band", "Rear Delts", ["Upper Back"], also: "rear delt"),
        bodyweight("Pike push-up", "Front Delts", ["Triceps"]),
        bodyweight("Handstand push-up", "Front Delts", ["Triceps"]),

        // Back
        lift("Dumbbell row", "Dumbbell", "Lats", ["Upper Back", "Biceps"], also: "one-arm row"),
        lift("Machine row", "Machine", "Upper Back", ["Lats", "Biceps"], also: "seated row"),
        lift("T-bar row", "Barbell", "Upper Back", ["Lats", "Biceps"]),
        lift("Pendlay row", "Barbell", "Upper Back", ["Lats", "Biceps"]),
        bodyweight("Inverted row", "Upper Back", ["Lats", "Biceps"], also: "Australian pull-up, body row"),
        lift("Close-grip lat pulldown", "Cable", "Lats", ["Upper Back", "Biceps"], also: "V-bar pulldown"),
        lift("Straight-arm pulldown", "Cable", "Lats", also: "lat pushdown"),
        bodyweight("Assisted pull-up", "Lats", ["Upper Back", "Biceps"], equipment: "Machine"),
        bodyweight("Band-assisted pull-up", "Lats", ["Upper Back", "Biceps"], equipment: "Resistance Band"),
        bodyweight("Muscle-up", "Lats", ["Triceps", "Chest"]),
        lift("Rack pull", "Barbell", "Lower Back", ["Glutes", "Hamstrings", "Traps"]),
        bodyweight("Back extension", "Lower Back", ["Glutes", "Hamstrings"], also: "hyperextension"),
        bodyweight("Dead hang", "Forearms", ["Lats"]),

        // Hinges and hamstrings
        lift("Trap bar deadlift", "Barbell", "Quadriceps", ["Glutes", "Hamstrings", "Lower Back"], also: "hex bar"),
        lift("Sumo deadlift", "Barbell", "Glutes", ["Hamstrings", "Quadriceps", "Adductors"]),
        lift("Dumbbell Romanian deadlift", "Dumbbell", "Hamstrings", ["Glutes"], also: "RDL"),
        lift("Stiff-leg deadlift", "Barbell", "Hamstrings", ["Glutes", "Lower Back"]),
        lift("Single-leg Romanian deadlift", "Dumbbell", "Hamstrings", ["Glutes"], also: "RDL"),
        lift("Good morning", "Barbell", "Hamstrings", ["Glutes", "Lower Back"]),
        lift("Seated leg curl", "Machine", "Hamstrings"),
        lift("Lying leg curl", "Machine", "Hamstrings"),
        bodyweight("Nordic hamstring curl", "Hamstrings", also: "nordic curl"),
        bodyweight("Glute-ham raise", "Hamstrings", ["Glutes"], also: "GHR"),
        lift("Kettlebell swing", "Kettlebell", "Glutes", ["Hamstrings", "Lower Back"]),

        // Squats and lunges
        lift("Smith machine squat", "Smith Machine", "Quadriceps", ["Glutes"]),
        bodyweight("Bodyweight squat", "Quadriceps", ["Glutes"], also: "air squat"),
        lift("Goblet squat", "Dumbbell", "Quadriceps", ["Glutes"]),
        lift("Kettlebell goblet squat", "Kettlebell", "Quadriceps", ["Glutes"]),
        lift("Hack squat", "Machine", "Quadriceps", ["Glutes"]),
        lift("Pendulum squat", "Machine", "Quadriceps", ["Glutes"]),
        lift("Belt squat", "Machine", "Quadriceps", ["Glutes"]),
        lift("Box squat", "Barbell", "Quadriceps", ["Glutes", "Hamstrings"]),
        bodyweight("Jump squat", "Quadriceps", ["Glutes", "Calves"]),
        lift("Dumbbell lunge", "Dumbbell", "Quadriceps", ["Glutes"]),
        lift("Barbell lunge", "Barbell", "Quadriceps", ["Glutes"]),
        lift("Walking lunge", "Dumbbell", "Quadriceps", ["Glutes"]),
        lift("Reverse lunge", "Dumbbell", "Quadriceps", ["Glutes"]),
        lift("Split squat", "Dumbbell", "Quadriceps", ["Glutes"]),
        lift("Step-up", "Dumbbell", "Quadriceps", ["Glutes"]),
        bodyweight("Wall sit", "Quadriceps"),
        bodyweight("Box jump", "Quadriceps", ["Glutes", "Calves"]),
        lift("Sled push", "Other", "Quadriceps", ["Glutes", "Calves"]),

        // Glutes and hips
        lift("Machine hip thrust", "Machine", "Glutes", ["Hamstrings"]),
        bodyweight("Glute bridge", "Glutes", ["Hamstrings"]),
        lift("Barbell glute bridge", "Barbell", "Glutes", ["Hamstrings"]),
        lift("Cable pull-through", "Cable", "Glutes", ["Hamstrings"]),
        lift("Glute kickback", "Cable", "Glutes"),
        lift("Hip abduction", "Machine", "Abductors", ["Glutes"]),
        lift("Hip adduction", "Machine", "Adductors"),

        // Calves
        lift("Seated calf raise", "Machine", "Calves"),
        lift("Smith machine calf raise", "Smith Machine", "Calves"),
        lift("Leg press calf raise", "Machine", "Calves"),

        // Arms
        lift("Barbell curl", "Barbell", "Biceps"),
        lift("EZ-bar curl", "Barbell", "Biceps"),
        lift("Machine curl", "Machine", "Biceps"),
        lift("Cable hammer curl", "Cable", "Biceps", ["Forearms"], also: "rope curl"),
        lift("Preacher curl", "Barbell", "Biceps"),
        lift("Machine preacher curl", "Machine", "Biceps"),
        lift("Incline dumbbell curl", "Dumbbell", "Biceps"),
        lift("Concentration curl", "Dumbbell", "Biceps"),
        lift("Reverse curl", "Barbell", "Forearms", ["Biceps"]),
        lift("Wrist curl", "Dumbbell", "Forearms"),
        lift("Reverse wrist curl", "Dumbbell", "Forearms"),
        lift("Dumbbell overhead triceps extension", "Dumbbell", "Triceps"),
        lift("Skull crusher", "Barbell", "Triceps", also: "lying triceps extension"),
        lift("Triceps kickback", "Dumbbell", "Triceps"),

        // Core
        bodyweight("Side plank", "Core"),
        bodyweight("Hanging knee raise", "Core"),
        bodyweight("Lying leg raise", "Core"),
        bodyweight("Crunch", "Core"),
        lift("Cable crunch", "Cable", "Core"),
        lift("Machine crunch", "Machine", "Core"),
        bodyweight("Sit-up", "Core"),
        bodyweight("Bicycle crunch", "Core"),
        bodyweight("V-up", "Core"),
        bodyweight("Toes-to-bar", "Core", ["Forearms"]),
        bodyweight("Ab wheel", "Core", also: "rollout"),
        bodyweight("Russian twist", "Core"),
        bodyweight("Dead bug", "Core"),
        bodyweight("Hollow hold", "Core"),
        bodyweight("Mountain climber", "Core"),
        lift("Pallof press", "Cable", "Core"),
        lift("Cable woodchop", "Cable", "Core"),

        // Full body, Olympic lifts, and carries
        lift("Power clean", "Barbell", "Full Body", ["Glutes", "Hamstrings", "Quadriceps", "Traps"]),
        lift("Hang clean", "Barbell", "Full Body", ["Glutes", "Hamstrings", "Traps"]),
        lift("Clean and jerk", "Barbell", "Full Body", ["Quadriceps", "Glutes", "Front Delts"]),
        lift("Snatch", "Barbell", "Full Body", ["Quadriceps", "Glutes", "Front Delts"]),
        lift("Thruster", "Barbell", "Full Body", ["Quadriceps", "Front Delts"]),
        lift("Turkish get-up", "Kettlebell", "Full Body", ["Front Delts", "Core"]),
        bodyweight("Burpee", "Full Body"),
        lift("Farmer's walk", "Dumbbell", "Forearms", ["Traps", "Core"], also: "farmer's carry"),
        lift("Suitcase carry", "Dumbbell", "Core", ["Forearms"]),

        // Cardio
        cardio("Elliptical", "Machine"),
        cardio("Swim"),
        cardio("Jump rope"),
        cardio("Hike"),
        cardio("Incline walk", "Treadmill"),
        cardio("Air bike", "Bike", also: "assault bike"),
        cardio("Ski erg", "Machine"),
        cardio("Battle ropes", "Other"),
    ]
}

public extension TrainingData {
    /// Catalog exercises this library has no version of yet, under the catalog's name or another one, in catalog order.
    func catalogExercisesNotInLibrary() -> [Exercise] {
        let ids = Set(exercises.map(\.id)), library = exercises.map(ExerciseCatalog.Key.init)
        return zip(ExerciseCatalog.exercises, ExerciseCatalog.keys)
            .filter { entry, key in !ids.contains(entry.id) && !library.contains { $0.covers(key) } }.map(\.0)
    }

    /// Adds the catalog exercises with these ids that the library lacks, once each, with the catalog's id.
    mutating func addCatalogExercises(_ ids: [UUID]) {
        for id in ids where exercise(id) == nil {
            if let entry = ExerciseCatalog.exercise(id) { exercises.append(entry) }
        }
    }

    /// Whether a library exercise can be deleted: no workout, finished or running, has it, and no day or saved day
    /// plans it.
    func canDeleteExercise(_ id: UUID) -> Bool {
        guard exercise(id) != nil else { return false }
        let plans = Set(variants.filter { $0.exerciseID == id }.map(\.id))
        return !(sessions + [activeSession].compactMap { $0 }).contains { $0.exercises.contains { $0.exerciseID == id } }
            && !routines.contains { $0.slots.contains { plans.contains($0.variantID) } }
    }

    /// Deletes an exercise nothing refers to (`canDeleteExercise`), with its plans and the import links to it.
    /// A plan swapped in for one of its plans becomes a track of its own.
    mutating func deleteExercise(_ id: UUID) throws {
        guard canDeleteExercise(id) else { throw TrainingError.invalid("This exercise is in a workout or a day.") }
        let plans = Set(variants.filter { $0.exerciseID == id }.map(\.id))
        exercises.removeAll { $0.id == id }
        variants.removeAll { plans.contains($0.id) }
        for v in variants.indices where variants[v].substitutionSourceID.map(plans.contains) == true { variants[v].substitutionSourceID = nil }
        historyImports.removeAll { $0.exerciseID == id }
    }

    /// Exercises from the newest finished workouts first, each once, that are still in the library.
    func recentExerciseIDs(limit: Int = 8) -> [UUID] {
        guard limit > 0 else { return [] }
        let library = Set(exercises.map(\.id))
        var seen = Set<UUID>(), result: [UUID] = []
        for index in sessions.indices.sorted(by: { sessions[$0].startedAt > sessions[$1].startedAt }) where sessions[index].skipped != true {
            for item in sessions[index].exercises where library.contains(item.exerciseID) && item.sets.contains(where: { $0.completedAt != nil }) {
                guard seen.insert(item.exerciseID).inserted else { continue }
                result.append(item.exerciseID)
                if result.count == limit { return result }
            }
        }
        return result
    }
}
