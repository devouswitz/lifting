import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct SetformLiveBundle: WidgetBundle {
    var body: some Widget { WorkoutLiveActivity() }
}

/// The workout on the Lock Screen and in the Dynamic Island: the next set, the rest countdown or the
/// time trained, and buttons for the rest or the next set. A tap elsewhere opens the workout.
struct WorkoutLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: WorkoutActivityAttributes.self) { context in
            ActivityLayout(context: context).widgetURL(workoutURL)
        } dynamicIsland: { context in
            let workout = WorkoutMoment(context)
            let tint = Color(hex: context.attributes.restDark)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "dumbbell.fill").font(.title3).foregroundStyle(workout.inRest ? tint : Color.secondary).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    WorkoutClock(workout: workout, tint: tint, size: 24).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        WorkoutLines(context: context, workout: workout, tint: tint, clock: false)
                        RestProgress(workout: workout, tint: tint)
                        // The island is always dark.
                        WorkoutButtons(context: context, workout: workout, colors: ActivityColors(context.attributes, dark: true))
                    }.padding(.horizontal, 4)
                }
            } compactLeading: {
                Image(systemName: "dumbbell.fill").foregroundStyle(workout.inRest ? tint : Color.secondary)
            } compactTrailing: {
                if let rest = workout.resting {
                    Text(timerInterval: rest, countsDown: true).monospacedDigit().multilineTextAlignment(.trailing).frame(maxWidth: 44).foregroundStyle(tint)
                } else if workout.restDone {
                    Text("Go").fontWeight(.semibold).foregroundStyle(tint)
                } else {
                    Text("\(context.state.completed)/\(context.state.total)").monospacedDigit()
                }
            } minimal: {
                if let rest = workout.resting {
                    ProgressView(timerInterval: rest, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                        .progressViewStyle(.circular).tint(tint)
                } else {
                    Image(systemName: "dumbbell.fill").foregroundStyle(workout.inRest ? tint : Color.secondary)
                }
            }
            .widgetURL(workoutURL).keylineTint(tint)
        }
        .smallFamily()
    }
    private var workoutURL: URL? { URL(string: "setform://workout") }
}

private extension WidgetConfiguration {
    /// Adds the small layout, which the Apple Watch Smart Stack shows, from iOS 18.
    func smallFamily() -> some WidgetConfiguration {
        if #available(iOS 18.0, *) { return supplementalActivityFamilies([.small]) } else { return self }
    }
}

/// The Lock Screen layout, or from iOS 18 the small one where the system asks for it.
struct ActivityLayout: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>
    var body: some View {
        if #available(iOS 18.0, *) { FamilyContent(context: context) } else { LockScreenWorkout(context: context) }
    }
}

@available(iOS 18.0, *)
private struct FamilyContent: View {
    @Environment(\.activityFamily) private var family
    let context: ActivityViewContext<WorkoutActivityAttributes>
    var body: some View {
        switch family {
        case .small: SmallWorkout(context: context)
        default: LockScreenWorkout(context: context)
        }
    }
}

/// Where the workout stands when the activity is drawn.
struct WorkoutMoment {
    /// The rest still running.
    var resting: ClosedRange<Date>?
    /// A rest that has run out and is waiting for the next set.
    var restDone = false
    var pausedAfter: TimeInterval?
    var clockStart: Date
    /// Resting or just finished resting, when the icon takes the Rest color.
    var inRest: Bool { resting != nil || restDone }

    init(_ context: ActivityViewContext<WorkoutActivityAttributes>) {
        let state = context.state
        clockStart = state.clockStart; pausedAfter = state.pausedAfter
        guard pausedAfter == nil, let end = state.restEnd else { return }
        // The content goes stale at the end of the rest, which redraws it without the app; the app, while it runs,
        // also sends a state marked done. Either one, or a redraw for any other reason after the end, reads done.
        if state.restDone != true, !context.isStale, end > Date() { resting = min(state.restStart ?? end, end.addingTimeInterval(-1))...end }
        else { restDone = true }
    }

    func label(_ state: WorkoutActivityAttributes.ContentState) -> String {
        if resting != nil { return "Rest" }
        if pausedAfter != nil { return "Paused" }
        return "\(state.completed) of \(state.total) sets"
    }
}

