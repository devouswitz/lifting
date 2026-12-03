#if os(iOS)
import ActivityKit
import Foundation
import LiftingCore
import UIKit

/// Keeps the Lock Screen and Dynamic Island in step with the workout: the next set, the rest countdown,
/// and the time trained. One activity runs per workout; it ends when the workout is finished or discarded.
@MainActor
final class WorkoutActivity {
    private typealias Live = Activity<WorkoutActivityAttributes>
    private struct Target: Equatable {
        var attributes: WorkoutActivityAttributes
        var state: WorkoutActivityAttributes.ContentState
    }
    private var wanted: Target?
    private var applied: Target?
    private var running = false
    private var applying: Task<Void, Never>?
    /// Asks the store to show the workout again. Called when a rest runs out, to send the "Rest done" state.
    var restEnded: (() -> Void)?
    private var timedEnd: Date?
    private var restEndTimer: Task<Void, Never>?

    /// Shows the workout as it stands now, or ends the activity when there is none. Only the newest state
    /// is sent; a call made while another is being applied replaces it. `fill` is the count checking the
    /// next set will log, when Settings fills one.
    func show(_ data: TrainingData, restStartedAt: Date?, fill: Int? = nil) {
        wanted = data.activeSession.map { Target(attributes: Self.attributes(data.settings), state: Self.state($0, data, restStartedAt, fill)) }
        timeRestEnd(wanted?.state.restDone == false ? wanted?.state.restEnd : nil)
        guard !running else { return }
        running = true
        applying = Task {
            while true {
                let target = wanted
                await apply(target)
                if wanted == target { break }
            }
            running = false
        }
    }

    /// Waits until the activity shows the newest state. A Lock Screen button runs in the background, and the
    /// app can be suspended as soon as it returns.
    func settled() async { await applying?.value }

    /// The stale date redraws the activity as "Rest done" with the app suspended, but iOS does not always redraw
    /// it, notably when a − or + from the Lock Screen moved the end. So while the app runs, which includes the
    /// half minute or so iOS gives it after a Lock Screen button or after leaving the screen, it also sends the
    /// done state itself the moment the rest ends.
    private func timeRestEnd(_ end: Date?) {
        guard end != timedEnd else { return }
        timedEnd = end
        restEndTimer?.cancel(); restEndTimer = nil
        guard let end, end > Date() else { return }
        restEndTimer = Task { [weak self] in
            let time = BackgroundTime("Rest end")
            defer { time.end() }
            do { try await Task.sleep(for: .seconds(end.timeIntervalSinceNow + 0.05)) } catch { return }
            self?.restEnded?()
            await self?.settled()
        }
    }

    private func apply(_ target: Target?) async {
        // Activities outlive the app, so one may be left from an earlier launch.
        let live = Live.activities.filter { $0.activityState == .active || $0.activityState == .stale }
        let current = target.flatMap { target in live.first { $0.attributes == target.attributes } }
        for other in live where other.id != current?.id { await other.end(nil, dismissalPolicy: .immediate) }
        guard let target, ActivityAuthorizationInfo().areActivitiesEnabled else {
            if let current { await current.end(nil, dismissalPolicy: .immediate) }
            applied = nil; return
        }
        // When the rest runs out the content goes stale, which redraws it as "Rest done" with the app suspended.
        let content = ActivityContent(state: target.state, staleDate: target.state.restDone == false ? target.state.restEnd : nil)
        if let current {
            if applied != target { await current.update(content) }
            applied = target
        } else {
            // Fails when the app is not in front; the next change or return to the app tries again.
            applied = (try? Live.request(attributes: target.attributes, content: content)) == nil ? nil : target
        }
    }

    private static func attributes(_ settings: LiftingCore.Settings) -> WorkoutActivityAttributes {
        let colors = settings.colors ?? ColorTheme()
        return WorkoutActivityAttributes(restLight: colors.hex(.rest, dark: false), restDark: colors.hex(.rest, dark: true),
                                         completedLight: colors.hex(.completed, dark: false), completedDark: colors.hex(.completed, dark: true))
    }

    private static func state(_ session: Session, _ data: TrainingData, _ restStartedAt: Date?, _ fill: Int?) -> WorkoutActivityAttributes.ContentState {
        let next = session.nextSet
        let paused = (session.pauses ?? []).reduce(0) { $0 + $1.duration }
        // After a relaunch the rest's start is the set that began it.
        let restStart = restStartedAt ?? session.exercises.flatMap(\.sets).compactMap(\.completedAt).max()
        let now = Date()
        return .init(name: session.name, exercise: next?.exercise.name, detail: next.map { nextSetText($0, unit: data.settings.unit, fill: fill) },
                     completed: session.completedSets, total: session.totalSets,
                     restStart: data.restDeadline.flatMap { _ in restStart }, restEnd: data.restDeadline,
                     restDone: data.restDeadline.map { $0 <= now },
                     clockStart: session.startedAt.addingTimeInterval(paused),
                     pausedAfter: session.pausedAt.map { _ in session.duration() },
                     exerciseID: next?.exercise.id, setID: next?.set.id, restStep: data.settings.restAdjustment,
                     needsWeight: next.map { $0.exercise.needsWeight($0.set) } == true ? true : nil)
    }
}

/// iOS's short allowance to keep running after the app leaves the screen, held until `end`.
@MainActor private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in MainActor.assumeIsolated { self?.end() } }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id); id = .invalid
    }
}

/// "Set 3 of 4 · 185 lb × 8", "Warm-up 1 of 2 · 95 lb × 10", "Set 1 of 1 · 20:00". A range or AMRAP set shows
/// `fill`, the count Complete Set will log, as its reps box does in grey; without one, its target.
func nextSetText(_ next: NextSet, unit: WeightUnit, fill: Int? = nil) -> String {
    let set = next.set
    var parts = ["\(set.plan.kind == .warmup ? "Warm-up" : "Set") \(next.number) of \(next.count)"]
    let reps = set.reps.map(String.init) ?? fill.map(String.init) ?? set.plan.repTarget.map(displayTarget)
    let load = loadText(set.weight, mode: next.exercise.mode, unit: unit).map { $0 == "BW" ? $0 : "\($0) \(unit.rawValue)" }
    if next.exercise.mode == .cardio {
        parts += [set.seconds.map(clockText), set.meters.map(distanceText)].compactMap { $0 }
    } else if let reps {
        parts.append([load, reps].compactMap { $0 }.joined(separator: " × "))
    } else {
        parts += [load, set.seconds.map(clockText)].compactMap { $0 }
    }
    return parts.joined(separator: " · ")
}
#endif
