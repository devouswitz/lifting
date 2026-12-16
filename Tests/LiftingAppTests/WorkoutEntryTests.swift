import XCTest
import LiftingCore
@testable import LiftingApp

/// Exercises the same keypad callbacks and derived values as a live workout, using disposable data.
final class WorkoutEntryTests: XCTestCase {
    func testFinishAndHistoryShowTheSameSeconds() {
        for (duration, finish, history) in [(0.0, "0 s", "0:00"), (47.1, "48 s", "0:48"),
                                             (59, "59 s", "0:59"), (59.2, "1 min", "1:00"),
                                             (4200, "1 h 10 min", "1:10:00")] {
            XCTAssertEqual(durationText(duration), finish)
            XCTAssertEqual(clockText(duration), history)
        }
    }

    func testAnEditorSavesOnlyTheFieldsTheUserChangedOntoTheLatestRecord() throws {
        let opened = try XCTUnwrap(TrainingData.starter().variants.first)
        var draft = EditedCopy(opened)
        // Another device changes the rounding and a finished workout counts a miss while the editor is open.
        var latest = opened
        latest.rounding = opened.rounding + 2.5
        latest.progression.failures += 1
        XCTAssertFalse(draft.changed)
        XCTAssertEqual(PlanSettingsEditor.saving(draft, onto: latest), latest)
        draft.value.label = "Heavy"
        draft.value.progression.increment += 1
        XCTAssertTrue(draft.changed)
        var expected = latest
        expected.label = "Heavy"
        expected.progression.increment += 1
        XCTAssertEqual(PlanSettingsEditor.saving(draft, onto: latest), expected)
        // Where both changed a field, the user's edit wins.
        draft.value.rounding = opened.rounding + 5
        expected.rounding = opened.rounding + 5
        XCTAssertEqual(PlanSettingsEditor.saving(draft, onto: latest), expected)
        // Every other field Plan Settings edits is saved too.
        draft.value.progression.mode = .manual
        draft.value.progression.deloadAfter = 4
        draft.value.progression.deloadPercent = 15
        expected.progression.mode = .manual
        expected.progression.deloadAfter = 4
        expected.progression.deloadPercent = 15
        XCTAssertEqual(PlanSettingsEditor.saving(draft, onto: latest), expected)
    }

    func testTheSetTypeEditorSavesItsRulesTogetherOntoTheLatestType() throws {
        let opened = CustomSetType(name: "Drop", badge: "D").starting(from: .drop)
        var draft = EditedCopy(opened)
        // Another device renames the type and changes its rules while the editor is open.
        var latest = opened
        latest.name = "Drop set"
        latest.reps = 12
        latest.more = 3
        // A new color keeps the other device's name and rules.
        draft.value.color = "#FF9500"
        var expected = latest
        expected.color = "#FF9500"
        XCTAssertEqual(SetTypeEditor.saving(draft, onto: latest), expected)
        // One rule edited saves every rule as edited, since they depend on one another.
        draft.value.percent = 30
        expected.rules = draft.value.rules
        XCTAssertEqual(SetTypeEditor.saving(draft, onto: latest), expected)
        XCTAssertEqual(expected.name, "Drop set")
        XCTAssertEqual(expected.reps, opened.reps)
        // A type deleted meanwhile is saved as edited.
        XCTAssertEqual(SetTypeEditor.saving(draft, onto: nil), draft.value)
    }

    func testTheExerciseEditorSavesOnlyTheFieldsTheUserChangedOntoTheLatestExercise() throws {
        let opened = Exercise(name: "Bench press", muscle: "Chest", equipment: "Barbell")
        var draft = EditedCopy(opened)
        // Another device sets a goal, hides the lift from Progress and changes its setup while the editor is open.
        var latest = opened
        latest.goal = LiftGoal(metric: .estimatedMax, value: 100)
        latest.hiddenFromProgress = true
        latest.setup = "Pins on 4"
        draft.value.name = "  Paused bench  "
        var expected = latest
        expected.name = "Paused bench"
        XCTAssertEqual(ExerciseEditor.saving(draft, onto: latest), expected)
        // Every field the form edits is saved; where both changed one, the user's edit wins.
        draft.value.mode = .bodyweight
        draft.value.equipment = "Dumbbell"
        draft.value.muscle = "Triceps"
        draft.value.secondaryMuscles = ["Chest"]
        draft.value.setup = " Bench flat "
        expected.mode = .bodyweight; expected.equipment = "Dumbbell"; expected.muscle = "Triceps"
        expected.secondaryMuscles = ["Chest"]; expected.setup = "Bench flat"
        XCTAssertEqual(ExerciseEditor.saving(draft, onto: latest), expected)
        // An exercise not in the library yet is saved as edited.
        XCTAssertEqual(ExerciseEditor.saving(draft, onto: nil).goal, nil)
    }

