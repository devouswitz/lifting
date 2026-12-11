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
            if oldValue.sessions != data.sessions { previous = nil; lastNotes = nil; liftHistory = [:]; runningRecords = nil }
            DistanceDisplay.unit = data.settings.distance
            if oldValue.activeSession != data.activeSession || oldValue.restDeadline != data.restDeadline || oldValue.settings != data.settings { refreshLiveActivity() }
            // One place schedules the rest-end alert, so no path that starts, moves, or ends a rest can leave a stale one.
            if oldValue.restDeadline != data.restDeadline { restAlerts.schedule(data.restDeadline); clearRestDone() }
        }
    }
    /// The latest logged sets of each day track and of each exercise, and every exercise's best set, built on first use.
    private var previous: (byVariant: [UUID: [LoggedSet]], byExercise: [UUID: [LoggedSet]])?
    /// The note on each plan's exercise in its last workout (`TrainingData.lastExerciseNotes`), built on first use.
    private var lastNotes: [UUID: String]?
    /// Each lift's saved workouts, built when first needed, and the running workout's records for the workout as
    /// it was when they were worked out.
    private var liftHistory: [UUID: [LiftSession]] = [:]
    private var runningRecords: (session: Session, records: [UUID: RecordKind])?
    /// A short confirmation shown at the top of the screen, then cleared.
    @Published var notice: Notice?
    /// The one change that can be taken back, shown as a pill above the bottom edge. It stays until it is used or
    /// closed, a set is logged, or another change that can be taken back replaces it.
    @Published var undoStep: UndoStep?
    @Published var error: String?
    /// Screens able to show `error`, in the order they appeared; the last one shows it (StoreErrorAlert).
    private(set) var errorPresenters: [UUID] = []
    @Published var storageBlocked = false
    @Published var workoutPresented = false
    /// The workout just finished or discarded, kept so the workout screen still shows it while it slides away.
    @Published private(set) var closingSession: Session?
    /// The workout the workout screen shows: the active one, or the one it is closing on.
    var workoutSession: Session? { data.activeSession ?? closingSession }
    /// True while asking what to do with a running workout that has gone untouched.
    @Published var forgottenWorkoutPrompt = false
    private var forgottenCheck: Task<Void, Never>?
    @Published var autoFocusedExerciseID: UUID?
    @Published var autoFocusRevision = 0
    /// A set whose weight keypad the workout screen should open, asked for by Enter Weight on the Lock Screen.
    @Published var weightRequest: SetAddress?
    /// When the current rest began, so the rest ring keeps its scale across ±15 and reopening the workout.
    @Published var restStartedAt: Date? { didSet { refreshLiveActivity() } }
    /// Bumped when a workout ends, so Train returns to its first screen.
    @Published var trainRevision = 0
    /// Screens pushed on Train. Cleared when a workout ends.
    @Published var trainPath = NavigationPath() { didSet { screenChanged() } }
    /// Bumped when a backup is restored, so Train drops screens for days and workouts the backup may not have.
    @Published var restoreRevision = 0
    @Published var syncConfiguration = FolderSyncConfiguration()
    @Published var syncStatus = "Off"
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

    init() {
        defer { DistanceDisplay.unit = data.settings.distance }
        let arguments = ProcessInfo.processInfo.arguments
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
        do {
            let loaded = try repository!.load()
            data = loaded?.data ?? (showcase ? .showcase() : demo ? .demo() : .starter(unit: Locale.current.measurementSystem == .us ? .lb : .kg))
            if loaded?.recoveredBackup == true { error = "Recovered the previous local save. Export a backup now." }
        } catch {
            data = TrainingData(); storageBlocked = true; self.error = error.localizedDescription
        }
    }

    @discardableResult func perform(_ change: (inout TrainingData) throws -> Void) -> Bool {
        guard !storageBlocked else { error = "Import a valid backup in Settings to recover your preserved data."; return false }
        var next = data
        do {
            try change(&next)
            guard next != data else { return true }
            // Imported, finished, or redated workouts take their body weight from the log.
            if next.sessions.map(\.id) != data.sessions.map(\.id) || next.sessions.map({ $0.endedAt ?? $0.startedAt }) != data.sessions.map({ $0.endedAt ?? $0.startedAt }) {
                next.refreshSessionBodyWeights()
            }
            next.refreshBars(since: data)
            let workoutChanged = next.activeSession != data.activeSession
            if workoutChanged, next.activeSession != nil { next.activeSession?.lastActivityAt = Date() }
            _ = try next.validated()
            saver?.schedule(next) { [weak self] error in Task { @MainActor in self?.error = "Could not save. \(error.localizedDescription)" } }
            let remindersChanged = next.settings.workoutReminders != data.settings.workoutReminders
            data = next
            if workoutChanged || remindersChanged { refreshWorkoutReminders() }
            if workoutChanged { watchForForgottenWorkout() }
            scheduleFolderSync()
            return true
        } catch { self.error = error.localizedDescription; return false }
    }

    /// Last time's set in the same place as `set`: the same kind of set, counted from the top.
    func previousSet(_ set: LoggedSet, in item: SessionExercise) -> LoggedSet? {
        guard let index = item.sets.firstIndex(where: { $0.id == set.id }) else { return nil }
        let sets = previousSets(for: item).filter { $0.plan.kind == set.plan.kind }
        let ordinal = item.sets.prefix(index).filter { $0.plan.kind == set.plan.kind }.count
        return sets.indices.contains(ordinal) && sets[ordinal].completedAt != nil ? sets[ordinal] : nil
    }

    /// What was logged last time: on this day's own track, or, when that track has no history yet
    /// (a swapped or added exercise, a copied day), the last time the exercise was done anywhere.
    func previousSets(for item: SessionExercise) -> [LoggedSet] {
        if previous == nil {
            var byVariant: [UUID: [LoggedSet]] = [:], byExercise: [UUID: [LoggedSet]] = [:]
            for session in data.sessions.filter({ $0.skipped != true }).sorted(by: { $0.startedAt > $1.startedAt }) {
                for logged in session.exercises where logged.sets.contains(where: { $0.completedAt != nil }) {
                    if byVariant[logged.variantID] == nil { byVariant[logged.variantID] = logged.sets }
                    if byExercise[logged.exerciseID] == nil { byExercise[logged.exerciseID] = logged.sets }
                }
            }
            previous = (byVariant, byExercise)
        }
        return previous?.byVariant[item.variantID] ?? previous?.byExercise[item.exerciseID] ?? []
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
            let records = data.records(inRunning: session) { id in
                if let saved = liftHistory[id] { return saved }
                let saved = data.liftSessions(exerciseID: id)
                liftHistory[id] = saved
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
    func announce(_ text: String, symbol: String = "checkmark.circle.fill", role: ColorRole = .completed, undo: (() -> Void)? = nil) {
        if let undo { offerUndo(text, workout: false, run: undo); return }
        let notice = Notice(text: text, symbol: symbol, role: role)
        self.notice = notice
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            if self?.notice?.id == notice.id { self?.notice = nil }
        }
    }

    /// Offers one change to take back, in place of any offered before. `workout` is true for a change to the
    /// running workout, whose pill shows on the workout screen; the rest show on the app's other screens.
    func offerUndo(_ text: String, workout: Bool, run: @escaping () -> Void) {
        undoStep = UndoStep(text: text, workout: workout, run: run)
        AccessibilityNotification.Announcement("\(text). Undo available.").post()
    }
    /// Takes back the offered change.
    func undo() {
        guard let step = undoStep else { return }
        undoStep = nil
        withAnimation(.snappy) { step.run() }
        Haptic.light.play()
        AccessibilityNotification.Announcement("Undone").post()
    }
    /// Leaving the screen a change was made on keeps its undo for a few seconds more, as the notice it replaces did.
    /// The running workout's undo is not tied to a screen.
    func screenChanged() {
        guard let step = undoStep, !step.workout else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            if self?.undoStep?.id == step.id { self?.undoStep = nil }
        }
    }
    private func clearWorkoutUndo() { if undoStep?.workout == true { undoStep = nil } }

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
            guard let self else { return }
            self.perform { data in
                data.undoSessionChange(from: before, to: after)
                // The rest comes back only if the change ended or moved it and no newer rest has started since.
                if restBefore != restAfter, data.restDeadline == restAfter { data.restDeadline = restBefore }
            }
            if restBefore != restAfter, self.data.restDeadline == restBefore { self.restStartedAt = startBefore }
            // An exercise that returns is scrolled to, so the undo is seen.
            if let back = before.exercises.first(where: { item in !after.exercises.contains { $0.id == item.id } }) {
                self.autoFocusedExerciseID = back.id; self.autoFocusRevision += 1
            }
            undone?()
        }
        return true
    }

    /// Takes an exercise out of the workout at once; the undo pill puts it back.
    func removeExercise(_ id: UUID) {
        guard let name = data.activeSession?.exercises.first(where: { $0.id == id })?.name else { return }
        withAnimation(.snappy) { _ = undoable("Removed \(name)") { $0.removeSessionExercise(id) } }
    }
    /// Copies last time's values into one set still to do, or, given no set, into every such set of the exercise.
    /// A logged set is never overwritten and a skipped one is left alone. The undo pill puts the sets back as they were.
    func fillFromPrevious(_ exerciseID: UUID, setID: UUID? = nil) {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }) else { return }
        let previous = Dictionary(item.sets.filter { $0.isPending && (setID == nil || $0.id == setID) }
            .compactMap { set in previousSet(set, in: item).map { (set.id, $0) } }, uniquingKeysWith: { first, _ in first })
        guard !previous.isEmpty else { return }
        withAnimation(.snappy) { _ = undoable("Filled from Previous", feel: .light) { try $0.fillSessionSets(exerciseID: exerciseID, from: previous) } }
    }
    /// Links an exercise with the one above it for this workout: a new superset, or one more in that exercise's
    /// superset or circuit. The undo pill unlinks it.
    func linkToAbove(_ id: UUID) {
        guard let exercises = data.activeSession?.exercises, let index = exercises.firstIndex(where: { $0.id == id }), index > 0 else { return }
        withAnimation(.snappy) { _ = undoable("Linked with \(exercises[index - 1].name)", feel: .light) { try $0.linkSessionExerciseToAbove(id) } }
    }
    /// Takes an exercise out of its superset or circuit for this workout; the undo pill links it again.
    func unlink(_ id: UUID) {
        guard let name = data.activeSession?.exercises.first(where: { $0.id == id })?.name else { return }
        withAnimation(.snappy) { _ = undoable("Unlinked \(name)", feel: .light) { $0.unlinkSessionExercise(id) } }
    }
    /// Adds a copy of a set's plan right below it, still to do; the undo pill takes it away.
    func duplicateSet(_ exerciseID: UUID, _ setID: UUID) {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let index = item.sets.firstIndex(where: { $0.id == setID }) else { return }
        let label = setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes)
        withAnimation(.snappy) { _ = undoable("Duplicated set \(label)", feel: .light) { _ = try $0.duplicateSessionSet(exerciseID: exerciseID, setID: setID) } }
    }
    /// Deletes a set from the workout at once; the undo pill puts it back.
    func removeSet(_ exerciseID: UUID, _ setID: UUID) {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let index = item.sets.firstIndex(where: { $0.id == setID }) else { return }
        let label = setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes)
        withAnimation(.snappy) { _ = undoable("Deleted set \(label)") { $0.removeSessionSet(exerciseID: exerciseID, setID: setID) } }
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
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let old = data.variant(item.variantID)?.notes else { return }
        let today = item.notes, variantID = item.variantID
        var changed = false
        withAnimation(.snappy) {
            changed = perform { data in if let text { data.pinNote(text, variantID: variantID) } else { data.pinSessionNote(exerciseID) } }
        }
        // Text the pinned note already says adds no line, but today's note still leaves its field.
        guard changed, data.variant(variantID)?.notes != old || data.activeSession?.exercises.first(where: { $0.id == exerciseID })?.notes != today else { return }
        Haptic.light.play()
        offerUndo("Pinned note", workout: true) { [weak self] in
            self?.perform { data in
                data.setPinnedNote(old, variantID: variantID)
                guard text == nil, let e = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }), data.activeSession!.exercises[e].notes.isEmpty else { return }
                data.activeSession!.exercises[e].notes = today
            }
        }
    }
    /// Passes over a set still to do: it stays in its place, struck through, and leaves the counts. No rest starts
    /// and a running one keeps going. The undo pill makes it a set to do again, and reopens its exercise if
    /// skipping its last set closed it.
    func skipSet(_ exerciseID: UUID, _ setID: UUID) {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let index = item.sets.firstIndex(where: { $0.id == setID }) else { return }
        let label = setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes)
        withAnimation(.snappy) {
            _ = undoable("Skipped set \(label)", feel: .light, undone: { [weak self] in self?.reopen(exerciseID) }) { $0.skipSessionSet(exerciseID: exerciseID, setID: setID) }
        }
    }
    /// Makes a skipped set one to do again; the undo pill skips it again.
    func restoreSet(_ exerciseID: UUID, _ setID: UUID) {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let index = item.sets.firstIndex(where: { $0.id == setID }) else { return }
        let label = setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes)
        withAnimation(.snappy) { _ = undoable("Restored set \(label)", feel: .light) { $0.restoreSessionSet(exerciseID: exerciseID, setID: setID) } }
    }
    /// Opens an exercise that has a set to do again after an undo, when no card is open: finishing it had closed it.
    private func reopen(_ exerciseID: UUID) {
        guard let session = data.activeSession, let item = session.exercises.first(where: { $0.id == exerciseID }),
              item.collapsed == true, item.sets.contains(where: \.isPending) else { return }
        perform { $0.setExerciseExpanded(exerciseID, expanded: true, focus: true) }
        autoFocusedExerciseID = exerciseID; autoFocusRevision += 1
    }

    func start(_ routine: Routine) { perform { try $0.start(routineID: routine.id) }; if data.activeSession != nil { closingSession = nil; workoutPresented = true } }
    func emptyWorkout() { perform { d in guard d.activeSession == nil else { return }; d.activeSession = Session(name: Session.unplannedName) }; closingSession = nil; workoutPresented = true }
    /// Saves the workout and opens it on Train, where Back returns to the first screen.
    /// A forgotten workout ends when it was last touched instead of now. `end` is when Finish was tapped, so the
    /// time spent on the Finish sheet is not counted; a set logged after it moves the end to that set.
    func finish(forgotten: Bool = false, at end: Date? = nil) {
        commitPendingText()
        let ending = workoutPresented ? data.activeSession : nil
        let lastSet = data.activeSession?.exercises.flatMap(\.sets).compactMap(\.completedAt).max() ?? .distantPast
        let now = max(end ?? Date(), lastSet)
        guard let id = data.activeSession?.id, perform({ try forgotten ? $0.finishForgotten() : $0.finish(now: now) }) else { return }
        closingSession = ending; undoStep = nil
        workoutPresented = false; trainPath = NavigationPath([SessionRoute(id: id)]); trainRevision += 1; scheduleHealthCheck()
        Haptic.success.play()
    }
    /// Deletes a workout from history, and the copy Lifting saved to Apple Health for it.
    func deleteSession(_ id: UUID) {
        let copies = data.sessions.first { $0.id == id }?.health?.savedWorkoutIDs ?? []
        if perform({ $0.deleteSession(id) }) { deleteHealthCopies(copies) }
    }
    func discard() {
        let ending = workoutPresented ? data.activeSession : nil
        guard perform({ $0.activeSession = nil; $0.restDeadline = nil }) else { return }
        pendingText = [:]
        closingSession = ending; undoStep = nil
        workoutPresented = false; trainPath = NavigationPath(); trainRevision += 1
    }
    /// The workout screen has gone, so the workout it was closing on can go too.
    func workoutDismissed() { closingSession = nil }
    func setHiddenFromProgress(_ exerciseID: UUID, _ hidden: Bool) {
        perform { d in if let i = d.exercises.firstIndex(where: { $0.id == exerciseID }) { d.exercises[i].hiddenFromProgress = hidden ? true : nil } }
    }
    func skipNext(in programID: UUID) { perform { try $0.skipNextDay(in: programID) } }

    func editActive(_ change: (inout Session) -> Void) { perform { d in if var session = d.activeSession { change(&session); d.activeSession = session } } }
    func editExercise(_ id: UUID, _ change: (inout SessionExercise) -> Void) {
        editActive { session in if let i = session.exercises.firstIndex(where: { $0.id == id }) { change(&session.exercises[i]) } }
    }
    func editSet(_ exerciseID: UUID, _ setID: UUID, _ change: (inout LoggedSet) -> Void) {
        editExercise(exerciseID) { e in if let i = e.sets.firstIndex(where: { $0.id == setID }) { change(&e.sets[i]) } }
    }
    /// Completes a set still to do once it has a rep count, or will take one when checked, as confirming reps on the keypad does.
    /// A skipped set stays skipped.
    /// A set that still needs a weight is not logged; its weight keypad is returned to go on to, and confirming that logs it.
    @discardableResult func completeIfLogged(_ exerciseID: UUID, _ setID: UUID) -> NumericEdit? {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let set = item.sets.first(where: { $0.id == setID }),
              set.isPending, set.reps != nil || fillCount(set, in: item) != nil else { return nil }
        if let weight = weightBeforeLogging(exerciseID: exerciseID, setID: setID) { return weight }
        toggle(exerciseID, setID)
        return nil
    }
    /// The count a pending range or AMRAP set will be logged with when checked, when Settings fills one.
    func fillCount(_ set: LoggedSet, in item: SessionExercise) -> Int? {
        guard data.settings.fillsRepsOnCheck, set.isPending else { return nil }
        return set.filledReps(previous: previousSet(set, in: item))
    }
    /// The set logged last, the rest that was running before it, and the count the check filled in, so undoing
    /// an accidental check brings that rest back and leaves the set as it was.
    private var lastCheck: (setID: UUID, deadline: Date?, startedAt: Date?, filled: Int?)?
    func toggle(_ exerciseID: UUID, _ setID: UUID) {
        let before = data.activeSession?.completedSets ?? 0
        let place = data.activeSession?.exercises.firstIndex { $0.id == exerciseID }
        let previousDeadline = data.restDeadline, previousStart = restStartedAt
        let item = data.activeSession?.exercises.first { $0.id == exerciseID }
        let set = item?.sets.first { $0.id == setID }
        let previous = item.flatMap { item in set.flatMap { previousSet($0, in: item) } }
        let undo = lastCheck?.setID == setID ? lastCheck : nil
        let now = Date()
        perform { d in
            try d.toggleSet(exerciseID: exerciseID, setID: setID, now: now, previous: previous)
            guard let e = d.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
                  let s = d.activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }),
                  d.activeSession!.exercises[e].sets[s].completedAt == nil, let undo else { return }
            // Undoing the set just logged brings back the rest that was running before it, if it has time left,
            // and takes back a count the check filled in.
            if d.restDeadline == nil, let deadline = undo.deadline, deadline > now { d.restDeadline = deadline }
            if let filled = undo.filled, d.activeSession!.exercises[e].sets[s].reps == filled { d.activeSession!.exercises[e].sets[s].reps = nil }
        }
        let logged = (data.activeSession?.completedSets ?? 0) > before
        if logged {
            let filled = set?.reps == nil ? data.activeSession?.exercises.first { $0.id == exerciseID }?.sets.first { $0.id == setID }?.reps : nil
            lastCheck = (setID, previousDeadline, previousStart, filled)
            if data.restDeadline != previousDeadline { restStartedAt = data.restDeadline == nil ? nil : now }
        } else if undo != nil {
            lastCheck = nil
            if data.restDeadline != previousDeadline { restStartedAt = data.restDeadline == nil ? nil : undo?.startedAt }
        } else if data.restDeadline != previousDeadline { restStartedAt = nil }
        if logged {
            // A logged set ends the chance to take back the change before it.
            clearWorkoutUndo()
            Haptic.success.play()
            // Weight and estimated 1RM records are announced; a reps record gets its outline star on the set only.
            if let item = data.activeSession?.exercises.first(where: { $0.sets.contains { $0.id == setID } }), let set = item.sets.first(where: { $0.id == setID }),
               let kind = recordKind(set), kind != .reps {
                announce("Record: \(item.name) \(setText(weight: set.weight, reps: set.reps ?? 0, mode: item.mode, unit: data.unit(for: item.exerciseID)))", symbol: "star.fill", role: .best)
            }
            // Scroll only when focus moves to another exercise, so rows stay put while logging the same one.
            if data.activeSession?.linkTitle(for: exerciseID) != nil, let target = data.activeSession?.exercises.first(where: { $0.collapsed == false }), target.id != exerciseID {
                autoFocusedExerciseID = target.id; autoFocusRevision += 1
            } else if data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) != place {
                // Ordered as logged: follow the card to its new place.
                autoFocusedExerciseID = exerciseID; autoFocusRevision += 1
            }
        }
    }
    func adjustRest(_ seconds: Double) {
        let now = Date()
        // Adding time to a rest that has run out starts a new one, so the ring and Lock Screen bar measure it alone.
        let expired = data.restDeadline.map { $0 <= now } ?? false
        perform { d in if let deadline = d.restDeadline { d.restDeadline = max(now, deadline).addingTimeInterval(seconds) } }
        if expired, data.restDeadline != nil { restStartedAt = now }
    }
    /// Ends the rest. Skipping one still running can be taken back, which brings it back with the time it had left.
    func skipRest() {
        guard let deadline = data.restDeadline else { return }
        if deadline > Date(), data.activeSession != nil { undoable("Skipped rest") { $0.restDeadline = nil } }
        else { perform { $0.restDeadline = nil } }
    }
    /// How long "Rest done" stays before the rest clears itself, on the rest bar, the minimized bar, and the Lock Screen.
    static let restDoneShown: TimeInterval = 60
    private var restDoneClear: Task<Void, Never>?
    /// Clears a rest once it has been done for `restDoneShown`, unless a newer rest has replaced it.
    func clearRestDone() {
        restDoneClear?.cancel(); restDoneClear = nil
        guard let deadline = data.restDeadline else { return }
        restDoneClear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, deadline.addingTimeInterval(Self.restDoneShown).timeIntervalSinceNow)))
            guard !Task.isCancelled, let self, self.data.restDeadline == deadline else { return }
            self.perform { $0.restDeadline = nil }
        }
    }
    @discardableResult func saveVariant(_ variant: Variant) -> Bool {
        var variant = variant
        variant.followFirstWorkingSet()
        return perform { d in
            if let i = d.variants.firstIndex(where: { $0.id == variant.id }) { d.variants[i] = variant }
            else { d.variants.append(variant) }
        }
    }
    @discardableResult func add(_ exercises: [Exercise], to routineID: UUID) -> Bool {
        perform { try $0.addExercises(exercises.map(\.id), to: routineID) }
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
        if url.path == "/weight", let exerciseID = id("exercise"), let setID = id("set") { weightRequest = SetAddress(exerciseID: exerciseID, setID: setID) }
    }
    /// Brings the Lock Screen and Dynamic Island up to date with the workout, or clears them when there is none.
    func refreshLiveActivity() {
        #if os(iOS)
        if liveActivity.restEnded == nil { liveActivity.restEnded = { [weak self] in self?.refreshLiveActivity() } }
        let next = data.activeSession?.nextSet
        liveActivity.show(data, restStartedAt: restStartedAt, fill: next.flatMap { fillCount($0.set, in: $0.exercise) })
        #endif
    }
    /// Waits until the Lock Screen and Dynamic Island show the newest state.
    func liveActivitySettled() async {
        #if os(iOS)
        await liveActivity.settled()
        #endif
    }
    func refreshWorkoutReminders() {
        guard !demo else { return }
        notifications.refresh(session: data.activeSession, enabled: data.settings.remindsAboutUnfinishedWorkouts)
    }
    /// Asks about a running workout once nobody has touched it for the reminder delay: now, or when that time comes.
    func watchForForgottenWorkout() {
        forgottenCheck?.cancel()
        guard let touched = data.activeSession?.lastTouched else { forgottenWorkoutPrompt = false; return }
        let wait = touched.addingTimeInterval(WorkoutReminder.idleDelay).timeIntervalSinceNow
        forgottenWorkoutPrompt = wait <= 0
        guard wait > 0 else { return }
        forgottenCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            if !Task.isCancelled { self?.watchForForgottenWorkout() }
        }
    }
    func resumeForgotten() { perform { $0.resumeForgotten() }; workoutPresented = true }
    /// Asks for notification permission on the first workout. Rest alerts need it whether or not
    /// unfinished-workout reminders are on.
    func requestWorkoutAlerts() {
        guard !demo else { return }
        Task { if await notifications.requestPermission() { refreshWorkoutReminders(); restAlerts.schedule(data.restDeadline) } }
    }
    func pauseWorkout(_ paused: Bool) { perform { $0.setWorkoutPaused(paused) } }
    func importBackup(_ incoming: TrainingData) {
        // Apple Health access is granted per device, so a restore keeps this device's Health choices.
        var next = incoming
        next.settings.health = data.settings.health
        do {
            var next = next
            next.keepRestoredHealthValues()
            _ = try next.validated()
            // Preserve the complete pre-import state separately from rolling autosave recovery.
            if !storageBlocked, let repository {
                try FileManager.default.createDirectory(at: repository.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try LocalRepository.encode(data).write(to: repository.url.appendingPathExtension("before-import"), options: .atomic)
            } else if storageBlocked, let repository, let raw = try? Data(contentsOf: repository.url) {
                try raw.write(to: repository.url.appendingPathExtension("before-import"), options: .atomic)
            }
            try saver?.write(next)
            data = next; storageBlocked = false; error = nil; workoutPresented = false; undoStep = nil; refreshWorkoutReminders(); watchForForgottenWorkout()
            trainPath = NavigationPath(); restoreRevision += 1
            scheduleFolderSync()
        } catch { self.error = "Import failed. \(error.localizedDescription)" }
    }
    func haptic() { Haptic.light.play() }
    func collapseCompleted(_ id: UUID) {
        var nextID: UUID?
        if perform({ nextID = $0.collapseCompletedExercise(id) }), let nextID { autoFocusedExerciseID = nextID; autoFocusRevision += 1 }
    }
    /// Rest alerts talk to the notification service off the main thread, in order, so logging a set never waits on it.
    /// Each schedule or cancel starts a new generation; a slow settings check from an older one never adds an alert.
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

/// Saves the library off the main thread, so an edit never waits while years of history are encoded.
/// Only the newest state is written. `flush` waits for it before the app is suspended, and before a sync writes
/// the replica of a merge; `write` saves at once, for a restore that replaces the library.
final class SaveQueue: @unchecked Sendable {
    private let repository: LocalRepository
    private let queue = DispatchQueue(label: "training-save", qos: .userInitiated)
    private let lock = NSLock()
    private var pending: TrainingData?
    private var draining = false
    init(_ repository: LocalRepository) { self.repository = repository }

    func schedule(_ data: TrainingData, failed: @escaping @Sendable (Error) -> Void) {
        lock.lock(); pending = data; let idle = !draining; draining = true; lock.unlock()
        guard idle else { return }
        queue.async {
            while let next = self.takePending() {
                do { try self.repository.save(next) } catch { failed(error) }
            }
        }
    }
    private func takePending() -> TrainingData? {
        lock.lock(); defer { lock.unlock() }
        let next = pending; pending = nil
        if next == nil { draining = false }
        return next
    }
    func write(_ data: TrainingData) throws {
        lock.lock(); pending = nil; lock.unlock()
        try queue.sync { try repository.save(data) }
    }
    func flush() { queue.sync {} }
}

/// One set of one exercise in the workout.
struct SetAddress: Equatable {
    let exerciseID: UUID
    let setID: UUID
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
    /// A change to the running workout, shown on the workout screen.
    let workout: Bool
    let run: () -> Void
    static func == (a: UndoStep, b: UndoStep) -> Bool { a.id == b.id }
}

final class RestAlerts: @unchecked Sendable {
    private let queue = DispatchQueue(label: "rest-alerts")
    private var generation = 0
    func schedule(_ deadline: Date?) {
        #if os(iOS)
        queue.async {
            self.generation += 1
            let current = self.generation
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ["rest"])
            // A rest that changed, ended, or gave way to the next set's rest makes a delivered alert stale.
            center.removeDeliveredNotifications(withIdentifiers: ["rest"])
            guard let deadline, deadline.timeIntervalSinceNow > 0 else { return }
            center.getNotificationSettings { settings in
                guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus) else { return }
                self.queue.async {
                    guard current == self.generation, deadline.timeIntervalSinceNow > 0 else { return }
                    let content = UNMutableNotificationContent(); content.title = "Rest complete"; content.sound = .default
                    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, deadline.timeIntervalSinceNow), repeats: false)
                    center.add(UNNotificationRequest(identifier: "rest", content: content, trigger: trigger))
                }
            }
        }
        #endif
    }
}

struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json, .commaSeparatedText] }
    var bytes: Data
    init(bytes: Data = Data()) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: bytes) }
}

func number(_ value: Double, decimals: Int = 1) -> String {
    value.formatted(.number.precision(.fractionLength(0...decimals)).grouping(.never))
}
/// The unit distances are shown and typed in, kept in step with Settings. Distances are stored in meters.
enum DistanceDisplay {
    nonisolated(unsafe) static var unit: DistanceUnit = .km
    /// A stored distance in the display unit, e.g. 5000 m as 5 (km) or 3.11 (mi).
    static func value(_ meters: Double) -> Double { meters / unit.meters }
    static func meters(_ value: Double) -> Double { value * unit.meters }
}
/// "5.2 km" or "3.11 mi".
func distanceText(_ meters: Double) -> String {
    let value = DistanceDisplay.value(meters)
    return "\(number(value, decimals: value < 10 ? 2 : 1)) \(DistanceDisplay.unit.rawValue)"
}
/// Minutes and seconds per display unit, from seconds per kilometer: "5:24 /km".
func paceText(_ secondsPerKilometer: Double) -> String { "\(clockText(secondsPerKilometer * DistanceDisplay.unit.meters / 1000)) /\(DistanceDisplay.unit.rawValue)" }

extension LiftingCore.Settings {
    var distance: DistanceUnit { distanceUnit ?? (Locale.current.measurementSystem == .us ? .mi : .km) }
}

