#if os(iOS)
import Foundation
import LiftingCore
import UserNotifications

extension WorkoutControl {
    /// When Skip or Complete Set last changed the activity from rest to set or back.
    @MainActor private static var lastStep: Date?
    /// The Lock Screen can take seconds to redraw after a button, and the next state puts another button under
    /// the same thumb (Skip, then Complete Set). A second Skip or Complete Set that soon is a repeated tap, not a
    /// new step, so it is ignored. The − and + buttons are not limited.
    @MainActor private static func takesStep(now: Date = Date()) -> Bool {
        if let last = lastStep, now.timeIntervalSince(last) < 2 { return false }
        lastStep = now
        return true
    }

    /// Carries out a Live Activity button in the app's process, then waits for the activity to redraw and the
    /// change to be written, since the app can be suspended as soon as the intent returns.
    @MainActor func run() async throws {
        let store = AppStore.shared
        switch self {
        case .skipRest(let restID):
            if let restID, store.data.currentRestID == restID, Self.takesStep() { store.skipRest(offersUndo: false) }
        case .adjustRest(let seconds, let restID):
            if let restID, store.data.currentRestID == restID { store.adjustRest(Double(seconds)) }
        case .completeSet(let exerciseID, let setID):
            guard Self.takesStep() else { break }
            let shown = store.notice?.id
            store.completeNamedSet(exerciseID: exerciseID, setID: setID)
            // The record notice is drawn inside the app, so from the Lock Screen it arrives as a notification.
            if let notice = store.notice, notice.id != shown, notice.role == .best {
                let content = UNMutableNotificationContent()
                content.title = notice.text
                try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "record.\(setID)", content: content, trigger: nil))
            }
        }
        // Redrawn even when nothing changed, so a button drawn from an older state brings the activity up to date.
        store.refreshLiveActivity()
        await store.liveActivitySettled()
        try store.saver?.flush()
    }
}

extension AppStore {
    /// Logs the set a Live Activity named, as tapping its check does, then closes the exercise if that was its
    /// last set, as the workout screen does a moment after the check. Nothing happens once the set is logged or gone,
    /// or when it still needs a weight or a count (`entryBeforeLogging`); that set is logged from its keypad in the app.
    func completeNamedSet(exerciseID: UUID, setID: UUID) {
        guard let item = activeExercise(exerciseID),
              let set = data.activeSession?.pendingSet(exerciseID: exerciseID, setID: setID), entryBeforeLogging(exerciseID: exerciseID, setID: set.id) == nil else { return }
        toggle(exerciseID, setID)
        collapseCompleted(exerciseID)
    }
}
#endif