/// The rest countdown, "Rest done", or the time trained.
struct WorkoutClock: View {
    let workout: WorkoutMoment
    let tint: Color
    let size: CGFloat
    /// The small layout reads from the leading edge and lets "Rest done" shrink to fit beside its button.
    var small = false
    var body: some View {
        let edge: Alignment = small ? .leading : .trailing
        let text: TextAlignment = small ? .leading : .trailing
        Group {
            // A running timer asks for all the width it is offered, so each is held to what its digits need.
            if let rest = workout.resting {
                Text(timerInterval: rest, countsDown: true).foregroundStyle(tint).multilineTextAlignment(text)
                    .frame(maxWidth: size * (rest.upperBound.timeIntervalSince(rest.lowerBound) >= 3600 ? 4.2 : 3), alignment: edge)
            } else if workout.restDone {
                Text("Rest done").foregroundStyle(tint).fixedSize(horizontal: !small, vertical: false)
            } else if let paused = workout.pausedAfter {
                Text(Duration.seconds(paused).formatted(.time(pattern: paused >= 3600 ? .hourMinuteSecond : .minuteSecond))).fixedSize(horizontal: !small, vertical: false)
            } else {
                Text(timerInterval: workout.clockStart...max(workout.clockStart, Date()).addingTimeInterval(86_400), countsDown: false)
                    .multilineTextAlignment(text).frame(maxWidth: size * 4.2, alignment: edge)
            }
        }
        .font(.system(size: size, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
    }
}

/// The next exercise over its next set, with what the clock is counting at the trailing edge.
struct WorkoutLines: View {
    let context: ActivityViewContext<WorkoutActivityAttributes>
    let workout: WorkoutMoment
    let tint: Color
    /// The Lock Screen carries the clock on the first line; the Dynamic Island shows it above.
    let clock: Bool
    var body: some View {
        VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(context.state.exercise ?? context.state.name).font(.headline).lineLimit(1)
                Spacer(minLength: 0)
                if clock { WorkoutClock(workout: workout, tint: tint, size: 28) }
            }
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(context.state.detail ?? (context.state.total == 0 ? "No exercises yet" : "All sets logged")).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                Text(workout.label(context.state)).font(.caption).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            }.monospacedDigit()
        }
    }
}

/// How much of the rest is left, as a bar that empties. Hidden between rests.
struct RestProgress: View {
    let workout: WorkoutMoment
    let tint: Color
    var body: some View {
        if let rest = workout.resting {
            ProgressView(timerInterval: rest, countsDown: true) { EmptyView() } currentValueLabel: { EmptyView() }
                .progressViewStyle(.linear).tint(tint)
        }
    }
}

struct LockScreenWorkout: View {
    @Environment(\.colorScheme) private var scheme
    let context: ActivityViewContext<WorkoutActivityAttributes>
    var body: some View {
        let workout = WorkoutMoment(context)
        let colors = ActivityColors(context.attributes, dark: scheme == .dark)
        VStack(spacing: 10) {
            WorkoutLines(context: context, workout: workout, tint: colors.rest, clock: true)
            RestProgress(workout: workout, tint: colors.rest)
            WorkoutButtons(context: context, workout: workout, colors: colors)
        }.padding(.horizontal, 16).padding(.vertical, 14)
    }
}

/// The Apple Watch Smart Stack: the exercise, the clock, and one button, Skip during a rest or the check
/// for the next set between rests.
struct SmallWorkout: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isLuminanceReduced) private var dimmed
    let context: ActivityViewContext<WorkoutActivityAttributes>
    var body: some View {
        let workout = WorkoutMoment(context)
        let colors = ActivityColors(context.attributes, dark: scheme == .dark)
        // Between rests, the set the check logs: "Set 3 of 4", the start of the detail line, which is all that fits.
        let set = workout.resting == nil && workout.pausedAfter == nil ? context.state.detail?.components(separatedBy: " · ").first : nil
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(context.state.exercise ?? context.state.name).font(.caption.weight(.semibold)).lineLimit(1)
                WorkoutClock(workout: workout, tint: colors.rest, size: 20, small: true)
                Text(set ?? workout.label(context.state)).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
            }
            Spacer(minLength: 0)
            // Hidden, not removed, when dimmed, so the layout keeps one size awake and dimmed.
            Group {
                if workout.resting != nil {
                    Button(intent: SkipRestIntent()) { ButtonLabel(text: "Skip", ink: colors.onRest, fill: colors.rest).frame(width: 56) }
                        .buttonStyle(.plain).accessibilityLabel("Skip rest")
                } else if context.state.needsWeight != true, let exerciseID = context.state.exerciseID, let setID = context.state.setID {
                    Button(intent: CompleteSetIntent(exerciseID: exerciseID, setID: setID)) {
                        Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundStyle(colors.onCompleted)
                            .frame(width: 44, height: 44).background(colors.completed, in: Circle())
                    }.buttonStyle(.plain).accessibilityLabel("Complete Set")
                }
            }.opacity(dimmed ? 0 : 1).allowsHitTesting(!dimmed).accessibilityHidden(dimmed)
        }.padding(10)
    }
}