func counted(_ count: Int, _ noun: String, plural: String? = nil) -> String { "\(count) \(count == 1 ? noun : plural ?? noun + "s")" }
/// A whole number with thousands grouping, for totals such as volume: "39,360".
func grouped(_ value: Double) -> String { value.rounded().formatted(.number.precision(.fractionLength(0))) }
/// A change from an earlier period or workout: "+320", "−2", or "same".
func delta(_ value: Double) -> String {
    let rounded = value.rounded()
    return rounded == 0 ? "same" : "\(rounded > 0 ? "+" : "−")\(grouped(abs(rounded)))"
}
func clockText(_ seconds: Double) -> String {
    let value = max(0, Int(seconds.rounded(.up)))
    return value >= 3600 ? String(format: "%d:%02d:%02d", value / 3600, (value % 3600) / 60, value % 60) : String(format: "%d:%02d", value / 60, value % 60)
}
/// The sets counted in "sets × reps": working and failure sets, so drop and MYO follow-ups are not
/// read as extra work sets. Falls back to every non-warm-up set, for example a MYO-only prescription.
func prescribedWork(_ plans: [SetPlan]) -> [SetPlan] {
    let main = plans.filter { $0.kind == .working || $0.kind == .failure }
    return main.isEmpty ? plans.filter { $0.kind != .warmup } : main
}

