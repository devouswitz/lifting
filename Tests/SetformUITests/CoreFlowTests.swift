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
    /// Drags sideways from an element by a number of points: a swipe that stops, not a flick. It starts at the
    /// element's middle, or `from` of the way across it, for a long swipe that would otherwise leave the screen.
    /// The undo pill, found by its identifier: a search of every element by label can time out while a sheet closes.
    private func expectUndo(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let pill = app.buttons["notice.undo"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "Expected the undo pill", file: file, line: line)
        XCTAssertEqual(pill.label, "Undo, \(text)", file: file, line: line)
    }
    private func drag(_ element: XCUIElement, by distance: CGFloat, from: CGFloat = 0.5) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)))
    }
    /// A set's control in the workout, by the end of its identifier ("complete", "restore", "weight"). A hint
    /// line's identifier can end the same way, so the match is to identifiers that start "workout.".
    private func setCell(_ suffix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workout.' AND identifier ENDSWITH %@", "." + suffix)).firstMatch
    }
    private func startWorkout(collapsed: Bool = true) {
        tap("train.start")
        expect("workout.finish")
        if collapsed { tap("workout.options"); tap("workout.collapseAll") }
    }

    private func openMuscleSets() {
        app.tabBars.buttons["Progress"].tap()
        app.segmentedControls.buttons["Muscles"].firstMatch.tap()
        app.segmentedControls.buttons["Sets"].firstMatch.tap()
    }


    func testTheMuscleListFoldsAnAreaAndRemembersIt() {
        launch()
        openMuscleSets()
        // Arms holds its muscles indented under it; its chevron folds them away, and the fold is kept.
        let fold = element("muscles.fold.Arms"), biceps = "muscles.muscle.Biceps"
        for _ in 0..<6 where !fold.isHittable { app.swipeUp() }
        expect(biceps)
        fold.tap()
        expectGone(biceps)
        app.terminate()
        launch()
        openMuscleSets()
        for _ in 0..<6 where !fold.isHittable { app.swipeUp() }
        XCTAssertTrue(fold.waitForExistence(timeout: 5))
        XCTAssertFalse(element(biceps).exists, "Expected Arms to stay folded after a relaunch")
        fold.tap()
        expect(biceps)
    }

    func testAMuscleRowShowsItAloneInTheChartAndIsRemembered() {
        launch()
        openMuscleSets()
        // A tap on a muscle narrows the chart to it, and the headline names it; the choice is kept.
        let row = element("muscles.muscle.Biceps"), headline = element("muscles.headline")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        if headline.label.contains("Biceps") { row.tap() }
        XCTAssertFalse(headline.label.contains("Biceps"))
        row.tap()
        XCTAssertTrue(headline.label.contains("Biceps"), "Expected the headline to name Biceps")
        app.terminate()
        launch()
        openMuscleSets()
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        XCTAssertTrue(headline.label.contains("Biceps"), "Expected Biceps to stay chosen after a relaunch")
        // The chosen row again shows every muscle.
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.tap()
        XCTAssertFalse(headline.label.contains("Biceps"))
    }

    func testATapOnTheRingShowsItsAreaAlone() {
        launch()
        openMuscleSets()
        let headline = element("muscles.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        let frame = headline.frame
        // The first slice starts at the top of the ring: a tap just clockwise of it, partway into the ring's band.
        let ring = headline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width / 2 + 14, dy: 95 - 78))
        // Every muscle to start with: a choice kept from before is that slice's area after one tap, and none after two.
        for _ in 0..<2 where headline.label.contains(" · ") { ring.tap(); sleep(1) }
        XCTAssertFalse(headline.label.contains(" · "))
        ring.tap()
        let chosen = NSPredicate(format: "label CONTAINS ' · '")
        expectation(for: chosen, evaluatedWith: headline)
        waitForExpectations(timeout: 5)
        // The same slice again shows every area.
        ring.tap()
        expectation(for: NSPredicate(format: "NOT (label CONTAINS ' · ')"), evaluatedWith: headline)
        waitForExpectations(timeout: 5)
    }

    func testVolumeShowsEachAreasShareInTheRingAndTheRows() {
        launch()
        app.tabBars.buttons["Progress"].tap()
        app.segmentedControls.buttons["Muscles"].firstMatch.tap()
        app.segmentedControls.buttons["Volume"].firstMatch.tap()
        let headline = element("muscles.headline")
        XCTAssertTrue(headline.waitForExistence(timeout: 5))
        // The ring's first slice takes a tap in Volume as it does in Sets.
        let frame = headline.frame
        let ring = headline.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.width / 2 + 14, dy: 95 - 78))
        for _ in 0..<2 where headline.label.contains(" · ") { ring.tap(); sleep(1) }
        XCTAssertFalse(headline.label.contains(" · "))
        ring.tap()
        expectation(for: NSPredicate(format: "label CONTAINS ' · '"), evaluatedWith: headline)
        waitForExpectations(timeout: 5)
        ring.tap()
        expectation(for: NSPredicate(format: "NOT (label CONTAINS ' · ')"), evaluatedWith: headline)
        waitForExpectations(timeout: 5)
        // Areas and muscles each carry their share of the volume.
        let area = element("muscles.area.Arms"), muscle = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !muscle.isHittable { app.swipeUp() }
        XCTAssertTrue((area.value as? String ?? "").contains("percent"), "Expected Arms to carry its share")
        XCTAssertTrue((muscle.value as? String ?? "").contains("percent"), "Expected Biceps to carry its share")
        app.swipeDown(); app.swipeDown()
        app.segmentedControls.buttons["Sets"].firstMatch.tap()
    }

    private func openCardioDistance(track style: String) {
        app.terminate()
        launch(["--showcase", "-cardio.track", style])
        app.tabBars.buttons["Progress"].tap()
        app.segmentedControls.buttons["Cardio"].firstMatch.tap()
        app.segmentedControls.buttons["Distance"].firstMatch.tap()
    }

    func testATapOnTheTrackChoosesItsExerciseAndASecondClearsIt() {
        for style in ["split", "lap", "lanes"] {
            openCardioDistance(track: style)
            let parts = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'cardio.track.' AND identifier != 'cardio.track.figure'"))
            XCTAssertTrue(parts.firstMatch.waitForExistence(timeout: 5), "Expected the \(style) track's exercises")
            // All cardio to start with: a choice kept from before is cleared from its chip.
            app.buttons["All cardio"].firstMatch.tap()
            let part = app.descendants(matching: .any)[parts.firstMatch.identifier]
            XCTAssertFalse(part.isSelected)
            // The tap lands on the track itself, which finds the exercise from where it falls.
            part.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: part)
            waitForExpectations(timeout: 5)
            // The chosen exercise again shows all cardio.
            part.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            expectation(for: NSPredicate(format: "isSelected == false"), evaluatedWith: part)
            waitForExpectations(timeout: 5)
        }
    }

    func testAMuscleSwipedRightMovesToAnotherAreaAndUndoPutsItBack() {
        launch()
        openMuscleSets()
        let row = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        // A swipe right shows Move; it lists the areas and puts Biceps in the one tapped.
        drag(row, by: 110, from: 0.2)
        tap("Move Biceps")
        tap("muscles.moveTo.Back")
        expectUndo("Moved Biceps to Back")
        // Biceps is now under Back: folding Back hides it.
        let back = element("muscles.fold.Back")
        for _ in 0..<6 where !back.isHittable { app.swipeUp() }
        back.tap()
        expectGone("muscles.muscle.Biceps")
        back.tap()
        expect("muscles.muscle.Biceps")
        // Undo puts it back under Arms, where Back's fold no longer reaches it.
        tap("notice.undo")
        let arms = element("muscles.fold.Arms")
        for _ in 0..<6 where !arms.isHittable { app.swipeUp() }
        arms.tap()
        expectGone("muscles.muscle.Biceps")
        arms.tap()
        expect("muscles.muscle.Biceps")
    }

    func testWorkoutSwapRemoveUndoLogAndFinishReachesHistory() {
        launch()
        startWorkout()

        // A short swipe left on a header shows Remove alone. It takes the exercise out; Undo puts it back.
        expect("Expand Overhead press").swipeLeft()
        XCTAssertFalse(element("Swap Overhead press").exists, "Expected a swipe left to offer only Remove")
        tap("Remove Overhead press")
        expect("Removed Overhead press")
        expectGone("Expand Overhead press")
        tap("notice.undo")
        expect("Expand Overhead press")

        // A swipe right shows Swap, named. Swap it for another exercise, today only.
        drag(expect("Expand Overhead press"), by: 120, from: 0.25)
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

    func testDeletingASetCanBeUndoneAndALoggedSetNeedsATap() {
        launch()
        startWorkout(collapsed: false)
        // A long swipe left deletes a set that is not logged. The pill at the bottom puts it back.
        drag(expect(".complete"), by: -260)
        expect("0 of 18")
        expect("Deleted set")
        tap("notice.undo")
        expect("0 of 19")
        expectGone("notice.undo")

        // The same swipe on a logged set stops at Delete, which then takes a tap.
        tap(".complete")
        expect("1 of 19")
        drag(expect(".complete"), by: -260)
        XCTAssertFalse(element("0 of 18").exists, "Expected a long swipe to leave a logged set in place")
        tap("Delete set")
        expect("0 of 18")
        // Undo brings the set back still logged.
        tap("notice.undo")
        expect("1 of 19")

        // Logging a set ends the chance to take back the change before it.
        drag(expect("Complete working set 2"), by: -260)
        expect("notice.undo")
        tap("Complete working set 2")
        expectGone("notice.undo")
    }

    func testDraggingAcrossTheRestTimeAddsRest() throws {
        launch()
        startWorkout(collapsed: false)
        // A warm-up rests for a minute.
        tap(".complete")
        let rest = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Rest, ")).firstMatch
        XCTAssertTrue(rest.waitForExistence(timeout: 5))
        func seconds() throws -> Int {
            let clock = try XCTUnwrap(rest.label.split(separator: " ").dropFirst().first).split(separator: ":").compactMap { Int($0) }
            return clock.reduce(0) { $0 * 60 + $1 }
        }
        XCTAssertLessThan(try seconds(), 61)
        // Three steps of travel to the right add three of the rest step, 15 seconds each.
        drag(rest, by: 80)
        XCTAssertGreaterThan(try seconds(), 85)
        // The − and + buttons and Skip are still there.
        expect("Subtract 15 seconds")
        expect("Add 15 seconds")
        expect("rest.skip")
    }

    func testPullingTheTopBarDownMinimizesTheWorkout() {
        launch()
        startWorkout()
        // Between the chevron and the menu, the bar pulls down; let go far enough, the workout minimizes.
        let bar = app.navigationBars.firstMatch
        let start = bar.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 170)))
        expect("workout.resume")
        // The chevron is still there for a tap.
        tap("workout.resume")
        tap("Minimize workout")
        expect("workout.resume")
    }

    func testSkippedRestComesBackWithUndo() {
        launch()
        startWorkout(collapsed: false)
        tap(".complete")
        tap("rest.skip")
        expectGone("rest.skip")
        expect("Skipped rest")
        tap("notice.undo")
        expect("rest.skip")
    }

    func testDraggingAcrossTheKeypadNumberStepsTheWeight() throws {
        launch()
        startWorkout(collapsed: false)
        tap(".weight")
        let number = expect("number.value")
        let before = try XCTUnwrap(Double(number.value as? String ?? ""))
        // Three steps of travel to the right add three of the keypad's 5 lb steps; back to the left takes them off.
        drag(number, by: 80)
        XCTAssertEqual(Double(number.value as? String ?? ""), before + 15)
        drag(number, by: -80)
        XCTAssertEqual(Double(number.value as? String ?? ""), before)
    }

    func testPreviousHeadingFillsEverySetStillToDoAndUndoEmptiesThem() {
        launch()
        startWorkout(collapsed: false)
        // A range set starts with no count.
        expect("Working set 1, Reps, not set")
        tap(".fillPrevious")
        expect("Filled from Previous")
        expectGone("Working set 1, Reps, not set")
        expectGone("Working set 4, Reps, not set")
        tap("notice.undo")
        expect("Working set 1, Reps, not set")
    }

    func testSwipeRightDuplicatesASetAndUndoTakesTheCopyAway() {
        launch()
        startWorkout(collapsed: false)
        // A short swipe right shows Duplicate, named; tapping it adds a copy below.
        drag(expect("change set type"), by: 110)
        tap("Duplicate set")
        expect("0 of 20")
        expect("Warm-up, set W3")
        tap("notice.undo")
        expect("0 of 19")
        // On a logged set the strip holds Duplicate alone, and a long swipe right duplicates outright.
        tap(".complete")
        expect("1 of 19")
        drag(expect("change set type"), by: 270)
        expect("1 of 20")
    }

    func testLongSwipeRightSkipsASetAndItsGlyphRestoresIt() {
        launch()
        startWorkout(collapsed: false)
        // Bench press opens the day with six sets. A long swipe right skips the first: it leaves both counts.
        let header = expect("Collapse Bench press")
        drag(expect("change set type"), by: 270)
        expect("Skipped set W1")
        expect("0 of 18")
        expectValue(header, "Expanded, 0 of 5 sets, 1 skipped")
        XCTAssertTrue(setCell("restore").waitForExistence(timeout: 5), "Expected the skipped set to show its glyph")
        // Undo, from the pill, makes it a set to do again.
        tap("notice.undo")
        expect("0 of 19")
        XCTAssertTrue(setCell("restore").waitForNonExistence(timeout: 5))

        // A short swipe right names both actions; Skip skips, and the strip then offers Restore in its place.
        drag(expect("change set type"), by: 110)
        expect("Duplicate set")
        tap("Skip set")
        expect("0 of 18")
        drag(expect("change set type"), by: 110)
        XCTAssertFalse(element("Skip set").exists, "Expected Restore in Skip's place on a skipped set")
        tap("Restore set")
        expect("Restored set W1")
        expect("0 of 19")
        expectValue(header, "Expanded, 0 of 6 sets")

        // Skipped again, the glyph where the check was restores it with a tap.
        drag(expect("change set type"), by: 270)
        expect("0 of 18")
        setCell("restore").tap()
        expect("0 of 19")
        XCTAssertTrue(setCell("restore").waitForNonExistence(timeout: 5))

        // With every other set logged, a skipped set counts as done: the exercise is finished and closes.
        drag(expect("change set type"), by: 270)
        // The rest bar covers the bottom of the screen once a set is logged, so bring the sets up clear of it first.
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -180)))
        for _ in 0..<5 { tap("Complete w") }
        expect("5 of 18")
        expectValue(expect("Expand Bench press"), "Collapsed, 5 of 5 sets, 1 skipped")
    }

    func testCheckingASetWithNoWeightAsksForTheWeightFirst() {
        launch()
        startWorkout()
        // An exercise swapped in that has never been done has no weight yet.
        expect("Expand Overhead press").swipeRight()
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
        expect("Expand Overhead press").swipeRight()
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

    func testHeaderSwipeRightLinksWithTheExerciseAboveAndUndoUnlinks() {
        launch()
        startWorkout()
        // Link Overhead press with Bench press above it: the two are a superset, and the strip now offers Unlink.
        expect("Expand Overhead press").swipeRight()
        tap("Link Overhead press with Bench press")
        expect("Linked with Bench press")
        expect("Expand Overhead press").swipeRight()
        expect("Unlink Overhead press")
        // A tap on the row shuts the strip.
        expect("Expand Overhead press").tap()
        expectGone("Unlink Overhead press")
        // Undo, from the pill, leaves it unlinked again.
        tap("notice.undo")
        expect("Expand Overhead press").swipeRight()
        expect("Link Overhead press with Bench press")
        // The first exercise has nothing above it to link with.
        expect("Expand Bench press").swipeRight()
        expect("Swap Bench press")
        XCTAssertFalse(element("Link Bench press").exists)
    }

    /// Waits for an element's label to hold, or stop holding, the text.
    private func expectLabel(_ element: XCUIElement, holds text: String, _ holds: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: holds ? "label CONTAINS %@" : "NOT (label CONTAINS %@)", text), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 5), .completed, "Expected a label \(holds ? "with" : "without") \"\(text)\"", file: file, line: line)
    }

    func testLastTimesNoteCopiesIntoTodaysNoteOnATap() {
        launch()
        startWorkout()
        // The last Push workout left a note on Overhead press. It shows under today's empty note.
        tap("Expand Overhead press")
        let last = setCell("lastNote"), field = setCell("noteField")
        XCTAssertTrue(last.waitForExistence(timeout: 5), "Expected last time's note on the card")
        expectLabel(last, holds: "Elbows under the bar")
        // A tap copies it into today's note, and the line goes, since today's note now says it.
        last.tap()
        expect("Copied last note")
        expectValue(field, "Elbows under the bar. Last set was a grind.")
        XCTAssertTrue(last.waitForNonExistence(timeout: 5))
        // Undo empties today's note and the line is back.
        tap("notice.undo")
        expectValue(field, "Elbows under the bar. Last set was a grind.", differs: true)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
    }

    func testHoldingTodaysNotePinsItUnderThePinnedNote() {
        launch()
        startWorkout(collapsed: false)
        // Bench press has a note pinned to this day's plan.
        let pinned = setCell("pinned"), field = setCell("noteField")
        XCTAssertTrue(pinned.waitForExistence(timeout: 5))
        expectLabel(pinned, holds: "Pause the first rep.")
        // Write today's note and put the keyboard away.
        field.tap()
        app.typeText("Seat 4")
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() } else { app.typeText("\n") }
        expectValue(field, "Seat 4")
        // Holding it pins it: a new line under the pinned note, which stays, and today's note is empty again.
        field.press(forDuration: 1.2)
        expect("Undo, Pinned note")
        expectLabel(pinned, holds: "Seat 4")
        expectLabel(pinned, holds: "Pause the first rep.")
        expectValue(field, "Seat 4", differs: true)
        // Undo unpins it and puts today's note back.
        tap("notice.undo")
        expectLabel(pinned, holds: "Seat 4", false)
        expectValue(field, "Seat 4")
    }

    func testATapOnThePinnedNoteEditsItAndLeavesLastTimesNoteAlone() {
        launch()
        startWorkout()
        // Overhead press shows last time's note; pin today's note so its pinned line sits under that one.
        tap("Expand Overhead press")
        let last = setCell("lastNote"), field = setCell("noteField"), pinned = setCell("pinned")
        XCTAssertTrue(last.waitForExistence(timeout: 5), "Expected last time's note on the card")
        field.tap()
        app.typeText("Seat 4")
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() } else { app.typeText("\n") }
        expectValue(field, "Seat 4")
        field.press(forDuration: 1.2)
        expectLabel(pinned, holds: "Seat 4")
        XCTAssertTrue(last.exists, "Expected last time's note to stay above the pinned line")
        // A tap on the pinned line makes it a field to type in; last time's note is not copied into today's.
        pinned.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "Expected the pinned line to become a field")
        XCTAssertFalse(element("Copied last note").exists)
        expectValue(field, "Elbows under the bar. Last set was a grind.", differs: true)
    }

    func testAnExercisesSetupLineShowsOnItsCardAndAHoldOpensItsEditor() {
        launch()
        startWorkout()
        // Cable lateral raise has a setup line, shown under its equipment, weight, and rest.
        tap("Expand Cable lateral raise")
        let setup = expect("exercise.setup")
        expectLabel(setup, holds: "Pulley at the bottom")
        // Holding the line opens its editor.
        setup.press(forDuration: 1.2)
        expect("setup.field")
        tap("setup.done")
        expectGone("setup.field")
        // The rest time just above keeps its own hold: rest settings, not the setup editor.
        expect("Rest between sets, 1:00").press(forDuration: 1.2)
        expect("Between sets")
        XCTAssertFalse(element("setup.field").exists)
    }

    func testHoldingTheColumnNamesShowsRPEOnlyWhereASetHasOne() {
        launch()
        startWorkout(collapsed: false)
        // Bench press plans no RPE. Its column shows until the hold chooses Only When Used.
        let heading = expect(".columns")
        XCTAssertTrue(heading.staticTexts["RPE"].exists)
        heading.press(forDuration: 1.2)
        tap("Show Only When Used")
        XCTAssertTrue(heading.staticTexts["RPE"].waitForNonExistence(timeout: 5), "Expected Bench press's RPE column to go")
        // The same hold brings it back.
        heading.press(forDuration: 1.2)
        tap("Always Show")
        XCTAssertTrue(heading.staticTexts["RPE"].waitForExistence(timeout: 5), "Expected Bench press's RPE column back")
    }

    func testHoldingThePlatesChoosesALiftsBar() {
        launch()
        startWorkout(collapsed: false)
        // Bench press's first set on the weight keypad: plates per side on the 45 lb bar in Settings.
        tap(".weight")
        let plates = expect("number.plates")
        expectLabel(plates, holds: "per side")
        expectLabel(plates, holds: " bar", false)
        // Holding the plates picks the lift's own bar, which the line then names.
        plates.press(forDuration: 1.2)
        app.buttons["35 lb"].tap()
        expectLabel(plates, holds: "35 lb bar")
        plates.press(forDuration: 1.2)
        app.buttons["Settings Bar, 45 lb"].tap()
        expectLabel(plates, holds: " bar", false)
    }

    func testRenamingAMuscleRelabelsItAndUndoPutsItBack() {
        launch()
        openMuscleSets()
        let row = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        // A swipe right shows Rename inside Move.
        drag(row, by: 110, from: 0.2)
        tap("Rename Biceps")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "Biceps brachii")
        // iOS lists an alert's buttons twice in its accessibility tree.
        app.alerts.buttons["Rename"].firstMatch.tap()
        expect("muscles.muscle.Biceps Brachii")
        expectUndo("Renamed Biceps to Biceps Brachii")
        tap("notice.undo")
        expectGone("Biceps Brachii")
        expect("muscles.muscle.Biceps")
    }

    func testHoldingAnExerciseInThePickerEditsIt() {
        launch()
        startWorkout()
        expect("Expand Overhead press").swipeRight()
        tap("Swap Overhead press")
        tap("exercise.search")
        app.typeText("Seated dumbbell")
        // A hold opens the exercise's editor over the picker; a tap still picks.
        expect("Seated dumbbell press").press(forDuration: 1.2)
        let editor = app.navigationBars["Edit Exercise"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        // An existing exercise's editor keeps its edits and closes with Done.
        editor.buttons["Done"].tap()
        XCTAssertTrue(editor.waitForNonExistence(timeout: 5))
        tap("Seated dumbbell press")
        expect("Collapse Seated dumbbell press")
    }

    func testHoldingAMuscleSetsItsOwnWeeklyTarget() {
        launch()
        openMuscleSets()
        let row = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.press(forDuration: 1.2)
        // Biceps starts at the default, 10 to 20 sets a week.
        let low = app.textFields["Low"], high = app.textFields["High"]
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        XCTAssertEqual(low.value as? String, "10"); XCTAssertEqual(high.value as? String, "20")
        // Typing 14 into High passes through 1 without moving Low.
        low.tap(); low.typeText("6")
        high.tap(); high.typeText("14")
        XCTAssertEqual(low.value as? String, "6"); XCTAssertEqual(high.value as? String, "14")
        tap("muscles.lifts.done")
        // Setting a target turns the bands on, and the row reads it.
        let reads = { (text: String, holds: Bool) in
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: holds ? "value CONTAINS %@" : "NOT (value CONTAINS %@)", text), object: row)
            XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 5), .completed, "Expected Biceps \(holds ? "to read" : "not to read") \"\(text)\"")
        }
        reads("target 6 to 14 sets a week", true)
        // No Target clears it.
        row.press(forDuration: 1.2)
        tap("muscles.target.none")
        XCTAssertEqual(low.value as? String, "None")
        tap("muscles.lifts.done")
        reads("target", false)
    }

    func testSettingsChoosesTheAppIcon() {
        launch()
        app.tabBars.buttons["Settings"].tap()
        tap("settings.appIcon")
        let standard = expect("appIcon.DeepBlue"), navy = expect("appIcon.Navy")
        let selected = { (icon: XCUIElement, holds: Bool) in
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == %@", NSNumber(value: holds)), object: icon)
            XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 8), .completed, "Expected \(icon) \(holds ? "" : "not ")to be selected")
        }
        selected(standard, true)
        navy.tap()
        // iOS says the icon changed in an alert of its own.
        dismissIconAlert()
        selected(navy, true); selected(standard, false)
        standard.tap()
        dismissIconAlert()
        selected(standard, true)
    }

    private func dismissIconAlert() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for alerts in [app.alerts, springboard.alerts] where alerts.buttons["OK"].firstMatch.waitForExistence(timeout: 3) {
            alerts.buttons["OK"].firstMatch.tap(); return
        }
    }

    func testSavedDaySwipeSwapsAndRemovesWithUndo() {
        launch()
        app.swipeUp()
        tap("train.day.")
        let header = expect("Collapse Barbell row")
        XCTAssertLessThan(expect("train.start").frame.minY, header.frame.minY, "Start Workout sits above the day's exercises")

        header.swipeRight()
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

        // A thumb-length swipe across the middle of the days, as a lifter would make it; a day cell alone is
        // narrower than the distance that turns the month.
        func swipeDays(_ dx: CGFloat) {
            let middle = month.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 150))
            middle.press(forDuration: 0, thenDragTo: middle.withOffset(CGVector(dx: dx, dy: 0)), withVelocity: .fast, thenHoldForDuration: 0)
        }
        // A swipe right on the days shows the month before, and a swipe left comes back.
        swipeDays(220)
        expectValue(month, thisMonth, differs: true)
        swipeDays(-220)
        expectValue(month, thisMonth)

        // From another month, a tap on the title returns to this one.
        swipeDays(220)
        swipeDays(220)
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
        // The day opens on its first exercise: a warm-up, then four working sets. Each set is named by its badge.
        let warmup = expect("Warm-up, set W1, change set type")
        warmup.press(forDuration: 0.8, thenDragTo: expect("Working, set 2, change set type"))
        // The warm-up is no longer first, and a working set is.
        XCTAssertLessThan(expect("Working, set 1, change set type").frame.minY, expect("Warm-up, set W1, change set type").frame.minY)
    }

    func testHoldAndDragReordersSetsInAWorkout() {
        launch()
        startWorkout(collapsed: false)
        // Log the first working set so it can be told from the others, then drag its number onto the third.
        tap("Complete working set 1")
        expect("Undo working set 1")
        expect("Working, set 1, change set type").press(forDuration: 0.8, thenDragTo: expect("Working, set 3, change set type"))
        // The logged set is now the third working set, and the first is one still to do.
        expect("Undo working set 3")
        expect("Complete working set 1")
    }

    func testGestureHintsRetireWhenTheGestureIsUsedOrClosed() {
        launch()
        startWorkout()
        // Swipes are taught by motion, so they have no line; one line for a hold shows at a time.
        expect("hint.reps")
        XCTAssertFalse(element("hint.swipe").exists)
        XCTAssertFalse(element("hint.sets").exists)
        // Closing a line retires it and the next takes its place.
        tap("hint.close")
        expectGone("hint.reps")
        expect("hint.weight")
        // Using the hold retires its line too: holding a weight opens its settings.
        tap("Expand Bench press")
        // A set's weight box, not the hint line about it (hint.weight).
        let weightBox = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'workout.' AND identifier ENDSWITH '.weight'")).firstMatch
        XCTAssertTrue(weightBox.waitForExistence(timeout: 5))
        weightBox.press(forDuration: 1.2)
        expect("load.rule")
        app.buttons["Done"].firstMatch.tap()
        expectGone("hint.weight")
        expect("hint.badge")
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
        #if targetEnvironment(simulator)
        // A clean test simulator asks about this app on the first Live Activity.
        if board.staticTexts["Allow Live Activities from Setform?"].exists {
            board.buttons["Allow"].firstMatch.tap()
        }
        #endif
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
        // A new library is in the region's unit, and the weights it imports are too, so only the number is checked.
        let newer = benchWeight(in: "Imported program (2)")
        XCTAssertTrue(newer.hasPrefix("Working sets, 45 "), newer)
        launch(["--data-directory", directory])
        let older = benchWeight(in: "Imported program")
        XCTAssertTrue(older.hasPrefix("Working sets, 40 "), older)
    }

    func testLoggedSetSurvivesTheAppBeingKilled() {
        let directory = NSTemporaryDirectory() + "setform-uitest-" + UUID().uuidString
        launch(["--data-directory", directory])
        startWorkout(collapsed: false)
        // The first warm-up slides sideways to demonstrate swipes on a fresh install.
        tap("Complete working set 1")
        expect("1 of 11")
        // Killed with no chance to tidy up: the set must already be on disk.
        app.terminate()
        launch(["--data-directory", directory])
        tap("workout.resume")
        expect("1 of 11")
        expect("Undo working set 1")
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