    func testFilePreviewsKeepNativeRoutinesAndExternalMappingsSeparate() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let csv = folder.appendingPathComponent("workout.csv")
        let json = folder.appendingPathComponent("history.JSON")
        try Data("program,day,exercise\nUpper,Push,Bench Press".utf8).write(to: csv)
        guard case .routines(let bundle) = try CSVPreview(url: csv).file else { return XCTFail("Not read as days") }
        XCTAssertEqual(bundle.dayCount, 1)
        try Data("Date,Exercise,Weight,,,\n2026-10-18,Curl,20,12,,".utf8).write(to: csv)
        guard case .external(_, let headers) = try CSVPreview(url: csv).file else { return XCTFail("Not read as another app's export") }
        XCTAssertEqual(headers, ["Date", "Exercise", "Weight", "Column 4"])
        try Data("""
        {"workouts":[{"title":"Upper","start_time":"2026-10-18T09:00:00Z","exercises":[{"title":"Curl","sets":[{"weight_kg":20,"reps":12}]}]}]}
        """.utf8).write(to: json)
        guard case .external(let bytes, let convertedHeaders) = try CSVPreview(url: json).file else { return XCTFail("Not read as another app's export") }
        let options = ExternalHistoryCSV.detect(convertedHeaders)
        let imported = try ExternalHistoryCSV.decode(bytes, options: options)
        let set = try XCTUnwrap(imported.content.sessions.first?.exercises.first?.sets.first)
        XCTAssertEqual(set.weight, 20)
        XCTAssertEqual(set.reps, 12)
        try files.removeItem(at: csv)
        XCTAssertThrowsError(try CSVPreview(url: csv))
    }

    @MainActor func testUndoOfAHistoryImportPutsTheLibraryBackUnlessItChangedSince() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let csv = CSVCodec.render([["Date", "Exercise", "Weight", "Reps"], ["2026-10-18", "Curl", "20", "12"]])
        let bundle = try ExternalHistoryCSV.decode(csv, options: ExternalHistoryCSV.detect(CSVCodec.header(csv)))
        func importCurl() async -> Bool { await store.importHistory { data in try data.importHistory(bundle) > 0 ? "1 workout" : nil } }
        let before = store.data
        let imported = await importCurl()
        XCTAssertTrue(imported)
        XCTAssertEqual(store.undoStep?.text, "Added 1 workout")
        store.undo()
        // Workouts take their body weight from the log whenever the workouts change, the import's undo too.
        var expected = before
        expected.refreshSessionBodyWeights()
        XCTAssertEqual(store.data, expected)
        // A library changed since the import keeps it, and says so.
        let again = await importCurl()
        XCTAssertTrue(again)
        let withImport = store.data.sessions.count
        store.perform { $0.settings.haptics.toggle() }
        store.undo()
        XCTAssertEqual(store.data.sessions.count, withImport)
        XCTAssertNotNil(store.error)
    }

    @MainActor func testASkippedDayWithAWeighInLoggedCanBeUndone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let programID = try XCTUnwrap(store.data.activeProgramID)
        XCTAssertFalse(store.data.bodyWeights.isEmpty)
        let next = store.data.program(programID)?.nextDayID
        // As the Train card's skip and its notice's Undo do.
        let skipped = try XCTUnwrap(store.create { try $0.skipNextDay(in: programID) })
        XCTAssertNotNil(store.data.sessions.first { $0.id == skipped.sessionID }?.bodyWeight)
        XCTAssertTrue(store.perform { try $0.undoSkip(skipped) })
        XCTAssertFalse(store.data.sessions.contains { $0.id == skipped.sessionID })
        XCTAssertEqual(store.data.program(programID)?.nextDayID, next)
    }

    @MainActor func testASwapBackShowsTheCardTheExerciseRejoined() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let bench = try XCTUnwrap(store.data.exercises.first { $0.name == "Bench press" })
        let incline = try XCTUnwrap(store.data.exercises.first { $0.name == "Incline dumbbell press" })
        store.start(try XCTUnwrap(store.data.routines.first { routine in routine.slots.contains { store.data.variant($0.variantID)?.exerciseID == bench.id } }))
        let planned = try XCTUnwrap(store.data.activeSession?.exercises.first { $0.exerciseID == bench.id })
        store.toggle(planned.id, planned.sets[0].id)
        store.substitute(planned.id, with: incline.id, future: false)
        XCTAssertEqual(store.autoFocusedExerciseID, planned.id)
        let substitute = try XCTUnwrap(store.data.activeSession?.exercises.first { $0.exerciseID == incline.id && $0.slotID == planned.slotID })
        store.substitute(substitute.id, with: bench.id, future: false)
        // The exercise is back on its own card, which opens and is scrolled to.
        XCTAssertEqual(store.data.activeSession?.exercises.filter { $0.slotID == planned.slotID }.map(\.id), [planned.id])
        XCTAssertEqual(store.autoFocusedExerciseID, planned.id)
    }

    @MainActor func testASwapEndsTheUndoOfTheChangeBeforeIt() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let bench = try XCTUnwrap(store.data.exercises.first { $0.name == "Bench press" })
        let incline = try XCTUnwrap(store.data.exercises.first { $0.name == "Incline dumbbell press" })
        store.start(try XCTUnwrap(store.data.routines.first { routine in routine.slots.contains { store.data.variant($0.variantID)?.exerciseID == bench.id } }))
        let planned = try XCTUnwrap(store.data.activeSession?.exercises.first { $0.exerciseID == bench.id })
        let other = try XCTUnwrap(store.data.activeSession?.exercises.first { $0.id != planned.id })
        store.removeExercise(other.id)
        XCTAssertNotNil(store.undoStep)
        // After a swap, the removal can't be taken back: the pill is gone.
        store.substitute(planned.id, with: incline.id, future: false)
        XCTAssertNil(store.undoStep)
    }

    @MainActor func testTheUndoPillGoesThreeSecondsAfterItsChange() async throws {
        let store = AppStore(arguments: ["--demo"])
        XCTAssertEqual(store.undoSeconds, 3)
        store.offerUndo("First", workout: false) { true }
        try await Task.sleep(for: .seconds(2))
        store.offerUndo("Second", workout: false) { true }
        // The first change's time running out leaves the second's pill up.
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertEqual(store.undoStep?.text, "Second")
        try await Task.sleep(for: .seconds(2))
        XCTAssertNil(store.undoStep)
    }

    @MainActor func testTheUndoPillCountsItsTimeOnlyWhileTheAppIsInFront() async throws {
        let store = AppStore(arguments: ["--demo", "--undo-seconds", "0.6"])
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.removeSet(item.id, try XCTUnwrap(item.sets.last).id)
        XCTAssertNotNil(store.undoStep)
        // The lifter leaves for another app or locks the phone right after the change, and is away longer than the pill lasts.
        try await Task.sleep(for: .seconds(0.2))
        store.leftFront(background: false)
        store.leftFront(background: true)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(store.undoStep)
        // Back in front, the pill has the rest of its time, and then goes.
        store.cameToFront()
        try await Task.sleep(for: .seconds(0.2))
        XCTAssertNotNil(store.undoStep)
        try await Task.sleep(for: .seconds(0.6))
        XCTAssertNil(store.undoStep)
        // A change made while the app is away waits for the lifter to come back too.
        store.leftFront(background: true)
        let next = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.removeSet(next.id, try XCTUnwrap(next.sets.last).id)
        try await Task.sleep(for: .seconds(1))
        XCTAssertNotNil(store.undoStep)
        store.cameToFront()
        try await Task.sleep(for: .seconds(1))
        XCTAssertNil(store.undoStep)
    }

    @MainActor func testTheLockScreenSkipLeavesTheUndoOfAChangeMadeInTheApp() throws {
        let store = AppStore(arguments: ["--demo"])
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first { $0.sets.count > 2 && $0.mode != .cardio })
        store.toggle(item.id, item.sets[0].id)
        XCTAssertNotNil(store.data.restDeadline)
        store.removeSet(item.id, try XCTUnwrap(item.sets.last).id)
        XCTAssertEqual(store.undoStep?.text.hasPrefix("Deleted set"), true)
        // Skip on the Lock Screen ends the rest and leaves the pill for the deletion, which is still the one to take back.
        store.skipRest(offersUndo: false)
        XCTAssertNil(store.data.restDeadline)
        XCTAssertEqual(store.undoStep?.text.hasPrefix("Deleted set"), true)
        store.undo()
        XCTAssertEqual(store.data.activeSession?.exercises.first { $0.id == item.id }?.sets.count, item.sets.count)
    }

    @MainActor func testAPlanChangeUndoneFromTheWorkoutScreenShowsThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        store.start(try XCTUnwrap(store.data.routines.first))
        XCTAssertTrue(store.workoutPresented)
        // A saved plan edited from the workout screen offers its undo where the lifter is.
        store.announce("Deleted set 2", undo: { true })
        XCTAssertEqual(store.undoStep?.text, "Deleted set 2")
        XCTAssertEqual(store.undoStep?.onWorkoutScreen, true)
        // Logging a set changes the workout, not the plan, so the plan's undo stays.
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.toggle(item.id, try XCTUnwrap(item.sets.first { $0.completedAt == nil }).id)
        XCTAssertEqual(store.undoStep?.text, "Deleted set 2")
        // Away from the workout screen, it shows on the app's other screens.
        store.workoutPresented = false
        store.announce("Deleted set 3", undo: { true })
        XCTAssertEqual(store.undoStep?.onWorkoutScreen, false)
    }

    @MainActor func testAnUnreadableLibraryKeepsRecoveryReachableUntilRestore() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let file = folder.appendingPathComponent("training.json")
        let unreadable = Data("partial".utf8)
        try unreadable.write(to: file)
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        XCTAssertTrue(store.storageBlocked)
        store.error = nil
        store.emptyWorkout()
        XCTAssertNotNil(store.error)
        XCTAssertNil(store.data.activeSession)
        XCTAssertFalse(store.workoutPresented)
        XCTAssertEqual(try Data(contentsOf: file), unreadable)

        let restored = try await restore(.starter(unit: .kg), in: store)
        XCTAssertTrue(restored)
        XCTAssertFalse(store.storageBlocked)
        XCTAssertNil(store.error)
        XCTAssertEqual(try preImportCopies(of: file), [unreadable])
        store.emptyWorkout()
        XCTAssertTrue(store.workoutPresented)
        let workout = try XCTUnwrap(store.data.activeSession)
        try store.saver?.flush()
        XCTAssertEqual(try store.repository?.load()?.data.activeSession?.id, workout.id)
    }

    /// A library file without read permission, as the phone keeps the app's files before its first unlock after a restart.
    private func lockedLibrary(_ library: TrainingData, in folder: URL) throws -> URL {
        let file = folder.appendingPathComponent("training.json")
        try LocalRepository(url: file).save(library)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        return file
    }

    @MainActor func testALockedLibraryBlocksStorageWithoutRestoreAdviceAndOpensOnceUnlocked() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        var library = TrainingData.starter(unit: .kg); library.routines[0].notes = "mine"
        let file = try lockedLibrary(library, in: folder)
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        XCTAssertTrue(store.storageBlocked)
        XCTAssertTrue(store.libraryLocked)
        XCTAssertNil(store.error)
        // Edits and restores are refused with the reason, not with advice to restore a backup.
        store.emptyWorkout()
        XCTAssertEqual(store.error, LocalRepository.Locked().localizedDescription)
        XCTAssertNil(store.data.activeSession)
        store.error = nil
        let restored = try await restore(.starter(unit: .kg), in: store)
        XCTAssertFalse(restored)
        XCTAssertEqual(store.error, LocalRepository.Locked().localizedDescription)
        // A retry while the file stays locked changes nothing.
        store.openLockedLibrary()
        XCTAssertTrue(store.libraryLocked)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        store.openLockedLibrary()
        XCTAssertFalse(store.libraryLocked)
        XCTAssertFalse(store.storageBlocked)
        XCTAssertNil(store.error)
        XCTAssertEqual(store.data.routines[0].notes, "mine")
        let kept = try files.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".unreadable-") || $0.contains(".before-import-") }
        XCTAssertEqual(kept, [])
        store.emptyWorkout()
        XCTAssertTrue(store.workoutPresented)
    }

    @MainActor func testALockedLibraryOpenedLateRecoversAndStartsSyncAsALaunchWould() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        var configuration = FolderSyncConfiguration(); configuration.deviceSync = true
        try JSONEncoder().encode(configuration).write(to: folder.appendingPathComponent(FolderSyncConfiguration.fileName))
        var library = TrainingData.starter(unit: .kg); library.routines[0].notes = "previous"
        let file = try lockedLibrary(library, in: folder)
        // The last save was damaged, so the unlock finds `.previous` to recover.
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try LocalRepository(url: file).save(library)
        try Data("partial".utf8).write(to: file)
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        // Sync's settings stay unread while the library is locked.
        store.loadSyncConfigurationOnce()
        XCTAssertFalse(store.syncConfigurationLoaded)
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        store.openLockedLibrary()
        XCTAssertFalse(store.storageBlocked)
        XCTAssertEqual(store.error, "Recovered the previous local save. Export a backup now.")
        XCTAssertEqual(store.data.routines[0].notes, "previous")
        XCTAssertEqual(store.data.needsSyncRecovery, true)
        XCTAssertTrue(store.syncConfigurationLoaded)
        XCTAssertTrue(store.syncConfiguration.deviceSync)
    }

    @MainActor func testRestoreKeepsACorrectionDuringEncodingAndPreservesItOnRetry() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let file = try XCTUnwrap(store.repository?.url)
        let replacement = TrainingData.starter(unit: .kg)
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let set = try XCTUnwrap(item.sets.first)
        let preview = try await store.previewRestore(LocalRepository.encode(replacement))
        let correction = Task { @MainActor in
            XCTAssertEqual(store.pendingSave, .restore)
            let duplicate = await store.importBackup(preview)
            XCTAssertFalse(duplicate)
            XCTAssertTrue(store.perform { try $0.setLoggedWeight(55.625, exerciseID: item.id, setID: set.id) })
        }
        let overwritten = await store.importBackup(preview)
        await correction.value
        XCTAssertFalse(overwritten)
        XCTAssertNil(store.pendingSave)
        XCTAssertNotNil(store.error)
        XCTAssertEqual(store.restoreRevision, 0)
        XCTAssertEqual(try preImportCopies(of: file), [])
        try store.saver?.flush()
        XCTAssertEqual(try store.repository?.load()?.data.activeSession?.exercises[0].sets[0].weight, 55.625)

        // A failed pre-import copy must leave the source library where it was.
        let library = file.deletingLastPathComponent().path
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: library)
        store.error = nil
        let failed = try await restore(replacement, in: store)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: library)
        XCTAssertFalse(failed)
        XCTAssertNotNil(store.error)
        XCTAssertEqual(try store.repository?.load()?.data.activeSession?.exercises[0].sets[0].weight, 55.625)

        let restored = try await restore(replacement, in: store)
        XCTAssertTrue(restored)
        XCTAssertNil(store.error)
        XCTAssertNil(store.pendingSave)
        XCTAssertEqual(store.restoreRevision, 1)
        XCTAssertNil(store.data.activeSession)
        XCTAssertNil(try store.repository?.load()?.data.activeSession)
        let previous = try LocalRepository.decode(XCTUnwrap(preImportCopies(of: file).first))
        XCTAssertEqual(previous.activeSession?.exercises[0].sets[0].weight, 55.625)

        // A second restore keeps its own copy, so the library the first one replaced is still there.
        let second = try await restore(.starter(unit: .lb), in: store)
        XCTAssertTrue(second)
        let copies = try preImportCopies(of: file).map { try LocalRepository.decode($0) }
        XCTAssertEqual(copies.count, 2)
        XCTAssertEqual(copies.first?.activeSession?.exercises[0].sets[0].weight, 55.625)
        XCTAssertEqual(copies.last?.settings.unit, WeightUnit.kg)
    }

    @MainActor func testARestoreKeepsTheHealthCopiesThisDeviceStillHasToDelete() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        // Health failed to delete a copy here; the backup queued another.
        let here = UUID(), inBackup = UUID()
        XCTAssertTrue(store.perform { $0.healthCopiesToDelete = [here] })
        var backup = TrainingData.starter(unit: .kg)
        backup.healthCopiesToDelete = [inBackup]
        let restored = try await restore(backup, in: store)
        XCTAssertTrue(restored)
        XCTAssertEqual(store.data.healthCopiesToDelete, [inBackup, here])
    }

    @MainActor func testRestoreKeepsTheNewestThreeLibrariesItReplaced() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let file = try XCTUnwrap(store.repository?.url)
        for note in ["1", "2", "3", "4", "5"] {
            var backup = TrainingData.starter(unit: .kg)
            backup.routines[0].notes = note
            let restored = try await restore(backup, in: store)
            XCTAssertTrue(restored)
            try await Task.sleep(for: .milliseconds(5))
        }
        // The libraries the last three restores replaced.
        let copies = try preImportCopies(of: file).map { try LocalRepository.decode($0).routines[0].notes }
        XCTAssertEqual(copies, ["2", "3", "4"])
    }

    @MainActor func testLaunchUpdatesWaitForALibraryWaitingForSyncRecovery() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        XCTAssertTrue(store.perform { $0.exercises[0].unit = .lb; $0.settings.muscleRevision = 0; $0.markForSyncRecovery() })
        // Neither update runs on the copy waiting for sync, so its records are not counted as edited.
        XCTAssertFalse(store.exerciseUnitsNeedClearing)
        XCTAssertFalse(store.musclesNeedRefining)
        store.clearExerciseUnits()
        XCTAssertEqual(store.data.exercises[0].unit, .lb)
        // Once sync has reconciled it, both run.
        XCTAssertTrue(store.perform { $0.clearSyncRecovery() })
        XCTAssertTrue(store.exerciseUnitsNeedClearing)
        XCTAssertTrue(store.musclesNeedRefining)
        store.clearExerciseUnits()
        XCTAssertNil(store.data.exercises[0].unit)
    }

    @MainActor func testAFailedSaveIsTriedAgainAndSaysWhenItStillFails() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let file = try XCTUnwrap(store.repository?.url)
        try files.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        store.start(try XCTUnwrap(store.data.routines.first))
        let workout = try XCTUnwrap(store.data.activeSession)
        store.error = nil
        await store.retryFailedSave()
        XCTAssertEqual(store.error?.hasPrefix("Could not save."), true)
        XCTAssertFalse(files.fileExists(atPath: file.path))
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        await store.retryFailedSave()
        XCTAssertEqual(try store.repository?.load()?.data.activeSession?.id, workout.id)
        // A library that could not be encoded has nothing to write again. Its failure is said when it happens, and
        // coming back to the app does not say it again.
        var invalid = store.data
        invalid.bodyWeights.append(BodyWeightEntry(date: Date(), kilograms: -1))
        let failed = expectation(description: "save failed")
        store.saver?.schedule(invalid) { _ in failed.fulfill() }
        await fulfillment(of: [failed], timeout: 5)
        store.error = nil
        await store.retryFailedSave()
        XCTAssertNil(store.error)
    }

    @MainActor func testFinishAndRestoreSayStillSavingWhileAnotherSaveRuns() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        store.start(try XCTUnwrap(store.data.routines.first))
        let preview = try await store.previewRestore(LocalRepository.encode(store.data))
        // The import's edit holds until the test releases it, so the import is still saving whatever the timing.
        let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let running = Task { await store.saveAndPublish(.importCSV) { _ in started.signal(); release.wait(); return true } }
        await withCheckedContinuation { done in DispatchQueue.global().async { started.wait(); done.resume() } }
        XCTAssertEqual(store.pendingSave, .importCSV)
        store.error = nil
        let finished = await store.finish()
        XCTAssertFalse(finished)
        XCTAssertEqual(store.error, "Still saving. Try again in a moment.")
        store.error = nil
        let restored = await store.importBackup(preview)
        XCTAssertFalse(restored)
        XCTAssertEqual(store.error, "Still saving. Try again in a moment.")
        release.signal()
        _ = await running.value
        XCTAssertNil(store.pendingSave)
    }

    @MainActor func testAnUnreadableSyncConfigurationPausesSyncUntilTheFolderIsChosenAgain() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let config = folder.appendingPathComponent(FolderSyncConfiguration.fileName)
        let replica = DeviceSyncState(deviceID: UUID())
        try replica.encoded().write(to: folder.appendingPathComponent("sync-revisions.json"))
        try Data(UUID().uuidString.utf8).write(to: folder.appendingPathComponent("sync-install"))
        let damaged = Data("{\"deviceSync\":".utf8)
        try damaged.write(to: config)
        let paused = "Backup and sync paused: their settings could not be read. Choose the folder and turn them on again."
        // Each launch says so, keeps this install's identity, and leaves the file as it is until the folder is chosen.
        for _ in 0..<2 {
            let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
            defer { store.pendingSync?.cancel() }
            store.loadSyncConfiguration()
            XCTAssertEqual(store.syncConfiguration.deviceID, replica.deviceID)
            XCTAssertEqual(store.syncState?.deviceID, replica.deviceID)
            XCTAssertNil(store.syncConfiguration.bookmark)
            XCTAssertEqual(store.syncPaused, paused)
            XCTAssertEqual(try Data(contentsOf: config), damaged)
        }
        let kept = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(FolderSyncConfiguration.fileName + ".unreadable-") }
        XCTAssertEqual(try kept.map { try Data(contentsOf: $0) }, [damaged])
        // Saving the settings again ends the pause and continues the replica.
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        store.loadSyncConfiguration()
        store.configureSync { $0.name = "Lifting" }
        XCTAssertNil(store.syncPaused)
        XCTAssertEqual(try JSONDecoder().decode(FolderSyncConfiguration.self, from: Data(contentsOf: config)).deviceID, replica.deviceID)
    }

    @MainActor func testAnUnreadableSyncConfigurationOnARestoredDeviceTakesANewIdentity() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        // A device backup leaves out the install marker, so a restored phone has none.
        let stateURL = folder.appendingPathComponent("sync-revisions.json"), config = folder.appendingPathComponent(FolderSyncConfiguration.fileName)
        let replica = DeviceSyncState(deviceID: UUID())
        try replica.encoded().write(to: stateURL)
        try Data("{\"deviceSync\":".utf8).write(to: config)
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        store.loadSyncConfiguration()
        XCTAssertNotEqual(store.syncConfiguration.deviceID, replica.deviceID)
        XCTAssertEqual(store.syncState?.deviceID, store.syncConfiguration.deviceID)
        XCTAssertEqual(try DeviceSyncState.decode(Data(contentsOf: stateURL)).deviceID, store.syncConfiguration.deviceID)
        XCTAssertNotNil(store.syncPaused)
        XCTAssertFalse(files.fileExists(atPath: folder.appendingPathComponent("sync-install").path))
    }

    @MainActor func testARestoredReplicaIsRefusedWhenTheLibraryChangedAfterItWasPicked() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        var replica = DeviceSyncState()
        _ = try replica.synchronize(.starter(unit: .kg), with: [])
        let bytes = try replica.encoded()
        let preview = try await store.previewRestore(bytes)
        // A change synced from another device lands while the confirmation is open; the merge does not have it.
        XCTAssertTrue(store.perform { $0.routines[0].notes = "Synced" })
        let refused = await store.importBackup(preview)
        XCTAssertFalse(refused)
        XCTAssertEqual(store.error, "Restore failed. Your data changed. Choose the backup again.")
        XCTAssertEqual(store.data.routines[0].notes, "Synced")
        // Picked again, the replica is merged onto the library as it is now.
        let again = try await store.previewRestore(bytes)
        let restored = await store.importBackup(again)
        XCTAssertTrue(restored)
    }

    /// Restores `library` as Restore Backup does: read from a backup file, then confirmed.
    @MainActor private func restore(_ library: TrainingData, in store: AppStore) async throws -> Bool {
        let preview = try await store.previewRestore(LocalRepository.encode(library))
        return await store.importBackup(preview)
    }

    /// The libraries restores kept beside `file`, oldest first.
    private func preImportCopies(of file: URL) throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: file.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(file.lastPathComponent + ".before-import-") }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.map { try Data(contentsOf: $0) }
    }

    @MainActor func testCorrectionsDuringFinishReachDiskOnce() async throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let before = store.data.sessions.count
        store.start(try XCTUnwrap(store.data.routines.first))
        let session = try XCTUnwrap(store.data.activeSession)
        let item = try XCTUnwrap(session.exercises.first)
        let set = try XCTUnwrap(item.sets.first)
        XCTAssertTrue(store.perform {
            try $0.setLoggedWeight(50, exerciseID: item.id, setID: set.id)
            try $0.toggleSet(exerciseID: item.id, setID: set.id)
        })
        // This main-actor job runs when Finish yields to encode the library.
        let corrections = Task { @MainActor in
            XCTAssertEqual(store.pendingSave, .finish)
            let duplicate = await store.finish()
            let discard = await store.discard()
            XCTAssertFalse(duplicate)
            XCTAssertFalse(discard)
            XCTAssertTrue(store.perform {
                try $0.setLoggedWeight(55.625, exerciseID: item.id, setID: set.id)
                $0.activeSession?.exercises[0].sets[0].enterReps(11)
            })
        }
        let finished = await store.finish()
        await corrections.value
        XCTAssertTrue(finished)
        XCTAssertNil(store.pendingSave)
        let saved = try XCTUnwrap(store.repository?.load()?.data)
        XCTAssertEqual(saved.sessions.count, before + 1)
        XCTAssertNil(saved.activeSession)
        let workout = try XCTUnwrap(saved.sessions.first { $0.id == session.id })
        let logged = try XCTUnwrap(workout.exercises.flatMap(\.sets).first { $0.id == set.id })
        XCTAssertEqual(logged.weight, 55.625)
        XCTAssertEqual(logged.reps, 11)
    }

    @MainActor func testFailedFinishDiscardAndDeleteKeepTheWorkoutAvailableForRetry() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Library", isDirectory: true)
        let moved = root.appendingPathComponent("Offline", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        let repository = try XCTUnwrap(store.repository)
        func blockWrites() throws {
            try store.saver?.flush()
            try files.moveItem(at: folder, to: moved)
            // A file in place of the directory fails even with elevated privileges.
            try Data([0]).write(to: folder)
        }
        func reconnect() throws {
            XCTAssertNotNil(store.error)
            store.error = nil
            try files.removeItem(at: folder)
            try files.moveItem(at: moved, to: folder)
        }

        let count = store.data.sessions.count
        let day = try XCTUnwrap(store.data.routines.first)
        store.start(day)
        let session = try XCTUnwrap(store.data.activeSession)
        let item = try XCTUnwrap(session.exercises.first)
        let set = try XCTUnwrap(item.sets.first)
        XCTAssertTrue(store.perform {
            try $0.setLoggedWeight(45.625, exerciseID: item.id, setID: set.id)
            try $0.toggleSet(exerciseID: item.id, setID: set.id)
        })
        try blockWrites()
        let failed = await store.finish()
        XCTAssertFalse(failed)
        XCTAssertTrue(store.workoutPresented)
        XCTAssertEqual(store.data.activeSession?.id, session.id)
        XCTAssertEqual(store.data.sessions.count, count)
        try reconnect()
        let saved = await store.finish()
        XCTAssertTrue(saved)
        XCTAssertFalse(store.workoutPresented)
        let stored = try XCTUnwrap(repository.load()?.data)
        XCTAssertNil(stored.activeSession)
        XCTAssertEqual(stored.sessions.count, count + 1)
        let record = try XCTUnwrap(stored.sessions.first { $0.id == session.id })
        XCTAssertEqual(record.exercises.flatMap(\.sets).first { $0.id == set.id }?.weight, 45.625)

        try blockWrites()
        let deleted = await store.deleteSession(session.id)
        XCTAssertFalse(deleted)
        XCTAssertTrue(store.data.sessions.contains { $0.id == session.id })
        try reconnect()
        let retried = await store.deleteSession(session.id)
        XCTAssertTrue(retried)
        XCTAssertEqual(try repository.load()?.data.sessions.count, count)

        store.start(day)
        let running = store.data.activeSession?.id
        try blockWrites()
        let discarded = await store.discard()
        XCTAssertFalse(discarded)
        XCTAssertTrue(store.workoutPresented)
        XCTAssertEqual(store.data.activeSession?.id, running)
        try reconnect()
        let closed = await store.discard()
        XCTAssertTrue(closed)
        XCTAssertNil(try repository.load()?.data.activeSession)
    }

    #if os(macOS)
    @MainActor func testSwitchingBackupFoldersDuringAWorkoutWritesTheFirstCopyImmediately() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let old = root.appendingPathComponent("First", isDirectory: true)
        let new = root.appendingPathComponent("Second", isDirectory: true)
        try files.createDirectory(at: old, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: new, withIntermediateDirectories: true)
        let library = TrainingData.starter(unit: .kg)
        try LocalRepository(url: root.appendingPathComponent("training.json")).save(library)
        let store = AppStore(arguments: ["--demo", "--data-directory", root.path])
        defer { store.pendingSync?.cancel() }
        store.start(library.routines[0])
        let bookmark = try old.bookmarkData(options: SyncFolderIO.bookmarkOptions)
        try store.saveSyncConfiguration(.init(bookmark: bookmark, name: "First", automaticBackup: true))
        await store.syncNow(force: true)
        let relative = "Lifting Sync/Backups/\(store.syncConfiguration.deviceID.uuidString)-latest.json"
        let original = try Data(contentsOf: old.appendingPathComponent(relative))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let set = try XCTUnwrap(item.sets.first)
        let weight = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: set.id, field: .weight))
        XCTAssertTrue(weight.onSave(77.625))
        store.pendingSync?.cancel()
        store.chooseSyncFolder(new)
        for _ in 0..<200 where store.syncMemory.data == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.syncStatus, "Saved")
        let copy = try LocalRepository.decode(Data(contentsOf: new.appendingPathComponent(relative)))
        XCTAssertEqual(copy.activeSession?.id, store.data.activeSession?.id)
        XCTAssertEqual(copy.activeSession?.exercises, store.data.activeSession?.exercises)
        XCTAssertEqual(copy.activeSession?.exercises.first?.sets.first?.weight, 77.625)
        XCTAssertEqual(try Data(contentsOf: old.appendingPathComponent(relative)), original)

        // Simulate another pass still checking the directory. Cancelling Sync Now
        // must release the waiter even before the outstanding check completes.
        let saved = store.lastFolderSync
        store.syncMemory.running = true
        let waiter = Task { await store.syncNow(force: true) }
        await Task.yield()
        waiter.cancel()
        await waiter.value
        store.syncMemory.running = false
        XCTAssertEqual(store.lastFolderSync, saved)
    }

    @MainActor func testFolderSyncWaitsForTheWorkoutAndKeepsBothDevicesCorrections() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let folder = root.appendingPathComponent("Shared", isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: root) }
        let bookmark = try folder.bookmarkData(options: SyncFolderIO.bookmarkOptions)
        let library = TrainingData.starter(unit: .kg)

        func install(_ name: String) throws -> AppStore {
            let path = root.appendingPathComponent(name, isDirectory: true)
            try LocalRepository(url: path.appendingPathComponent("training.json")).save(library)
            let store = AppStore(arguments: ["--demo", "--data-directory", path.path])
            try store.saveSyncConfiguration(.init(bookmark: bookmark, name: "Shared", automaticBackup: true, deviceSync: true))
            return store
        }
        func sync(_ store: AppStore) async throws {
            store.pendingSync?.cancel()
            try store.saver?.flush()
            await store.syncNow(force: true)
            XCTAssertNil(store.error)
            XCTAssertNotNil(store.lastFolderSync, store.syncStatus)
        }
        let first = try install("First"), second = try install("Second")
        defer { first.pendingSync?.cancel(); second.pendingSync?.cancel() }
        var expected = [UUID: Double]()
        for (index, store) in [first, second].enumerated() {
            try await sync(store)
            store.start(library.routines[0])
            let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
            let set = try XCTUnwrap(item.sets.first { $0.plan.kind == .working })
            let weight = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: set.id, field: .weight))
            let reps = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: set.id, field: .reps))
            let load = 60.625 + Double(index)
            XCTAssertTrue(weight.onSave(65))
            XCTAssertTrue(weight.onSave(load))
            XCTAssertTrue(reps.onSave(12))
            XCTAssertTrue(reps.onSave(9))
            XCTAssertNil(reps.confirm?())
            expected[set.id] = load
        }
        let pending = second.data.activeSession
        await first.finish()
        try await sync(first)
        try await sync(second)
        XCTAssertEqual(second.data.activeSession, pending)
        XCTAssertTrue(second.data.sessions.isEmpty)
        await second.finish()
        try await sync(second)
        try await sync(first)
        for store in [first, second] {
            let local = try XCTUnwrap(store.repository?.load()?.data)
            let id = store.syncConfiguration.deviceID.uuidString
            let file = folder.appendingPathComponent("Lifting Sync/Backups/\(id)-latest.json")
            for saved in [local, try LocalRepository.decode(Data(contentsOf: file))] {
                let sets = saved.sessions.flatMap(\.exercises).flatMap(\.sets).filter { $0.completedAt != nil }
                XCTAssertEqual(Set(sets.map(\.id)), Set(expected.keys))
                XCTAssertEqual(sets.count, 2)
                for set in sets {
                    XCTAssertEqual(set.weight, expected[set.id])
                    XCTAssertEqual(set.reps, 9)
                }
            }
        }
    }

    /// A phone syncing through `root`/Shared that synced one workout, then, with device sync off, restored the
    /// backup from before it.
    @MainActor private func phoneRestoredToBeforeItsSyncedWorkout(in root: URL) async throws -> (store: AppStore, workout: UUID) {
        let folder = root.appendingPathComponent("Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = TrainingData.starter(unit: .kg), path = root.appendingPathComponent("Phone", isDirectory: true)
        try LocalRepository(url: path.appendingPathComponent("training.json")).save(library)
        let store = AppStore(arguments: ["--demo", "--data-directory", path.path])
        try store.saveSyncConfiguration(.init(bookmark: folder.bookmarkData(options: SyncFolderIO.bookmarkOptions), name: "Shared", deviceSync: true))
        store.start(library.routines[0])
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.toggle(item.id, try XCTUnwrap(item.sets.first { $0.plan.kind == .working }).id)
        let finished = await store.finish()
        XCTAssertTrue(finished)
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        XCTAssertEqual(store.syncState?.sessionIDs.count, 1)
        XCTAssertEqual(store.syncState?.workoutsMissing(from: store.data), [])
        store.configureSync { $0.deviceSync = false }
        let restored = try await restore(library, in: store)
        XCTAssertTrue(restored)
        return (store, try XCTUnwrap(store.syncState?.sessionIDs.first))
    }

    @MainActor func testARestoreWithDeviceSyncOffCountsTheWorkoutsTurningItOnDeletes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, workout) = try await phoneRestoredToBeforeItsSyncedWorkout(in: root)
        defer { store.pendingSync?.cancel() }
        let counted = await store.previewDeviceSync()
        XCTAssertEqual(counted.lost, 1)
        // With the replica file lost, its count comes from this device's copy in the folder, as the sync takes it up.
        // Cancel leaves the replica as it was.
        store.syncState = nil
        let preview = await store.previewDeviceSync()
        XCTAssertEqual(preview.lost, 1)
        XCTAssertNil(store.syncState)
        // Turn On takes the copy up, so the sync deletes the workout it counted.
        store.turnOnDeviceSync(preview)
        XCTAssertEqual(store.syncState?.sessionIDs, [workout])
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        XCTAssertEqual(store.data.sessions, [])
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [])
    }

    @MainActor func testSyncTurnedOnUncountedKeepsTheWorkoutsInThisDevicesCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, workout) = try await phoneRestoredToBeforeItsSyncedWorkout(in: root)
        defer { store.pendingSync?.cancel() }
        // The replica file is lost and sync is turned on with nothing counted. The workout comes back.
        store.syncState = nil
        store.configureSync { $0.deviceSync = true }
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        XCTAssertEqual(store.data.sessions.map(\.id), [workout])
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [workout])
    }

    @MainActor func testAPassThatReadsOnlyThisDevicesCopyKeepsItsWorkoutsUncounted() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, workout) = try await phoneRestoredToBeforeItsSyncedWorkout(in: root)
        defer { store.pendingSync?.cancel() }
        try blockFolderRead(in: root)
        store.syncState = nil
        store.configureSync { $0.deviceSync = true }
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [workout])
    }

    @MainActor func testCancellingARestoreLeavesTheSyncToKeepTheWorkoutsInThisDevicesCopy() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, workout) = try await phoneRestoredToBeforeItsSyncedWorkout(in: root)
        defer { store.pendingSync?.cancel() }
        // Sync is on and the replica file is lost. The confirmation counts the workout this device's copy holds.
        try loseReplicaWithSyncOn(store)
        let preview = try await store.previewRestore(LocalRepository.encode(store.data))
        XCTAssertEqual(preview.lost, 1)
        // Cancel. A pass that reads only this device's copy waits; the next full pass takes it up and keeps the workout.
        XCTAssertNil(store.syncState)
        let blocker = try blockFolderRead(in: root)
        await store.syncNow(force: true)
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [workout])
        try FileManager.default.removeItem(at: blocker)
        await store.syncNow(force: true)
        XCTAssertEqual(store.data.sessions.map(\.id), [workout])
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [workout])
    }

    @MainActor func testAConfirmedRestoreTakesUpThisDevicesCopyItCountedFrom() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let (store, workout) = try await phoneRestoredToBeforeItsSyncedWorkout(in: root)
        defer { store.pendingSync?.cancel() }
        try loseReplicaWithSyncOn(store)
        let preview = try await store.previewRestore(LocalRepository.encode(store.data))
        XCTAssertEqual(preview.lost, 1)
        let restored = await store.importBackup(preview)
        XCTAssertTrue(restored)
        XCTAssertEqual(store.syncState?.sessionIDs, [workout])
        // The sync deletes the workout the confirmation counted.
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        XCTAssertEqual(store.data.sessions, [])
        XCTAssertEqual(try SyncFolderIO.own(store.syncConfiguration).first?.sessionIDs, [])
    }

    /// Loses `store`'s replica file and turns Sync Between Devices on without starting a pass.
    @MainActor private func loseReplicaWithSyncOn(_ store: AppStore) throws {
        store.syncState = nil
        var on = store.syncConfiguration; on.deviceSync = true
        try store.saveSyncConfiguration(on)
    }

    /// Writes a newer build's replica to `root`/Shared, which stops the folder from being read, so a pass reads only
    /// this device's copy. Returns that file.
    @discardableResult private func blockFolderRead(in root: URL) throws -> URL {
        var newer = DeviceSyncState()
        try newer.capture(.starter(unit: .kg))
        newer.version = 2
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        let file = root.appendingPathComponent("Shared/Lifting Sync/Devices/\(newer.deviceID.uuidString).json")
        try encoder.encode(newer).write(to: file)
        return file
    }

    /// An install with a starter library and Sync Between Devices on, syncing through `root`/Shared.
    @MainActor private func syncingInstall(_ name: String, in root: URL) throws -> AppStore {
        let folder = root.appendingPathComponent("Shared", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = root.appendingPathComponent(name, isDirectory: true)
        try LocalRepository(url: path.appendingPathComponent("training.json")).save(.starter(unit: .kg))
        let store = AppStore(arguments: ["--demo", "--data-directory", path.path])
        try store.saveSyncConfiguration(.init(bookmark: folder.bookmarkData(options: SyncFolderIO.bookmarkOptions), name: "Shared", deviceSync: true))
        return store
    }
    /// A full sync pass of `store`, once its library is saved.
    @MainActor private func sync(_ store: AppStore) async throws {
        store.pendingSync?.cancel()
        try store.saver?.flush()
        await store.syncNow(force: true)
        XCTAssertNotNil(store.lastFolderSync, store.syncStatus)
    }
    /// Finishes a workout of the first saved day with one set checked, and returns its id.
    @MainActor private func finishWorkout(_ store: AppStore) async throws -> UUID {
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.toggle(item.id, try XCTUnwrap(item.sets.first { $0.plan.kind == .working }).id)
        let finished = await store.finish()
        XCTAssertTrue(finished)
        return try XCTUnwrap(store.data.sessions.last?.id)
    }

    @MainActor func testARestoreConfirmedAfterSyncBroughtInAWorkoutIsRefused() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = try syncingInstall("Phone", in: root), ipad = try syncingInstall("iPad", in: root)
        defer { phone.pendingSync?.cancel(); ipad.pendingSync?.cancel() }
        for store in [phone, ipad, phone] { try await sync(store) }
        // The phone picks a current backup; its confirmation counts no workout to delete.
        let backup = try LocalRepository.encode(phone.data)
        let preview = try await phone.previewRestore(backup)
        XCTAssertEqual(preview.lost, 0)
        // While it is open, the iPad finishes a workout and the phone's sync brings it in.
        let workout = try await finishWorkout(ipad)
        try await sync(ipad)
        try await sync(phone)
        XCTAssertEqual(phone.data.sessions.map(\.id), [workout])
        // Confirmed now, the restore would delete that workout from both devices uncounted, so it is refused.
        let restored = await phone.importBackup(preview)
        XCTAssertFalse(restored)
        XCTAssertEqual(phone.error, "Restore failed. Your data changed. Choose the backup again.")
        XCTAssertEqual(phone.data.sessions.map(\.id), [workout])
        // Picked again, the confirmation counts it.
        let again = try await phone.previewRestore(backup)
        XCTAssertEqual(again.lost, 1)
    }

    @MainActor func testAWorkoutRestoredAfterItsDeletionSyncedStays() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = try syncingInstall("Phone", in: root)
        defer { phone.pendingSync?.cancel() }
        // Sync, back up, delete, sync, restore, sync.
        let workout = try await finishWorkout(phone)
        try await sync(phone)
        let backup = phone.data
        let deleted = await phone.deleteSession(workout)
        XCTAssertTrue(deleted)
        try await sync(phone)
        XCTAssertEqual(try SyncFolderIO.own(phone.syncConfiguration).first?.sessionIDs, [])
        let restored = try await restore(backup, in: phone)
        XCTAssertTrue(restored)
        try await sync(phone)
        XCTAssertEqual(phone.data.sessions.map(\.id), [workout])
        XCTAssertEqual(try SyncFolderIO.own(phone.syncConfiguration).first?.sessionIDs, [workout])
    }

    @MainActor func testAPassMovingToANewIdentityNamesItInTheReplicaBeforeTheSettings() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let phone = try syncingInstall("Phone", in: root)
        defer { phone.pendingSync?.cancel() }
        try await sync(phone)
        let shared = phone.syncConfiguration.deviceID, directory = root.appendingPathComponent("Phone", isDirectory: true)
        let stateURL = directory.appendingPathComponent("sync-revisions.json"), configURL = directory.appendingPathComponent(FolderSyncConfiguration.fileName)
        func savedIDs() throws -> (settings: UUID, replica: UUID) {
            (try JSONDecoder().decode(FolderSyncConfiguration.self, from: Data(contentsOf: configURL)).deviceID,
             try DeviceSyncState.decode(Data(contentsOf: stateURL)).deviceID)
        }
        // Another install writes ahead under this device's identity, so the next pass moves this device to a new one.
        var ahead = try XCTUnwrap(SyncFolderIO.own(phone.syncConfiguration).first)
        ahead.clock += 5
        try ahead.encoded().write(to: root.appendingPathComponent("Shared/Lifting Sync/Devices/\(shared.uuidString).json"))
        // While the replica can't be written, the settings keep the identity it names.
        let replica = try Data(contentsOf: stateURL)
        try files.removeItem(at: stateURL)
        try files.createDirectory(at: stateURL.appendingPathComponent("blocked"), withIntermediateDirectories: true)
        phone.pendingSync?.cancel()
        await phone.syncNow(force: true)
        XCTAssertNotEqual(phone.syncState?.deviceID, shared)
        XCTAssertEqual(try JSONDecoder().decode(FolderSyncConfiguration.self, from: Data(contentsOf: configURL)).deviceID, shared)
        try files.removeItem(at: stateURL)
        try replica.write(to: stateURL)
        XCTAssertEqual(try savedIDs().settings, try savedIDs().replica)
        // Once it can, the next pass saves the new identity in both.
        try await sync(phone)
        let moved = try XCTUnwrap(phone.syncState?.deviceID)
        XCTAssertNotEqual(moved, shared)
        XCTAssertEqual(phone.syncConfiguration.deviceID, moved)
        XCTAssertEqual(try savedIDs().settings, moved)
        XCTAssertEqual(try savedIDs().replica, moved)
        XCTAssertNil(phone.syncPaused)
    }

    @MainActor func testALaunchWhoseSettingsMissTheReplicasNewIdentityTakesAnotherInsteadOfPausing() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let stateURL = folder.appendingPathComponent("sync-revisions.json"), configURL = folder.appendingPathComponent(FolderSyncConfiguration.fileName)
        let installed = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { installed.pendingSync?.cancel() }
        try installed.saveSyncConfiguration(.init(name: "Shared", automaticBackup: true, deviceSync: true))
        let previous = installed.syncConfiguration.deviceID
        // A pass moved the replica to a new identity and stopped before saving the settings, on this install.
        let replica = DeviceSyncState(deviceID: UUID())
        try replica.encoded().write(to: stateURL)
        var identities: [UUID] = []
        for _ in 0..<2 {
            let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
            defer { store.pendingSync?.cancel() }
            store.loadSyncConfiguration()
            XCTAssertNil(store.syncPaused)
            XCTAssertTrue(store.syncConfiguration.automaticBackup && store.syncConfiguration.deviceSync)
            let id = store.syncConfiguration.deviceID
            XCTAssertFalse([previous, replica.deviceID].contains(id))
            XCTAssertEqual(store.syncState?.deviceID, id)
            XCTAssertEqual(try JSONDecoder().decode(FolderSyncConfiguration.self, from: Data(contentsOf: configURL)).deviceID, id)
            XCTAssertEqual(try DeviceSyncState.decode(Data(contentsOf: stateURL)).deviceID, id)
            identities.append(id)
        }
        // The next launch finds the two agreeing and keeps that identity.
        XCTAssertEqual(identities[0], identities[1])
    }

    /// A phone and a tablet syncing through `root`/Shared, with a workout the phone finished and both synced.
    @MainActor private func twoSyncedDevices(in root: URL) async throws -> (phone: AppStore, tablet: AppStore, workout: UUID) {
        let phone = try syncingInstall("Phone", in: root), tablet = try syncingInstall("Tablet", in: root)
        let workout = try await finishWorkout(phone)
        for store in [phone, tablet, phone] { try await sync(store) }
        return (phone, tablet, workout)
    }
    @MainActor private func editNotes(of workout: UUID, to notes: String, in store: AppStore) throws {
        let index = try XCTUnwrap(store.data.sessions.firstIndex { $0.id == workout })
        XCTAssertTrue(store.perform { $0.sessions[index].notes = notes })
    }
    /// The phone opened again from what is on disk, with its first pass unable to read the other devices' replicas.
    @MainActor private func relaunchReadingOnlyItsOwnCopy(_ name: String, in root: URL) async throws -> AppStore {
        let blocking = try blockFolderRead(in: root)
        defer { try? FileManager.default.removeItem(at: blocking) }
        let store = AppStore(arguments: ["--demo", "--data-directory", root.appendingPathComponent(name, isDirectory: true).path])
        store.loadSyncConfiguration()
        store.pendingSync?.cancel()
        await store.syncNow(force: true)
        return store
    }

    @MainActor func testAnEditBackAfterARelaunchWinsOverAMergeSavedWithoutItsReplica() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let (phone, tablet, workout) = try await twoSyncedDevices(in: root)
        defer { phone.pendingSync?.cancel(); tablet.pendingSync?.cancel() }
        let before = try XCTUnwrap(phone.data.sessions.first { $0.id == workout }?.notes)
        try editNotes(of: workout, to: "first", in: tablet)
        try await sync(tablet)
        // The phone saves the merged library but not its replica, as when it stops in between.
        let stateURL = try XCTUnwrap(phone.syncStateURL), staging = try XCTUnwrap(phone.syncStagingURL)
        let replica = try Data(contentsOf: stateURL)
        try files.removeItem(at: stateURL)
        try files.createDirectory(at: stateURL.appendingPathComponent("blocked"), withIntermediateDirectories: true)
        phone.pendingSync?.cancel()
        await phone.syncNow(force: true)
        phone.pendingSync?.cancel()
        try files.removeItem(at: stateURL)
        try replica.write(to: stateURL)
        // Opened again, the phone holds the merge, which becomes its replica before anything edits the library.
        let relaunched = AppStore(arguments: ["--demo", "--data-directory", root.appendingPathComponent("Phone", isDirectory: true).path])
        defer { relaunched.pendingSync?.cancel() }
        XCTAssertFalse(files.fileExists(atPath: staging.path))
        relaunched.loadSyncConfiguration()
        // The lifter puts the workout back as it was before the merge, and that edit wins on both.
        try editNotes(of: workout, to: before, in: relaunched)
        try await sync(relaunched)
        try await sync(tablet)
        for store in [relaunched, tablet] {
            XCTAssertEqual(store.data.sessions.first { $0.id == workout }?.notes, before)
        }
    }

    @MainActor func testALibrarySavedWithAMergeAndAnEditTakesInTheMergeAtLaunch() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let (phone, tablet, workout) = try await twoSyncedDevices(in: root)
        defer { phone.pendingSync?.cancel(); tablet.pendingSync?.cancel() }
        let key = "session/\(workout.uuidString)"
        try editNotes(of: workout, to: "first", in: tablet)
        try await sync(tablet)
        let first = try XCTUnwrap(tablet.syncState?.records[key])
        // The phone saves the merged library but not its replica, then an edit is saved with it before it stops.
        let stateURL = try XCTUnwrap(phone.syncStateURL), staging = try XCTUnwrap(phone.syncStagingURL)
        let replica = try Data(contentsOf: stateURL)
        try files.removeItem(at: stateURL)
        try files.createDirectory(at: stateURL.appendingPathComponent("blocked"), withIntermediateDirectories: true)
        phone.pendingSync?.cancel()
        await phone.syncNow(force: true)
        XCTAssertTrue(phone.perform { $0.exercises[0].name = "Renamed" })
        phone.pendingSync?.cancel()
        try phone.saver?.flush()
        try files.removeItem(at: stateURL)
        try replica.write(to: stateURL)
        // Opened again, the replica holds the tablet's revision of the merged workout before any pass.
        let relaunched = AppStore(arguments: ["--demo", "--data-directory", root.appendingPathComponent("Phone", isDirectory: true).path])
        defer { relaunched.pendingSync?.cancel() }
        XCTAssertFalse(files.fileExists(atPath: staging.path))
        relaunched.loadSyncConfiguration()
        XCTAssertEqual(relaunched.syncState?.records[key], first)
    }

    @MainActor func testARestoreEndsASyncPassUnderWay() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = try syncingInstall("Phone", in: root)
        defer { phone.pendingSync?.cancel() }
        try await sync(phone)
        let generation = phone.syncGeneration
        let restored = try await restore(.starter(unit: .kg), in: phone)
        XCTAssertTrue(restored)
        // A pass that read the library before the restore applies nothing once it returns.
        XCTAssertGreaterThan(phone.syncGeneration, generation)
    }

    @MainActor func testAMergeSavedBeforeItsReplicaKeepsTheOtherDevicesRevisionAfterARelaunch() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let (phone, tablet, workout) = try await twoSyncedDevices(in: root)
        defer { phone.pendingSync?.cancel(); tablet.pendingSync?.cancel() }
        let key = "session/\(workout.uuidString)"
        try editNotes(of: workout, to: "first", in: tablet)
        try await sync(tablet)
        let first = try XCTUnwrap(tablet.syncState?.records[key])
        // The phone saves the merged library but not its replica, as when it stops in between.
        let stateURL = try XCTUnwrap(phone.syncStateURL), staging = try XCTUnwrap(phone.syncStagingURL)
        let replica = try Data(contentsOf: stateURL)
        try files.removeItem(at: stateURL)
        try files.createDirectory(at: stateURL.appendingPathComponent("blocked"), withIntermediateDirectories: true)
        phone.pendingSync?.cancel()
        await phone.syncNow(force: true)
        phone.pendingSync?.cancel()
        XCTAssertEqual(try phone.repository?.load()?.data.sessions.first { $0.id == workout }?.notes, "first")
        XCTAssertTrue(files.fileExists(atPath: staging.path))
        try files.removeItem(at: stateURL)
        try replica.write(to: stateURL)
        // The tablet edits again. The phone's first pass after the relaunch is one that can't read the folder.
        try editNotes(of: workout, to: "second", in: tablet)
        try await sync(tablet)
        let relaunched = try await relaunchReadingOnlyItsOwnCopy("Phone", in: root)
        defer { relaunched.pendingSync?.cancel() }
        XCTAssertEqual(relaunched.syncState?.records[key], first)
        XCTAssertEqual(try SyncFolderIO.own(relaunched.syncConfiguration).first?.records[key], first)
        XCTAssertFalse(files.fileExists(atPath: staging.path))
        // The tablet's second edit wins on both.
        try await sync(relaunched)
        try await sync(tablet)
        for store in [relaunched, tablet] {
            XCTAssertEqual(store.data.sessions.first { $0.id == workout }?.notes, "second")
        }
    }

    @MainActor func testARestoreKeepsOnlyTheClockOfAStagedMerge() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let phone = try syncingInstall("Phone", in: root)
        defer { phone.pendingSync?.cancel() }
        try await sync(phone)
        // The restored library's records are edits, not the values a stopped merge staged.
        let staging = try XCTUnwrap(phone.syncStagingURL)
        var staged = try XCTUnwrap(phone.syncState)
        staged.clock += 50
        try staged.encoded().write(to: staging)
        let restored = try await restore(.starter(unit: .kg), in: phone)
        XCTAssertTrue(restored)
        // The merge's clock stays on disk with none of its records, so the restore's edits come after the revisions
        // it took in even if the app ends before a pass writes the replica.
        let kept = try DeviceSyncState.decode(Data(contentsOf: staging))
        XCTAssertEqual(kept.clock, staged.clock)
        XCTAssertTrue(kept.records.isEmpty)
    }

    @MainActor func testAMergeStoppedBeforeTheLibraryWasSavedLeavesNothingAfterARelaunch() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? files.removeItem(at: root) }
        let (phone, tablet, workout) = try await twoSyncedDevices(in: root)
        defer { phone.pendingSync?.cancel(); tablet.pendingSync?.cancel() }
        let key = "session/\(workout.uuidString)"
        try editNotes(of: workout, to: "first", in: tablet)
        try await sync(tablet)
        // The phone stages its merge of that edit and stops before the library is saved.
        let held = try XCTUnwrap(phone.syncState?.records[key])
        var staged = try XCTUnwrap(phone.syncState)
        _ = try staged.synchronize(phone.data, with: try XCTUnwrap(SyncFolderIO.read(phone.syncConfiguration, unless: nil)).replicas)
        let staging = try XCTUnwrap(phone.syncStagingURL)
        try staged.encoded().write(to: staging)
        phone.pendingSync?.cancel()
        // After the relaunch the phone publishes the workout as it held it, and the staged replica is gone.
        let relaunched = try await relaunchReadingOnlyItsOwnCopy("Phone", in: root)
        defer { relaunched.pendingSync?.cancel() }
        XCTAssertEqual(relaunched.syncState?.records[key], held)
        XCTAssertEqual(try SyncFolderIO.own(relaunched.syncConfiguration).first?.records[key], held)
        XCTAssertFalse(files.fileExists(atPath: staging.path))
        // The tablet keeps its edit, and the phone takes it.
        try await sync(tablet)
        try await sync(relaunched)
        for store in [relaunched, tablet] {
            XCTAssertEqual(store.data.sessions.first { $0.id == workout }?.notes, "first")
        }
    }

    func testOtherFilesInTheDevicesFolderDoNotCountTowardItsLimit() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let devices = folder.appendingPathComponent("Lifting Sync/Devices", isDirectory: true)
        try files.createDirectory(at: devices, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        for index in 0...100 { try Data().write(to: devices.appendingPathComponent("note-\(index).txt")) }
        let configuration = FolderSyncConfiguration(bookmark: try folder.bookmarkData(options: SyncFolderIO.bookmarkOptions), name: "Shared", deviceSync: true)
        XCTAssertEqual(try SyncFolderIO.read(configuration, unless: nil)?.replicas.count, 0)
    }

    func testThisDevicesCopyIsReplacedWhenMissingOrDamagedButNotWhenItCannotBeReadOrIsNewer() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let devices = folder.appendingPathComponent("Lifting Sync/Devices", isDirectory: true)
        try files.createDirectory(at: devices, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let configuration = FolderSyncConfiguration(bookmark: try folder.bookmarkData(options: SyncFolderIO.bookmarkOptions), name: "Shared", deviceSync: true)
        let copy = devices.appendingPathComponent("\(configuration.deviceID.uuidString).json")
        XCTAssertEqual(try SyncFolderIO.own(configuration).count, 0)
        try Data("damaged".utf8).write(to: copy)
        XCTAssertEqual(try SyncFolderIO.own(configuration).count, 0)
        // A copy a newer build wrote is kept for it.
        var newer = DeviceSyncState(deviceID: configuration.deviceID)
        newer.version = 2
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        try encoder.encode(newer).write(to: copy)
        XCTAssertThrowsError(try SyncFolderIO.own(configuration))
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: copy.path)
        defer { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: copy.path) }
        XCTAssertThrowsError(try SyncFolderIO.own(configuration))
    }
    #endif

    @MainActor func testRecordsJudgeEachTypeApartAndProgressMeasuresTheCurrentType() async throws {
        let store = AppStore(arguments: ["--demo"])
        var lift = Exercise(name: "Dip", mode: .strength)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(reps: 8, repCeiling: nil)])
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: plan.id)]
        var data = TrainingData()
        data.exercises = [lift]
        data.variants = [plan]
        data.routines = [day]
        for (index, weight) in [100.0, 110, 5, 10].enumerated() {
            let start = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
            if index == 2 {
                lift.mode = .bodyweight
                data.updateExercise(lift)
            }
            try data.start(routineID: day.id, now: start)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            try data.setLoggedWeight(weight, exerciseID: item.id, setID: item.sets[0].id)
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(5))
            store.data = data
            let record: RecordKind? = index.isMultiple(of: 2) ? nil : .weight
            let logged = try XCTUnwrap(data.activeSession?.exercises.first?.sets.first)
            XCTAssertEqual(store.recordKind(logged), record)
            try data.finish(now: start.addingTimeInterval(20))
            XCTAssertEqual(data.records(in: try XCTUnwrap(data.sessions.last)).first?.kind, record)
        }
        for mode in [ExerciseMode.bodyweight, .strength, .cardio] {
            lift.mode = mode
            data.updateExercise(lift)
            let history = ProgressHistory.current(data)
            let records = history.liftRecords(lift.id).filter { $0.kind == .weight }
            XCTAssertEqual(records.map(\.value), [110, 10])
            XCTAssertEqual(records.map(\.previous), [100, 5])
            XCTAssertEqual(data.sessions.flatMap { data.records(in: $0) }.map(\.value), [110, 10])
            // The lift list and Last trained keep the workouts logged before the type changed.
            XCTAssertEqual(history.lifts.map(\.id), mode == .cardio ? [] : [lift.id])
            XCTAssertEqual(history.liftSessions(lift.id).count, 4)
            XCTAssertEqual(history.latestSession(lift.id)?.id, data.sessions.last?.id)
            // Its measures, chart and bests read only the sets logged as the type it is now.
            let weights: [Double] = mode == .strength ? [100, 110] : mode == .bodyweight ? [5, 10] : []
            XCTAssertEqual(data.points(exerciseID: lift.id, metric: .weight).map(\.value), weights)
            let measured: ArraySlice<Session> = mode == .strength ? data.sessions.prefix(2) : mode == .bodyweight ? data.sessions.suffix(2) : []
            XCTAssertEqual(history.series(lift.id, metric: .weight).points.map(\.id), measured.map(\.id))
            XCTAssertEqual(history.measures(for: lift).contains(.weight), mode != .cardio)
            XCTAssertEqual(history.liftBests(lift.id).weight?.value, weights.last)
        }
    }

    @MainActor func testALiftScreenOffersEveryPlanInEveryMeasure() throws {
        var data = TrainingData()
        try data.saveBodyWeight(BodyWeightEntry(date: Date(timeIntervalSince1970: 1_600_000_000), kilograms: 80))
        for mode in [ExerciseMode.bodyweight, .strength] {
            let lift = Exercise(name: mode.title, mode: mode)
            let plans = ["Day A", "Day B"].map { Variant(exerciseID: lift.id, label: $0) }
            data.exercises.append(lift)
            data.variants += plans
            for (index, plan) in plans.enumerated() {
                let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
                var item = SessionExercise(variant: plan, exercise: lift)
                var set = LoggedSet(plan: SetPlan(), variant: plan)
                set.weight = mode == .strength ? 100 : nil; set.reps = 8; set.completedAt = date
                item.sets = [set]
                data.sessions.append(Session(name: plan.label, startedAt: date, endedAt: date.addingTimeInterval(600), exercises: [item]))
            }
        }
        let history = ProgressHistory.current(data)
        for lift in history.lifts {
            let plans = history.pickerPlans(exerciseID: lift.id)
            XCTAssertEqual(plans.map(\.label), ["Day A", "Day B"])
            for measure in history.measures(for: lift) {
                for plan in plans { XCTAssertEqual(history.series(lift.id, variantID: plan.id, metric: measure).points.count, 1) }
            }
        }
        XCTAssertEqual(Set(history.lifts.flatMap(history.measures(for:))), [.estimatedMax, .weight, .volume, .topReps, .bodyWeightRatio])
    }

    @MainActor func testAPickedPlanChartsAllPlansWhileItHasNoWorkoutsAndComesBackWithThem() {
        var data = TrainingData()
        let lift = Exercise(name: "Squat", mode: .strength)
        let plans = ["Day A", "Day B", "Day C"].map { Variant(exerciseID: lift.id, label: $0) }
        data.exercises = [lift]
        data.variants = plans
        for (index, plan) in plans.enumerated() {
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
            data.sessions.append(loggedSession(lift, plan, weight: 100, on: date))
        }
        let (dayA, dayB) = (plans[0].id, plans[1].id)
        XCTAssertEqual(ProgressHistory.current(data).shownPlan(dayA, exerciseID: lift.id), dayA)
        // Deleting Day A's last workout takes it out of the picker, so the screen charts all plans.
        let workout = data.sessions[0]
        data.deleteSession(workout.id)
        let history = ProgressHistory.current(data)
        XCTAssertEqual(history.pickerPlans(exerciseID: lift.id).map(\.label), ["Day B", "Day C"])
        XCTAssertNil(history.shownPlan(dayA, exerciseID: lift.id))
        XCTAssertEqual(history.shownPlan(dayB, exerciseID: lift.id), dayB)
        XCTAssertNil(history.shownPlan(nil, exerciseID: lift.id))
        // The pick is remembered, so Day A is charted again once it has a workout.
        data.sessions.insert(workout, at: 0)
        XCTAssertEqual(ProgressHistory.current(data).shownPlan(dayA, exerciseID: lift.id), dayA)
    }

    @MainActor func testALiftsPlanPickerLeavesOutPlansLoggedOnlyAsAnEarlierType() {
        var data = TrainingData()
        var lift = Exercise(name: "Dip", mode: .strength)
        let plans = ["Day A", "Day B", "Day C"].map { Variant(exerciseID: lift.id, label: $0) }
        data.exercises = [lift]
        data.variants = plans
        for (index, plan) in plans.enumerated() {
            data.sessions.append(loggedSession(lift, plan, weight: 100, on: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)))
        }
        let dayA = plans[0].id
        XCTAssertEqual(ProgressHistory.current(data).shownPlan(dayA, exerciseID: lift.id), dayA)
        // As a bodyweight lift, only Day B and Day C are logged again. Day A's workouts are all strength sets, which
        // its measures leave out, so the picker drops it and a pick of it charts all plans.
        lift.mode = .bodyweight
        data.updateExercise(lift)
        for (index, plan) in plans.dropFirst().enumerated() {
            data.sessions.append(loggedSession(lift, plan, weight: 10, on: Date(timeIntervalSince1970: 1_800_000_000 + Double(index) * 86400)))
        }
        let history = ProgressHistory.current(data)
        XCTAssertEqual(history.pickerPlans(exerciseID: lift.id).map(\.label), ["Day B", "Day C"])
        XCTAssertNil(history.shownPlan(dayA, exerciseID: lift.id))
        XCTAssertEqual(history.shownPlan(plans[1].id, exerciseID: lift.id), plans[1].id)
        // Back as a strength lift, Day A is offered again.
        lift.mode = .strength
        data.updateExercise(lift)
        XCTAssertEqual(ProgressHistory.current(data).pickerPlans(exerciseID: lift.id).map(\.label), ["Day A", "Day B", "Day C"])
    }

    @MainActor func testAnExercisesOnlyPlanUnderAProgramFilterIsNoPlanFilter() {
        var data = TrainingData()
        let lift = Exercise(name: "Squat", mode: .strength)
        let heavy = Variant(exerciseID: lift.id, label: "Heavy"), light = Variant(exerciseID: lift.id, label: "Light")
        let (strength, volume) = (TrainingProgram(name: "Strength"), TrainingProgram(name: "Volume"))
        data.exercises = [lift]
        data.variants = [heavy, light]
        data.programs = [strength, volume]
        for (index, (plan, program, weight)) in [(heavy, strength, 140.0), (light, volume, 100.0)].enumerated() {
            var session = loggedSession(lift, plan, weight: weight, on: Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400))
            session.programID = program.id
            data.sessions.append(session)
        }
        XCTAssertEqual(ProgressHistory.current(data).shownPlan(light.id, exerciseID: lift.id), light.id)
        // Under Volume the lift has one plan and so no picker: Light, opened from a Volume workout in History, charts
        // the whole lift, so its best ever and rep records keep Heavy's 140 as Records do.
        let scoped = ProgressHistory.current(data, programID: volume.id)
        XCTAssertEqual(scoped.pickerPlans(exerciseID: lift.id).count, 0)
        XCTAssertNil(scoped.shownPlan(light.id, exerciseID: lift.id))
    }

    @MainActor func testTheExercisesListShowsALiftsLatestSetAsItWasLogged() {
        var data = TrainingData()
        var lift = Exercise(name: "Dip", mode: .strength)
        let plan = Variant(exerciseID: lift.id, label: "Day")
        data.exercises = [lift]
        data.variants = [plan]
        data.sessions = [loggedSession(lift, plan, weight: 110, on: Date(timeIntervalSince1970: 1_700_000_000))]
        // Logged as a strength lift, the 110 is the weight moved, not weight added to the body.
        lift.mode = .bodyweight
        data.updateExercise(lift)
        let text = ProgressView.latestSet(lift, history: ProgressHistory.current(data), unit: .kg)
        XCTAssertTrue(text.hasPrefix("110 × 5 · "), text)
    }

    /// A finished workout of one plan of a lift: one set of 5 at the weight.
    private func loggedSession(_ lift: Exercise, _ plan: Variant, weight: Double, on date: Date) -> Session {
        var item = SessionExercise(variant: plan, exercise: lift)
        var set = LoggedSet(plan: SetPlan(), variant: plan)
        set.weight = weight; set.reps = 5; set.completedAt = date
        item.sets = [set]
        return Session(name: plan.label, startedAt: date, endedAt: date.addingTimeInterval(600), exercises: [item])
    }

    @MainActor func testPlansOfOneNameAreNumberedAndEachChartsItsOwnWorkouts() {
        var data = TrainingData()
        data.settings.unit = .kg
        let lift = Exercise(name: "Squat", mode: .strength)
        data.exercises = [lift]
        for (index, label) in ["Day", "Other", "Day"].enumerated() {
            let plan = Variant(exerciseID: lift.id, label: label)
            data.variants.append(plan)
            let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
            var item = SessionExercise(variant: plan, exercise: lift)
            var set = LoggedSet(plan: SetPlan(), variant: plan)
            set.weight = 100 + Double(index) * 10; set.reps = 5; set.completedAt = date
            item.sets = [set]
            data.sessions.append(Session(name: label, startedAt: date, endedAt: date.addingTimeInterval(600), exercises: [item]))
        }
        let history = ProgressHistory.current(data)
        let plans = history.pickerPlans(exerciseID: lift.id)
        XCTAssertEqual(plans.map(\.label), ["Day (1)", "Day (2)", "Other"])
        // Tracks carry the picker's names, and a plan charted alone keeps its color.
        XCTAssertEqual(history.tracks(exerciseID: lift.id, metric: .weight).map(\.label), plans.map(\.label))
        XCTAssertEqual(history.tracks(exerciseID: lift.id, variantID: plans[1].id, metric: .weight).map(\.colorIndex), [1])
        for plan in plans {
            XCTAssertEqual(history.trackLabel(plan.id, fallback: ""), plan.label)
            XCTAssertEqual(history.series(lift.id, variantID: plan.id, metric: .weight).points.map(\.value),
                           data.points(exerciseID: lift.id, variantID: plan.id, metric: .weight).map(\.value))
        }
        XCTAssertEqual(history.trackLabel(UUID(), fallback: "Gone"), "Gone")
    }

    @MainActor func testARunningRecordFollowsTheTypeTheWorkoutNowJudgesTheLiftAs() async throws {
        let store = AppStore(arguments: ["--demo"])
        var lift = Exercise(name: "Dip", mode: .strength)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(reps: 8, repCeiling: nil)])
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: plan.id)]
        var data = TrainingData()
        data.exercises = [lift]
        data.variants = [plan]
        data.routines = [day]
        // Saved: Strength at 100 and 110, then Bodyweight with 5 added.
        for (index, weight) in [100.0, 110, 5].enumerated() {
            let start = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 86400)
            if index == 2 {
                lift.mode = .bodyweight
                data.updateExercise(lift)
            }
            try data.start(routineID: day.id, now: start)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            try data.setLoggedWeight(weight, exerciseID: item.id, setID: item.sets[0].id)
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(5))
            try data.finish(now: start.addingTimeInterval(20))
        }
        // Today starts as Strength: 120 beats 110.
        lift.mode = .strength
        data.updateExercise(lift)
        let start = Date(timeIntervalSince1970: 1_700_000_000 + 3 * 86400)
        try data.start(routineID: day.id, now: start)
        let strength = try XCTUnwrap(data.activeSession?.exercises.first)
        try data.setLoggedWeight(120, exerciseID: strength.id, setID: strength.sets[0].id)
        try data.toggleSet(exerciseID: strength.id, setID: strength.sets[0].id, now: start.addingTimeInterval(5))
        store.data = data
        XCTAssertEqual(store.recordKind(try XCTUnwrap(data.activeSession?.exercises.first?.sets.first)), .weight)
        // The lift becomes Bodyweight, is added again and the Strength entry is taken out: 7 added beats 5.
        lift.mode = .bodyweight
        data.updateExercise(lift)
        try data.addExerciseToSession(lift.id)
        let bodyweight = try XCTUnwrap(data.activeSession?.exercises.last)
        XCTAssertEqual(bodyweight.mode, .bodyweight)
        try data.setLoggedWeight(7, exerciseID: bodyweight.id, setID: bodyweight.sets[0].id)
        try data.toggleSet(exerciseID: bodyweight.id, setID: bodyweight.sets[0].id, now: start.addingTimeInterval(60))
        data.removeSessionExercise(strength.id)
        store.data = data
        XCTAssertEqual(store.recordKind(try XCTUnwrap(data.activeSession?.exercises.first?.sets.first)), .weight)
    }

    func testAWorkoutsDistanceLeavesOutASetTypeWhoseVolumeDoesNotCount() throws {
        var data = TrainingData()
        var type = CustomSetType(name: "Cool-down", badge: "C")
        type.count(SetTypeCounting(sets: .whole, volume: false, records: false))
        try data.saveSetType(type)
        let row = Exercise(name: "Row", mode: .cardio)
        let variant = Variant(exerciseID: row.id, label: "Day", sets: [SetPlan(load: .none, reps: nil, repCeiling: nil, meters: 1000)])
        var item = SessionExercise(variant: variant, exercise: row)
        let first = LoggedSet(plan: variant.sets[0], variant: variant)
        var counted = first, cooled = first
        counted.meters = 2000; counted.completedAt = Date()
        cooled.id = UUID(); cooled.plan.id = UUID(); cooled.plan.customTypeID = type.id; cooled.meters = 500; cooled.completedAt = Date()
        item.sets = [counted, cooled]
        let session = Session(name: "Row", endedAt: Date(), exercises: [item])
        var alone = session; alone.exercises[0].sets = [counted]
        XCTAssertEqual(WorkTotal(session, settings: data.settings, counting: data.counting).value, WorkTotal(alone, settings: data.settings, counting: data.counting).value)
    }

    @MainActor func testChangingASetTypesChoicesRefreshesTheRecordStar() throws {
        let store = AppStore(arguments: ["--showcase"])
        let lift = Exercise(name: "Bench", mode: .strength)
        let variant = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, sets: [SetPlan(load: .working, reps: 5, repCeiling: nil), SetPlan(load: .working, reps: 5, repCeiling: nil)])
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: variant.id)]
        var data = TrainingData()
        data.exercises = [lift]; data.variants = [variant]; data.routines = [day]
        var type = CustomSetType(name: "Paused", badge: "P")
        try data.saveSetType(type)
        let now = Date()
        // A week ago, 100 × 5 and then 130 × 5 of the type; today, 120 × 5.
        for (start, weights) in [(now.addingTimeInterval(-7 * 86400), [100.0, 130]), (now.addingTimeInterval(-600), [120])] {
            try data.start(routineID: day.id, now: start)
            if weights.count == 2 { data.activeSession!.exercises[0].sets[1].plan.customTypeID = type.id }
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            for (index, weight) in weights.enumerated() {
                try data.setLoggedWeight(weight, exerciseID: item.id, setID: item.sets[index].id)
                try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id, now: start.addingTimeInterval(Double(60 * (index + 1))))
            }
            if weights.count == 2 { try data.finish(now: start.addingTimeInterval(300)) }
        }
        store.data = data
        let set = try XCTUnwrap(data.activeSession?.exercises.first?.sets.first)
        XCTAssertEqual(set.weight, 120)
        XCTAssertNil(store.recordKind(set))
        // The type's 130 no longer counts toward records, so today's 120 is the heaviest.
        type.count(SetTypeCounting(sets: .whole, volume: true, records: false))
        XCTAssertTrue(store.perform { try $0.saveSetType(type) })
        XCTAssertEqual(store.recordKind(set), .weight)
    }

    @MainActor func testAWeighInWhileLiftingRefreshesTheRecordStar() async throws {
        let store = AppStore(arguments: ["--showcase"])
        let lift = Exercise(name: "Pull-up", mode: .bodyweight)
        let variant = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(load: .none, reps: 8, repCeiling: nil)])
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: variant.id)]
        var data = TrainingData()
        data.exercises = [lift]
        data.variants = [variant]
        data.routines = [day]
        let now = Date()
        try data.saveBodyWeight(BodyWeightEntry(date: now.addingTimeInterval(-7 * 86400), kilograms: 70))
        for start in [now.addingTimeInterval(-86400), now.addingTimeInterval(-600)] {
            try data.start(routineID: day.id, now: start)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
            if data.sessions.isEmpty { try data.finish(now: start.addingTimeInterval(300)) }
        }
        store.data = data
        let set = try XCTUnwrap(data.activeSession?.exercises.first?.sets.first)
        XCTAssertNil(store.recordKind(set))
        // Only today's load changes. The history, rep count and active workout stay identical.
        let entry = BodyWeightEntry(date: now.addingTimeInterval(-3600), kilograms: 80)
        XCTAssertTrue(store.perform { try $0.saveBodyWeight(entry) })
        XCTAssertEqual(store.recordKind(set), .estimatedMax)
        let live = WorkTotal(running: try XCTUnwrap(store.data.activeSession), data: store.data, at: now)
        var saved = store.data
        try saved.finish(now: now)
        let history = WorkTotal(try XCTUnwrap(saved.sessions.last), settings: saved.settings, counting: saved.counting)
        XCTAssertEqual(live.value, history.value)
        XCTAssertEqual(live.caption, history.caption)
        XCTAssertEqual(saved.sessions.last?.volume(), 640)
        XCTAssertTrue(store.perform { $0.removeBodyWeight(entry.id) })
        XCTAssertNil(store.recordKind(set))
    }

    @MainActor func testEditingAPlanKeepsSeparatelyChosenAssistanceEvenWhenTheLoadsMatch() async throws {
        let store = AppStore(arguments: ["--demo"])
        let lift = Exercise(name: "Dip", mode: .bodyweight)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [
            SetPlan(load: .fixed, fixedWeight: -10), SetPlan(load: .none), SetPlan(load: .none)
        ])
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: plan.id)]
        var data = TrainingData()
        data.exercises = [lift]
        data.variants = [plan]
        data.routines = [day]
        store.data = data
        var edited = plan
        // Set Details chooses the same assistance as the preceding set.
        edited.sets[1].load = .fixed
        edited.sets[1].fixedWeight = -10
        XCTAssertTrue(store.saveVariant(edited))
        var restEdit = try XCTUnwrap(store.data.variant(plan.id))
        restEdit.restSeconds = 30
        XCTAssertTrue(store.saveVariant(restEdit))
        store.start(day)
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let first = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: item.sets[0].id, field: .weight))
        XCTAssertTrue(first.onSave(-5))
        XCTAssertEqual(store.data.activeSession?.exercises[0].sets[1].weight, -10)
        let second = try XCTUnwrap(first.next?())
        XCTAssertTrue(second.onSave(5))
        let sets = try XCTUnwrap(store.data.activeSession?.exercises.first?.sets)
        XCTAssertEqual(sets[1].weight, sets[2].weight)
        XCTAssertGreaterThan(try XCTUnwrap(sets[2].weight), 0)
    }

    @MainActor func testAnOpenKeypadCannotEraseTheLoadAfterALockScreenCheck() async throws {
        let store = AppStore(arguments: ["--showcase"])
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let set = try XCTUnwrap(item.sets.first)
        func editor() throws -> NumericEdit {
            try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: set.id, field: .weight))
        }
        let openedBeforeCheck = try editor()
        XCTAssertFalse(openedBeforeCheck.requiresValue)
        XCTAssertTrue(openedBeforeCheck.onSave(155))
        store.toggle(item.id, set.id)
        XCTAssertTrue(try editor().requiresValue)
        // A check from a second surface arrived during Clear.
        XCTAssertFalse(openedBeforeCheck.onSave(nil))
        XCTAssertEqual(try editor().value, 155)
        XCTAssertEqual(store.data.activeSession?.completedSets, 1)
        store.error = nil
        XCTAssertTrue(try editor().onSave(155.625))
        XCTAssertEqual(try editor().value, 155.625)
        store.toggle(item.id, set.id)
        XCTAssertTrue(try editor().onSave(nil))
        XCTAssertNil(try editor().value)
    }

    @MainActor func testAnOldLockScreenWeightLinkCannotReplaceTheCurrentEditor() async throws {
        let store = AppStore(arguments: ["--showcase"])
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let id = try XCTUnwrap(item.sets.first?.id)
        let url = try XCTUnwrap(URL(string: "setform://workout/weight?exercise=\(item.id)&set=\(id)"))
        let editor = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: id, field: .weight))
        XCTAssertTrue(editor.onSave(nil))
        store.workoutPresented = false
        store.open(url)
        XCTAssertTrue(store.workoutPresented)
        XCTAssertEqual(store.weightRequest, SetAddress(exerciseID: item.id, setID: id))

        // Another edit can land while the workout is still being presented.
        XCTAssertTrue(editor.onSave(155.625))
        XCTAssertNil(store.weightRequest)
        store.open(url)
        XCTAssertNil(store.weightRequest)
        XCTAssertTrue(editor.onSave(nil))
        store.skipSet(item.id, id)
        store.open(url)
        XCTAssertNil(store.weightRequest)
        XCTAssertTrue(store.data.activeSession?.exercises.first?.sets.first?.isSkipped == true)
    }

    @MainActor func testRepeatedConfirmationAfterEnteringAWeightLogsOnlyOneSet() async throws {
        for unit in [WeightUnit.kg, .lb] {
            let store = AppStore(arguments: ["--showcase"])
            var data = TrainingData.starter(unit: unit)
            data.settings.completesSetOnReps = true
            try data.start(routineID: data.routines[0].id)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            let setID = item.sets[0].id
            try data.setLoggedWeight(nil, exerciseID: item.id, setID: setID)
            store.data = data
            let reps = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: setID, field: .reps))
            XCTAssertTrue(reps.onSave(11))
            let weight = try XCTUnwrap(reps.confirm?())
            XCTAssertTrue(weight.requiresValue)
            XCTAssertNil(weight.confirm?())
            XCTAssertEqual(store.data.activeSession?.completedSets, 0)
            var entry = KeypadValue(weight)
            for digit in ["5", "5", ",", "6", "2", "5"] { entry.press(.digit(digit)) }
            XCTAssertTrue(entry.isValid)
            XCTAssertEqual(entry.value, 55.625)
            XCTAssertTrue(weight.onSave(entry.value))
            for _ in 0..<2 {
                XCTAssertNil(weight.confirm?())
                XCTAssertNil(reps.confirm?())
            }
            let updated = try XCTUnwrap(store.data.activeSession)
            XCTAssertEqual(updated.completedSets, 1)
            let logged = try XCTUnwrap(updated.exercises.first?.sets.first)
            XCTAssertEqual(logged.reps, 11)
            XCTAssertEqual(logged.weight, unit.kilograms(55.625))
            XCTAssertNil(store.error)
        }
    }

    @MainActor func testAWeightPromptOnRepsKeepsNextSetInTheSuperset() async throws {
        let store = AppStore(arguments: ["--showcase"])
        var data = TrainingData()
        let press = Exercise(name: "Press")
        let row = Exercise(name: "Row")
        data.exercises = [press, row]
        data.variants = [
            Variant(exerciseID: press.id, label: "Press", sets: [SetPlan()]),
            Variant(exerciseID: row.id, label: "Row", workingWeight: 40, sets: [SetPlan()])
        ]
        var day = Routine(name: "Day")
        day.slots = data.variants.map { RoutineSlot(variantID: $0.id) }
        data.routines = [day]
        data.settings.completesSetOnReps = true
        try data.start(routineID: day.id)
        let items = try XCTUnwrap(data.activeSession?.exercises)
        try data.linkSessionExercises(Set(items.map(\.id)), rest: 60, transition: 10)
        store.data = data
        let reps = try XCTUnwrap(store.liveEdit(exerciseID: items[0].id, setID: items[0].sets[0].id, field: .reps))
        XCTAssertTrue(reps.onSave(6))
        let prompt = try XCTUnwrap(reps.confirm?())
        XCTAssertTrue(prompt.onSave(25))
        XCTAssertNil(prompt.confirm?())
        XCTAssertEqual(store.data.activeSession?.completedSets, 1)
        let partner = try XCTUnwrap(prompt.next?())
        XCTAssertEqual(partner.title, "Reps")
        XCTAssertTrue(partner.onSave(11))
        XCTAssertNil(partner.confirm?())
        let session = try XCTUnwrap(store.data.activeSession)
        XCTAssertEqual(session.completedSets, 2)
        XCTAssertEqual(session.exercises[1].sets[0].reps, 11)
        XCTAssertEqual(session.exercises[1].sets[0].weight, 40)
    }

    @MainActor func testLogTimeKeepsThePausedDurationThroughAWeightPrompt() async throws {
        let store = AppStore(arguments: ["--showcase"])
        let now = Date()
        var data = TrainingData.starter(unit: .kg)
        try data.start(routineID: data.routines[0].id, now: now.addingTimeInterval(-600))
        let item = try XCTUnwrap(data.activeSession?.exercises.first)
        try data.setLoggedWeight(nil, exerciseID: item.id, setID: item.sets[0].id)
        data.activeSession?.exercises[0].timerStartedAt = now.addingTimeInterval(-180)
        data.activeSession?.exercises[0].pauseTimer(at: now.addingTimeInterval(-60))
        store.data = data
        let weight = try XCTUnwrap(store.logTime(item.id))
        XCTAssertNil(store.logTime(item.id))
        XCTAssertEqual(store.data.activeSession?.completedSets, 0)
        XCTAssertTrue(weight.onSave(12.5))
        XCTAssertNil(weight.confirm?())
        XCTAssertNil(store.logTime(item.id))
        let session = try XCTUnwrap(store.data.activeSession)
        XCTAssertEqual(session.completedSets, 1)
        XCTAssertFalse(session.exercises[0].hasTimer)
        XCTAssertEqual(session.exercises[0].sets[0].seconds, 120)
        var saved = try LocalRepository.decode(LocalRepository.encode(store.data))
        try saved.finish()
        XCTAssertEqual(saved.sessions[0].completedSets, 1)
        XCTAssertEqual(saved.sessions[0].exercises[0].sets[0].seconds, 120)
    }

    @MainActor func testTheRestKeypadOpensOnTheRestTheRowShowsAndSuggestsTheOneWithoutIt() throws {
        let store = AppStore(arguments: ["--showcase"])
        let press = Exercise(name: "Press"), row = Exercise(name: "Row")
        var given = SetPlan(); given.restSeconds = 120
        var leading = SetPlan(); leading.restSeconds = 0
        let plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 50, restSeconds: 180,
                           sets: [given, leading, SetPlan(kind: .drop, load: .percent, percent: 80)])
        let rows = Variant(exerciseID: row.id, label: "Day", workingWeight: 40)
        var data = TrainingData()
        data.exercises = [press, row]; data.variants = [plan, rows]
        var day = Routine(name: "Day")
        day.slots = [RoutineSlot(variantID: plan.id, group: "A"), RoutineSlot(variantID: rows.id, group: "A")]
        day.slots[0].groupRestSeconds = 90; day.slots[1].groupRestSeconds = 90
        data.routines = [day]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        // The second set is done on its own, and the drop it led into is skipped: the row shows the exercise's rest.
        try data.setSessionSetOutOfGroup(true, exerciseID: item.id, setID: item.sets[1].id)
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[2].id)
        store.data = data
        let out = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: item.sets[1].id, field: .rest))
        XCTAssertNil(out.value)
        XCTAssertEqual(out.base, 180)
        // A set given its own rest opens on it; cleared, the row shows what the grey suggests.
        let own = try XCTUnwrap(store.liveEdit(exerciseID: item.id, setID: item.sets[0].id, field: .rest))
        XCTAssertEqual(own.value, 120)
        let session = try XCTUnwrap(store.data.activeSession)
        var cleared = session.exercises[0].sets[0]; cleared.plan.restSeconds = nil
        XCTAssertEqual(own.base, session.shownRest(after: cleared, in: session.exercises[0], settings: store.data.settings).map(Double.init))
        XCTAssertNotEqual(own.base, 120)
    }

    @MainActor func testAWorkoutRunningAtLaunchOpensOnTheScreenItWasLeftOn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder); UserDefaults.standard.removeObject(forKey: AppStore.workoutScreenKey) }
        let arguments = ["--showcase", "--data-directory", folder.path]
        func relaunch() throws -> AppStore {
            let store = AppStore(arguments: arguments)
            store.pendingSync?.cancel()
            return store
        }
        let first = try relaunch()
        first.start(try XCTUnwrap(first.data.routines.first))
        XCTAssertTrue(first.workoutPresented)
        try first.saver?.flush()
        // iOS ends the app in the background with the workout screen up: the next launch opens on it.
        let second = try relaunch()
        XCTAssertNotNil(second.data.activeSession)
        XCTAssertTrue(second.workoutPresented)
        // Minimized to another tab first: the next launch opens on that tab, with the workout in the bar.
        second.workoutPresented = false
        XCTAssertFalse(try relaunch().workoutPresented)
        // With nothing kept yet, as on the first launch of this build, a running workout opens on its screen.
        UserDefaults.standard.removeObject(forKey: AppStore.workoutScreenKey)
        XCTAssertTrue(try relaunch().workoutPresented)
        // A workout left untouched long enough to ask about asks first, from the tab under it; Keep Going opens it.
        var data = TrainingData.starter(unit: .lb)
        let left = Date().addingTimeInterval(-2 * 3600)
        try data.start(routineID: data.routines[0].id, now: left)
        data.activeSession!.lastActivityAt = left
        try LocalRepository(url: folder.appendingPathComponent("training.json")).save(data)
        UserDefaults.standard.set(true, forKey: AppStore.workoutScreenKey)
        let forgotten = try relaunch()
        XCTAssertFalse(forgotten.workoutPresented)
        forgotten.watchForForgottenWorkout()
        XCTAssertTrue(forgotten.forgottenWorkoutPrompt)
        forgotten.resumeForgotten()
        XCTAssertTrue(forgotten.workoutPresented)
    }

    @MainActor func testADemoLaunchNeverOpensOnTheWorkout() throws {
        defer { UserDefaults.standard.removeObject(forKey: AppStore.workoutScreenKey) }
        UserDefaults.standard.set(true, forKey: AppStore.workoutScreenKey)
        let store = AppStore(arguments: ["--demo"])
        XCTAssertFalse(store.workoutPresented)
        store.start(try XCTUnwrap(store.data.routines.first))
        store.workoutPresented = false
        XCTAssertTrue(UserDefaults.standard.bool(forKey: AppStore.workoutScreenKey))
    }

    @MainActor func testARestThatRanOutWhileTheAppWasAwayStillShowsDoneWhenTheLifterComesBack() async throws {
        let store = AppStore(arguments: ["--showcase"])
        var data = TrainingData.starter(unit: .lb)
        try data.start(routineID: data.routines[0].id)
        data.restDeadline = Date().addingTimeInterval(90)
        store.data = data
        // The phone is locked during the rest, and it ran out two minutes before the lifter comes back.
        store.leftFront(background: false)
        store.leftFront(background: true)
        let ended = Date().addingTimeInterval(-120)
        store.perform { $0.restDeadline = ended }
        try await Task.sleep(for: .seconds(0.3))
        store.cameToFront()
        try await Task.sleep(for: .seconds(0.3))
        // Rest done is still on screen, for its minute from now.
        XCTAssertEqual(store.data.restDeadline, ended)
        // A rest that runs out with the app in front waits its minute too, never clearing early.
        store.perform { $0.restDeadline = Date() }
        try await Task.sleep(for: .seconds(0.3))
        XCTAssertNotNil(store.data.restDeadline)
    }

    @MainActor func testAWaitForTimeInFrontLeavesOutTimeAway() async throws {
        let store = AppStore(arguments: ["--demo"])
        var done = false
        let wait = Task { try await store.waitInFront(0.5); done = true }
        try await Task.sleep(for: .seconds(0.2))
        store.leftFront(background: true)
        try await Task.sleep(for: .seconds(0.8))
        XCTAssertFalse(done)
        store.cameToFront()
        try await Task.sleep(for: .seconds(0.15))
        XCTAssertFalse(done)
        try await Task.sleep(for: .seconds(0.4))
        XCTAssertTrue(done)
        // Cancelling the wait ends it without its change.
        var cancelled = true
        let other = Task { do { try await store.waitInFront(0.2); cancelled = false } catch {} }
        other.cancel()
        try await Task.sleep(for: .seconds(0.4))
        XCTAssertTrue(cancelled)
        _ = wait
    }

    @MainActor func testAnUndoThatPutsNothingBackSaysSoInsteadOfUndone() throws {
        let store = AppStore(arguments: ["--showcase"])
        var data = TrainingData.starter(unit: .lb)
        try data.start(routineID: data.routines[0].id)
        data.restDeadline = Date().addingTimeInterval(120)
        store.data = data
        store.skipRest()
        XCTAssertNotNil(store.undoStep)
        // A pause ends any rest, so the skipped one cannot come back.
        store.perform { $0.setWorkoutPaused(true) }
        let paused = store.data
        store.undo()
        XCTAssertEqual(store.data, paused)
        XCTAssertEqual(store.error, "This has changed since, so it can't be undone.")
    }

    @MainActor func testDraggingPastZeroEndsRestNowAndRepeatedMinusCannotBackdateIt() async throws {
        let store = AppStore(arguments: ["--showcase"])
        var data = TrainingData.starter(unit: .lb)
        try data.start(routineID: data.routines[0].id)
        data.restDeadline = Date().addingTimeInterval(5)
        store.data = data
        let before = Date()
        store.adjustRest(-180)
        let ended = try XCTUnwrap(store.data.restDeadline)
        XCTAssertGreaterThanOrEqual(ended, before)
        XCTAssertLessThanOrEqual(ended, Date())
        store.adjustRest(-60)
        XCTAssertEqual(store.data.restDeadline, ended)
        let added = Date()
        store.adjustRest(15)
        let restarted = try XCTUnwrap(store.restStartedAt)
        XCTAssertGreaterThanOrEqual(restarted, added)
        XCTAssertEqual(store.data.restDeadline, restarted.addingTimeInterval(15))
        store.skipRest()
        XCTAssertNil(store.data.restDeadline)
        XCTAssertNil(store.restStartedAt)
        store.undo()
        XCTAssertEqual(store.restStartedAt, restarted)
        XCTAssertEqual(store.data.restDeadline, restarted.addingTimeInterval(15))
    }

    @MainActor func testTappingThePinTurnsThePinnedNoteIntoTodaysNoteWithAnUndo() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = AppStore(arguments: ["--showcase", "--data-directory", folder.path])
        defer { store.pendingSync?.cancel() }
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        store.perform { $0.setPinnedNote("Seat 4", variantID: item.variantID) }
        store.editExercise(item.id) { $0.notes = "Elbow sore" }
        store.unpinNote(item.id)
        XCTAssertEqual(store.activeExercise(item.id)?.notes, "Elbow sore\nSeat 4")
        XCTAssertEqual(store.activeExercise(item.id)?.recurringNotes, "")
        XCTAssertEqual(store.data.variant(item.variantID)?.notes, "")
        XCTAssertEqual(store.undoStep?.text, "Unpinned note")
        store.undo()
        XCTAssertNil(store.error)
        XCTAssertEqual(store.activeExercise(item.id)?.notes, "Elbow sore")
        XCTAssertEqual(store.activeExercise(item.id)?.recurringNotes, "Seat 4")
        XCTAssertEqual(store.data.variant(item.variantID)?.notes, "Seat 4")
    }
}