/// The sets × target part of a prescription: "3 × 8–12", "3 × 5+", "3 × AMRAP", "3 × 1:00", or "3 sets".
func workTarget(_ work: [SetPlan]) -> String? {
    guard let first = work.first else { return nil }
    if let target = first.repTarget { return "\(work.count) × \(displayTarget(target))" }
    if let seconds = first.seconds { return work.count > 1 ? "\(work.count) × \(clockText(seconds))" : clockText(seconds) }
    return counted(work.count, "set")
}

/// One-line prescription in the app's standard form, for example "3 × 5 · 95 lb · RPE 8".
func planSummary(_ variant: Variant, unit: WeightUnit, plates: PlateSet? = nil) -> String {
    let work = prescribedWork(variant.sets)
    guard let first = work.first, let target = workTarget(work) else { return counted(variant.sets.count, "warm-up") }
    var parts = [target]
    // The working sets' weight, as the exercise's other summaries give it. An unset working weight resolves to zero;
    // that is unknown, so it is left out.
    if let load = workingLoadSummary(variant.sets, weights: variant.resolvedWeights(plates: plates), mode: .strength, unit: unit) { parts.append(load) }
    if first.repTarget != nil, let seconds = first.seconds { parts.append(clockText(seconds)) }
    if let rpe = first.rpe { parts.append("RPE \(number(rpe))") }
    return parts.joined(separator: " · ")
}

