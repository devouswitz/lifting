import SwiftUI
import LiftingCore
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
import UserNotifications
#endif

@MainActor
final class AppStore: ObservableObject {
    /// The one store. The app's scene and its App Intents share it, so a Lock Screen button or a shortcut changes
    /// the workout the app shows; an intent that launches the app in the background creates it here.
    static let shared = AppStore()
    @Published var data: TrainingData {
        didSet {
            changedLibraries = [:]
            if let weightRequest, !weightRequest.needsEntry(in: data) { self.weightRequest = nil }
            if restStartedAt != nil, data.restDeadline == nil || oldValue.activeSession?.id != data.activeSession?.id {
                restStartedAt = nil
            }
            // A gym's history is read apart from the others', so another gym reads another history.
            let gymsChanged = oldValue.gyms != data.gyms || oldValue.settings.gymsShareFreeWeights != data.settings.gymsShareFreeWeights || oldValue.activeSession?.gymID != data.activeSession?.gymID
            let historyChanged = oldValue.sessions != data.sessions || gymsChanged
            if historyChanged { previous = nil; lastNotes = nil; liftHistory = [:]; runningRecords = nil }
            if oldValue.activeSession?.id != data.activeSession?.id { liftHistory = [:] }
            // A weigh-in or change of lift mode can affect today's record without
            // changing any earlier workout or even the active set.
            if oldValue.bodyWeights != data.bodyWeights || oldValue.exercises != data.exercises { runningRecords = nil }
            // A set type's choices change what its sets count toward, logged ones too.
            if oldValue.customSetTypes != data.customSetTypes { liftHistory = [:]; runningRecords = nil }
            DistanceDisplay.unit = data.settings.distance
            // The count Complete Set fills comes from history, so an edit there changes what the Lock Screen shows.
            if historyChanged || oldValue.activeSession != data.activeSession || oldValue.restDeadline != data.restDeadline || oldValue.settings != data.settings || oldValue.cycles != data.cycles { refreshLiveActivity() }
            // One place schedules the rest-end alert, so no path that starts, moves, or ends a rest can leave a stale one.
            if oldValue.restDeadline != data.restDeadline {
                // A disposable workout must not replace a real rest notification or fire after the demo closes.
                if !demo { restAlerts.schedule(data.restDeadline) }
                clearRestDone()
            }
        }
    }
    private var previous: PreviousSets?
    /// The note on each plan's exercise in its last workout (`TrainingData.lastExerciseNotes`), built on first use.
    private var lastNotes: [UUID: String]?
    private struct LiftHistoryKey: Hashable { let exerciseID: UUID, mode: ExerciseMode }
    /// Each lift's saved workouts of the type the running workout judges it as, built when first needed, and the
    /// running workout's records for the workout as it was when they were worked out.
    private var liftHistory: [LiftHistoryKey: [LiftSession]] = [:]
    private var runningRecords: (session: Session, records: [UUID: RecordKind])?
    /// A short confirmation shown at the top of the screen, then cleared.
    @Published var notice: Notice?
    /// The one change that can be taken back, shown as a pill above the bottom edge. It goes once it has been up for
    /// `undoSeconds` with the app in front, or sooner when it is used or closed, a set is logged, or another change
    /// that can be taken back replaces it.
    @Published var undoStep: UndoStep? { didSet { if undoStep?.id != oldValue?.id { undoExpiry?.cancel(); undoExpiry = nil } } }
    private var undoExpiry: Task<Void, Never>?
    /// When the app last came to the front, by the system's uptime, or nil while it is away, as `leftFront` and
    /// `cameToFront` report it; and the time spent in front before that.
    private var frontSince: TimeInterval? = ProcessInfo.processInfo.systemUptime
    private var frontBefore: TimeInterval = 0
    var inFront: Bool { frontSince != nil }
    /// Seconds the app has spent in front since launch.
    var frontTime: TimeInterval { frontBefore + (frontSince.map { ProcessInfo.processInfo.systemUptime - $0 } ?? 0) }
    enum SaveAction { case finish, discard, delete, importCSV, restore }
    @Published private(set) var pendingSave: SaveAction?
    @Published var error: String?
    /// Screens able to show `error`, in the order they appeared; the last one shows it (StoreErrorAlert).
    private(set) var errorPresenters: [UUID] = []
    @Published var storageBlocked = false
    /// True while storage is blocked because the library's files can't be opened yet (`LocalRepository.Locked`), as
    /// before the phone is first unlocked after it restarts. `openLockedLibrary` reads them once they open.
    @Published private(set) var libraryLocked = false
    /// The workout screen is up. Kept on the device for a library on disk, so a workout still running when the
    /// app is launched again, as after iOS ended it in the background, opens on the screen it was left on
    /// (`reopenWorkout`).
    @Published var workoutPresented = false {
        didSet { if workoutPresented != oldValue, repository != nil { UserDefaults.standard.set(workoutPresented, forKey: Self.workoutScreenKey) } }
    }
    static let workoutScreenKey = "workout.screen"
    /// The workout just finished or discarded, kept so the workout screen still shows it while it slides away.
    @Published private(set) var closingSession: Session?
    /// The workout the workout screen shows: the active one, or the one it is closing on.
    var workoutSession: Session? { data.activeSession ?? closingSession }
    /// True while asking what to do with a running workout that has gone untouched.
    @Published var forgottenWorkoutPrompt = false
    private var forgottenCheck: Task<Void, Never>?
    /// The exercise card the workout screen scrolls to, and a count bumped by each request, so asking for the same
    /// card again scrolls again (`focusExercise`).
    @Published private(set) var autoFocusedExerciseID: UUID?
    @Published private(set) var autoFocusRevision = 0
    /// A set whose weight keypad the workout screen should open, asked for by Enter Weight on the Lock Screen.
    @Published var weightRequest: SetAddress?
    /// When the current rest began, so the rest ring keeps its scale across ±15 and reopening the workout.
    @Published var restStartedAt: Date? { didSet { refreshLiveActivity() } }
    /// When the current rest began. A relaunch forgets `restStartedAt`; the rest then dates from the last set logged.
    var restStart: Date? { restStartedAt ?? data.activeSession?.exercises.flatMap(\.sets).compactMap(\.completedAt).max() }
    /// Bumped when a workout ends, so Train returns to its first screen.
    @Published var trainRevision = 0
    /// Screens pushed on Train. Cleared when a workout ends.
    @Published var trainPath = NavigationPath()
    /// Bumped when a backup is restored, so Train drops screens for days and workouts the backup may not have.
    @Published var restoreRevision = 0
    @Published var syncConfiguration = FolderSyncConfiguration()
    @Published var syncStatus = "Off"
    /// Why backup and sync stopped at launch, shown in Settings with both switches off until a configuration is saved.
    @Published var syncPaused: String?
    @Published var syncing = false
    @Published var lastFolderSync: Date?
    /// Last Apple Health problem, shown in Settings.
    @Published var healthStatus: String?
    #if canImport(HealthKit) && os(iOS)
    let health: HealthBridge? = HealthBridge.isAvailable ? HealthBridge() : nil
    #endif
    var healthRefreshing = false
    var healthRefreshPending = false
    /// The shortest save delay asked for while a refresh was running, used when it runs again.
    var healthPendingSaveDelay: TimeInterval?
    /// Callers that asked for a refresh while one was running, resumed once it has run again.
    var healthRefreshWaiters: [CheckedContinuation<Void, Never>] = []
    /// How long Lifting waits for a watch workout before saving its own. `--health-save-delay` shortens it for testing.
    let healthSaveDelay: TimeInterval = {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "--health-save-delay"), arguments.indices.contains(index + 1), let value = TimeInterval(arguments[index + 1]) else { return HealthMatching.saveDelay }
        return max(0, value)
    }()
    /// How long the undo pill stays up. `--undo-seconds` lengthens it for UI tests, which take longer than a lifter
    /// between a change and its Undo.
    let undoSeconds: Double
    /// How long a notice stays up. `--notice-seconds` lengthens it for the UI test that swipes one away.
    let noticeSeconds: Double
    private static func seconds(_ flag: String, in arguments: [String], default standard: Double) -> Double {
        guard let index = arguments.firstIndex(of: flag), arguments.indices.contains(index + 1), let value = Double(arguments[index + 1]) else { return standard }
        return max(0, value)
    }
    var syncState: DeviceSyncState?
    var syncMemory = FolderSyncMemory()
    var syncGeneration = 0
    var syncConfigurationLoaded = false
    var pendingSync: Task<Void, Never>?
    let repository: LocalRepository?
    /// Writes the library off the main thread. Nil in demo mode, which saves nothing.
    let saver: SaveQueue?
    let notifications = WorkoutNotifications()
    #if os(iOS)
    private let liveActivity = WorkoutActivity()
    #endif
    let demo: Bool

    init(arguments: [String] = ProcessInfo.processInfo.arguments) {
        defer { DistanceDisplay.unit = data.settings.distance }
        undoSeconds = Self.seconds("--undo-seconds", in: arguments, default: 3)
        noticeSeconds = Self.seconds("--notice-seconds", in: arguments, default: 2.5)
        let showcase = arguments.contains("--showcase")
        demo = arguments.contains("--demo") || showcase
        let directoryIndex = arguments.firstIndex(of: "--data-directory")
        let testDirectory = directoryIndex.flatMap { index in arguments.indices.contains(index + 1) ? URL(fileURLWithPath: arguments[index + 1], isDirectory: true) : nil }
        if demo && testDirectory == nil {
            repository = nil; saver = nil; data = showcase ? .showcase() : .demo(); return
        }
        let root = testDirectory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!.appendingPathComponent("Lifting", isDirectory: true)
        repository = LocalRepository(url: root.appendingPathComponent("training.json"))
        saver = SaveQueue(repository!)
        let opened = Self.open(repository!, starter: showcase ? .showcase() : demo ? .demo() : Self.starter)
        data = opened.data; storageBlocked = opened.blocked; libraryLocked = opened.locked; error = opened.error
        if opened.unsaved { scheduleSave(data) }
        if !libraryLocked && !storageBlocked { settleStagedMerge() }
        if !libraryLocked && !storageBlocked { reopenWorkout() }
        #if os(iOS)
        if libraryLocked {
            _ = NotificationCenter.default.addObserver(forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.openLockedLibrary() }
            }
        }
        #endif
    }

    private static var starter: TrainingData { .starter(unit: Locale.current.measurementSystem == .us ? .lb : .kg) }

    /// The library as reading its file leaves the store (`open`).
    private struct OpenedLibrary {
        var data = TrainingData()
        /// The file could not be read, so nothing may be saved over it.
        var blocked = false
        /// The file can't be opened yet (`LocalRepository.Locked`).
        var locked = false
        var error: String?
        /// The library differs from its file until it is saved.
        var unsaved = false
    }

    /// Reads the library, at launch or once the phone is unlocked (`openLockedLibrary`). `starter` is the library
    /// for a missing file.
    private static func open(_ repository: LocalRepository, starter: @autoclosure () -> TrainingData) -> OpenedLibrary {
        let deviceSync = FolderSyncConfiguration.deviceSyncSaved(in: repository.url.deletingLastPathComponent())
        do {
            let loaded = try repository.load(deviceSync: deviceSync)
            // A library left waiting while device sync is off is saved without the wait, so a relaunch after sync is
            // turned on finds nothing waiting.
            var opened = OpenedLibrary(data: loaded?.data ?? starter(), unsaved: loaded?.endedSyncRecovery == true)
            // With device sync on, a starter library opened for a missing one waits for the next pull to take back what
            // this device synced. Even without local revisions, the saved device ID can resume a published replica.
            if loaded == nil, deviceSync { opened.data.markForSyncRecovery() }
            if loaded?.recoveredBackup == true { opened.error = "Recovered the previous local save. Export a backup now." }
            return opened
        } catch is LocalRepository.Locked {
            return OpenedLibrary(blocked: true, locked: true)
        } catch {
            return OpenedLibrary(blocked: true, error: error.localizedDescription)
        }
    }

    /// Writes a library off the main thread, as an edit is saved. A write that fails says so (`saveFailed`).
    func scheduleSave(_ library: TrainingData) {
        saver?.schedule(library) { [weak self] error in Task { @MainActor in self?.saveFailed(error) } }
    }

    /// Reads the library the phone kept locked at launch, once it opens, and starts what the scene starts at launch
    /// from a library it could read: reminders, backup and sync, and Apple Health. Does nothing in any other state.
    func openLockedLibrary() {
        guard libraryLocked, let repository else { return }
        let opened = Self.open(repository, starter: Self.starter)
        guard !opened.locked else { return }
        libraryLocked = false
        data = opened.data; storageBlocked = opened.blocked; error = opened.error
        if opened.unsaved { scheduleSave(data) }
        guard !storageBlocked else { return }
        settleStagedMerge()
        reopenWorkout()
        refreshWorkoutReminders()
        watchForForgottenWorkout()
        loadSyncConfigurationOnce()
        scheduleFolderSync()
        Task { await startHealth() }
    }

    /// At launch, or once a library the phone kept locked opens: a running workout whose screen was up when the app
    /// last ran opens on it again, over the tab it was left on. One untouched long enough to be asked about
    /// (`forgottenWorkoutPrompt`) is asked about first, from that tab, as before; Keep Going opens it.
    private func reopenWorkout() {
        guard repository != nil, let session = data.activeSession, session.forgottenSince(at: Date()) == nil,
              UserDefaults.standard.object(forKey: Self.workoutScreenKey) as? Bool ?? true else { return }
        workoutPresented = true
    }

    /// The app came to the front.
    func cameToFront() {
        if frontSince == nil { frontSince = ProcessInfo.processInfo.systemUptime }
        // A library the phone kept locked at launch opens now that the phone is unlocked.
        openLockedLibrary()
        refreshLiveActivity(); watchForForgottenWorkout()
        // A save that failed, as on a full disk, is tried again, and one that still fails says so.
        Task { await retryFailedSave(); await syncNow(); await refreshHealth() }
    }
    /// The app left the front: for the app switcher, Control Center, a notification, the Lock Screen or another app.
    /// Edits are written in the background; they finish before the app can be suspended, with any text still being typed.
    func leftFront(background: Bool) {
        // A change made as the app leaves, or while it is away, keeps its pill until the lifter has been back for its
        // time, and other timed changes to the screen wait for him too (`waitInFront`).
        if let since = frontSince { frontBefore += ProcessInfo.processInfo.systemUptime - since; frontSince = nil }
        commitPendingText(); try? saver?.flush()
        #if os(iOS)
        if background { syncBeforeSuspend() }
        #endif
    }

    private func editableLibrary() throws -> TrainingData {
        guard !storageBlocked else {
            if libraryLocked { throw LocalRepository.Locked() }
            throw TrainingError.invalid("Use Restore Backup in Settings to recover your preserved data.")
        }
        return data
    }

    private nonisolated static func edit<Value>(_ data: TrainingData, _ change: (inout TrainingData) throws -> Value) throws -> (library: TrainingData, value: Value)? {
        var next = data
        let result = try change(&next)
        guard next != data else { return nil }
        // Imported, finished, or redated workouts take their body weight from the log.
        if next.sessions != data.sessions && !next.sessions.elementsEqual(data.sessions, by: {
            $0.id == $1.id && ($0.endedAt ?? $0.startedAt) == ($1.endedAt ?? $1.startedAt)
        }) {
            next.refreshSessionBodyWeights()
        }
        next.settleCycles(since: data)
        next.refreshBars(since: data)
        if next.activeSession != data.activeSession, next.activeSession != nil { next.activeSession?.lastActivityAt = Date() }
        try next.validateEdit(from: data)
        return (next, result)
    }

    private func publish(_ next: TrainingData) {
        let workoutChanged = next.activeSession != data.activeSession
        let remindersChanged = next.settings.workoutReminders != data.settings.workoutReminders
        data = next
        if workoutChanged || remindersChanged { refreshWorkoutReminders() }
        if workoutChanged { watchForForgottenWorkout() }
        scheduleFolderSync()
    }

    func saveFailed(_ error: Error) { self.error = "Could not save. \(error.localizedDescription)" }
    /// Writes the newest edit a failed background save left unwritten, and says so when it still cannot be written.
    func retryFailedSave() async {
        do { try await saver?.retryFailedWrite() } catch { saveFailed(error) }
    }

    /// The library as a day's next workout sees it (`TrainingData.withChanges`), or as saved with no day.
    func library(for dayID: UUID?) -> TrainingData {
        guard let dayID, data.hasDayChanges(dayID) else { return data }
        if let changed = changedLibraries[dayID] { return changed }
        let changed = data.withChanges(to: dayID)
        changedLibraries[dayID] = changed
        return changed
    }
    private var changedLibraries: [UUID: TrainingData] = [:]
    /// Makes a change to the library, or with a day, for that day's next workout only, until Save Day
    /// (`TrainingData.changeForNextWorkout`).
    @discardableResult func perform(forNextWorkout dayID: UUID?, _ change: (inout TrainingData) throws -> Void) -> Bool {
        guard let dayID else { return perform(change) }
        return perform { try $0.changeForNextWorkout(dayID, change) }
    }

    @discardableResult func perform(saveBeforePublishing: Bool = false, _ change: (inout TrainingData) throws -> Void) -> Bool {
        do {
            guard let next = try Self.edit(editableLibrary(), change)?.library else { return true }
            if saveBeforePublishing {
                try saver?.write(next)
            } else {
                scheduleSave(next)
            }
            publish(next)
            return true
        } catch { self.error = error.localizedDescription; return false }
    }
    /// Makes an edit that creates something and returns it, such as a new day's ID, or nil when the edit was refused,
    /// so nothing that was not saved is opened.
    func create<Value>(_ change: (inout TrainingData) throws -> Value) -> Value? {
        var made: Value?
        guard perform({ made = try change(&$0) }) else { return nil }
        return made
    }

    /// Whether a workout, import or restore can start saving. While another one saves, it says to try again.
    private func readyToSave() -> Bool {
        guard pendingSave == nil else { error = "Still saving. Try again in a moment."; return false }
        return true
    }

    /// Keep a workout or import available for retry until the write succeeds.
    /// The edit runs on a snapshot and may repeat. Only use its return value
    /// for side effects (dismissal, Health changes or success feedback).
    func saveAndPublish<Value: Sendable>(_ action: SaveAction,
                                         _ change: @escaping @Sendable (inout TrainingData) throws -> Value?) async -> Value? {
        guard readyToSave() else { return nil }
        pendingSave = action
        do {
            // Re-enable the form before publishing a failure. A system alert
            // presented from a disabled form keeps its OK button disabled.
            defer { pendingSave = nil }
            while true {
                let before = try editableLibrary()
                let edit = try await Task.detached(priority: .userInitiated) { try Self.edit(before, change) }.value
                guard data == before else { continue }
                guard let edit, let value = edit.value else { return nil }
                if let saver {
                    let prepared = try await saver.prepare(edit.library)
                    // A Lock Screen action or sync may have edited the library
                    // during encoding. Reapply to the latest copy in that case.
                    guard data == before else { continue }
                    try saver.write(prepared)
                }
                publish(edit.library)
                return value
            }
        } catch { self.error = error.localizedDescription; return nil }
    }

    func previousSet(_ set: LoggedSet, in item: SessionExercise) -> LoggedSet? {
        if previous == nil { previous = data.previousSets }
        return previous?.set(matching: set, in: item, on: data.previousDay)
    }

    func previousWeightElsewhere(_ set: LoggedSet, in item: SessionExercise) -> Double? {
        if previous == nil { previous = data.previousSets }
        return previous?.weightElsewhere(for: set, in: item, on: data.previousDay)
    }

    /// The note written on this plan's exercise the last time it was in a workout, when that workout had one.
    func lastNote(variantID: UUID) -> String? {
        if lastNotes == nil { lastNotes = data.lastExerciseNotes }
        return lastNotes?[variantID]
    }

    /// The record a logged set of the running workout holds so far, judged as History judges a saved workout:
    /// weight, estimated 1RM, or reps.
    func recordKind(_ set: LoggedSet) -> RecordKind? {
        guard set.completedAt != nil, let session = data.activeSession else { return nil }
        if runningRecords?.session != session {
            let records = data.records(inRunning: session) { id, mode in
                let key = LiftHistoryKey(exerciseID: id, mode: mode)
                if let saved = liftHistory[key] { return saved }
                let saved = data.liftSessions(exerciseID: id, mode: mode)
                liftHistory[key] = saved
                return saved
            }
            runningRecords = (session, Dictionary(records.map { ($0.setID, $0.kind) }, uniquingKeysWith: { first, _ in first }))
        }
        return runningRecords?.records[set.id]
    }

    /// Adds or removes a screen that can show `error`. A pending error is shown again by whichever is now in front.
    func presentsErrors(_ token: UUID, _ present: Bool) {
        if present { errorPresenters.append(token) } else { errorPresenters.removeAll { $0 == token } }
        if error != nil { objectWillChange.send() }
    }

    /// Shows a short confirmation at the top of the screen and clears it after a moment. Given a way to take the
    /// change back, it is offered as the undo pill at the bottom instead (`offerUndo`).
    func announce(_ text: String, symbol: String = "checkmark.circle.fill", role: ColorRole = .completed, undo: (() -> Bool)? = nil) {
        if let undo { offerUndo(text, workout: false, run: undo); return }
        let notice = Notice(text: text, symbol: symbol, role: role)
        self.notice = notice
        Task { [weak self, noticeSeconds] in
            try? await Task.sleep(for: .seconds(noticeSeconds))
            if self?.notice?.id == notice.id { self?.notice = nil }
        }
    }

    /// Offers one change to take back, in place of any offered before. `workout` is true for a change to the
    /// running workout, whose pill shows on the workout screen; the rest show on the app's other screens. A change
    /// made while the workout screen is up, as to a saved plan opened from it, shows there too. `run` returns false
    /// when the change could not be taken back, having shown why; one that ran and changed nothing is reported by
    /// `undo`.
    func offerUndo(_ text: String, workout: Bool, run: @escaping () -> Bool) {
        let step = UndoStep(text: text, onWorkoutScreen: workout || workoutPresented, changesWorkout: workout, run: run)
        undoStep = step
        AccessibilityNotification.Announcement("\(text). Undo available.").post()
        // With VoiceOver the pill stays until the next change or Dismiss: reaching it takes longer than a glance.
        #if os(iOS)
        if UIAccessibility.isVoiceOverRunning { return }
        #endif
        undoExpiry = Task { [weak self, undoSeconds] in
            do { try await self?.waitInFront(undoSeconds) } catch { return }
            if self?.undoStep?.id == step.id { self?.undoStep = nil }
        }
    }
    /// Returns once the app has spent `seconds` in front, from now: time away from the front, in another app or
    /// with the phone locked, does not count, so a change timed to the screen never lands the moment the lifter
    /// comes back. Throws when the task is cancelled.
    func waitInFront(_ seconds: Double) async throws {
        let end = frontTime + seconds
        while true {
            try Task.checkCancellation()
            let left = end - frontTime
            if left <= 0 { return }
            try await Task.sleep(for: .seconds(inFront ? left : 0.05))
        }
    }
    /// Takes back the offered change. A step that left the library as it was, as when what it would put back has
    /// changed since, says so instead of "Undone".
    func undo() {
        guard let step = undoStep else { return }
        undoStep = nil
        let before = data
        guard withAnimation(.snappy, { step.run() }) else { return }
        guard data != before else {
            if error == nil { error = "This has changed since, so it can't be undone." }
            return
        }
        Haptic.light.play()
        AccessibilityNotification.Announcement("Undone").post()
    }
    /// A change to the workout the pill can't take back ends the chance to take back the one before it. A saved plan
    /// changed from the workout screen keeps its undo.
    func clearWorkoutUndo() { if undoStep?.changesWorkout == true { undoStep = nil } }

    /// Makes a change to the running workout that the undo pill can take back. Undo restores the sets, their order,
    /// and the rest timer with its start as they were (`TrainingData.undoSessionChange`). Returns false when the
    /// change failed. A change that left the workout as it was offers nothing to undo. `undone` runs after the
    /// change has been taken back.
    @discardableResult func undoable(_ text: String, feel: Haptic? = nil, undone: (() -> Void)? = nil, _ change: (inout TrainingData) throws -> Void) -> Bool {
        guard let before = data.activeSession else { return false }
        let restBefore = data.restDeadline, startBefore = restStartedAt
        guard perform(change) else { return false }
        guard let after = data.activeSession, after.id == before.id, after != before || data.restDeadline != restBefore else { return true }
        let restAfter = data.restDeadline
        feel?.play()
        offerUndo(text, workout: true) { [weak self] in
            guard let self, self.perform({ try $0.undoSessionChange(from: before, to: after, restBefore: restBefore, restAfter: restAfter) }) else { return false }
            if restBefore != restAfter, self.data.restDeadline == restBefore { self.restStartedAt = startBefore }
            // An exercise that returns is scrolled to, so the undo is seen.
            if let back = before.exercises.first(where: { item in !after.exercises.contains { $0.id == item.id } }) {
                self.focusExercise(back.id)
            }
            undone?()
            return true
        }
        return true
    }

    /// Takes an exercise out of the workout at once; the undo pill puts it back.
    func removeExercise(_ id: UUID) {
        guard let name = activeExercise(id)?.name else { return }
        withAnimation(.snappy) { _ = undoable("Removed \(name)") { $0.removeSessionExercise(id) } }
    }
    /// Copies last time's values into one set still to do, or, given no set, into every such set of the exercise.
    /// A logged set is never overwritten and a skipped one is left alone. The undo pill puts the sets back as they were.
    func fillFromPrevious(_ exerciseID: UUID, setID: UUID? = nil) {
        guard let item = activeExercise(exerciseID) else { return }
        let previous = Dictionary(item.sets.filter { $0.isPending && (setID == nil || $0.id == setID) }
            .compactMap { set in previousSet(set, in: item).map { (set.id, $0) } }, uniquingKeysWith: { first, _ in first })
        guard !previous.isEmpty else { return }
        withAnimation(.snappy) { _ = undoable("Filled from Previous", feel: .light) { try $0.fillSessionSets(exerciseID: exerciseID, from: previous) } }
    }
    /// Links an exercise with the one above it for this workout: a new superset, or one more in that exercise's
    /// superset or circuit. The undo pill unlinks it.
    func linkToAbove(_ id: UUID) {
        guard let above = data.activeSession?.exerciseAbove(id) else { return }
        withAnimation(.snappy) { _ = undoable("Linked with \(above.name)", feel: .light) { try $0.linkSessionExerciseToAbove(id) } }
    }
    /// Takes an exercise out of its superset or circuit for this workout; the undo pill links it again.
    func unlink(_ id: UUID) {
        guard let name = activeExercise(id)?.name else { return }
        withAnimation(.snappy) { _ = undoable("Unlinked \(name)", feel: .light) { $0.unlinkSessionExercise(id) } }
    }
    /// Makes an undoable change to one set of the running workout. `text` gets the set's badge to name it in the
    /// undo pill.
    private func undoableSet(_ exerciseID: UUID, _ setID: UUID, feel: Haptic? = .light, undone: (() -> Void)? = nil,
                             text: (String) -> String, _ change: (inout TrainingData) throws -> Void) {
        guard let item = activeExercise(exerciseID), let index = item.sets.firstIndex(where: { $0.id == setID }) else { return }
        let label = setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes)
        withAnimation(.snappy) { _ = undoable(text(label), feel: feel, undone: undone, change) }
    }
    /// Adds a copy of a set's plan right below it, still to do; the undo pill takes it away.
    func duplicateSet(_ exerciseID: UUID, _ setID: UUID) {
        undoableSet(exerciseID, setID, text: { "Duplicated set \($0)" }) { _ = try $0.duplicateSessionSet(exerciseID: exerciseID, setID: setID) }
    }
    /// Deletes a set from the workout at once; the undo pill puts it back, and reopens its exercise if deleting its
    /// last set to do closed it.
    func removeSet(_ exerciseID: UUID, _ setID: UUID) {
        undoableSet(exerciseID, setID, feel: nil, undone: { [weak self] in self?.reopen(exerciseID) }, text: { "Deleted set \($0)" }) { $0.removeSessionSet(exerciseID: exerciseID, setID: setID) }
    }
    /// Copies last time's note into today's note for an exercise, under anything already written; the undo pill
    /// takes it back out.
    func copyLastNote(_ exerciseID: UUID, _ text: String) {
        commitPendingText()
        withAnimation(.snappy) { _ = undoable("Copied last note", feel: .light) { $0.addSessionNote(text, exerciseID: exerciseID) } }
    }
    /// Pins a note to the plan an exercise is on in this workout, under any note pinned there already: today's
    /// note, which then leaves today's field, or `text`, such as last time's note. The undo pill unpins it and puts
    /// today's note back.
    func pinNote(_ exerciseID: UUID, text: String? = nil) {
        commitPendingText()
        guard let item = activeExercise(exerciseID), let old = data.variant(item.variantID)?.notes else { return }
        let today = item.notes, variantID = item.variantID
        var changed = false
        withAnimation(.snappy) {
            changed = perform { data in if let text { data.pinNote(text, variantID: variantID) } else { data.pinSessionNote(exerciseID) } }
        }
        let pinned = data.variant(variantID)?.notes ?? old
        // Text the pinned note already says adds no line, but today's note still leaves its field.
        guard changed, pinned != old || activeExercise(exerciseID)?.notes != today else { return }
        Haptic.light.play()
        offerUndo("Pinned note", workout: true) { [weak self] in
            self?.perform { try $0.undoPin(variantID: variantID, before: old, pinned: pinned, today: text == nil ? today : nil, exerciseID: exerciseID) } ?? false
        }
    }
    /// Turns the note pinned to the plan an exercise is on in this workout back into today's note, under anything
    /// already written there. The undo pill pins it again.
    func unpinNote(_ exerciseID: UUID) {
        commitPendingText()
        guard let item = activeExercise(exerciseID), let pinned = data.variant(item.variantID)?.notes,
              !pinned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let before = item.notes, variantID = item.variantID
        var changed = false
        withAnimation(.snappy) { changed = perform { $0.unpinSessionNote(exerciseID) } }
        guard changed, let after = activeExercise(exerciseID)?.notes else { return }
        Haptic.light.play()
        offerUndo("Unpinned note", workout: true) { [weak self] in
            self?.perform { $0.undoUnpin(variantID: variantID, pinned: pinned, before: before, after: after, exerciseID: exerciseID) } ?? false
        }
    }
    /// Passes over a set still to do: it stays in its place, struck through, and leaves the counts. No rest starts
    /// and a running one keeps going. The undo pill makes it a set to do again, and reopens its exercise if
    /// skipping its last set closed it.
    func skipSet(_ exerciseID: UUID, _ setID: UUID) {
        undoableSet(exerciseID, setID, undone: { [weak self] in self?.reopen(exerciseID) }, text: { "Skipped set \($0)" }) { $0.skipSessionSet(exerciseID: exerciseID, setID: setID) }
    }
    /// Makes a skipped set one to do again; the undo pill skips it again.
    func restoreSet(_ exerciseID: UUID, _ setID: UUID) {
        undoableSet(exerciseID, setID, text: { "Restored set \($0)" }) { $0.restoreSessionSet(exerciseID: exerciseID, setID: setID) }
    }
    /// Takes a set of a superset or circuit out of the rounds, to be done on its own with its exercise's rest, or puts
    /// it back in them; the undo pill reverses it.
    func setOutOfGroup(_ out: Bool, _ exerciseID: UUID, _ setID: UUID) {
        guard let title = data.activeSession?.linkTitle(for: exerciseID) else { return }
        undoableSet(exerciseID, setID, text: { "Set \($0) \(out ? "left" : "joined") the \(title.lowercased())" }) {
            try $0.setSessionSetOutOfGroup(out, exerciseID: exerciseID, setID: setID)
        }
    }
    /// Swaps an exercise in the workout and scrolls to the card that takes it. With sets already done, the card that
    /// keeps them stays open above a new card, and the scroll starts from the higher of the two so both are in view.
    func substitute(_ exerciseID: UUID, with replacementID: UUID, future: Bool) {
        guard let made = create({ try $0.substitute(sessionExerciseID: exerciseID, with: replacementID, future: future) }) else { return }
        // A swap ends the chance to take back the change before it, as a logged set does: the change no longer
        // describes the cards in the place it swapped.
        clearWorkoutUndo()
        guard let target = made, let focus = data.activeSession?.exercises.first(where: { $0.id == exerciseID || $0.id == target }) else { return }
        focusExercise(focus.id)
    }
    /// Opens an exercise that has a set to do again after an undo, when no card is open: finishing it had closed it.
    private func reopen(_ exerciseID: UUID) {
        guard let session = data.activeSession, let item = session.exercises.first(where: { $0.id == exerciseID }),
              item.collapsed == true, item.sets.contains(where: \.isPending) else { return }
        perform { $0.setExerciseExpanded(exerciseID, expanded: true, focus: true) }
        focusExercise(exerciseID)
    }
    /// An exercise of the running workout, by its card's ID.
    func activeExercise(_ id: UUID) -> SessionExercise? { data.activeSession?.exercises.first { $0.id == id } }
    /// Scrolls the workout screen to an exercise's card.
    func focusExercise(_ id: UUID) { autoFocusedExerciseID = id; autoFocusRevision += 1 }

    func start(_ routine: Routine) {
        guard perform({ try $0.start(routineID: routine.id) }), data.activeSession != nil else { return }
        closingSession = nil
        workoutPresented = true
    }
    func emptyWorkout() {
        guard perform({ library in
            if library.activeSession == nil {
                var session = Session(name: Session.unplannedName)
                session.gymID = library.currentGym?.id
                library.activeSession = session
            }
        }) else { return }
        closingSession = nil
        workoutPresented = true
    }
    /// Saves the workout and opens it on Train, where Back returns to the first screen.
    /// A forgotten workout ends when it was last touched instead of now. `end` is when Finish was tapped, so the
    /// time spent on the Finish sheet is not counted; a set logged after it moves the end to that set.
    /// `savingDayChanges` keeps what was changed on its day before it started, as Save Day does.
    @discardableResult func finish(forgotten: Bool = false, at end: Date? = nil, savingDayChanges: Bool = false) async -> Bool {
        guard readyToSave(), let id = data.activeSession?.id else { return false }
        commitPendingText()
        let requested = end ?? Date(), before = data
        let saved = await saveAndPublish(.finish) { library -> Session? in
            guard let session = library.activeSession, session.id == id else { return nil }
            let lastSet = session.exercises.flatMap(\.sets).compactMap(\.completedAt).max() ?? .distantPast
            if forgotten { try library.finishForgotten() }
            else { try library.finish(now: max(requested, lastSet), savingDayChanges: savingDayChanges) }
            return session
        }
        guard let ending = saved else { return false }
        closingSession = workoutPresented ? ending : nil; undoStep = nil
        workoutPresented = false; trainPath = NavigationPath([SessionRoute(id: id)]); trainRevision += 1; scheduleHealthCheck()
        Haptic.success.play()
        let maxes = data.changedMaxes(since: before).map { change in
            let unit = data.unit(for: change.exercise.id)
            return "\(change.exercise.name) max \(weightNumber(unit.display(change.from))) → \(weightNumber(unit.display(change.to))) \(unit.rawValue)"
        }
        if !maxes.isEmpty { announce(maxes.joined(separator: "\n")) }
        return true
    }
    /// Saves an import of workout history, whose change returns what it added, and offers Undo on its notice.
    /// Workouts imported with the wrong options read as already imported if the file is imported again, so Undo
    /// puts back the library as it was before the import, as long as nothing has changed it since.
    @discardableResult func importHistory(_ change: @escaping @Sendable (inout TrainingData) throws -> String?) async -> Bool {
        let saved = await saveAndPublish(.importCSV) { library -> (added: String, before: TrainingData)? in
            let before = library
            return try change(&library).map { ($0, before) }
        }
        guard let saved else { return false }
        let after = data
        announce("Added \(saved.added)") { [weak self] in
            self?.perform { library in
                guard library == after else { throw TrainingError.invalid("The library has changed since the import, so the import stays. Delete its workouts in History.") }
                library = saved.before
            } ?? false
        }
        return true
    }
    func chooseGym(_ id: UUID) { withAnimation(.snappy) { _ = perform { $0.chooseGym(id) } } }
    /// Deletes a workout from history, and the copy Lifting saved to Apple Health for it.
    @discardableResult func deleteSession(_ id: UUID) async -> Bool {
        let saved = await saveAndPublish(.delete) { library -> [UUID]? in
            guard let session = library.sessions.first(where: { $0.id == id }) else { return nil }
            library.deleteSession(id)
            return session.health?.savedWorkoutIDs ?? []
        }
        guard let copies = saved else { return false }
        deleteHealthCopies(copies)
        return true
    }
    @discardableResult func discard() async -> Bool {
        guard let id = data.activeSession?.id else { return false }
        let saved = await saveAndPublish(.discard) { library -> Session? in
            guard let session = library.activeSession, session.id == id else { return nil }
            library.discardWorkout()
            return session
        }
        guard let ending = saved else { return false }
        pendingText = [:]
        closingSession = workoutPresented ? ending : nil; undoStep = nil
        workoutPresented = false; trainPath = NavigationPath(); trainRevision += 1
        return true
    }
    /// The workout screen has gone, so the workout it was closing on can go too.
    func workoutDismissed() { closingSession = nil }
    func setHiddenFromProgress(_ exerciseID: UUID, _ hidden: Bool) {
        perform { d in if let i = d.exercises.firstIndex(where: { $0.id == exerciseID }) { d.exercises[i].hiddenFromProgress = hidden ? true : nil } }
    }
    /// Skips a program's next day at once. The notice offers Undo, which takes the skipped workout back out of
    /// History and makes the day next again.
    @discardableResult func skipNext(in programID: UUID) -> Bool {
        var skipped: SkippedDay?
        // A skip the store refused set `skipped` but saved nothing.
        guard perform({ skipped = try $0.skipNextDay(in: programID) }), let skipped else { return false }
        announce("Skipped \(skipped.session.name)", symbol: "forward.fill", role: .rest) { [weak self] in
            self?.perform { try $0.undoSkip(skipped) } ?? false
        }
        return true
    }

    /// Deletes a weigh-in at once; the undo pill puts it back.
    func deleteWeighIn(_ entry: BodyWeightEntry) -> Bool {
        guard perform({ $0.removeBodyWeight(entry.id) }) else { return false }
        announce("Deleted Weigh-in") { [weak self] in
            self?.perform { data in if !data.bodyWeights.contains(where: { $0.id == entry.id }) { try data.saveBodyWeight(entry) } } ?? false
        }
        return true
    }
    /// Deletes saved weeks at once; the undo pill puts them back where they were.
    func deleteWeekPreset(_ preset: WeekPreset) {
        guard let index = data.weekPresets.firstIndex(where: { $0.id == preset.id }), perform({ $0.weekPresets.removeAll { $0.id == preset.id } }) else { return }
        announce("Deleted \(preset.name)") { [weak self] in
            self?.perform { data in if !data.weekPresets.contains(where: { $0.id == preset.id }) { data.weekPresets.insert(preset, at: min(index, data.weekPresets.count)) } } ?? false
        }
    }
    /// Deletes sets from a saved workout at once; the undo pill puts them back in their places.
    func deleteSavedSets(_ ids: Set<UUID>, from exerciseID: UUID, in sessionID: UUID) {
        guard let sets = data.sessions.first(where: { $0.id == sessionID })?.exercises.first(where: { $0.id == exerciseID })?.sets,
              perform({ $0.editSavedSession(sessionID) { $0.removeSets(ids, from: exerciseID) } }) else { return }
        announce(ids.count == 1 ? "Deleted Set" : "Deleted \(counted(ids.count, "Set"))") { [weak self] in
            self?.perform { data in
                data.editSavedSession(sessionID) { session in
                    guard let e = session.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
                    for (index, set) in sets.enumerated() where ids.contains(set.id) && !session.exercises[e].sets.contains(where: { $0.id == set.id }) {
                        session.exercises[e].sets.insert(set, at: min(index, session.exercises[e].sets.count))
                    }
                }
            } ?? false
        }
    }

    func editActive(_ change: (inout Session) -> Void) { perform { d in if var session = d.activeSession { change(&session); d.activeSession = session } } }
    func editExercise(_ id: UUID, _ change: (inout SessionExercise) -> Void) {
        editActive { session in if let i = session.exercises.firstIndex(where: { $0.id == id }) { change(&session.exercises[i]) } }
    }
    /// Save the time and consume the running timer together. A repeated tap on Log time
    /// must not start logging a second interval while the first is being checked.
    func logTime(_ exerciseID: UUID) -> NumericEdit? {
        var target: UUID?
        guard perform({ data in
            guard let index = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { return }
            target = data.activeSession!.exercises[index].takeTimer(at: Date())
        }), let target else { return nil }
        if let entry = entryBeforeLogging(exerciseID: exerciseID, setID: target) { return entry }
        toggle(exerciseID, target)
        return nil
    }
    /// Completes a set still to do once it has a rep count, or will take one when checked, as confirming reps on the keypad does.
    /// A skipped set stays skipped.
    /// A set that still needs a weight is not logged; its weight keypad is returned to go on to, and confirming that logs it.
    @discardableResult func completeIfLogged(_ exerciseID: UUID, _ setID: UUID) -> NumericEdit? {
        guard let item = activeExercise(exerciseID), let set = item.sets.first(where: { $0.id == setID }),
              set.isPending, set.reps != nil || fillCount(set, in: item) != nil else { return nil }
        if let weight = weightBeforeLogging(exerciseID: exerciseID, setID: setID) { return weight }
        toggle(exerciseID, setID)
        return nil
    }
    /// The count a pending range or AMRAP set will be logged with when checked, when Settings fills one.
    func fillCount(_ set: LoggedSet, in item: SessionExercise) -> Double? {
        guard data.settings.fillsRepsOnCheck, set.isPending else { return nil }
        return set.filledReps(previous: previousSet(set, in: item))
    }
    func toggle(_ exerciseID: UUID, _ setID: UUID) {
        let before = data.activeSession?.completedSets ?? 0
        let place = data.activeSession?.exercises.firstIndex { $0.id == exerciseID }
        let previousDeadline = data.restDeadline, interruptedStart = data.activeSession?.interruptedRestStart
        let item = activeExercise(exerciseID)
        let set = item?.sets.first { $0.id == setID }
        let previous = item.flatMap { item in set.flatMap { previousSet($0, in: item) } }
        let now = Date()
        guard perform({ d in
            try d.toggleSet(exerciseID: exerciseID, setID: setID, now: now, previous: previous, restStartedAt: restStartedAt)
        }) else { return }
        let logged = (data.activeSession?.completedSets ?? 0) > before
        if data.restDeadline != previousDeadline {
            restStartedAt = data.restDeadline == nil ? nil : logged ? now : interruptedStart
        }
        if logged {
            // A logged set ends the chance to take back the change before it.
            clearWorkoutUndo()
            Haptic.success.play()
            // Weight and estimated 1RM records are announced; a reps record gets its outline star on the set only.
            if let item = data.activeSession?.exercises.first(where: { $0.sets.contains { $0.id == setID } }), let set = item.sets.first(where: { $0.id == setID }),
               let kind = recordKind(set), kind != .reps {
                announce("Record: \(item.name) \(setText(weight: set.weight, reps: set.repCount ?? 0, mode: item.mode, unit: data.unit(for: item.exerciseID)))", symbol: "star.fill", role: .best)
            }
            // Scroll only when focus moves to another exercise, so rows stay put while logging the same one.
            if data.activeSession?.linkTitle(for: exerciseID) != nil, let target = data.activeSession?.exercises.first(where: { $0.collapsed == false }), target.id != exerciseID {
                focusExercise(target.id)
            } else if data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) != place {
                // Ordered as logged: follow the card to its new place.
                focusExercise(exerciseID)
            }
        }
    }
    func adjustRest(_ seconds: Double) {
        guard let deadline = data.restDeadline, seconds.isFinite, seconds != 0 else { return }
        let now = Date()
        guard deadline > now || seconds > 0 else { return }
        // A long drag can subtract several minutes. Stop at zero so Rest done
        // still gets its full display time and another minus cannot restart it.
        let end = max(now, max(now, deadline).addingTimeInterval(seconds))
        guard perform({ $0.restDeadline = end }) else { return }
        // Adding time to a rest that has run out starts a new one, so the ring and Lock Screen bar measure it alone.
        if deadline <= now { restStartedAt = now }
    }
    /// Ends the rest. Skipping one still running can be taken back, which brings it back with the time it had left.
    /// Skip on the Lock Screen offers no undo (`offersUndo` false): its pill would replace the one for a change made
    /// in the app just before, which the lifter has not seen yet.
    func skipRest(offersUndo: Bool = true) {
        guard let deadline = data.restDeadline else { return }
        if offersUndo, deadline > Date(), data.activeSession != nil { undoable("Skipped rest") { $0.restDeadline = nil } }
        else { perform { $0.restDeadline = nil } }
    }
    /// How long "Rest done" stays before the rest clears itself, on the rest bar, the minimized bar, and the Lock Screen.
    static let restDoneShown: TimeInterval = 60
    private var restDoneClear: Task<Void, Never>?
    /// Clears a rest once it has been done for `restDoneShown` with the app in front, unless a newer rest has
    /// replaced it. A rest that ran out while the app was away shows Rest done for that long once the lifter is back.
    func clearRestDone() {
        restDoneClear?.cancel(); restDoneClear = nil
        guard let deadline = data.restDeadline else { return }
        restDoneClear = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
                try await self?.waitInFront(Self.restDoneShown)
            } catch { return }
            guard let self, self.data.restDeadline == deadline else { return }
            self.perform { $0.restDeadline = nil }
        }
    }
    @discardableResult func saveVariant(_ variant: Variant, forNextWorkout dayID: UUID? = nil) -> Bool {
        var variant = variant
        if data.exercise(variant.exerciseID)?.mode == .bodyweight, let saved = library(for: dayID).variant(variant.id) {
            // An edit in Weight Settings or Set Details has the same boundary
            // as an entry from the weight cell. Leave unrelated edits alone.
            let original = Dictionary(saved.sets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in variant.sets.indices {
                let plan = variant.sets[i]
                guard let previous = original[plan.id], !plan.hasSameLoad(as: previous) else { continue }
                variant.sets[i].bodyweightEntry = plan.load == .fixed || plan.load == .none ? true : nil
            }
        }
        variant.followFirstWorkingSet()
        return perform(forNextWorkout: dayID) { d in
            if let i = d.variants.firstIndex(where: { $0.id == variant.id }) { d.variants[i] = variant }
            else { d.variants.append(variant) }
        }
    }
    @discardableResult func add(_ exercises: [Exercise], to routineID: UUID, forNextWorkout: Bool = false) -> Bool {
        perform(forNextWorkout: forNextWorkout ? routineID : nil) { try $0.addExercises(exercises.map(\.id), to: routineID) }
    }
    /// Keeps a day's changes for every workout after the next one too.
    func saveDayChanges(_ day: Routine) {
        if perform({ $0.saveDayChanges(day.id) }) { announce("Saved \(day.name)") }
    }
    /// Puts a day back as saved. The notice offers Undo, which brings the changes back.
    func discardDayChanges(_ day: Routine) {
        var changed: DayChanges?
        guard perform({ changed = $0.discardDayChanges(day.id) }), let changed else { return }
        announce("Discarded changes to \(day.name)", symbol: "arrow.uturn.backward.circle.fill", role: .failure) { [weak self] in
            self?.perform { try $0.restoreDayChanges(changed) } ?? false
        }
    }
    /// Takes an exercise out of a day at once. The notice offers Undo, which puts it back in its place.
    func removeSlot(_ slotID: UUID, from routineID: UUID, forNextWorkout: Bool = false) {
        let library = library(for: routineID), scope = forNextWorkout ? routineID : nil
        guard let day = library.routine(routineID), let index = day.slots.firstIndex(where: { $0.id == slotID }) else { return }
        let slot = day.slots[index]
        let name = library.variant(slot.variantID).flatMap { data.exercise($0.exerciseID)?.name } ?? "exercise"
        // A plan changed or made for the next workout alone goes with its exercise, so Undo puts both back.
        let plans = forNextWorkout ? library.planWithSource(slot.variantID) : []
        guard perform(forNextWorkout: scope, { $0.removeSlot(slotID, from: routineID) }) else { return }
        announce("Removed \(name)", symbol: "trash.fill", role: .failure) { [weak self] in
            self?.perform(forNextWorkout: scope) { try $0.restoreSlot(slot, at: index, in: routineID, plans: plans) } ?? false
        }
    }
    /// Answers tapped notifications. Runs as the app launches, so a Rest complete alert or reminder tapped while the
    /// app was closed still opens the workout.
    func prepareNotificationDelegate() {
        notifications.configure()
        notifications.openWorkout = { [weak self] id in
            guard let self, self.data.activeSession?.id == id else { return }
            self.workoutPresented = true
        }
        // A rest alert or record tapped after the workout ended opens nothing.
        notifications.openActiveWorkout = { [weak self] in
            guard let self, self.data.activeSession != nil else { return }
            self.workoutPresented = true
        }
        // The workout screen's rest bar shows and vibrates at the end of a rest; anywhere else in the app, the alert does.
        notifications.restBarShowing = { [weak self] in self?.workoutPresented == true }
    }
    func prepareNotifications() {
        refreshWorkoutReminders()
        refreshLiveActivity()
        watchForForgottenWorkout()
        // A rest left from before the launch clears itself as one that ran out now would.
        clearRestDone()
    }
    /// A tap on the Lock Screen or Dynamic Island opens the workout; Enter Weight there also opens the set's weight keypad.
    func open(_ url: URL) {
        guard url.scheme == "setform", url.host == "workout", data.activeSession != nil else { return }
        workoutPresented = true
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func id(_ name: String) -> UUID? { items.first { $0.name == name }?.value.flatMap(UUID.init(uuidString:)) }
        // A Live Activity can still show Enter Weight after a correction or a skip.
        // Only an outstanding request may close the sheet the lifter is using.
        if url.path == "/weight", let exerciseID = id("exercise"), let setID = id("set") {
            let address = SetAddress(exerciseID: exerciseID, setID: setID)
            if entryBeforeLogging(exerciseID: address.exerciseID, setID: address.setID) != nil { weightRequest = address }
        }
    }
    /// Brings the Lock Screen and Dynamic Island up to date with the workout, or clears them when there is none.
    func refreshLiveActivity() {
        #if os(iOS)
        if liveActivity.restEnded == nil { liveActivity.restEnded = { [weak self] in self?.refreshLiveActivity() } }
        let next = data.activeSession?.nextSet
        liveActivity.show(data, restStart: restStart, fill: next.flatMap { fillCount($0.set, in: $0.exercise) })
        #endif
    }
    /// Waits until the Lock Screen and Dynamic Island show the newest state and the newest rest's alert is registered.
    func liveActivitySettled() async {
        #if os(iOS)
        await liveActivity.settled()
        #endif
        await restAlerts.settled()
    }
    func refreshWorkoutReminders() {
        guard !demo else { return }
        notifications.refresh(session: data.activeSession, enabled: data.settings.remindsAboutUnfinishedWorkouts)
    }
    /// Asks about a running workout once nobody has touched it for the reminder delay: now, or when that time comes.
    func watchForForgottenWorkout() {
        forgottenCheck?.cancel()
        guard let touched = data.activeSession?.lastTouched else {
            if forgottenWorkoutPrompt { forgottenWorkoutPrompt = false }
            return
        }
        let wait = touched.addingTimeInterval(WorkoutReminder.idleDelay).timeIntervalSinceNow
        if forgottenWorkoutPrompt != (wait <= 0) { forgottenWorkoutPrompt = wait <= 0 }
        guard wait > 0 else { return }
        forgottenCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.watchForForgottenWorkout() }
        }
    }
    func resumeForgotten() {
        guard data.activeSession != nil, perform({ $0.resumeForgotten() }) else { return }
        workoutPresented = true
    }
    /// Asks for notification permission on the first workout. Rest alerts need it whether or not
    /// unfinished-workout reminders are on.
    func requestWorkoutAlerts() {
        guard !demo else { return }
        Task { if await notifications.requestPermission() { refreshWorkoutReminders(); restAlerts.schedule(data.restDeadline) } }
    }
    /// A picked backup waiting to be confirmed: the library it restores and, with Sync Between Devices on, how many
    /// workouts this device synced that the restore deletes from the other devices.
    struct RestorePreview: Sendable {
        let library: TrainingData
        let lost: Int
        /// The library and the synced workouts both were worked out from. A sync replica is merged onto that library.
        fileprivate let local: TrainingData
        fileprivate let synced: Set<UUID>?
        /// This device's copy in the folder that the count took up, installed only once the restore is confirmed.
        fileprivate let copy: DeviceSyncState?
    }
    /// Reads a picked backup for its confirmation, off the main thread. With Sync Between Devices on, a replica that
    /// starts over counts from this device's copy in the folder, as the next sync would take it up, so the count is
    /// that sync's.
    func previewRestore(_ bytes: Data) async throws -> RestorePreview {
        commitPendingText()
        let local = data
        let library = try await Task.detached(priority: .userInitiated) { try LocalRepository.restoring(bytes, onto: local) }.value
        let deviceSync = syncConfiguration.deviceSync
        let copy = deviceSync ? await syncCopyToTakeUp() : nil
        return RestorePreview(library: library, lost: deviceSync ? syncedWorkoutsMissing(from: library, takingUp: copy) : 0,
                              local: local, synced: replica(takingUp: copy)?.sessionIDs, copy: copy)
    }
    /// Replaces the library with a confirmed backup. A restore whose library or synced workouts changed after its
    /// preview, as when a sync brings in another device's workout, is refused: the confirmation did not count that.
    @discardableResult func importBackup(_ preview: RestorePreview) async -> Bool {
        // A library the phone keeps locked is not damaged, so nothing replaces it.
        guard !libraryLocked else { error = LocalRepository.Locked().localizedDescription; return false }
        guard readyToSave() else { return false }
        commitPendingText()
        pendingSave = .restore
        let before = data
        // Apple Health is per device, so a restore keeps this device's Health choices and the copies it still has to
        // delete there.
        var next = preview.library
        next.settings.health = before.settings.health
        next.queueHealthCopiesForDeletion(before.healthCopiesToDelete ?? [])
        // Restore was explicitly confirmed, including its deletion count.
        next.clearSyncRecovery()
        do {
            defer { pendingSave = nil }
            next.keepRestoredHealthValues()
            if let saver {
                let replacement = try await saver.prepare(next)
                let previous = storageBlocked ? nil : try await saver.prepare(before)
                // A change from the Lock Screen or another device was not part of what the lifter confirmed.
                guard data == before, before == preview.local, replica(takingUp: preview.copy)?.sessionIDs == preview.synced else {
                    throw TrainingError.invalid("Your data changed. Choose the backup again.")
                }
                try saver.restore(replacement, preserving: previous)
                // A merge still staged no longer describes the library, whose records are all edits now. Its clock
                // still counts: the restore's edits, whenever a pass captures them, come after the revisions it took in.
                keepOnlyStagedClock()
            } else {
                _ = try next.validated()
            }
            syncState = replica(takingUp: preview.copy)
            closingSession = nil
            weightRequest = nil
            autoFocusedExerciseID = nil
            restStartedAt = nil
            data = next
            storageBlocked = false
            error = nil
            workoutPresented = false
            undoStep = nil
            trainPath = NavigationPath()
            restoreRevision += 1
            refreshWorkoutReminders()
            watchForForgottenWorkout()
            // A pass that read the library before the restore would put back the replica it replaced.
            restartFolderSync()
            return true
        } catch { self.error = "Restore failed. \(error.localizedDescription)"; return false }
    }
    func collapseCompleted(_ id: UUID) {
        var nextID: UUID?
        if perform({ nextID = $0.collapseCompletedExercise(id) }), let nextID { focusExercise(nextID) }
    }
    /// The alert for the end of the current rest. Registering it runs in a task, so logging a set never waits on the
    /// notification service.
    private let restAlerts = RestAlerts()

    /// Text typed in the workout's name and note fields that has not been saved yet, by field. Each field saves
    /// after a pause in typing; this saves whatever is left before the workout ends or the app leaves the foreground.
    private var pendingText: [String: () -> Void] = [:]
    func holdText(_ key: String, save: @escaping () -> Void) { pendingText[key] = save }
    func releaseText(_ key: String) { pendingText[key] = nil }
    func commitPendingText() {
        let saves = pendingText.values
        pendingText = [:]
        saves.forEach { $0() }
    }
}

