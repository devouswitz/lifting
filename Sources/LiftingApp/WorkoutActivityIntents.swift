#if os(iOS)
import AppIntents
import Foundation

// The Live Activity's buttons. This file is compiled into both the app and its Live Activity extension: the
// extension draws the buttons, and since these are LiveActivityIntents the system runs `perform` in the app's
// process, where `WorkoutControl.run` (WorkoutControls.swift) changes the workout. The extension's `run` is empty.
// `authenticationPolicy` lets them run from the Lock Screen without unlocking the phone.

/// Ends the rest, as Skip on the workout's rest bar does.
struct SkipRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Skip Rest"
    static let isDiscoverable = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed
    @Parameter(title: "Rest") var restID: String?
    init() {}
    init(restID: String?) { self.restID = restID }
    func perform() async throws -> some IntentResult {
        try await WorkoutControl.skipRest(restID).run()
        return .result()
    }
}

/// Moves the end of the rest by the step on the button, as − and + on the rest bar do.
struct AdjustRestIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Adjust Rest"
    static let isDiscoverable = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed
    @Parameter(title: "Seconds") var seconds: Int
    @Parameter(title: "Rest") var restID: String?
    init() {}
    init(seconds: Int, restID: String?) { self.seconds = seconds; self.restID = restID }
    func perform() async throws -> some IntentResult {
        try await WorkoutControl.adjustRest(seconds, restID).run()
        return .result()
    }
}

/// Logs the set the activity names, as its check in the workout does.
struct CompleteSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Complete Set"
    static let isDiscoverable = false
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed
    @Parameter(title: "Exercise") var exerciseID: String
    @Parameter(title: "Set") var setID: String
    init() {}
    init(exerciseID: UUID, setID: UUID) { self.exerciseID = exerciseID.uuidString; self.setID = setID.uuidString }
    func perform() async throws -> some IntentResult {
        if let exercise = UUID(uuidString: exerciseID), let set = UUID(uuidString: setID) {
            try await WorkoutControl.completeSet(exerciseID: exercise, setID: set).run()
        }
        return .result()
    }
}

/// What a Live Activity button asks of the workout.
enum WorkoutControl: Sendable {
    case skipRest(String?)
    case adjustRest(Int, String?)
    case completeSet(exerciseID: UUID, setID: UUID)
}
#endif