/// A workout's headline amount: its volume, or its distance when nothing was lifted, as in a run.
/// The note is the warm-up volume when Settings asks for it: "6,240 lb", "+1,940 lb warm-up".
struct WorkTotal {
    let title: String
    let value: String
    var note: String? = nil
    /// Nothing lifted and no distance covered, so lists leave the amount out.
    let empty: Bool
    /// The total in the unit it is shown in, for comparing two workouts.
    private let amount: Double
    private let unit: String
    init(_ session: Session, settings: LiftingCore.Settings) {
        let unit = settings.unit, volume = session.volume, warmup = session.warmupVolume
        let meters = session.exercises.flatMap(\.sets).filter { $0.completedAt != nil }.compactMap(\.meters).reduce(0, +)
        empty = volume <= 0 && meters <= 0
        if volume <= 0, meters > 0 {
            title = "Distance"; value = distanceText(meters); amount = DistanceDisplay.value(meters); self.unit = DistanceDisplay.unit.rawValue; return
        }
        amount = unit.display(volume); self.unit = unit.rawValue
        title = "Volume"; value = "\(grouped(unit.display(volume))) \(unit.rawValue)"
        if settings.showsWarmupVolume == true, warmup > 0 { note = "+\(grouped(unit.display(warmup))) \(unit.rawValue) warm-up" }
    }
    /// The title with the warm-up note folded in, for a tile with one caption line.
    var caption: String { note.map { "\(title), \($0)" } ?? title }
    /// How this total differs from an earlier workout's: "+640 lb", "−0.5 km", "same". Nil when one is a
    /// volume and the other a distance.
    func change(from earlier: WorkTotal) -> String? {
        guard title == earlier.title else { return nil }
        let difference = amount - earlier.amount
        if title == "Volume" { return difference.rounded() == 0 ? "same" : "\(delta(difference)) \(unit)" }
        return abs(difference) < 0.005 ? "same" : "\(difference > 0 ? "+" : "−")\(number(abs(difference), decimals: 2)) \(unit)"
    }
}