/// One set of one exercise in the workout.
struct SetAddress: Equatable {
    let exerciseID: UUID
    let setID: UUID

    fileprivate func needsEntry(in data: TrainingData) -> Bool {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }),
              let set = item.sets.first(where: { $0.id == setID }) else { return false }
        return item.needsWeight(set) || (set.isPending && data.weekNeedsCount(of: set, in: item))
    }
}

/// A short confirmation of something that just happened.
struct Notice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let symbol: String
    let role: ColorRole
    static func == (a: Notice, b: Notice) -> Bool { a.id == b.id }
}

/// A change that can be taken back: what happened, in a few words, and how to undo it.
struct UndoStep: Identifiable, Equatable {
    let id = UUID()
    let text: String
    /// Shown on the workout screen, where the change was made, rather than on the app's other screens.
    let onWorkoutScreen: Bool
    /// A change to the running workout itself, which the next change to the workout ends.
    let changesWorkout: Bool
    let run: () -> Bool
    static func == (a: UndoStep, b: UndoStep) -> Bool { a.id == b.id }
}

/// The "Rest complete" alert for the running rest, registered one at a time. A call made while another registers
/// runs once that one is done, with the newest deadline, so a call repeated after permission is granted is never
/// dropped; the call it replaced, if still waiting on the notification settings, registers nothing.
@MainActor final class RestAlerts {
    private var wanted: Date?
    private var requests = 0
    private var registering: Task<Void, Never>?

    func schedule(_ deadline: Date?) {
        #if os(iOS)
        wanted = deadline; requests += 1
        guard registering == nil else { return }
        registering = Task {
            var request: Int
            repeat { request = requests; await register(wanted, request: request) } while requests != request
            registering = nil
        }
        #endif
    }

    /// Waits until the alert for the newest rest is registered. A Lock Screen button runs in the background, and the
    /// app can be suspended as soon as it returns.
    func settled() async { await registering?.value }

    #if os(iOS)
    private func register(_ deadline: Date?, request: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["rest"])
        // A rest that changed, ended, or gave way to the next set's rest makes a delivered alert stale.
        center.removeDeliveredNotifications(withIdentifiers: ["rest"])
        guard let deadline, deadline.timeIntervalSinceNow > 0 else { return }
        let status = await center.notificationSettings().authorizationStatus
        guard request == requests, [.authorized, .provisional, .ephemeral].contains(status), deadline.timeIntervalSinceNow > 0 else { return }
        let content = UNMutableNotificationContent(); content.title = "Rest complete"; content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))
    }
    #endif
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    var bytes: Data
    init(bytes: Data = Data()) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}
