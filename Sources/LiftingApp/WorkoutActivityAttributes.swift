#if os(iOS)
import ActivityKit
import Foundation

/// What the Lock Screen and Dynamic Island show during a workout. This file is compiled into both the
/// app and its Live Activity extension, so it depends on nothing else.
struct WorkoutActivityAttributes: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable {
        /// The workout's name. Part of the state, not the attributes, so renaming updates the activity instead of replacing it.
        var name: String
        /// The exercise to do next and its next set, "Set 3 of 4 · 185 lb × 8". Nil once every set is logged.
        var exercise: String?
        var detail: String?
        var completed: Int
        var total: Int
        /// The rest that is running or has run out. Nil between rests.
        var restStart: Date?
        var restEnd: Date?
        /// True once the rest has run out, sent by the app at the end of the rest so the activity says so even if
        /// the stale date did not redraw it. Optional so a state from an earlier build still decodes.
        var restDone: Bool?
        /// The workout's start moved forward by its pauses, so a timer from here reads the time trained.
        var clockStart: Date
        /// The time trained, while the workout is paused.
        var pausedAfter: TimeInterval?
        /// The workout's exercise and set that `exercise` and `detail` name, which Complete Set logs.
        var exerciseID: UUID?
        var setID: UUID?
        /// How far the rest buttons move the rest, in seconds (Settings > Workout).
        var restStep: Int?
        /// The named set is on a lift that uses weight and has none yet, so it is logged from the app's keypad.
        var needsWeight: Bool?
        /// The named set's count is read at the end of its week and has not been entered, so it too is logged from the
        /// app's keypad.
        var needsReps: Bool?
        /// Identifies the rest the buttons belong to. Absent in older activities.
        var restID: String?
    }
    /// The app's rest color for each appearance, as 0xRRGGBB.
    var restLight: UInt32
    var restDark: UInt32
    /// The app's Completed color, for Complete Set. Optional so an activity started by an earlier build still decodes.
    var completedLight: UInt32?
    var completedDark: UInt32?
}
#endif