/// "8–12" for display; stored targets use a plain hyphen.
func displayTarget(_ target: String) -> String { target.replacingOccurrences(of: "-", with: "–") }

/// A set's load as entered. Bodyweight sets show what was added or assisted: "BW", "+25", "−40".
func loadText(_ kilograms: Double?, mode: ExerciseMode, unit: WeightUnit) -> String? {
    guard mode == .bodyweight else { return kilograms.map { number(unit.display($0)) } }
    guard let kilograms, abs(kilograms) > 0.00001 else { return "BW" }
    return (kilograms > 0 ? "+" : "−") + number(unit.display(abs(kilograms)))
}

/// The working load line under an exercise: a weight or range, or the added load for bodyweight work.
func loadSummary(_ weights: [Double?], mode: ExerciseMode, unit: WeightUnit) -> String? {
    // A bodyweight set without an entry is bodyweight only.
    let values = mode == .bodyweight ? weights.map { $0 ?? 0 } : weights.compactMap { $0 }
    switch mode {
    case .cardio: return nil
    case .strength:
        // An unset working weight resolves to zero; that is unknown, not an empty bar.
        let known = values.filter { $0 > 0 }
        return known.isEmpty ? nil : weightSummary(known, unit: unit)
    case .bodyweight:
        guard let low = values.min(), let high = values.max(), abs(low) > 0.00001 || abs(high) > 0.00001 else { return nil }
        let lower = loadText(low, mode: mode, unit: unit) ?? ""
        return "\(lower)\(abs(high - low) < 0.00001 ? "" : " to " + (loadText(high, mode: mode, unit: unit) ?? "")) \(unit.rawValue)"
    }
}

/// A range avoids implying that independent sets share an editable base weight.
func weightSummary(_ weights: [Double], unit: WeightUnit) -> String {
    guard let low = weights.min(), let high = weights.max() else { return "–" }
    let lower = number(unit.display(low))
    return "\(lower)\(abs(high - low) < 0.00001 ? "" : "–" + number(unit.display(high))) \(unit.rawValue)"
}
