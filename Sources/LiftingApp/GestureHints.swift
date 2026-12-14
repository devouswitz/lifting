import SwiftUI
import LiftingCore

/// A gesture with no control to show it is there. A hold is taught by one line at the top of a workout, a day, a
/// Progress view, or History's calendar until the lifter uses the gesture or closes the line; then it never shows
/// again. A swipe is taught once by motion instead, at the edges of the row (`SwipeToDelete.lesson`). With Reduce
/// Motion or VoiceOver on, where that motion is not shown or not seen, a swipe has a line like the holds.
enum GestureHint: String, CaseIterable {
    case swipe, sets, reps, weight, badge, move, quick, rest, note, setup, columns, bar
    /// Progress: a lift's goal on Exercises, the goal weight on Body, and on Muscles a target and the swipe on a muscle.
    case goal, bodyGoal, target, muscleSwipe
    /// History's calendar, which changes month only by a swipe.
    case month
    /// A workout's sets can also be skipped; a day's cannot. Cardio has no working weight beside Rest, only the space.
    func text(workout: Bool, lifts: Bool) -> String {
        switch self {
        case .swipe: return "Swipe an exercise's name left to remove it, right to swap or link it."
        case .sets: return workout ? "Swipe a set left to delete it, right to skip or duplicate it." : "Swipe a set left to delete it, right to duplicate it."
        case .reps: return "Hold a reps box to set a target, a range or AMRAP."
        case .weight: return "Hold a set's weight to make it fixed or a percentage."
        case .badge: return "Hold a set's number for its details, or hold and drag to move the set."
        case .move: return "Hold an exercise's name and drag to move it."
        case .quick: return "Hold a button beside Add Set for its setup or to change it."
        case .rest: return "Hold Rest for warm-up and missed-target rest."
        case .note: return "Hold a note to pin it to this day."
        case .setup: return lifts ? "Hold the working weight or the space beside Rest to write an exercise's setup." : "Hold the space beside Rest to write an exercise's setup."
        case .columns: return "Hold the column names to show RPE only where a set has one."
        case .bar: return "Tap or hold the plates line on a weight's keypad to choose or type the lift's bar."
        case .goal: return "Hold the latest value, the chart or a lift in the list to set a goal."
        case .bodyGoal: return "Hold the latest weight or the chart to set a goal weight."
        case .target: return "Hold an area or a muscle for its lifts and its weekly target; an area's hold also adds muscles to it."
        case .muscleSwipe: return "Swipe a muscle right to move it to another area or rename it."
        case .month: return "Swipe the calendar to change the month, and tap its title to return to this one."
        }
    }
    /// A swipe shown by motion on its row. The calendar has no row edge to show its swipe at, so it keeps its line.
    var isSwipe: Bool { self == .swipe || self == .sets || self == .muscleSwipe }
    var symbol: String { isSwipe || self == .month ? "hand.draw" : "hand.tap" }
    /// The gestures a workout has, in the order they are taught. Cardio has no weights, reps, or quick-add buttons,
    /// only a lift loaded on a bar (`bar`) has the plates line, and an exercise moves only when there is another.
    static func workout(lifts: Bool, bar: Bool, moves: Bool) -> [GestureHint] {
        (lifts ? [.swipe, .sets, .reps, .weight, .badge, .move, .quick, .rest, .note, .setup, .columns, .bar]
               : [.swipe, .sets, .badge, .move, .rest, .note, .setup, .columns]).filter { (bar || $0 != .bar) && (moves || $0 != .move) }
    }
    /// A day sets rep targets with a tap, so it has no hold on reps, and a swipe on its sets only deletes. Its note
    /// field is the pinned note itself, so there is nothing to pin. Its RPE column always shows, as that is where RPE
    /// is planned, and its keypads have no plates line.
    static func day(lifts: Bool, moves: Bool) -> [GestureHint] {
        workout(lifts: lifts, bar: false, moves: moves).filter { $0 != .reps && $0 != .sets && $0 != .note && $0 != .columns }
    }
}

/// What a Progress view has on screen to hold or swipe, for the hint line above its card.
struct GestureHintsKey: PreferenceKey {
    static let defaultValue: [GestureHint] = []
    static func reduce(value: inout [GestureHint], nextValue: () -> [GestureHint]) { value += nextValue() }
}

extension AppStore {
    /// The first of these gestures not yet used or closed, when hints are on.
    func nextHint(among hints: [GestureHint]) -> GestureHint? {
        guard data.settings.showsGestureHints else { return nil }
        let learned = Set(data.settings.learnedGestures ?? [])
        return hints.first { !learned.contains($0.rawValue) }
    }
    /// Whether a swipe is due its lesson by motion: hints are on and it is the first swipe not yet learned where it
    /// is, so the exercise's name shows its swipes first and a set after it. A muscle's swipe is on Progress alone.
    func teachesSwipe(_ hint: GestureHint) -> Bool { nextHint(among: hint == .muscleSwipe ? [hint] : [.swipe, .sets]) == hint }
    /// Records that a gesture was used, shown by motion, or its hint closed, so the hint is not shown again.
    func learn(_ hint: GestureHint) {
        guard !storageBlocked, data.settings.learnedGestures?.contains(hint.rawValue) != true else { return }
        perform { $0.settings.learnedGestures = ($0.settings.learnedGestures ?? []) + [hint.rawValue] }
    }
}

struct GestureHintRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.dynamicTypeSize) private var typeSize
    let hints: [GestureHint]
    /// False when every exercise is cardio.
    let lifts: Bool
    /// True in a workout, where a set's swipe right also skips.
    var workout = false
    var body: some View {
        // At accessibility sizes a workout has no column names to hold.
        let shown = typeSize.isAccessibilitySize ? hints.filter { $0 != .columns } : hints
        // Swipes are shown by motion; their lines are for when motion is off or not seen.
        let hint = store.nextHint(among: reduceMotion || voiceOver ? shown : shown.filter { !$0.isSwipe })
        Group {
            if let hint {
                HStack(spacing: 10) {
                    Image(systemName: hint.symbol).foregroundStyle(palette.action).frame(width: 22).accessibilityHidden(true)
                    Text(hint.text(workout: workout, lifts: lifts)).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    // Drawn in its 36 points; the hit area is 44.
                    Button { store.learn(hint) } label: {
                        Image(systemName: "xmark").font(.caption.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(-4).foregroundStyle(.secondary).accessibilityLabel("Hide this hint").accessibilityIdentifier("hint.close")
                }
                .padding(.leading, 6)
                .accessibilityElement(children: .contain).accessibilityIdentifier("hint.\(hint.rawValue)")
                .id(hint).transition(.opacity)
            }
        }.animation(.snappy, value: hint)
    }
}
