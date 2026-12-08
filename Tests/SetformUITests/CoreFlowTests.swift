import XCTest

/// Drives the built app through the flows a lifter depends on. Most tests use the showcase library, which
/// saves nothing; the relaunch test uses its own data directory.
final class CoreFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(_ arguments: [String] = ["--showcase"], environment: [String: String] = [:]) {
        app.launchArguments = arguments
        app.launchEnvironment = environment
        app.launch()
    }

    /// Elements whose label or identifier contains the text.
    private func matches(_ text: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@", text, text))
    }
    private func element(_ text: String) -> XCUIElement { matches(text).firstMatch }

    @discardableResult private func expect(_ text: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let found = element(text)
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "Expected \"\(text)\" on screen", file: file, line: line)
        return found
    }
    private func expectGone(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element(text).waitForNonExistence(timeout: 5), "Expected \"\(text)\" to be gone", file: file, line: line)
    }
    /// Taps the first match that can be tapped; the same text may also sit behind a sheet.
    private func tap(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let first = expect(text, file: file, line: line)
        let target = first.isHittable ? first : matches(text).allElementsBoundByIndex.prefix(8).first { $0.isHittable } ?? first
        target.tap()
    }
    private func startWorkout(collapsed: Bool = true) {
        tap("train.start")
        expect("workout.finish")
        if collapsed { tap("workout.options"); tap("workout.collapseAll") }
    }

    func testWorkoutSwapRemoveUndoLogAndFinishReachesHistory() {
        launch()
        startWorkout()

        // A short swipe on a header shows Swap and Remove. Remove takes the exercise out; Undo puts it back.
        expect("Expand Overhead press").swipeLeft()
        tap("Remove Overhead press")
        expect("Removed Overhead press")
        expectGone("Expand Overhead press")
        tap("notice.undo")
        expect("Expand Overhead press")

        // Swap it for another exercise, today only.
        expect("Expand Overhead press").swipeLeft()
        tap("Swap Overhead press")
        tap("exercise.search")
        app.typeText("Seated dumbbell")
        tap("Seated dumbbell press")
        // The exercise swapped in arrives open.
        expect("Collapse Seated dumbbell press")
        expectGone("Expand Overhead press")

        // Log a set: the count moves and rest starts.
        tap("Expand Bench press")
        tap(".complete")
        expect("1 of 19")
        tap("rest.skip")

        // The finish sheet times the workout from its start, not from when the screen was first drawn.
        tap("workout.finish")
        XCTAssertTrue(app.staticTexts["Duration"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["0 s"].exists, "Expected the workout's duration on the finish sheet")
        // Finish opens the saved workout, which compares it with the last Push day and lists the change from the plan.
        tap("workout.save")
        expect("history.compared")
        expect("Swapped Overhead press for Seated dumbbell press")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        expect("train.start")

        app.tabBars.buttons["History"].tap()
        tap("Log")
        expect("1 change from the plan")
    }

    func testCheckingASetWithNoWeightAsksForTheWeightFirst() {
        launch()
        startWorkout()
        // An exercise swapped in that has never been done has no weight yet.
        expect("Expand Overhead press").swipeLeft()
        tap("Swap Overhead press")
        tap("exercise.search")
        app.typeText("Seated dumbbell")
        tap("Seated dumbbell press")
        expect("Collapse Seated dumbbell press")
        // Its check opens the weight keypad rather than logging a set with no weight.
        tap(".complete")
        expect("number.value")
        XCTAssertFalse(element("1 of 19").exists, "Expected nothing logged before a weight")
        // Confirming a weight logs the set.
        app.buttons["5"].firstMatch.tap()
        app.buttons["0"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expect("1 of 19")
    }

    func testSaveToPlanKeepsATodayOnlySwapInTheDay() {
        launch()
        expect("train.start")
        XCTAssertFalse(element("Seated dumbbell press").exists, "Expected no day on Train to list it yet")
        startWorkout()
        // Swap Overhead press for today only, then save today's version to the plan.
        expect("Expand Overhead press").swipeLeft()
        tap("Swap Overhead press")
        tap("exercise.search")
        app.typeText("Seated dumbbell")
        tap("Seated dumbbell press")
        app.buttons["Options for Seated dumbbell press"].firstMatch.tap()
        app.buttons["Save to Plan"].firstMatch.tap()
        // Without the workout, the Push day on Train lists the exercise swapped in.
        tap("workout.options")
        tap("workout.cancel")
        app.buttons["Discard Workout"].firstMatch.tap()
        expect("train.start")
        expect("Seated dumbbell press")
    }

    func testSavedDaySwipeSwapsAndRemovesWithUndo() {
        launch()
        app.swipeUp()
        tap("train.day.")
        let header = expect("Collapse Barbell row")
        XCTAssertLessThan(expect("train.start").frame.minY, header.frame.minY, "Start Workout sits above the day's exercises")

        header.swipeLeft()
        tap("Swap Barbell row")
        tap("exercise.search")
        app.typeText("Seated cable")
        tap("Seated cable row")
        expect("Collapse Seated cable row")
        expectGone("Collapse Barbell row")

        expect("Collapse Seated cable row").swipeLeft()
        tap("Remove Seated cable row")
        expect("Removed Seated cable row")
        expectGone("Collapse Seated cable row")
        tap("notice.undo")
        expect("Seated cable row")
    }

    func testTrainMenusHoldTodaysActionsAndASwipeSkipsTheNextWorkout() {
        launch()
        expect("train.start")
        let menus = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Options for "))
        func nextIs(_ label: String) -> Bool {
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == %@", label), object: menus.element(boundBy: 0))
            return XCTWaiter().wait(for: [waiting], timeout: 5) == .completed
        }
        let next = menus.element(boundBy: 0).label, later = menus.element(boundBy: 1).label
        XCTAssertNotEqual(next, later)

        // A swipe left on the next workout's card shows Skip, however far it goes; nothing is skipped until Skip is tapped.
        expect("train.start").swipeLeft(velocity: .fast)
        expect("train.skip")
        XCTAssertFalse(element("Skipped ").exists, "A swipe alone skips nothing")
        tap("train.skip")
        expect("Skipped ")
        XCTAssertTrue(nextIs(later), "Expected the following day to be next after a skip")
        // Undo makes the skipped day next again.
        tap("notice.undo")
        XCTAssertTrue(nextIs(next), "Expected Undo to make the skipped day next again")

        // The next day's menu on Train holds Skip Workout, which asks first.
        menus.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["Skip Workout"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete Day"].exists)
        app.buttons["Skip Workout"].firstMatch.tap()
        app.buttons["Cancel"].firstMatch.tap()

        // A later day's menu starts it or makes it next; copying, exporting and deleting are on the day's own screen.
        menus.element(boundBy: 1).tap()
        XCTAssertTrue(app.buttons["Make Next Workout"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Delete Day"].exists)
        XCTAssertFalse(app.buttons["Export CSV"].exists)
        XCTAssertFalse(app.buttons["Duplicate Day"].exists)
        app.buttons["Make Next Workout"].tap()
        XCTAssertTrue(nextIs(later), "Expected the later day to be next")
    }

    func testThisWeekIsSwitchedInSettingsAndItsHeadingChoosesWhatItShows() {
        launch()
        // The heading chooses between training days and volume; switching the card off is not one of its choices.
        tap("train.summary")
        XCTAssertTrue(app.buttons["Volume"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Off"].exists)
        app.buttons["Volume"].tap()
        expect("This week, showing Volume")

        // Settings has the switch for the card, and switching it back on shows what it showed before.
        let toggle = app.switches["settings.thisWeek"]
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.tabBars.buttons["Train"].tap()
        expect("train.start")
        expectGone("train.summary")
        app.tabBars.buttons["Settings"].tap()
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        app.tabBars.buttons["Train"].tap()
        expect("This week, showing Volume")
    }

    func testProgramImportAddsLoadsAndConfirms() {
        let csv = ["program,day,exercise", "Imported Block,Day A,Bench press", "Imported Block,Day A,Squat", "Imported Block,Day B,Deadlift"].joined(separator: "\n")
        launch(environment: ["SETFORM_IMPORT_CSV": csv])
        expect("Imported Block")
        tap("csv.addAndLoad")
        expect("Added Imported Block")
        // Train now shows the imported program and its first day.
        expect("Programs, Imported Block, 2 days")
        expect("Day A")
    }

    /// Waits for an element's accessibility value to become, or stop being, the text.
    private func expectValue(_ element: XCUIElement, _ value: String, differs: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: differs ? "value != %@" : "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 5), .completed, "Expected a value \(differs ? "other than " : "")\"\(value)\"", file: file, line: line)
    }

    func testDeleteWorkoutIsInEditAndNotOnTheReadScreen() {
        launch()
        app.tabBars.buttons["History"].tap()
        tap("Log")
        tap("history.workout.")
        expect("history.edit")
        // To the end of the read screen, where the button used to be.
        for _ in 0..<6 { app.swipeUp(velocity: .fast) }
        XCTAssertFalse(app.buttons["Delete Workout"].exists)
        // Edit ends with it.
        tap("history.edit")
        let delete = app.buttons["Delete Workout"]
        for _ in 0..<12 where !delete.exists { app.swipeUp(velocity: .fast) }
        XCTAssertTrue(delete.waitForExistence(timeout: 5), "Expected Delete Workout at the end of Edit")
    }

    func testHistoryCalendarSwipesBetweenMonthsAndTheTitleReturns() throws {
        launch()
        app.tabBars.buttons["History"].tap()
        // The view is kept between launches, so an earlier run may have left the log showing.
        app.buttons["Calendar"].firstMatch.tap()
        let month = expect("history.month")
        let thisMonth = try XCTUnwrap(month.value as? String)
        XCTAssertFalse(element("history.previousMonth").exists, "The month changes by swiping; the arrows are gone")

        // A swipe right on the days shows the month before, and a swipe left comes back.
        expect("history.day.").swipeRight()
        expectValue(month, thisMonth, differs: true)
        expect("history.day.").swipeLeft()
        expectValue(month, thisMonth)

        // From another month, a tap on the title returns to this one.
        expect("history.day.").swipeRight()
        expect("history.day.").swipeRight()
        expectValue(month, thisMonth, differs: true)
        month.tap()
        expectValue(month, thisMonth)
    }

    func testHoldAndDragReordersExercises() {
        launch()
        startWorkout()
        let bench = expect("Expand Bench press"), incline = expect("Expand Incline dumbbell press")
        XCTAssertLessThan(bench.frame.minY, expect("Expand Overhead press").frame.minY)
        bench.press(forDuration: 0.8, thenDragTo: incline)
        // Bench press was first; it now sits below Overhead press.
        XCTAssertGreaterThan(expect("Expand Bench press").frame.minY, expect("Expand Overhead press").frame.minY)
    }

    func testDraggingOntoAnExerciseInProgressFromBelowPutsItAbove() {
        launch()
        startWorkout(collapsed: false)
        // Bench press is open with one set logged and more to go, so its card is tall.
        tap("Complete working set 1")
        if element("rest.skip").waitForExistence(timeout: 3) { tap("rest.skip") }
        // Scroll so the open card's lower half and the next card are both on screen.
        app.swipeUp(velocity: .slow)
        let lowerRow = matches("Complete working set").allElementsBoundByIndex.last { $0.isHittable }!
        // Dropped on the open card's lower half, the next exercise down still lands above it.
        let below = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Expand ")).allElementsBoundByIndex.first { $0.isHittable }!
        let name = below.label
        below.press(forDuration: 0.8, thenDragTo: lowerRow)
        XCTAssertLessThan(expect(name).frame.minY, expect("Collapse Bench press").frame.minY)
    }

    func testHoldAndDragReordersSetsInASavedDay() {
        launch()
        app.swipeUp()
        tap("train.day.")
        // The day opens on its first exercise: a warm-up, then four working sets.
        let warmup = expect("Warm-up, set 1, change set type")
        warmup.press(forDuration: 0.8, thenDragTo: expect("Working, set 3, change set type"))
        // The warm-up is no longer first, and a working set is.
        expect("Working, set 1, change set type")
        expectGone("Warm-up, set 1, change set type")
    }

    func testGestureHintsRetireWhenTheGestureIsUsedOrClosed() {
        launch()
        startWorkout()
        // One hint shows at a time. Swiping a header retires the swipe hint and the next takes its place.
        expect("hint.swipe")
        expect("Expand Overhead press").swipeLeft()
        expectGone("hint.swipe")
        expect("hint.reps")
        // Closing a hint retires it too.
        tap("hint.close")
        expectGone("hint.reps")
        expect("hint.weight")
    }

    func testRestShowsOnTheLockScreenAndClearsWhenTheWorkoutEnds() {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        /// Locks the phone and wakes it, leaving the Lock Screen showing.
        func showLockScreen() {
            XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
            XCUIDevice.shared.press(.home)
        }
        launch()
        startWorkout()
        tap("Expand Bench press")
        tap(".complete")
        expect("rest.skip")

        // The Lock Screen carries the next exercise and the running rest.
        showLockScreen()
        XCTAssertTrue(board.staticTexts["Bench press"].waitForExistence(timeout: 10), "Expected the workout on the Lock Screen")
        XCTAssertTrue(board.staticTexts["Rest"].exists)

        // Minimized, the workout opens again from the link the Lock Screen and Dynamic Island use.
        app.activate()
        tap("Minimize workout")
        expect("workout.resume")
        XCUIDevice.shared.system.open(URL(string: "setform://workout")!)
        expect("workout.finish")

        // Finishing takes it off the Lock Screen.
        tap("rest.skip")
        tap("workout.finish")
        tap("workout.save")
        expect("history.compared")
        showLockScreen()
        XCTAssertTrue(board.staticTexts["Bench press"].waitForNonExistence(timeout: 10), "Expected the Lock Screen to be clear")
        app.activate()
    }

    func testLockScreenButtonsMoveTheRestAndLogTheNextSet() {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        func button(_ prefix: String) -> XCUIElement { board.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch }
        func logged(_ count: Int) -> XCUIElement { board.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "\(count) of ")).firstMatch }
        launch()
        startWorkout()
        tap("Expand Bench press")
        tap(".complete")
        expect("rest.skip")
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        XCUIDevice.shared.press(.home)

        // The Lock Screen redraws at the system's pace, slowly on a busy Mac, so these waits are long.
        // During the rest: − and + by the rest step, and Skip.
        XCTAssertTrue(button("Add ").waitForExistence(timeout: 20), "Expected the rest buttons on the Lock Screen")
        XCTAssertTrue(button("Subtract ").exists)
        button("Add ").tap()
        button("Skip rest").tap()
        // Between rests, Complete Set logs the set the activity names, and its rest starts.
        XCTAssertTrue(button("Complete Set").waitForExistence(timeout: 20), "Expected Complete Set once the rest is skipped")
        XCTAssertTrue(logged(1).exists, "Expected one set logged")
        // Skip or Complete Set within two seconds of the last one is taken as a repeated tap and ignored.
        sleep(2)
        button("Complete Set").tap()
        XCTAssertTrue(button("Skip rest").waitForExistence(timeout: 20), "Expected a rest after Complete Set")
        sleep(2)
        button("Skip rest").tap()
        XCTAssertTrue(logged(2).waitForExistence(timeout: 20), "Expected two sets logged")
        app.activate()
        expect("workout.finish")
    }

    func testProgressComparesSeveralLiftsAndRemembersIt() {
        func openExercises() {
            app.tabBars.buttons["Progress"].tap()
            app.buttons["Exercises"].firstMatch.tap()
        }
        let lifts = app.buttons["progress.lifts"]
        let shown = app.buttons.matching(NSPredicate(format: "value == %@", "Shown"))
        launch()
        openExercises()
        // Compare is kept between launches, so an earlier run may have left it on.
        if lifts.waitForExistence(timeout: 3) { lifts.tap(); app.buttons["One Lift at a Time"].tap() }

        // The lift menu switches the card to several lifts on one chart.
        tap("progress.lift")
        app.buttons["Compare Lifts"].tap()
        XCTAssertTrue(lifts.waitForExistence(timeout: 5), "Expected the compared lifts menu")
        XCTAssertTrue(shown.firstMatch.waitForExistence(timeout: 5), "Expected a lift switched on in the legend")
        let on = shown.count
        let before = lifts.value as? String
        // The legend switches a line off and on again.
        let first = shown.firstMatch
        let name = first.label
        first.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", name, "Hidden")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(shown.count, on - 1)
        app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", name, "Hidden")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == %@ AND value == %@", name, "Shown")).firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(lifts.value as? String, before)

        // Compare is still on after a relaunch.
        app.terminate()
        launch()
        openExercises()
        XCTAssertTrue(lifts.waitForExistence(timeout: 5), "Expected Compare kept after a relaunch")

        // Back to one lift: its card and Details return.
        lifts.tap()
        app.buttons["One Lift at a Time"].tap()
        expect("progress.details")
        XCTAssertFalse(lifts.exists)
    }

    func testProgressHasOneRangeMenuAndTheLatestFigureCyclesTheMeasure() throws {
        launch()
        app.tabBars.buttons["Progress"].tap()
        app.buttons["Exercises"].firstMatch.tap()
        // Compare is kept between launches, so an earlier run may have left it on.
        let lifts = app.buttons["progress.lifts"]
        if lifts.waitForExistence(timeout: 3) { lifts.tap(); app.buttons["One Lift at a Time"].tap() }

        // The range control shows the range and opens the four choices.
        let range = app.buttons["progress.range"]
        XCTAssertTrue(range.waitForExistence(timeout: 5), "Expected the range menu on the lift card")
        range.tap()
        app.buttons["1Y"].firstMatch.tap()
        expectValue(range, "1 year")
        range.tap()
        app.buttons["3M"].firstMatch.tap()
        expectValue(range, "3 months")

        // Tapping the latest figure moves to the lift's next measure, named beside it.
        let measure = app.buttons["progress.measure"]
        XCTAssertTrue(measure.waitForExistence(timeout: 5))
        let before = try XCTUnwrap(measure.value as? String)
        tap("progress.latest")
        expectValue(measure, before, differs: true)

        // The other views use the same control.
        for view in ["Muscles", "Cardio", "Body"] {
            app.buttons[view].firstMatch.tap()
            XCTAssertTrue(range.waitForExistence(timeout: 5), "Expected the range menu on \(view)")
        }
        app.buttons["Exercises"].firstMatch.tap()
    }

    func testTheBodyWeightFigureOpensTodaysWeighIn() {
        launch()
        app.tabBars.buttons["Progress"].tap()
        app.buttons["Body"].firstMatch.tap()
        // The showcase has a weigh-in today, so the weight opens that one rather than a new one.
        XCTAssertFalse(element("bodyweight.log").exists, "Log Body Weight shows only before the first weigh-in")
        tap("bodyweight.latest")
        XCTAssertTrue(app.buttons["Delete Weigh-in"].waitForExistence(timeout: 5), "Expected today's weigh-in open for editing")
    }

    func testASetTypeBuiltFromItsRulesAddsItsSetsInOneTap() {
        launch()
        app.tabBars.buttons["Settings"].tap()
        tap("settings.settypes")
        tap("settypes.new")
        // A cluster from scratch: 15 reps to failure, then 4 more of 5 reps.
        let name = app.textFields["Back-off"]
        name.tap(); name.typeText("Cluster")
        let reps = app.textFields["As planned"]
        reps.tap(); reps.typeText("15")
        let failure = app.switches["settype.failure"]
        failure.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        let more = app.steppers["settype.more"].buttons.element(boundBy: 1)
        for _ in 0..<4 { more.tap() }
        let each = app.textFields["Same as the first"]
        each.tap(); each.typeText("5")
        tap("editor.save")
        expect("Cluster")

        // Set Types no longer assigns the quick-add buttons; a button is changed by holding it.
        XCTAssertFalse(element("First button").exists)
        app.tabBars.buttons["Train"].tap()
        startWorkout()
        tap("Expand Bench press")
        // The Mac running these can be slow; the card's buttons appear once it has opened.
        let quickAdd = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH %@", ".addDrop")).firstMatch
        XCTAssertTrue(quickAdd.waitForExistence(timeout: 15))
        quickAdd.press(forDuration: 1)
        // Its menu lists the set types to change it to. Working is not one: Add Set adds a working set.
        XCTAssertTrue(app.buttons["Cluster"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Working"].exists)
        app.buttons["Cluster"].firstMatch.tap()
        // On the first quick-add button, one tap adds all five sets.
        quickAdd.tap()
        expect("Cluster, set C1", timeout: 20)
        expect("Cluster, set C5")
        XCTAssertFalse(element("Cluster, set C6").exists)
    }

    func testProgramEditorEndsReorderingAndAsksBeforeDeletingADay() {
        launch()
        tap("train.program")
        tap("Open Push Pull Legs")
        app.buttons["Reorder"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Reorder"].firstMatch.waitForExistence(timeout: 5))
        // A swipe on a day asks first, as the day's own menu does.
        let row = app.staticTexts["Pull"].firstMatch
        row.coordinate(withNormalizedOffset: CGVector(dx: 4, dy: 0.5)).press(forDuration: 0.1, thenDragTo: row.coordinate(withNormalizedOffset: CGVector(dx: -1, dy: 0.5)))
        app.buttons["Delete"].firstMatch.tap()
        expect("Delete Pull?")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 5))
    }

    func testNewProgramAsksForANameAndItsDaysComeFromCopyDay() {
        launch()
        tap("train.program")
        expect("programs.new")
        XCTAssertFalse(app.buttons["Import from CSV"].exists, "Files are imported from Settings")
        tap("programs.new")
        tap("program.name")
        app.typeText("Block B")
        XCTAssertFalse(element("Start with Saved Days").exists, "A new program is a name only")
        tap("program.create")

        // The new program opens on its own screen, where Copy Day lists the other programs' days.
        expect("program.addDay")
        tap("program.copyDay")
        XCTAssertTrue(app.navigationBars["Copy Day"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Legs")).firstMatch.tap()
        app.buttons["Add (1)"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Legs"].waitForExistence(timeout: 5), "Expected the copied day in the new program")
    }

    func testProgramsBuiltTwiceFromImportedHistoryKeepTheirOwnDays() {
        let directory = NSTemporaryDirectory() + "setform-uitest-" + UUID().uuidString
        func importLog(_ rows: [String]) {
            let csv = (["Date,Workout Name,Exercise Name,Weight,Reps"] + rows).joined(separator: "\n")
            launch(["--data-directory", directory], environment: ["SETFORM_IMPORT_CSV": csv])
            tap("csv.previewExternal")
            // The switch can miss a tap made while the sheet is still settling; the button's title shows whether it took.
            let build = expect("Build program from latest workouts")
            for _ in 0..<3 where !element("Add History and Program").waitForExistence(timeout: 2) {
                build.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
            }
            expect("Add History and Program")
            tap("csv.addHistory")
            expect("Programs, Imported program")
        }
        func benchWeight(in program: String) -> String {
            tap("train.program")
            tap("Open \(program)")
            app.staticTexts["Push"].firstMatch.tap()
            let load = expect("Working sets, ").label
            app.terminate()
            return load
        }
        importLog(["2026-10-18,Push,Bench Press (Barbell),40,8"])
        // A later export holds the old workout and a new one; its program gets its own days.
        importLog(["2026-10-18,Push,Bench Press (Barbell),40,8", "2026-10-25,Push,Bench Press (Barbell),45,8"])
        XCTAssertEqual(benchWeight(in: "Imported program (2)"), "Working sets, 45 lb")
        launch(["--data-directory", directory])
        XCTAssertEqual(benchWeight(in: "Imported program"), "Working sets, 40 lb")
    }

    func testLoggedSetSurvivesTheAppBeingKilled() {
        let directory = NSTemporaryDirectory() + "setform-uitest-" + UUID().uuidString
        launch(["--data-directory", directory])
        startWorkout(collapsed: false)
        tap(".complete")
        expect("1 of 11")
        // Killed with no chance to tidy up: the set must already be on disk.
        app.terminate()
        launch(["--data-directory", directory])
        tap("workout.resume")
        expect("1 of 11")
    }

    /// Moves the saved workout in a data directory back in time, as if the phone had been put down that long ago.
    private func age(workoutIn directory: String, by seconds: Double) throws {
        let url = URL(fileURLWithPath: directory).appendingPathComponent("training.json")
        func aged(_ value: Any) -> Any {
            if let list = value as? [Any] { return list.map(aged) }
            guard let record = value as? [String: Any] else { return value }
            return record.reduce(into: [String: Any]()) { result, entry in
                let moment = ["startedAt", "lastActivityAt", "completedAt"].contains(entry.key) ? entry.value as? Double : nil
                result[entry.key] = moment.map { $0 - seconds * 1000 } ?? aged(entry.value)
            }
        }
        var library = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        library["activeSession"] = aged(try XCTUnwrap(library["activeSession"]))
        library["restDeadline"] = nil
        try JSONSerialization.data(withJSONObject: library).write(to: url, options: .atomic)
    }

    func testWorkoutLeftRunningAsksAndLeavesTheIdleHoursOut() throws {
        let directory = NSTemporaryDirectory() + "setform-uitest-" + UUID().uuidString
        func leaveRunning() throws {
            startWorkout(collapsed: false)
            tap(".complete")
            expect("1 of ")
            // Leaving the app finishes its save before the file is changed underneath it.
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
            app.terminate()
            try age(workoutIn: directory, by: 6 * 3600)
            launch(["--data-directory", directory])
            expect("is still running")
        }
        launch(["--data-directory", directory])
        try leaveRunning()

        // Keep Going opens the workout with its clock where it was left, not six hours on.
        tap("Keep Going")
        tap("workout.finish")
        expect("Duration")
        XCTAssertFalse(element("6:0").exists)

        // The finish sheet renames this workout; it is saved under the new name.
        tap("finish.name")
        app.typeText(" - Modified")
        tap("workout.save")
        expect("Upper - Modified")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        expect("train.start")
        app.tabBars.buttons["History"].tap()
        tap("Log")
        expect("Upper - Modified")
        app.tabBars.buttons["Train"].tap()

        // Finishing from the question saves the workout without opening it.
        try leaveRunning()
        tap("Finish at")
        expectGone("is still running")
        expectGone("workout.resume")
    }
}
