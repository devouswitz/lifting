#if os(iOS)
import AppIntents
import LiftingCore

/// Why a shortcut could not run, for Siri or Shortcuts to say.
struct ShortcutError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    init(_ message: String) { self.message = message }
    var localizedStringResource: LocalizedStringResource { "\(message)" }
}

struct StartNextWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Next Workout"
    static let description: IntentDescription? = IntentDescription("Starts the loaded program's next day, or opens the workout already running.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let store = AppStore.shared
        switch store.data.nextWorkout {
        case .resume: store.workoutPresented = true
        // A day that cannot start shows why in the app, as Start on Train does.
        case .start(let id): if let day = store.data.routine(id) { store.start(day) }
        case .unavailable(let reason): throw ShortcutError(reason)
        }
        return .result()
    }
}

struct ResumeWorkoutIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume Workout"
    static let description: IntentDescription? = IntentDescription("Opens the workout in progress.")
    static let openAppWhenRun = true
    @MainActor func perform() async throws -> some IntentResult {
        let store = AppStore.shared
        guard store.data.activeSession != nil else { throw ShortcutError("No workout is running.") }
        store.workoutPresented = true
        return .result()
    }
}

/// Adds a weigh-in for now, as Progress > Body Weight does, without opening the app.
struct LogBodyWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Body Weight"
    static let description: IntentDescription? = IntentDescription("Adds a weigh-in for now, in the weight unit set in Setform.")
    @Parameter(title: "Weight") var weight: Double?
    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$weight) as body weight") }
    @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = AppStore.shared
        let unit = store.data.settings.unit.rawValue
        // Asked here rather than in the parameter, so the question names the unit.
        guard let weight else { throw $weight.needsValueError("What is your body weight in \(unit)?") }
        guard store.perform({ try $0.logBodyWeight(weight) }) else {
            // Said by Siri instead of waiting as an alert for the next time the app opens.
            let message = store.error ?? "Could not log the weigh-in."
            store.error = nil
            throw ShortcutError(message)
        }
        store.saver?.flush()
        return .result(dialog: "Logged \(number(weight)) \(unit).")
    }
}

struct SetformShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartNextWorkoutIntent(), phrases: ["Start next workout in \(.applicationName)", "Start my \(.applicationName) workout"],
                    shortTitle: "Start Next Workout", systemImageName: "dumbbell.fill")
        AppShortcut(intent: ResumeWorkoutIntent(), phrases: ["Resume workout in \(.applicationName)", "Resume my \(.applicationName) workout"],
                    shortTitle: "Resume Workout", systemImageName: "play.fill")
        AppShortcut(intent: LogBodyWeightIntent(), phrases: ["Log body weight in \(.applicationName)", "Log my weight in \(.applicationName)"],
                    shortTitle: "Log Body Weight", systemImageName: "scalemass.fill")
    }
}
#endif