/// During a rest, − and + by the app's step and Skip, in the Rest color; between rests, Complete Set for the
/// set named above, in the Completed color, or Enter Weight, which opens its weight keypad in the app when the set
/// has no weight yet. Each is at least 44 points tall for a gloved thumb. On the dimmed Always
/// On screen they are hidden but keep their space, and the lines above read on their own.
struct WorkoutButtons: View {
    @Environment(\.isLuminanceReduced) private var dimmed
    let context: ActivityViewContext<WorkoutActivityAttributes>
    let workout: WorkoutMoment
    let colors: ActivityColors
    var body: some View {
        // Dimmed, the row is invisible but keeps its height: iOS can keep the height the activity had when
        // it was first drawn on the dimmed screen, and a shorter one clipped the clock and the buttons on wake.
        row.opacity(dimmed ? 0 : 1).allowsHitTesting(!dimmed).accessibilityHidden(dimmed)
    }
    @ViewBuilder private var row: some View {
        if workout.resting != nil {
            let step = context.state.restStep ?? 15
            HStack(spacing: 8) {
                Button(intent: AdjustRestIntent(seconds: -step)) { ButtonLabel(text: "−\(stepText(step))", ink: colors.rest, fill: colors.rest.opacity(0.2)) }
                    .accessibilityLabel("Subtract \(step) seconds")
                Button(intent: AdjustRestIntent(seconds: step)) { ButtonLabel(text: "+\(stepText(step))", ink: colors.rest, fill: colors.rest.opacity(0.2)) }
                    .accessibilityLabel("Add \(step) seconds")
                Button(intent: SkipRestIntent()) { ButtonLabel(text: "Skip", ink: colors.onRest, fill: colors.rest) }
                    .accessibilityLabel("Skip rest")
            }.buttonStyle(.plain)
        } else if let exerciseID = context.state.exerciseID, let setID = context.state.setID {
            if context.state.needsWeight == true, let url = URL(string: "setform://workout/weight?exercise=\(exerciseID.uuidString)&set=\(setID.uuidString)") {
                Link(destination: url) { ButtonLabel(text: "Enter Weight", symbol: "scalemass", ink: .primary, fill: Color.secondary.opacity(0.25)) }
                    .accessibilityLabel("Enter Weight")
            } else {
                Button(intent: CompleteSetIntent(exerciseID: exerciseID, setID: setID)) {
                    ButtonLabel(text: "Complete Set", symbol: "checkmark", ink: colors.onCompleted, fill: colors.completed)
                }.buttonStyle(.plain).accessibilityLabel("Complete Set")
            }
        }
    }
    /// "15" or "1m", as on the rest bar in the app.
    private func stepText(_ seconds: Int) -> String { seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds)" }
}

/// A capsule button face filling the width it is given, 44 points tall.
struct ButtonLabel: View {
    let text: String
    var symbol: String?
    let ink: Color
    let fill: Color
    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 15, weight: .bold)) }
            Text(text).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
        }
        .foregroundStyle(ink).frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44).background(fill, in: Capsule())
    }
}

/// The app's Rest and Completed colors for one appearance, each with the ink that reads on it.
struct ActivityColors {
    let rest, onRest, completed, onCompleted: Color
    init(_ attributes: WorkoutActivityAttributes, dark: Bool) {
        let rest = dark ? attributes.restDark : attributes.restLight
        // The app's default Completed color, for an activity started before it was sent.
        let completed = (dark ? attributes.completedDark : attributes.completedLight) ?? (dark ? 0x30D158 : 0x28A745)
        self.rest = Color(hex: rest); onRest = Color(ink: rest)
        self.completed = Color(hex: completed); onCompleted = Color(ink: completed)
    }
}

private extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
    /// Black on a light fill and white on a dark one, as the app chooses.
    init(ink hex: UInt32) {
        let r = Double((hex >> 16) & 255) / 255, g = Double((hex >> 8) & 255) / 255, b = Double(hex & 255) / 255
        self = 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6 ? .black : .white
    }
}
