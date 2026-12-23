import XCTest
import UIKit

/// Drives the built app through the flows a lifter depends on. Most tests use the in-memory
/// showcase library. Tests that need to relaunch use their own data directories.
final class CoreFlowTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    override func tearDown() {
        if let run = testRun, run.failureCount + run.unexpectedExceptionCount > 0, app.state == .runningForeground {
            add(XCTAttachment(screenshot: app.screenshot()))
        }
        super.tearDown()
    }

    private func launch(_ arguments: [String] = ["--showcase"], environment: [String: String] = [:]) {
        // A Live Activity can already have started the app without the test's launch arguments.
        if app.state != .notRunning { app.terminate() }
        // A test takes longer than a lifter between a change and its Undo.
        app.launchArguments = arguments + ["--undo-seconds", "60"]
        app.launchEnvironment = environment
        app.launch()
        // A background launch between terminate and launch can still win on a fresh install.
        // Verify the sample library before interacting with it. An import opens over Train.
        if arguments.contains("--showcase"), environment["SETFORM_IMPORT_CSV"] == nil {
            let program = app.buttons["train.program"].firstMatch
            func isShowcase() -> Bool { program.waitForExistence(timeout: 10) && program.label.contains("Push Pull Legs") }
            if !isShowcase() {
                app.terminate()
                app.launch()
                XCTAssertTrue(isShowcase(), "Expected the showcase library on Train")
            }
        }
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
    /// The undo pill, found by its identifier: a search of every element by label can time out while a sheet closes.
    private func expectUndo(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let pill = app.buttons["notice.undo"]
        XCTAssertTrue(pill.waitForExistence(timeout: 10), "Expected the undo pill", file: file, line: line)
        XCTAssertEqual(pill.label, "Undo, \(text)", file: file, line: line)
    }
    /// Starts at `from` of the way across the element, to keep long swipes on screen.
    private func drag(_ element: XCUIElement, by distance: CGFloat, from: CGFloat = 0.5) {
        let start = element.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: distance, dy: 0)))
    }

    /// Move a lower row clear of the rest bar or bring the next part of a form onscreen.
    /// A short drag keeps nearby rows visible for the next interaction.
    private func moveRowsUp() {
        let start = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -200)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
    }
    private func moveRowsDown() {
        let start = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.43))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 184)),
                    withVelocity: .slow, thenHoldForDuration: 0.2)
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

    /// On iPad the floating tabs can sit outside the tab bar in the accessibility tree.
    private func selectTab(_ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let tab = app.buttons[title].firstMatch
        // Scrolling down a long form can leave only the selected tab visible.
        if !tab.exists {
            let current = app.tabBars.buttons.firstMatch
            if current.exists, current.value as? String == "Collapsed" { current.tap() }
        }
        XCTAssertTrue(tab.waitForExistence(timeout: 15), "Expected tab \(title)", file: file, line: line)
        tab.tap()
    }

    /// A form can expose the whole row as the switch, including the margin past the thumb.
    private func tapSwitch(_ control: XCUIElement) {
        let inset = min(44, control.frame.width / 2)
        control.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -inset, dy: 0)).tap()
    }

    private func leaveSavedWorkout() {
        // The cover display puts Back beside the tabs. The first toolbar button there is Edit.
        let back = app.buttons["BackButton"].firstMatch
        if back.exists { back.tap() }
        else { app.navigationBars.buttons.element(boundBy: 0).tap() }
        expect("train.start")
    }

    private func background(file: StaticString = #filePath, line: UInt = #line) {
        XCUIDevice.shared.press(.home)
        // Home can leave the app in front on the cover display. Switch apps in that case.
        if !app.wait(for: .runningBackground, timeout: 2), app.state == .runningForeground {
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        }
        XCTAssertTrue(app.state == .runningBackgroundSuspended || app.wait(for: .runningBackground, timeout: 10),
                      "Expected the app to enter the background", file: file, line: line)
    }

    private func backgroundAndTerminate(file: StaticString = #filePath, line: UInt = #line) {
        background(file: file, line: line)
        app.terminate()
    }

    private func openMuscleSets() {
        selectTab("Progress")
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
        selectTab("Progress")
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
        selectTab("Progress")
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

    func testHoldingAnAreaAddsAMuscleToItAndRearDeltsStartInBack() {
        launch()
        openMuscleSets()
        // Rear delts count with the back: Back's fold hides them.
        let back = element("muscles.fold.Back"), rear = "muscles.muscle.Rear Delts", side = "muscles.muscle.Side Delts"
        for _ in 0..<6 where !back.isHittable { app.swipeUp() }
        expect(rear)
        back.tap()
        expectGone(rear)
        back.tap()
        expect(rear)
        // Back's hold ends with Add Muscle, which lists the muscles in other areas, not Back's own.
        element("muscles.area.Back").press(forDuration: 1.2)
        // It follows Back's lifts: a drag up the list opens the sheet to its full height and scrolls to it. (A quick
        // swipe leaves a half-height sheet where it is.)
        let lift = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'muscles.lift.'")).firstMatch
        XCTAssertTrue(lift.waitForExistence(timeout: 5))
        let add = app.buttons["muscles.addMuscle"].firstMatch
        for _ in 0..<4 where !add.exists || !add.isHittable {
            let start = lift.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -300)), withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        add.tap()
        expect("muscles.add.Side Delts")
        XCTAssertFalse(element("muscles.add.Lats").exists, "Expected Back's own muscles left out")
        XCTAssertFalse(element("muscles.add.Rear Delts").exists, "Expected Rear Delts already in Back")
        tap("muscles.add.Side Delts")
        expectUndo("Moved Side Delts to Back")
        // Side Delts now folds away with Back.
        for _ in 0..<6 where !back.isHittable { app.swipeUp() }
        back.tap()
        expectGone(side)
        back.tap()
        expect(side)
        // Undo puts it back under Shoulders.
        tap("notice.undo")
        let shoulders = element("muscles.fold.Shoulders")
        for _ in 0..<6 where !shoulders.isHittable { app.swipeUp() }
        shoulders.tap()
        expectGone(side)
        shoulders.tap()
        expect(side)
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

        // After a swap the cover display can report the header behind the toolbar as hittable.
        let bench = expect("Expand Bench press")
        let titleBottom = expect("workout.finish").frame.maxY + 12
        for _ in 0..<3 where !bench.isHittable || bench.frame.minY < titleBottom { moveRowsDown() }
        XCTAssertGreaterThanOrEqual(bench.frame.minY, titleBottom)
        bench.tap()
        expect("Collapse Bench press")
        setCell("complete").tap()
        expect("1 of 19")
        tap("rest.skip")

        // The finish sheet times the workout from its start, not from when the screen was first drawn.
        tap("workout.finish")
        XCTAssertTrue(app.staticTexts["Duration"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["0 s"].exists, "Expected the workout's duration on the finish sheet")
        // Finish opens the saved workout, which compares it with the last Push day and lists the changes from the
        // plan: the swap, and the planned exercises left with nothing done.
        tap("workout.save")
        expect("history.compared")
        expect("Swapped Overhead press for Seated dumbbell press")
        expect("Left out Incline dumbbell press, Cable lateral raise, and Triceps pressdown")
        leaveSavedWorkout()

        selectTab("History")
        tap("Log")
        expect("4 changes from the plan")
    }

    func testSwapMidExerciseKeepsTheSetsDoneInView() {
        launch()
        startWorkout(collapsed: false)
        // Both warm-ups and two working sets checked, then a swap from the exercise's menu.
        tap("Complete warm-up set W1"); tap("rest.skip")
        tap("Complete warm-up set W2"); tap("rest.skip")
        tap("Complete working set 1"); tap("rest.skip")
        tap("Complete working set 2"); tap("rest.skip")
        expect("4 of 19")
        app.buttons["Options for Bench press"].firstMatch.tap()
        app.buttons["Swap Exercise"].firstMatch.tap()
        tap("exercise.search")
        app.typeText("Dumbbell bench")
        tap("Dumbbell bench press")
        // The sets done stay open where they were, above the exercise swapped in, past the moment a done card closes.
        expect("Collapse Dumbbell bench press")
        sleep(2)
        expect("Collapse Bench press")
        for label in ["Undo warm-up set W1", "Undo warm-up set W2", "Undo working set 1", "Undo working set 2"] { expect(label) }
        expect("4 of 19")

        // Swapped again from the swipe strip, they stay open above the next one.
        expect("Collapse Dumbbell bench press").swipeRight()
        tap("Swap Dumbbell bench press")
        tap("exercise.search")
        app.typeText("Seated dumbbell")
        tap("Seated dumbbell press")
        expect("Collapse Seated dumbbell press")
        sleep(2)
        expect("Collapse Bench press")
        for label in ["Undo warm-up set W1", "Undo warm-up set W2", "Undo working set 1", "Undo working set 2"] { expect(label) }
        expect("4 of 19")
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
        expectGone("rest.skip")
        // Undo brings the set back still logged, with the rest it started.
        tap("notice.undo")
        expect("1 of 19")
        expect("rest.skip")

        // Logging a set ends the chance to take back the change before it.
        let second = expect("Complete working set 2")
        for _ in 0..<2 where !second.isHittable || second.frame.maxY > app.frame.maxY - 120 { moveRowsUp() }
        XCTAssertTrue(second.isHittable)
        drag(second, by: -260)
        expect("notice.undo")
        tap("Complete working set 2")
        expectGone("notice.undo")
    }

    func testASwipeTowardItsEdgeClosesANoticeAndTheUndoPill() {
        launch(["--showcase", "--notice-seconds", "60"])
        startWorkout(collapsed: false)
        func pull(_ element: XCUIElement, by distance: CGFloat, fast: Bool = false) {
            let start = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            start.press(forDuration: fast ? 0 : 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: distance)), withVelocity: fast ? .fast : .slow, thenHoldForDuration: fast ? 0 : 0.1)
        }
        // A notice comes from the top, so it goes with a swipe up. A swipe down leaves it.
        tap("workout.options")
        tap("workout.saveAll")
        let notice = app.staticTexts["notice"].firstMatch
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        pull(notice, by: 60)
        XCTAssertTrue(notice.exists)
        pull(notice, by: -50)
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        // A flick up it closes it too, and the exercises under it stay where they are.
        tap("workout.options")
        tap("workout.saveAll")
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        let row = expect("Complete warm-up set W2").frame
        pull(notice, by: -110, fast: true)
        XCTAssertTrue(notice.waitForNonExistence(timeout: 5))
        XCTAssertEqual(expect("Complete warm-up set W2").frame.minY, row.minY, accuracy: 1)

        // The undo pill comes from the bottom. A swipe down on it closes it without undoing, and leaves the rest bar under it.
        tap(".complete")
        expect("rest.skip")
        drag(expect("Complete warm-up set W2"), by: -260)
        expect("1 of 18")
        let undo = app.buttons["notice.undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        pull(undo, by: -50)
        XCTAssertTrue(undo.exists)
        pull(undo, by: 12)
        XCTAssertTrue(undo.exists)
        expect("1 of 18")
        pull(undo, by: 50)
        XCTAssertTrue(undo.waitForNonExistence(timeout: 5))
        expect("1 of 18")
        expect("rest.skip")

        // A tap on the pill still undoes. The deleted set was the last warm-up.
        drag(expect("Complete working set 1"), by: -260)
        expect("1 of 17")
        tap("notice.undo")
        expect("1 of 18")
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

    // The simulator can report unknown at launch. Restoring that value leaves
    // the interface in the last orientation the test selected.
    @MainActor private var screenOrientation: UIDeviceOrientation {
        let reported = XCUIDevice.shared.orientation
        if reported.isLandscape || reported.isPortrait { return reported }
        return app.frame.width > app.frame.height ? .landscapeLeft : .portrait
    }

    @MainActor func testPullingTheTopBarDownMinimizesTheWorkout() {
        launch()
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        let orientation = screenOrientation
        defer { if tablet { XCUIDevice.shared.orientation = orientation } }
        if tablet {
            XCUIDevice.shared.orientation = orientation.isLandscape ? .portrait : .landscapeLeft
            launch()
        }
        startWorkout()
        checkWorkoutPull()
        tap("workout.resume")
        if tablet {
            XCUIDevice.shared.orientation = orientation
            checkWorkoutPull()
            tap("workout.resume")
        }
        tap("Minimize workout")
        expect("workout.resume")
    }

    private func checkWorkoutPull() {
        // A pull from the middle of the list should scroll, even in landscape.
        expect("workout.finish")
        moveRowsDown()
        XCTAssertTrue(element("workout.finish").isHittable)
        // On a cover display some bar items run down the side. Start beside Finish
        // at title height, even when the navigation bar's frame includes the side rail.
        let finish = expect("workout.finish")
        let left = finish.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0.5))
        let start = left.withOffset(CGVector(dx: (app.windows.firstMatch.frame.minX - finish.frame.minX) / 2, dy: 0))
        // A short flick or a mainly sideways drag across the title stays in the workout.
        for offset in [CGVector(dx: 0, dy: 22), CGVector(dx: 95, dy: 70)] {
            start.press(forDuration: 0.1, thenDragTo: start.withOffset(offset), withVelocity: .fast, thenHoldForDuration: 0)
            XCTAssertTrue(element("workout.finish").isHittable)
        }
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 170)))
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

    func testTypingWeightKeepsTheKeysUnderTheFinger() {
        launch()
        startWorkout(collapsed: false)
        setCell("weight").tap()
        let number = expect("number.value")
        let one = app.buttons["1"].firstMatch
        let original = one.frame.midY
        one.tap()
        XCTAssertEqual(number.value as? String, "1")
        XCTAssertEqual(one.frame.midY, original, accuracy: 1)
        app.buttons["5"].firstMatch.doubleTap()
        expectValue(number, "155")
        XCTAssertEqual(one.frame.midY, original, accuracy: 1)
        app.buttons["Backspace"].firstMatch.tap()
        XCTAssertEqual(number.value as? String, "15")
        XCTAssertEqual(one.frame.midY, original, accuracy: 1)
        app.buttons["Clear"].firstMatch.tap()
        XCTAssertEqual(one.frame.midY, original, accuracy: 1)
        for key in ["4", "9", "5", "Decimal point", "5"] { app.buttons[key].firstMatch.tap() }
        XCTAssertEqual(one.frame.midY, original, accuracy: 1)
        app.buttons["Clear"].firstMatch.tap()
        one.tap()
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        XCTAssertTrue(setCell("weight").label.contains("155"))
        expect("0 of 19")
    }

    func testClosingASwipeCannotCommitTheOppositeActionOrRemoveLoggedWork() {
        launch()
        startWorkout(collapsed: false)
        let check = setCell("complete")
        drag(check, by: -85)
        let remove = expect("Delete set")
        // An overshoot while closing the strip cannot skip a set.
        let close = remove.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .withOffset(CGVector(dx: -270, dy: 0))
        close.press(forDuration: 0.1, thenDragTo: close.withOffset(CGVector(dx: 290, dy: 0)))
        expectGone("Delete set")
        expectGone("Duplicate set")
        expect("0 of 19")
        check.tap()
        expect("1 of 19")
        drag(expect("Collapse Bench press"), by: -245, from: 0.95)
        expect("Remove Bench press")
        expect("1 of 19")
        XCTAssertFalse(element("Removed Bench press").exists)
    }

    private func assertTapSize(_ element: XCUIElement, minimumWidth: CGFloat = 44, minimumHeight: CGFloat = 44, file: StaticString = #filePath, line: UInt = #line) {
        // On a 3x display XCTest can subtract fractional screen coordinates to get 43.99999999999994.
        let frame = element.frame, roundoff: CGFloat = 1e-9
        XCTAssertGreaterThanOrEqual(frame.width, minimumWidth - roundoff, file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.height, minimumHeight - roundoff, file: file, line: line)
    }

    func testWarmupTypeAndPercentageHaveSeparateTouchTargets() {
        launch()
        startWorkout(collapsed: false)
        let badge = expect("Warm-up, set W1, change set type")
        let percent = app.buttons["50%"].firstMatch
        XCTAssertTrue(percent.waitForExistence(timeout: 5))
        // Stacked on a phone, the two share a row a little taller than a working set's: 44 wide, 28 or more tall.
        for target in [badge, percent] {
            assertTapSize(target, minimumHeight: 28)
            XCTAssertFalse(target.frame.intersects(setCell("weight").frame))
        }
        XCTAssertFalse(percent.frame.intersects(badge.frame))
        percent.tap()
        expectValue(expect("number.value"), "50")
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "105")
        expect("0 of 19")
    }

    func testWeightAndRepsTapsAndHoldsStaySeparate() {
        launch()
        startWorkout(collapsed: false)
        let load = expect("Working sets, 195 lb")
        XCTAssertGreaterThanOrEqual(load.frame.width, 40, "The working weight must not be clipped by the rest timers")
        let weight = setCell("weight"), reps = setCell("reps")
        for cell in [weight, reps] { assertTapSize(cell) }
        XCTAssertFalse(weight.frame.intersects(reps.frame))
        weight.press(forDuration: 0.8)
        expect("load.rule")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        reps.press(forDuration: 0.8)
        expect("reps.mode")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("0 of 19")
        weight.coordinate(withNormalizedOffset: CGVector(dx: 0.16, dy: 0.18)).tap()
        expect("number.value")
        XCTAssertFalse(element("load.rule").exists)
        app.buttons["Done"].firstMatch.tap()
        reps.coordinate(withNormalizedOffset: CGVector(dx: 0.82, dy: 0.8)).tap()
        expect("number.value")
        XCTAssertFalse(element("reps.mode").exists)
        app.buttons["1"].firstMatch.doubleTap()
        expectValue(element("number.value"), "11")
        app.buttons["Done"].firstMatch.tap()
        expect("1 of 19")
        XCTAssertTrue(reps.label.contains("11"))
    }

    func testWeightSettingsRetainsTheOpenDecimalAcrossRuleChanges() {
        launch()
        startWorkout(collapsed: false)
        setCell("weight").press(forDuration: 0.8)
        expect("load.rule")
        let rules = app.segmentedControls.buttons
        rules["Fixed"].firstMatch.tap()
        let number = expect("number.value")
        for key in ["1", "0", "5", "Decimal point"] { app.buttons[key].firstMatch.tap() }
        expectValue(number, "105.")
        rules["Percent"].firstMatch.tap()
        app.buttons["7"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(number, "75")
        rules["Fixed"].firstMatch.tap()
        expectValue(number, "105.")
        app.buttons["6"].firstMatch.tap()
        app.buttons["2"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(number, "105.625")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "105.625")
        expect("0 of 19")
    }

    func testSmallThumbMovementBetweenWeightAndRepsKeepsTheChosenField() {
        launch()
        startWorkout(collapsed: false)
        func touchEdge(_ field: String, trailing: Bool) {
            let cell = setCell(field)
            let edge = cell.coordinate(withNormalizedOffset: CGVector(dx: trailing ? 1 : 0, dy: 0.5))
            let start = edge.withOffset(CGVector(dx: trailing ? -6 : 6, dy: -3))
            let end = edge.withOffset(CGVector(dx: trailing ? -2 : 2, dy: 2))
            start.press(forDuration: 0.2, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0)
        }
        touchEdge("weight", trailing: true)
        XCTAssertEqual(expect("number.value").label, "Weight (lb)")
        app.buttons["1"].firstMatch.tap()
        app.buttons["0"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("0 of 19")
        touchEdge("reps", trailing: false)
        XCTAssertEqual(expect("number.value").label, "Reps")
        app.buttons["1"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        expectLabel(setCell("weight"), holds: "100")
        expectLabel(setCell("reps"), holds: "11")
    }

    @MainActor func testFastCorrectionsAndFractionalWeightsFollowTheSelectedSet() {
        launch()
        startWorkout(collapsed: false)
        setCell("weight").tap()
        let number = expect("number.value")
        app.buttons["1"].firstMatch.tap()
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Backspace"].firstMatch.doubleTap()
        expectValue(number, "1")
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Decimal point"].firstMatch.tap()
        // On iPad, resizing the sheet in the middle of a fractional plate must preserve the open decimal.
        let tablet = UIDevice.current.userInterfaceIdiom == .pad
        let orientation = screenOrientation
        if tablet { XCUIDevice.shared.orientation = orientation.isLandscape ? .portrait : .landscapeLeft }
        defer { if tablet { XCUIDevice.shared.orientation = orientation } }
        expectValue(number, "155.")
        app.buttons["6"].firstMatch.tap()
        app.buttons["2"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(number, "155.625")
        app.buttons["+5"].firstMatch.doubleTap()
        expectValue(number, "165.625")
        tap("Next Set")
        expectValue(number, "145")
        tap("Previous Set")
        expectValue(number, "165.625")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "165.625")
        XCTAssertGreaterThanOrEqual(setCell("weight").frame.width, 59.5, "The weight needs space for all three decimal places.")
        expect("0 of 19")
    }

    func testKilogramsWithADecimalCommaKeepTheirFractionAndStep() {
        launch(["--showcase", "-AppleLocale", "fr_FR"])
        selectTab("Settings")
        app.segmentedControls.buttons["kg"].firstMatch.tap()
        selectTab("Train")
        startWorkout(collapsed: false)
        setCell("weight").tap()
        let display = expect("number.value")
        for key in ["4", "2", "Decimal comma", "1", "2", "5"] {
            app.buttons[key].firstMatch.tap()
        }
        expectValue(display, "42,125")
        app.buttons["+2,5"].firstMatch.tap()
        expectValue(display, "44,625")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "44,625")
        setCell("weight").tap()
        expectValue(expect("number.value"), "44,625")
    }

    func testWorkoutAccessibilityAudit() throws {
        launch()
        func checkControls() throws {
            try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait])
        }
        try checkControls()
        startWorkout(collapsed: false)
        try checkControls()
        for field in ["weight", "reps"] {
            setCell(field).tap()
            expect("number.value")
            try checkControls()
            app.buttons["Done"].firstMatch.tap()
            expectGone("number.value")
        }
        expect("rest.skip")
        try checkControls()
    }

    private func enterAssistedThenWeightedPullUps() {
        launch()
        app.swipeUp()
        tap("train.day.")
        startWorkout()
        tap("Expand Pull-up")
        setCell("weight").tap()
        let display = expect("number.value")
        let sign = app.buttons["Change sign"].firstMatch
        sign.doubleTap()
        expectValue(display, "not set")
        sign.tap()
        for key in ["1", "2", "Decimal point", "5"] { app.buttons[key].firstMatch.tap() }
        expectValue(display, "-12.5")
        tap("Next Set")
        expectValue(display, "-12.5")
        sign.tap()
        expectValue(display, "12.5")
        tap("Previous Set")
        expectValue(display, "-12.5")
        app.buttons["5"].firstMatch.tap()
        expectValue(display, "-5")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("Working set 1, Added weight, −5")
        expect("Working set 2, Added weight, +12.5")
        expect("Working set 3, Added weight, +12.5")
    }

    func testSavedAssistanceDoesNotReplaceALaterAddedWeight() {
        enterAssistedThenWeightedPullUps()
        app.buttons["Options for Pull-up"].firstMatch.tap()
        app.buttons["Save to Plan"].firstMatch.tap()
        tap("workout.options")
        tap("workout.cancel")
        app.buttons["Cancel Workout"].firstMatch.tap()
        expect("train.start")
        app.swipeUp()
        tap("train.day.")
        startWorkout()
        tap("Expand Pull-up")
        tap("Working set 1, Added weight, −5")
        expect("number.value")
        for key in ["1", "0"] { app.buttons[key].firstMatch.tap() }
        expectValue(element("number.value"), "-10")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("Working set 1, Added weight, −10")
        expect("Working set 2, Added weight, +12.5")
        expect("Working set 3, Added weight, +12.5")
    }

    func testAssistanceAndAddedWeightFollowOnlyUntilTheNextEntry() {
        enterAssistedThenWeightedPullUps()
        // Today's 181.6 lb less 5 lb of assistance, for five reps. The live figure,
        // Finish and the saved workout must agree.
        tap("Working set 1, Reps")
        expect("number.value")
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("883 lb")
        tap("workout.finish")
        expect("workout.save")
        expect("883 lb")
        tap("workout.save")
        expect("history.edit")
        expect("883 lb")
    }

    func testSetDetailsKeepsAssistanceNegative() {
        launch()
        app.swipeUp()
        tap("train.day.")
        startWorkout()
        tap("Expand Pull-up")
        tap("Working, set 1, change set type")
        tap("Set Details")
        tap("Based on")
        tap("Fixed weight")
        let field = app.textFields.matching(NSPredicate(format: "label CONTAINS 'Weight'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        app.typeText("-12.5")
        expectValue(field, "-12.5")
        // On a cover display the editor's Done button can be on the side rail.
        // A second Done belongs to the keyboard and only resigns focus.
        app.buttons["Done"].firstMatch.tap()
        if !field.waitForNonExistence(timeout: 2) { app.buttons["Done"].firstMatch.tap() }
        expect("Working set 1, Added weight, −12.5")
        tap("Working, set 1, change set type")
        tap("Set Details")
        tap("plan.type")
        tap("Warm-up")
        expect("W1")
        tap("Added Weight")
        let value = expect("number.value")
        expectValue(value, "-12.5")
        app.buttons["5"].firstMatch.tap()
        expectValue(value, "-5")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        app.buttons["Done"].firstMatch.tap()
        expect("Warm-up set W1, Added weight, −5")
    }

    func testRepsNextConfirmsOnceAndPreviousOnlySaves() {
        launch()
        startWorkout(collapsed: false)
        setCell("reps").tap()
        let number = expect("number.value")
        XCTAssertTrue(app.buttons["Decimal point"].firstMatch.isEnabled)
        app.buttons["1"].firstMatch.doubleTap()
        expectValue(number, "11")
        // A second contact during one confirmation must not also log the next set's suggested count.
        app.buttons["Next Set"].firstMatch.doubleTap()
        expectValue(number, "3")
        app.buttons["7"].firstMatch.tap()
        tap("Previous Set")
        expectValue(number, "11")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        expect("Undo warm-up set W1")
        expect("Complete warm-up set W2")
        expect("Warm-up set W2, Reps, 7")
    }

    func testRepsTakeAPartRepAndRepTargetsHaveNoDecimalKey() {
        launch()
        startWorkout(collapsed: false)
        let reps = setCell("reps")
        reps.press(forDuration: 0.8)
        expect("reps.mode")
        XCTAssertFalse(app.buttons["Decimal point"].exists)
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        reps.tap()
        let number = expect("number.value")
        for key in ["8", "Decimal point", "5"] { app.buttons[key].firstMatch.tap() }
        expectValue(number, "8.5")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        XCTAssertTrue(reps.label.contains("8.5"))
    }

    func testClearingASuggestedCountDoesNotLogTheSetOrRefillIt() {
        launch()
        startWorkout(collapsed: false)
        // Below last time's load, a range set suggests the last count.
        tap("Working set 1, Weight")
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        let reps = expect("Working set 1, Reps")
        expectLabel(reps, holds: "when checked")
        reps.tap()
        let display = expect("number.value")
        app.buttons["Clear"].firstMatch.tap()
        expectValue(display, "not set")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("0 of 19")
        expectLabel(reps, holds: "when checked", false)
        reps.tap()
        expectValue(display, "not set")
        app.buttons["7"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        expect("Working set 1, Reps, 7")
    }

    func testUndoCheckKeepsAnExplicitCountEqualToTheSuggestion() throws {
        let directory = temporaryRoot().path
        let arguments = ["--showcase", "--data-directory", directory]
        launch(arguments)
        startWorkout(collapsed: false)
        tap("Working set 1, Weight")
        expect("number.value")
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        let reps = expect("Working set 1, Reps")
        expectLabel(reps, holds: "when checked")
        tap("Complete working set 1")
        expect("Undo working set 1")
        backgroundAndTerminate()
        launch(arguments)
        expect("workout.finish")
        tap("Undo working set 1")
        expect("0 of 19")
        expectLabel(reps, holds: "when checked")
        // Confirm the same suggestion again, then deliberately type the exact same number.
        tap("Complete working set 1")
        let undo = expect("Undo working set 1")
        reps.tap()
        let display = expect("number.value")
        let count = try XCTUnwrap(display.value as? String)
        XCTAssertNotNil(Int(count))
        for digit in count { app.buttons[String(digit)].firstMatch.tap() }
        expectValue(display, count)
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        undo.tap()
        expect("0 of 19")
        expect("Working set 1, Reps, \(count)")
        expectLabel(reps, holds: "when checked", false)
    }

    func testConfirmingRepsAsksForAClearedWeightBeforeLogging() {
        confirmRepsWithClearedWeight(swipe: false)
    }

    func testSwipingDownChangedRepsAsksForAClearedWeightBeforeLogging() {
        confirmRepsWithClearedWeight(swipe: true)
    }

    private func confirmRepsWithClearedWeight(swipe: Bool) {
        launch()
        startWorkout(collapsed: false)
        setCell("weight").tap()
        expect("number.value")
        app.buttons["Clear"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "not set")
        setCell("reps").tap()
        expect("number.value")
        app.buttons["8"].firstMatch.tap()
        if swipe {
            let title = app.navigationBars["Reps"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            title.press(forDuration: 0.1, thenDragTo: title.withOffset(CGVector(dx: 0, dy: 410)), withVelocity: .fast, thenHoldForDuration: 0.1)
            XCTAssertTrue(app.navigationBars["Reps"].waitForNonExistence(timeout: 5))
        } else {
            // A second tap through the transition must not dismiss the new weight prompt.
            app.buttons["Done"].firstMatch.doubleTap()
        }
        expectValue(expect("number.value"), "not set")
        XCTAssertTrue(app.buttons["Decimal point"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Done"].firstMatch.isEnabled)
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.isEnabled)
        app.buttons["9"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(element("number.value"), "95")
        XCTAssertTrue(app.buttons["Done"].firstMatch.isEnabled)
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "95")
        expectLabel(setCell("reps"), holds: "8")
        expect("Undo warm-up set W1")
        expect("1 of 19")
    }

    func testInvalidRepRangeNeedsAValidTargetBeforeSaving() {
        launch()
        startWorkout(collapsed: false)
        expect("Working set 1, Reps").press(forDuration: 0.8)
        expect("reps.mode")
        let done = app.buttons["Done"].firstMatch
        app.buttons["1"].firstMatch.doubleTap()
        XCTAssertFalse(done.isEnabled)
        tap("Exact")
        XCTAssertFalse(done.isEnabled)
        app.buttons["7"].firstMatch.tap()
        XCTAssertTrue(done.isEnabled)
        done.tap()
        expectGone("reps.mode")
        expect("Working set 1, Reps, 7")
        expect("Working set 2, Reps, 7")
        expect("0 of 19")
    }

    func testManualRepSettingsKeepNextAndDoneFromCheckingSets() {
        launch()
        selectTab("Settings")
        for name in ["settings.completeOnReps", "settings.fillReps"] {
            let toggle = app.switches[name].firstMatch
            for _ in 0..<6 where !toggle.isHittable { app.swipeUp(velocity: .slow) }
            XCTAssertTrue(toggle.isHittable)
            tapSwitch(toggle)
            expectValue(toggle, "0")
        }
        selectTab("Train")
        startWorkout(collapsed: false)
        tap("Working set 1, Weight")
        expect("number.value")
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        tap("Working set 1, Reps")
        let display = expect("number.value")
        expectValue(display, "not set")
        app.buttons["7"].firstMatch.tap()
        tap("Next Set")
        expectValue(display, "not set")
        app.buttons["8"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("0 of 19")
        expect("Working set 1, Reps, 7")
        expect("Working set 2, Reps, 8")
        tap("Complete working set 1")
        expect("1 of 19")
        expect("Working set 1, Reps, 7")
    }

    func testNextOnRepsFollowsTheSupersetToItsPartner() {
        launch()
        startWorkout()
        expect("Expand Overhead press").swipeRight()
        tap("Link Overhead press with Bench press")
        expect("Linked with Bench press")
        tap("Expand Bench press")
        tap("Working set 1, Weight")
        expect("number.value")
        app.buttons["Clear"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        tap("Working set 1, Reps")
        expect("number.value")
        app.buttons["7"].firstMatch.tap()
        tap("Next Set")
        // Fill the missing load without leaving the superset or logging a second
        // bench set. The next keypad should be for the partner's reps.
        XCTAssertEqual(expect("number.value").label, "Weight (lb)")
        for key in ["1", "9", "5"] { app.buttons[key].firstMatch.tap() }
        tap("Next Set")
        XCTAssertEqual(expect("number.value").label, "Reps")
        app.buttons["9"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("2 of 19")
        expect("Collapse Bench press")
        expect("Working set 1, Weight, 195")
        expect("Working set 1, Reps, 7")
        tap("Expand Overhead press")
        expect("Working set 1, Reps, 9")
    }

    func testNextOnRepsStaysWithASetOutOfTheSuperset() {
        launch()
        startWorkout()
        expect("Expand Overhead press").swipeRight()
        tap("Link Overhead press with Bench press")
        expect("Linked with Bench press")
        tap("Expand Bench press")
        tap("Working, set 1, change set type")
        tap("Leave Superset")
        expectUndo("Set 1 left the superset")
        XCTAssertEqual(expect("Working, set 1, change set type").value as? String, "Out of superset")
        tap("Working set 1, Reps")
        expect("number.value")
        app.buttons["8"].firstMatch.tap()
        tap("Next Set")
        // Bench set 1 was done on its own, so the round starts with bench set 2, not the overhead press.
        XCTAssertEqual(expect("number.value").label, "Reps")
        app.buttons["9"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        // Set 2 is in the round, which moves on to the overhead press.
        expect("Collapse Overhead press")
        // The overhead press scrolls to the top, which takes the bench press's name under the top bar.
        let bench = element("Expand Bench press")
        for _ in 0..<4 where bench.frame.minY < 120 { app.swipeDown() }
        bench.tap()
        expect("Working set 1, Reps, 8")
        expect("Working set 2, Reps, 9")
    }

    func testNextOnRepsOpensTimeForACardioPartner() {
        let directory = temporaryRoot().path
        launch(["--data-directory", directory, "-AppleLocale", "en_US"])
        app.swipeUp()
        tap("train.day.")
        startWorkout()
        expect("Expand Run").swipeRight()
        tap("Link Run with Romanian deadlift")
        expect("Linked with Romanian deadlift")
        tap("Expand Romanian deadlift")
        tap("Working set 1, Reps")
        let display = expect("number.value")
        app.buttons["9"].firstMatch.tap()
        tap("Next Set")
        expectValue(display, "20:00")
        XCTAssertEqual(display.label, "Time")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 9")
        expect("Collapse Run")
        app.terminate()
    }

    func testWeightKeypadDragAcrossKeysAndInvalidCancellationDoNotSave() {
        launch()
        startWorkout(collapsed: false)
        let cell = setCell("weight")
        let initial = cell.label
        cell.tap()
        let number = expect("number.value")
        let one = app.buttons["1"].firstMatch
        one.press(forDuration: 0.1, thenDragTo: app.buttons["2"].firstMatch)
        XCTAssertEqual(number.value as? String, "95", "Sliding across keys must cancel the original press")
        let center = one.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        center.press(forDuration: 0.1, thenDragTo: center.withOffset(CGVector(dx: 4, dy: 3)))
        expectValue(number, "1")
        // Finishing just inside the gap is a tap. Crossing it into another digit cancels.
        let boundary = one.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        let inside = boundary.withOffset(CGVector(dx: -4, dy: 0))
        inside.press(forDuration: 0.1, thenDragTo: boundary.withOffset(CGVector(dx: 2, dy: 0)))
        expectValue(number, "11")
        inside.press(forDuration: 0.1, thenDragTo: boundary.withOffset(CGVector(dx: 14, dy: 0)))
        expectValue(number, "11")
        app.buttons["Clear"].firstMatch.tap()
        let nine = app.buttons["9"].firstMatch
        for _ in 0..<3 { nine.doubleTap() }
        expectValue(number, "999999")
        XCTAssertFalse(app.buttons["Done"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Next Set"].firstMatch.isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        expectGone("number.value")
        XCTAssertEqual(cell.label, initial)
        expect("0 of 19")
    }

    func testSavedDayWeightOpensOnTheDisplayedPlateLoad() {
        launch(["--showcase", "-AppleLocale", "fr_FR"])
        app.swipeUp()
        tap("train.day.")
        let warmup = expect("Set W1, weight, 95")
        warmup.tap()
        let number = expect("number.value")
        expectValue(number, "95")
        app.buttons["9"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Decimal comma"].firstMatch.tap()
        app.buttons["2"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(number, "95,25")
        app.buttons["Done"].firstMatch.tap()
        expect("Set W1, weight, 95,25")
    }

    private func reachBottomKeys() -> XCUIElement {
        let zero = app.buttons["0"].firstMatch
        if !zero.exists || !zero.isHittable || zero.frame.maxY > app.frame.maxY { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(zero.isHittable, "Reach the last keypad row")
        XCTAssertGreaterThanOrEqual(zero.frame.intersection(app.frame).height, 44)
        return zero
    }

    private func openLargestTextField(_ field: String, holding: Bool = false) -> XCUIElement {
        launch(["--showcase", "-AppleLocale", "en_US", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        startWorkout(collapsed: false)
        let cell = setCell(field)
        for _ in 0..<7 where !cell.isHittable { app.swipeUp(velocity: .slow) }
        if holding { cell.press(forDuration: 0.8) } else { cell.tap() }
        return cell
    }

    func testLargestTextKeepsBothBoundsVisibleWhileEditingARepRange() {
        let reps = openLargestTextField("reps", holding: true)
        expect("reps.mode")
        app.segmentedControls.buttons["Range"].firstMatch.tap()
        tap("Maximum")
        let zero = reachBottomKeys()
        app.buttons["1"].firstMatch.tap()
        zero.tap()
        let minimum = expect("Minimum"), maximum = expect("Maximum")
        XCTAssertTrue(minimum.isHittable && maximum.isHittable)
        XCTAssertFalse(minimum.frame.intersects(maximum.frame))
        let step = app.buttons["+1"].firstMatch
        assertTapSize(step)
        XCTAssertLessThanOrEqual(expect("Exact").frame.maxY, step.frame.minY)
        app.buttons["Done"].firstMatch.tap()
        expectGone("reps.mode")
        expectLabel(reps, holds: "target 5–10")
        expect("Complete warm-up set W1")
    }

    func testLargestTextKeepsWeightVisibleWhileUsingTheBottomKeys() {
        let weight = openLargestTextField("weight")
        let display = expect("number.value")
        expectValue(display, "95")
        let zero = reachBottomKeys()
        XCTAssertTrue(display.isHittable)
        app.buttons["1"].firstMatch.tap()
        zero.doubleTap()
        app.buttons["Decimal point"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        expectValue(display, "100.5")
        XCTAssertTrue(display.isHittable)
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(weight, holds: "100.5")
        expect("Complete warm-up set W1")
    }

    func testLargestTextKeepsRepsVisibleWhileUsingTheBottomKeys() {
        let reps = openLargestTextField("reps")
        let display = expect("number.value")
        expectValue(display, "5")
        app.buttons["1"].firstMatch.tap()
        let zero = reachBottomKeys()
        zero.tap()
        expectValue(display, "10")
        XCTAssertTrue(display.isHittable, "Keep the count in view with the last keypad row")
        app.buttons["Backspace"].firstMatch.tap()
        expectValue(display, "1")
        zero.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(reps, holds: "Warm-up set W1, Reps, 10")
        expect("Undo warm-up set W1")
        for _ in 0..<4 where !element("1 of 19").exists { app.swipeDown() }
        expect("1 of 19")
    }

    func testLargerTextKeepsWeightAndRepsSeparate() {
        launch(["--showcase", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        startWorkout(collapsed: false)
        let weight = setCell("weight"), reps = setCell("reps")
        for _ in 0..<5 where !weight.isHittable || !reps.isHittable { app.swipeUp(velocity: .slow) }
        XCTAssertFalse(weight.frame.intersects(reps.frame))
        for (cell, initial) in [(weight, "95"), (reps, "5")] {
            assertTapSize(cell, minimumWidth: 80)
            cell.tap()
            let number = expect("number.value")
            expectValue(number, initial)
            app.buttons["Done"].firstMatch.tap()
            expectGone("number.value")
        }
        expect("1 of 19")
    }

    func testVerticalAndDiagonalDragsFromValuesScrollWithoutEditing() {
        launch()
        startWorkout(collapsed: false)
        for (field, dx, dy) in [("weight", 28.0, -140.0), ("reps", -55.0, 125.0)] {
            let cell = setCell(field)
            let y = cell.frame.midY
            let point = cell.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            point.press(forDuration: 0.1, thenDragTo: point.withOffset(CGVector(dx: dx, dy: dy)),
                        withVelocity: .slow, thenHoldForDuration: 0.2)
            XCTAssertGreaterThan((cell.frame.midY - y) * (dy > 0 ? 1 : -1), 35)
            XCTAssertFalse(element("number.value").exists)
            XCTAssertFalse(element("Delete set").exists)
            XCTAssertFalse(element("Duplicate set").exists)
        }
        expect("0 of 19")
    }

    func testDraggingAcrossTheKeypadNumberStepsTheWeight() throws {
        launch()
        startWorkout(collapsed: false)
        tap(".weight")
        let number = expect("number.value")
        let before = try XCTUnwrap(Double(number.value as? String ?? ""))
        drag(number, by: 20)
        XCTAssertEqual(Double(number.value as? String ?? ""), before)
        // A shorter, deliberate stroke counts once in either direction, even at different speeds.
        let start = number.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: start.withOffset(CGVector(dx: 36, dy: 0)),
                    withVelocity: .slow, thenHoldForDuration: 0.1)
        XCTAssertEqual(Double(number.value as? String ?? ""), before + 5)
        drag(number, by: -36)
        XCTAssertEqual(Double(number.value as? String ?? ""), before)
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
        // The workout and header counts update together. Another predicate wait can time
        // out fetching the accessibility tree even when the very first read is correct.
        XCTAssertEqual(header.value as? String, "Expanded, 0 of 5 sets, 1 skipped")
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
        XCTAssertEqual(header.value as? String, "Expanded, 0 of 6 sets")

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
        XCTAssertEqual(expect("Expand Bench press").value as? String, "Collapsed, 5 of 5 sets, 1 skipped")
    }

    func testClearingALoggedWeightNeedsACorrectionOrCancel() {
        launch()
        startWorkout(collapsed: false)
        let weight = setCell("weight")
        weight.tap()
        expect("number.value")
        app.buttons["1"].firstMatch.tap()
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        setCell("complete").tap()
        expect("1 of 19")
        weight.tap()
        expectValue(expect("number.value"), "155")
        app.buttons["Clear"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Done"].firstMatch.isEnabled)
        XCTAssertFalse(app.buttons["Next Set"].firstMatch.isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(weight, holds: "155")
        weight.tap()
        expect("number.value")
        app.buttons["Clear"].firstMatch.tap()
        app.buttons["1"].firstMatch.tap()
        app.buttons["6"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(weight, holds: "165")
        expect("1 of 19")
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
        XCTAssertFalse(app.buttons["Done"].firstMatch.isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        expectGone("number.value")
        expect("0 of 19")
        tap(".complete")
        expect("number.value")
        // Confirming a weight logs the set.
        app.buttons["5"].firstMatch.tap()
        app.buttons["0"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expect("1 of 19")
    }

    func testCorrectingLoggedMiniSetRepsRestoresAndEndsTheSameCluster() {
        launch()
        startWorkout()
        tap("Expand Overhead press")
        // The rest bar also says Done once a mini-set rest runs out.
        let done = app.buttons["number.done"].firstMatch
        setCell("weight").tap()
        expect("number.value")
        for key in ["1", "2", "5"] { app.buttons[key].firstMatch.tap() }
        done.tap()
        expectGone("number.value")
        // The sample library assigns Back-off to the second button.
        let add = setCell("quickAdd.2")
        for _ in 0..<4 where !add.isHittable { moveRowsUp() }
        add.press(forDuration: 1)
        app.buttons["MYO"].firstMatch.tap()
        expectLabel(add, holds: "MYO")
        add.tap()
        expect("0 of 24")
        func enter(_ reps: String) {
            let first = expect("MYO mini-set M1, Reps")
            for _ in 0..<4 where !first.isHittable { moveRowsUp() }
            first.tap()
            expect("number.value")
            app.buttons[reps].firstMatch.tap()
            done.tap()
            expectGone("number.value")
            expect("MYO mini-set M1, Reps, \(reps)")
        }
        enter("2")
        expect("1 of 21")
        tap("MYO mini-set M1, Weight")
        expect("number.value")
        for key in ["9", "5"] { app.buttons[key].firstMatch.tap() }
        done.tap()
        expectGone("number.value")
        enter("5")
        expect("1 of 24")
        expect("MYO mini-set M4, Reps, 5")
        expect("MYO mini-set M4, Weight, 95")
        enter("3")
        expect("1 of 21")
        expectGone("MYO mini-set M2, Reps")
    }

    func testRepeatedDropAddsFollowTheEnteredWeightWhenTheDayIsReopened() {
        launch()
        startWorkout()
        tap("Expand Overhead press")
        let firstWeight = setCell("weight")
        firstWeight.tap()
        expect("number.value")
        for digit in ["1", "2", "5"] { app.buttons[digit].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        let add = setCell("quickAdd.1")
        for count in [20, 21] {
            for _ in 0..<4 where !add.isHittable { moveRowsUp() }
            add.tap()
            expect("0 of \(count)")
        }
        func checkDrops(_ first: Int, _ second: Int) {
            expect("Working set 3, Weight, 125")
            expect("Drop set D1, Weight, \(first)")
            expect("Drop set D2, Weight, \(second)")
        }
        checkDrops(100, 80)
        let firstDrop = element("Drop set D1, Weight, 100")
        for _ in 0..<4 where !firstDrop.isHittable { moveRowsUp() }
        firstDrop.tap()
        expect("number.value")
        for digit in ["7", "5"] { app.buttons[digit].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        checkDrops(75, 60)
        let options = app.buttons["Options for Overhead press"].firstMatch
        for _ in 0..<4 where !options.isHittable { moveRowsDown() }
        XCTAssertTrue(options.isHittable)
        options.tap()
        app.buttons["Save to Plan"].firstMatch.tap()
        tap("workout.options")
        tap("workout.cancel")
        app.buttons["Cancel Workout"].firstMatch.tap()
        expect("train.start")
        startWorkout()
        tap("Expand Overhead press")
        checkDrops(75, 60)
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
        app.buttons["Cancel Workout"].firstMatch.tap()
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
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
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
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        done.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForNonExistence(timeout: 5))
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

    func testSwitchingToKilogramsOpensAndSavesTheWeightInKilograms() {
        launch()
        selectTab("Settings")
        app.segmentedControls.buttons["kg"].firstMatch.tap()
        selectTab("Train")
        startWorkout(collapsed: false)
        setCell("weight").tap()
        let display = expect("number.value")
        expectValue(display, "42.5")
        app.buttons["5"].firstMatch.tap()
        expectValue(display, "5")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "Weight, 5")
    }

    func testPlateCalculatorTypesABarOfItsOwn() {
        launch()
        selectTab("Settings")
        let open = {
            let calculator = self.app.buttons["settings.plateCalculator"].firstMatch
            for _ in 0..<8 where !calculator.isHittable { self.app.swipeUp() }
            calculator.tap()
        }
        open()
        let bar = app.textFields["Bar (lb)"].firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        expectValue(bar, "45")
        // 135 lb on the 45 lb bar is a 45 a side; on a 35 lb bar it is 45 + 5.
        expect("plates.perSide")
        expectLabel(element("plates.perSide"), holds: "45")
        bar.tap(); app.typeText("35")
        expectValue(bar, "35")
        expectLabel(element("plates.perSide"), holds: "45 + 5")
        // The calculator's bar is its own: Bar Weight in Settings stays as it was.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        expectValue(app.textFields["Bar Weight (lb)"].firstMatch, "45")
        // In kilograms the row types kilograms: 60 kg on a 15 kg bar is 20 + 2.5 a side.
        for _ in 0..<8 where !app.segmentedControls.buttons["kg"].firstMatch.isHittable { app.swipeDown() }
        app.segmentedControls.buttons["kg"].firstMatch.tap()
        open()
        let kilograms = app.textFields["Bar (kg)"].firstMatch
        XCTAssertTrue(kilograms.waitForExistence(timeout: 5))
        kilograms.tap(); app.typeText("15")
        expectValue(kilograms, "15")
        expectLabel(element("plates.perSide"), holds: "20 + 2.5")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let setting = app.textFields["Bar Weight (kg)"].firstMatch
        XCTAssertTrue(setting.waitForExistence(timeout: 5))
        XCTAssertNotEqual(setting.value as? String, "15")
    }

    func testRenamingAMuscleRelabelsItAndUndoPutsItBack() {
        launch()
        openMuscleSets()
        let row = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        let headline = element("muscles.headline")
        if !headline.label.contains("Biceps") { row.tap() }
        expectLabel(headline, holds: "Biceps")
        // A swipe right shows Rename inside Move.
        drag(row, by: 110, from: 0.2)
        tap("Rename Biceps")
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 6) + "Biceps brachii")
        // iOS lists an alert's buttons twice in its accessibility tree.
        // The keyboard can move the alert as the tap lands, so a tap that missed is made again.
        let rename = app.alerts.buttons["Rename"].firstMatch
        for _ in 0..<3 where rename.exists {
            rename.tap()
            if rename.waitForNonExistence(timeout: 3) { break }
        }
        expect("muscles.muscle.Biceps Brachii")
        expectLabel(headline, holds: "Biceps Brachii")
        expectUndo("Renamed Biceps to Biceps Brachii")
        tap("notice.undo")
        expectGone("Biceps Brachii")
        expectLabel(headline, holds: "Biceps")
        expect("muscles.muscle.Biceps").tap()
        XCTAssertFalse(headline.label.contains("Biceps"))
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
        app.buttons["Done"].firstMatch.tap()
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

    func testHoldingAnAreaSetsItsOwnWeeklyTarget() {
        launch()
        openMuscleSets()
        // Arms opens into its muscles, so its hold sets a target for the area as a whole.
        let row = element("muscles.area.Arms")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.press(forDuration: 1.2)
        // An area has no default: it starts with none.
        let low = app.textFields["Low"], high = app.textFields["High"]
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        XCTAssertEqual(low.value as? String, "None")
        low.tap(); low.typeText("20")
        high.tap(); high.typeText("30")
        XCTAssertEqual(low.value as? String, "20"); XCTAssertEqual(high.value as? String, "30")
        // The sheet still lists the area's lifts under the target.
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'muscles.lift.'")).firstMatch.exists)
        tap("muscles.lifts.done")
        // Setting it turns the bands on, and the area's row reads it.
        let reads = { (text: String, holds: Bool) in
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: holds ? "value CONTAINS %@" : "NOT (value CONTAINS %@)", text), object: row)
            XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 5), .completed, "Expected Arms \(holds ? "to read" : "not to read") \"\(text)\"")
        }
        reads("target 20 to 30 sets a week", true)
        // No Target clears it.
        row.press(forDuration: 1.2)
        tap("muscles.target.none")
        XCTAssertEqual(low.value as? String, "None")
        tap("muscles.lifts.done")
        reads("target", false)
    }

    func testHoldingAnAreaInVolumeSetsItsWeeklyVolumeTarget() {
        launch()
        openMuscleSets()
        // With Volume chosen, the hold sets a weekly volume target in the app's unit. Volume has no default.
        app.segmentedControls.buttons["Volume"].firstMatch.tap()
        let row = element("muscles.area.Arms")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.press(forDuration: 1.2)
        expect("Weekly Volume Target")
        XCTAssertFalse(element("Weekly Set Target").exists)
        let low = app.textFields["Low (lb)"], high = app.textFields["High (lb)"]
        XCTAssertTrue(low.waitForExistence(timeout: 5))
        XCTAssertEqual(low.value as? String, "None")
        low.tap(); low.typeText("2000")
        high.tap(); high.typeText("6000")
        XCTAssertEqual(low.value as? String, "2000"); XCTAssertEqual(high.value as? String, "6000")
        // The lifts are listed with their volume.
        let lift = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'muscles.lift.'")).firstMatch
        XCTAssertTrue(lift.exists)
        XCTAssertTrue(lift.label.contains(" lb"), "Expected \(lift.label) to give its volume")
        tap("muscles.lifts.done")
        // Setting it turns the bands on, and the area's row reads it.
        let reads = { (text: String, holds: Bool) in
            let waiting = XCTNSPredicateExpectation(predicate: NSPredicate(format: holds ? "value CONTAINS %@" : "NOT (value CONTAINS %@)", text), object: row)
            XCTAssertEqual(XCTWaiter().wait(for: [waiting], timeout: 5), .completed, "Expected Arms \(holds ? "to read" : "not to read") \"\(text)\"")
        }
        reads("target 2000 to 6000 lb a week", true)
        // It is apart from the area's set target, which it does not set.
        app.segmentedControls.buttons["Sets"].firstMatch.tap()
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        reads("target", false)
        // Back in Volume, No Target clears it.
        app.segmentedControls.buttons["Volume"].firstMatch.tap()
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        reads("target 2000 to 6000 lb a week", true)
        row.press(forDuration: 1.2)
        tap("muscles.target.none")
        XCTAssertEqual(low.value as? String, "None")
        tap("muscles.lifts.done")
        reads("target", false)
    }

    func testSettingsChoosesTheAppIcon() {
        launch()
        selectTab("Settings")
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

    func testADaysChangesWaitForItsNextWorkoutUntilSaved() {
        launch()
        // The next workout's day, opened from its title.
        let title = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Day 1 of")).firstMatch
        func openDay() {
            XCTAssertTrue(title.waitForExistence(timeout: 10))
            title.tap()
            // The first exercise opens with the day; closed, the ones after it are on screen.
            tap("Collapse Bench press")
            expect("Expand Bench press")
        }
        openDay()
        XCTAssertFalse(app.buttons["day.save"].exists, "Nothing to save on a day as saved")
        expect("Expand Overhead press").swipeLeft()
        tap("Remove Overhead press")
        expect("day.save")
        // Undo leaves the day as saved.
        tap("notice.undo")
        expect("Expand Overhead press")
        XCTAssertTrue(app.buttons["day.save"].waitForNonExistence(timeout: 5))
        expect("Expand Overhead press").swipeLeft()
        tap("Remove Overhead press")
        expect("day.save")

        // The workout starts without the exercise, and cancelling it leaves the change waiting on Train.
        tap("train.start")
        // Without its three sets; the day behind the workout is as saved.
        expect("0 of 16")
        tap("workout.options"); tap("workout.cancel")
        app.buttons["Cancel Workout"].firstMatch.tap()
        expect("train.program")
        XCTAssertTrue(app.staticTexts["Changed"].firstMatch.waitForExistence(timeout: 5) || title.label.contains("Changed"))
        XCTAssertFalse(app.staticTexts["Overhead press"].exists)

        // Finish offers to save it to the day; left off, the day goes back.
        startWorkout(collapsed: false)
        setCell("complete").tap()
        tap("workout.finish")
        XCTAssertEqual(app.switches["finish.saveDay"].firstMatch.value as? String, "0")
        app.buttons["Cancel"].firstMatch.tap()
        tap("workout.options"); tap("workout.cancel")
        app.buttons["Cancel Workout"].firstMatch.tap()

        // Discard Changes puts the day back, Undo brings the change back, and Save Day keeps it.
        openDay()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Options for ")).firstMatch.tap()
        app.buttons["Discard Changes"].firstMatch.tap()
        expect("Expand Overhead press")
        tap("notice.undo")
        expectGone("Expand Overhead press")
        tap("day.save")
        XCTAssertTrue(app.buttons["day.save"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        expect("train.program")
        XCTAssertFalse(app.staticTexts["Changed"].exists || title.label.contains("Changed"))
        XCTAssertFalse(app.staticTexts["Overhead press"].exists)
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
        selectTab("Settings")
        XCTAssertTrue(toggle.waitForExistence(timeout: 5))
        tapSwitch(toggle)
        selectTab("Train")
        expect("train.start")
        expectGone("train.summary")
        selectTab("Settings")
        tapSwitch(toggle)
        selectTab("Train")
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

    private func temporaryRoot() -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("setform-uitest-" + UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    #if targetEnvironment(simulator)
    // The simulator can share a disposable folder with the UI test runner.
    private func temporaryLibrary() throws -> URL {
        let folder = temporaryRoot().appendingPathComponent("Library", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func expectFailedWrite(in folder: URL, _ action: () -> Void) throws {
        let files = FileManager.default
        let moved = folder.deletingLastPathComponent().appendingPathComponent("Offline", isDirectory: true)
        try files.moveItem(at: folder, to: moved)
        try Data([0]).write(to: folder)
        action()
        let alert = app.alerts["Could not complete action"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        XCTAssertTrue(alert.buttons["OK"].isEnabled)
        alert.buttons["OK"].tap()
        XCTAssertTrue(alert.waitForNonExistence(timeout: 5))
        try files.removeItem(at: folder)
        try files.moveItem(at: moved, to: folder)
    }

    func testFailedSaveStaysOnFinishAndRetryWritesOneWorkout() throws {
        let folder = try temporaryLibrary()
        let file = folder.appendingPathComponent("training.json")
        func readWorkouts() throws -> [[String: Any]] {
            let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            return try XCTUnwrap(saved["sessions"] as? [[String: Any]])
        }
        launch(["--showcase", "--data-directory", folder.path, "-AppleLocale", "en_US"])
        startWorkout(collapsed: false)
        setCell("reps").tap()
        expect("number.value")
        app.buttons["1"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expect("1 of 19")
        tap("workout.finish")
        expect("workout.save")
        let before = try readWorkouts().count
        try expectFailedWrite(in: folder) { tap("workout.save") }
        XCTAssertFalse(element("history.edit").exists)
        expect("workout.save")
        app.buttons["workout.save"].firstMatch.doubleTap()
        expect("history.edit")
        let saved = try readWorkouts()
        XCTAssertEqual(saved.count, before + 1)
        let items = try XCTUnwrap(saved.last?["exercises"] as? [[String: Any]])
        let sets = try items.flatMap { try XCTUnwrap($0["sets"] as? [[String: Any]]) }.filter { $0["completedAt"] != nil }
        XCTAssertEqual(sets.count, 1)
        XCTAssertEqual(sets.first?["reps"] as? Int, 11)
        app.terminate()
    }

    func testFailedProgramImportKeepsThePreviewAndCanRetry() throws {
        let folder = try temporaryLibrary()
        let arguments = ["--showcase", "--data-directory", folder.path]
        let csv = "program,day,exercise\nImported Block,Day A,Bench press"
        launch(arguments, environment: ["SETFORM_IMPORT_CSV": csv])
        expect("csv.addAndLoad")
        try expectFailedWrite(in: folder) { tap("csv.addAndLoad") }
        tap("csv.addAndLoad")
        expect("Programs, Imported Block, 1 day")
        launch(["--data-directory", folder.path])
        expect("Programs, Imported Block, 1 day")
        app.terminate()
    }

    func testFailedDeleteKeepsTheWorkoutAndCanRetry() throws {
        let folder = try temporaryLibrary()
        launch(["--showcase", "--data-directory", folder.path])
        selectTab("History")
        tap("Log")
        let workout = expect("history.workout.").identifier
        tap(workout)
        tap("history.edit")
        let delete = app.buttons["Delete Workout"].firstMatch
        for _ in 0..<12 where !delete.isHittable { app.swipeUp(velocity: .fast) }
        func confirmDelete() {
            delete.tap()
            let alert = app.alerts["Delete this workout?"]
            XCTAssertTrue(alert.waitForExistence(timeout: 5))
            alert.buttons["Delete Workout"].tap()
        }
        try expectFailedWrite(in: folder) { confirmDelete() }
        XCTAssertTrue(delete.isHittable)
        confirmDelete()
        expectGone("history.edit")
        expect("history.workout.")
        XCTAssertFalse(element(workout).exists)
        app.terminate()
    }
    #endif

    func testHistoryWeightAndRepCorrectionsSurviveRelaunch() {
        let directory = temporaryRoot().path
        let arguments = ["--data-directory", directory, "-AppleLocale", "en_US"]
        launch(arguments)
        startWorkout(collapsed: false)
        tap("Complete warm-up set W1")
        tap("rest.skip")
        tap("workout.finish")
        tap("workout.save")
        tap("history.edit")
        let first = expect("history.set.")
        let identifier = first.identifier
        first.tap()
        let weight = app.textFields["Weight (lb)"].firstMatch
        XCTAssertTrue(weight.waitForExistence(timeout: 5))
        // Editing from the row label must focus the field and replace its original value.
        app.staticTexts["Weight (lb)"].firstMatch.tap()
        app.typeText("55.625")
        expectValue(weight, "55.625")
        app.staticTexts["Reps"].firstMatch.tap()
        app.typeText("11")
        expectValue(app.textFields["Reps"].firstMatch, "11")
        expectValue(weight, "55.625")
        // Leave while the last field still has focus. Saving cannot depend on navigating back first.
        backgroundAndTerminate()
        launch(arguments)
        selectTab("History")
        tap("Log")
        tap("history.workout.")
        tap("history.edit")
        expectLabel(expect(identifier), holds: "55.625")
        tap(identifier)
        expectValue(weight, "55.625")
        expectValue(app.textFields["Reps"].firstMatch, "11")
        app.terminate()
    }

    func testDeleteWorkoutIsInEditAndNotOnTheReadScreen() {
        launch()
        selectTab("History")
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
        selectTab("History")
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
        tap("train.program")
        tap("Open Push Pull Legs")
        app.staticTexts["Push"].firstMatch.tap()
        // Push opens on Bench press: warm-ups of 5 and 3 reps, then four working sets. Each set is named by its badge.
        expect("Set W1, rep target, 5")
        // A warm-up dropped among the working sets lands at the end of the warm-ups, the nearest place it can go.
        reorder(expect("Warm-up, set W1, change set type"), to: expect("Working, set 2, change set type"))
        expect("Set W1, rep target, 3")
        expect("Set W2, rep target, 5")
        XCTAssertLessThan(expect("Warm-up, set W2, change set type").frame.minY, expect("Working, set 1, change set type").frame.minY)
        // Dropped on the other warm-up, it moves back.
        reorder(expect("Warm-up, set W1, change set type"), to: expect("Warm-up, set W2, change set type"))
        expect("Set W1, rep target, 5")
        expect("Set W2, rep target, 3")
    }

    func testHoldAndDragReordersSetsInAWorkout() {
        launch()
        startWorkout(collapsed: false)
        // Log the first working set so it can be told from the others, then drag its number onto the third.
        tap("Complete working set 1")
        expect("Undo working set 1")
        reorder(expect("Working, set 1, change set type"), to: expect("Working, set 3, change set type"))
        // The logged set is now the third working set, and the first is one still to do.
        expect("Undo working set 3")
        expect("Complete working set 1")
    }

    private func reorder(_ source: XCUIElement, to target: XCUIElement) {
        // On a small phone XCTest can scroll the source away while finding the destination.
        if !target.isHittable || target.frame.maxY > app.frame.height - 80 {
            moveRowsUp()
        }
        XCTAssertTrue(source.isHittable && target.isHittable)
        source.press(forDuration: 0.8, thenDragTo: target)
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

    func testAProgressHintRetiresWhenItsHoldIsUsed() {
        launch()
        openMuscleSets()
        // Muscles teaches its hold in one line above its card; its swipe is taught by motion, so it has no line.
        expect("hint.target")
        XCTAssertFalse(element("hint.muscleSwipe").exists)
        // Holding a muscle opens its lifts and target, which retires the line.
        let row = element("muscles.muscle.Biceps")
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.press(forDuration: 1.2)
        tap("muscles.lifts.done")
        // Back at the top, where the line was, there is none.
        let muscles = app.segmentedControls.buttons["Muscles"].firstMatch
        for _ in 0..<6 where !muscles.isHittable { app.swipeDown() }
        expect("muscles.headline")
        expectGone("hint.target")
        XCTAssertFalse(element("hint.muscleSwipe").exists)
    }

    /// Lock and wake. A simulator without a lock button exposes the same Live Activity in Notification Center.
    private func showLockScreen() {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        XCUIDevice.shared.press(.home)
        #if targetEnvironment(simulator)
        if app.state == .runningForeground {
            let top = app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0))
            top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.85)))
        }
        #endif
    }

    private func allowTestActivity(on board: XCUIApplication) {
        #if targetEnvironment(simulator)
        if board.staticTexts["Allow Live Activities from Setform?"].exists {
            board.buttons["Allow"].firstMatch.tap()
        } else if board.staticTexts["Do you want to continue to allow Live Activities from Setform?"].exists {
            board.buttons["Always Allow"].firstMatch.tap()
        }
        #endif
    }

    func testLockScreenEnterWeightLogsOnceAndAStaleLinkKeepsTheCorrectionOpen() throws {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        launch()
        startWorkout(collapsed: false)
        let weight = setCell("weight")
        let parts = weight.identifier.split(separator: ".")
        XCTAssertEqual(parts.count, 4)
        let url = try XCTUnwrap(URL(string: "setform://workout/weight?exercise=\(parts[1])&set=\(parts[2])"))
        weight.tap()
        expect("number.value")
        app.buttons["Clear"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(weight, holds: "not set")
        tap("Minimize workout")
        expect("workout.resume")
        showLockScreen()
        let prompt = board.descendants(matching: .any).matching(NSPredicate(format: "label == 'Enter Weight'")).firstMatch
        XCTAssertTrue(prompt.waitForExistence(timeout: 20))
        allowTestActivity(on: board)
        prompt.tap()
        expectValue(expect("number.value"), "not set")
        XCTAssertFalse(app.buttons["Done"].firstMatch.isEnabled)
        app.buttons["1"].firstMatch.tap()
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        expectLabel(weight, holds: "155")

        // A delayed copy of the link must not close the next keypad.
        setCell("reps").tap()
        let number = expect("number.value")
        app.buttons["1"].firstMatch.doubleTap()
        expectValue(number, "11")
        XCUIDevice.shared.system.open(url)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 5))
        app.buttons["Backspace"].firstMatch.tap()
        app.buttons["2"].firstMatch.tap()
        expectValue(number, "12")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("reps"), holds: "12")
        expect("1 of 19")
    }

    func testRestShowsOnTheLockScreenAndClearsWhenTheWorkoutEnds() {
        let board = XCUIApplication(bundleIdentifier: "com.apple.springboard")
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
        // SpringBoard can take the entire one-minute warm-up rest to go idle.
        // Keep the same set and extend its rest before testing the Lock Screen actions.
        let rest = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "Rest, ")).firstMatch
        XCTAssertTrue(rest.waitForExistence(timeout: 5))
        drag(rest, by: 120)
        showLockScreen()

        // The Lock Screen redraws at the system's pace, slowly on a busy Mac, so these waits are long.
        // During the rest: − and + by the rest step, and Skip.
        XCTAssertTrue(button("Add ").waitForExistence(timeout: 20), "Expected the rest buttons on the Lock Screen")
        allowTestActivity(on: board)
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
            selectTab("Progress")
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
        selectTab("Progress")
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

    func testHoldingALiftOnProgressSetsItsGoalAndAHoldOnTheChartRemovesIt() throws {
        launch()
        selectTab("Progress")
        app.buttons["Exercises"].firstMatch.tap()
        // Compare is kept between launches, so an earlier run may have left it on.
        let lifts = app.buttons["progress.lifts"]
        if lifts.waitForExistence(timeout: 3) { lifts.tap(); app.buttons["One Lift at a Time"].tap() }

        // The goal below is a load, so the card is moved off a remembered volume, reps, or ratio measure.
        let menu = app.buttons["progress.lift"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        let measure = app.buttons["progress.measure"]
        for _ in 0..<6 where !["Estimated 1RM", "Top weight"].contains(measure.value as? String ?? "") { tap("progress.latest") }

        // The card's lift is also in the list; its hold offers Set Goal beside Show Details and Hide from Progress.
        let name = try XCTUnwrap(menu.value as? String)
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name + ",")).firstMatch
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Show Details"].waitForExistence(timeout: 5), "Expected the lift's menu")
        XCTAssertTrue(app.buttons["Hide from Progress"].exists)
        app.buttons["Set Goal"].tap()

        // The goal is typed on the keypad, far above any best in the sample library.
        tap("goal.value")
        expect("number.value")
        for key in ["9", "9", "9"] { app.buttons[key].firstMatch.tap() }
        app.buttons["number.done"].firstMatch.tap()
        expectGone("number.value")
        expect("999")
        tap("goal.done")

        // The card reads the goal and what is left to it.
        let goal = element("progress.goal")
        for _ in 0..<6 where !menu.isHittable { app.swipeDown() }
        XCTAssertTrue(goal.waitForExistence(timeout: 5), "Expected the goal on the lift's card")
        XCTAssertTrue(goal.label.contains("999") && goal.label.contains("to go"), "Expected the goal and what is left, read \"\(goal.label)\"")

        // A hold on the chart opens the same goal, and Remove Goal takes it away.
        element("progress.chart").press(forDuration: 1.2)
        tap("goal.remove")
        tap("goal.done")
        expectGone("progress.goal")
    }

    func testTheBodyWeightFigureOpensTodaysWeighIn() {
        launch()
        selectTab("Progress")
        app.buttons["Body"].firstMatch.tap()
        // The showcase has a weigh-in today, so the weight opens that one rather than a new one.
        XCTAssertFalse(element("bodyweight.log").exists, "Log Body Weight shows only before the first weigh-in")
        tap("bodyweight.latest")
        XCTAssertTrue(app.buttons["Delete Weigh-in"].waitForExistence(timeout: 5), "Expected today's weigh-in open for editing")
    }

    func testATappedCalendarDayBringsItsWorkoutsIntoView() {
        launch()
        selectTab("History")
        app.buttons["Calendar"].firstMatch.tap()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", yesterday.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 5))
        day.tap()
        let workout = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.workout.'")).firstMatch
        XCTAssertTrue(workout.waitForExistence(timeout: 5))
        let settled = expectation(for: NSPredicate(format: "isHittable == true"), evaluatedWith: workout)
        wait(for: [settled], timeout: 5)
        XCTAssertTrue(day.isHittable, "The calendar stays in reach")
        attach("calendar-day")
    }

    func testSetsDeletedFromASavedWorkoutComeBack() {
        launch(["--showcase", "--notice-seconds", "60"])
        selectTab("History")
        app.buttons["Log"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.workout.'")).firstMatch.tap()
        tap("history.edit")
        let sets = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'history.set.'"))
        XCTAssertTrue(sets.firstMatch.waitForExistence(timeout: 5))
        let first = sets.firstMatch.identifier
        for _ in 0..<4 where !sets.firstMatch.isHittable { app.swipeUp() }
        drag(sets.firstMatch, by: -330, from: 0.95)
        if app.buttons["Delete"].firstMatch.waitForExistence(timeout: 1) { app.buttons["Delete"].firstMatch.tap() }
        expectGone(first)
        tap("notice.undo")
        expect(first)
    }

    func testAnExerciseAddedToADayShowsItsWeightFromAnotherInGrey() {
        launch()
        startWorkout()
        for _ in 0..<4 where !app.buttons["Add Exercise"].firstMatch.isHittable { app.swipeUp() }
        tap("Add Exercise")
        tap("exercise.search")
        app.typeText("Barbell row")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise.pick.'")).firstMatch.tap()
        tap("exercise.addSelected")
        expectGone("exercise.addSelected")
        let weight = expect("Working set 1, Weight")
        for _ in 0..<4 where !weight.isHittable { app.swipeUp() }
        attach("grey-weight")
        XCTAssertTrue(weight.label.hasSuffix("on another day"), weight.label)
        weight.tap()
        expect("number.value")
        attach("grey-keypad")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        XCTAssertFalse(weight.label.hasSuffix("on another day"), weight.label)
        XCTAssertFalse(weight.label.contains("not set"), weight.label)
        attach("grey-taken")
    }

    func testADeletedWeighInComesBack() {
        launch(["--showcase", "--notice-seconds", "60"])
        selectTab("Progress")
        app.buttons["Body"].firstMatch.tap()
        XCTAssertEqual(expect("bodyweight.latest").label, "Edit Today's Weigh-in")
        tap("bodyweight.latest")
        tap("Delete Weigh-in")
        expectGone("Delete Weigh-in")
        XCTAssertEqual(expect("bodyweight.latest").label, "Log Body Weight")
        tap("notice.undo")
        XCTAssertTrue(app.buttons["Edit Today's Weigh-in"].waitForExistence(timeout: 5))
    }

    func testASetsMenuOpensItsPlates() {
        launch()
        startWorkout()
        tap("Expand Bench press")
        tap("Working, set 1, change set type")
        tap("Plates")
        XCTAssertEqual(expect("plates.perSide").label, "45 + 25 + 5")
        app.buttons["Done"].firstMatch.tap()
        expectGone("plates.perSide")
    }

    func testAWeighInCanBeLoggedForAnEarlierDayOnceTodaysIsLogged() {
        launch()
        selectTab("Progress")
        app.buttons["Body"].firstMatch.tap()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: .now)!
        let label = yesterday.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().year())
        let rows = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", label))
        let before = rows.count
        // The showcase has a weigh-in today, so this logs one for an earlier day, starting from yesterday.
        tap("bodyweight.earlier")
        tap("bodyweight.save")
        XCTAssertTrue(app.buttons["Delete Weigh-in"].waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, before + 1, "Expected a new weigh-in for yesterday")
    }

    private func openNewSetType() {
        launch()
        selectTab("Settings")
        tap("settings.settypes")
        tap("settypes.new")
        let name = app.textFields["Back-off"]
        name.tap(); name.typeText("Cluster")
    }

    func testCustomSetRepFieldKeepsTheFullCountForValidation() {
        openNewSetType()
        let reps = app.textFields["Reps"].firstMatch, save = app.buttons["editor.save"].firstMatch
        func enter(_ digits: String, valid: Bool) {
            reps.tap()
            reps.typeText(digits)
            expectValue(reps, digits)
            // The cover display replaces the sheet toolbar with the keyboard's Done button.
            app.toolbars.buttons["Done"].firstMatch.tap()
            expectValue(reps, digits)
            XCTAssertTrue(save.waitForExistence(timeout: 5))
            XCTAssertEqual(save.isEnabled, valid)
        }
        enter("0", valid: false)
        enter("10000", valid: true)
        enter("100001", valid: false)
        enter("10000", valid: true)
    }

    func testASetTypeBuiltFromItsRulesAddsItsSetsInOneTap() {
        openNewSetType()
        // A cluster from scratch: 15 reps to failure, then 4 more of 5 reps.
        let reps = app.textFields["Reps"].firstMatch
        reps.tap(); reps.typeText("15")
        app.toolbars.buttons["Done"].firstMatch.tap()
        let failure = app.switches["settype.failure"]
        tapSwitch(failure)
        let more = app.steppers["settype.more"].buttons.element(boundBy: 1)
        for _ in 0..<4 { more.tap() }
        let each = app.textFields["Reps each"].firstMatch
        each.tap(); each.typeText("5")
        expectValue(each, "5")
        app.toolbars.buttons["Done"].firstMatch.tap()
        tap("editor.save")
        expect("Cluster")

        // Set Types no longer assigns the quick-add buttons; a button is changed by holding it.
        XCTAssertFalse(element("First button").exists)
        selectTab("Train")
        startWorkout()
        tap("Expand Bench press")
        // The Mac running these can be slow; the card's buttons appear once it has opened.
        let quickAdd = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH %@", ".quickAdd.1")).firstMatch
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

    func testSetsAndVolumeFoldsAnAreaInOneCardAndRemembersIt() {
        launch()
        tap("train.program")
        tap("Open Push Pull Legs")
        tap("program.summary")
        // Each area has a line of its own and opens into its muscles; its chevron folds them away in that card only.
        let quads = "planSummary.total.Quadriceps", fold = "planSummary.total.fold.Legs"
        expect(quads)
        XCTAssertEqual(expect("planSummary.total.area.Legs").value as? String, "17 sets")
        tap(fold)
        expectGone(quads)
        XCTAssertTrue(element("planSummary.Legs.Quadriceps").exists, "Expected the Legs day to keep its muscles open")
        XCTAssertEqual(element("planSummary.total.area.Legs").value as? String, "17 sets")
        // The fold is kept: closed and opened again, Legs stays folded, and a tap on the area's row opens it.
        tap("planSummary.done")
        tap("program.summary")
        XCTAssertTrue(element("planSummary.total.area.Legs").waitForExistence(timeout: 5))
        XCTAssertFalse(element(quads).exists, "Expected Legs to stay folded")
        element("planSummary.total.area.Legs").tap()
        expect(quads)
    }

    func testSetsAndVolumeOpensFromTheProgramAndFromADay() {
        launch()
        tap("train.program")
        tap("Open Push Pull Legs")
        tap("program.summary")
        // Secondary muscles start off, as on the Muscles screen.
        let secondary = app.switches["planSummary.secondary"].firstMatch
        XCTAssertTrue(secondary.waitForExistence(timeout: 5))
        if secondary.value as? String == "1" { tapSwitch(secondary) }
        XCTAssertTrue((expect("planSummary.total").value as? String)?.hasPrefix("50 sets · ") == true)
        XCTAssertEqual(expect("planSummary.Push.Chest").value as? String, "7 sets")
        XCTAssertEqual(expect("planSummary.Push.area.Shoulders").value as? String, "7 sets")
        XCTAssertEqual(expect("planSummary.Push.Side Delts").value as? String, "4 sets")
        // With secondary muscles at half, Triceps adds half of the ten pressing sets.
        func expectValue(_ value: String, of identifier: String) {
            let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element(identifier))
            XCTAssertEqual(XCTWaiter().wait(for: [found], timeout: 5), .completed, "Expected \(identifier) to read \(value)")
        }
        tapSwitch(secondary)
        expectValue("8 sets", of: "planSummary.Push.Triceps")
        tapSwitch(secondary)
        expectValue("3 sets", of: "planSummary.Push.Triceps")
        tap("planSummary.done")

        // A day opens the program's sheet at that day.
        app.staticTexts["Pull"].firstMatch.tap()
        app.buttons["Options for Pull"].firstMatch.tap()
        app.buttons["Sets and Volume"].firstMatch.tap()
        let lats = expect("planSummary.Pull.Lats")
        XCTAssertEqual(lats.value as? String, "6 sets")
        XCTAssertTrue(lats.isHittable)
        XCTAssertFalse(element("planSummary.total").isHittable, "Expected the sheet to open at Pull")
    }

    func testSetsAndVolumeInTheWorkoutCountsItsSets() {
        launch()
        startWorkout()
        tap("workout.options")
        tap("workout.summary")
        let header = expect("planSummary.workout")
        XCTAssertTrue(NSPredicate(format: "value MATCHES %@", "1[67] sets · [0-9,]+ lb").evaluate(with: header), "\(header.value ?? "")")
        tap("planSummary.done")
        expect("workout.finish")
    }

    private func attach(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name; shot.lifetime = .keepAlways
        add(shot)
    }

    func testNewProgramAsksForANameAndItsDaysComeFromCopyDay() {
        launch()
        tap("train.program")
        expect("programs.new")
        XCTAssertFalse(app.buttons["Import from CSV"].exists, "Files are imported from Settings")
        tap("programs.new")
        tap("program.name")
        app.typeText("Block B")
        XCTAssertFalse(element("Start with Saved Days").exists, "Saved days are added on the program's own screen")
        tap("program.create")

        // The new program opens on its own screen, where Copy Day lists the other programs' days.
        expect("program.addDay")
        tap("program.copyDay")
        XCTAssertTrue(app.navigationBars["Copy Day"].waitForExistence(timeout: 5))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Legs")).firstMatch.tap()
        app.buttons["Add (1)"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Legs"].waitForExistence(timeout: 5), "Expected the copied day in the new program")
    }

    func testABuiltInProgramRunsItsWeeksAndItsTestSetsTheMax() {
        launch(["--showcase", "--notice-seconds", "60"])
        tap("train.program")
        tap("programs.new")
        tap("program.preset")
        app.buttons["Smolov"].firstMatch.tap()
        // The max comes from the squat's history, and can be typed over.
        let max = app.textFields["Squat (lb)"].firstMatch
        XCTAssertTrue(max.waitForExistence(timeout: 5))
        XCTAssertNotEqual(max.value as? String, "None")
        max.tap()
        app.typeText(XCUIKeyboardKey.delete.rawValue + "300")
        tap("program.create")
        expect("program.addDay")
        tap("Day 4")

        // The card shows the week, and a tap on it opens them all.
        expect("Week 1 of 13")
        tap("day.weeks")
        expect("10 × 3 at 85%")
        expect("10 × 3 at 85% +20")
        // A set's percentage and the rule at a week's end are edited on the week's own screen.
        tap("weeks.week.3")
        tap("week.addRule")
        tap("3+ reps: +5 lb")
        expect("rule.weight")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        expect("3+ reps: +5 lb")
        // The fourth day tests in the sixth week.
        for _ in 0..<4 where !(app.buttons["weeks.week.6"].exists && app.buttons["weeks.week.6"].isHittable) { moveRowsUp() }
        expect("weeks.week.6").swipeRight()
        app.buttons["Make Current"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expect("Test · 6 of 13")
        expect("Set 1, weight, 300 lb")

        // A heavier single than the max becomes the new one, which the weeks then start over from.
        tap("Start Workout")
        expect("workout.finish")
        tap("Working set 1, Weight")
        expect("number.value")
        for key in ["3", "2", "0"] { app.buttons[key].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        // The week's rule reads this set, so checking it asks how many it got.
        tap(".complete")
        expect("number.value")
        app.buttons["1"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        tap("workout.finish")
        tap("workout.save")
        expect("Squat max 300 → 320 lb")
    }

    func testAProgramIsMadeYourOwnBeforeItIsCreatedAndChangedAfter() {
        launch(["--showcase", "--notice-seconds", "60"])
        tap("train.program")
        tap("programs.new")
        tap("program.preset")
        app.buttons["5/3/1"].firstMatch.tap()
        let bar = expect("builder.week.4")
        XCTAssertEqual(bar.label, "Deload")

        // The third week's top set, on every lift at once.
        tap("builder.week.3")
        tap("builder.everyLift")
        XCTAssertTrue(expect("builder.everyLift").isSelected)
        app.swipeUp()
        let tops = app.buttons.matching(NSPredicate(format: "identifier == 'builder.percent' AND label == '95%'"))
        XCTAssertTrue(tops.firstMatch.waitForExistence(timeout: 5))
        tops.firstMatch.tap()
        expect("number.value")
        for key in ["9", "2"] { app.buttons[key].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        XCTAssertTrue(app.buttons["92%"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["95%"].exists)
        app.swipeUp()
        XCTAssertFalse(app.buttons["95%"].exists)
        XCTAssertTrue(app.buttons["92%"].firstMatch.exists)
        attach("531-week-3")

        // One tap takes it back, another change goes in, and the sets of a week can be added to.
        tap("builder.undo")
        XCTAssertTrue(app.buttons["95%"].firstMatch.waitForExistence(timeout: 5))
        tap("builder.everyLift")
        app.buttons.matching(identifier: "builder.addSets").allElementsBoundByIndex.last { $0.isHittable }!.tap()
        expect("addSets.count")
        attach("add-sets")
        tap("addSets.add")
        expectGone("addSets.count")

        // A fifth week, a day and an exercise of its own.
        tap("builder.addWeek")
        XCTAssertTrue(expect("builder.week.5").isSelected)
        for _ in 0..<4 where !(app.buttons["builder.addDay"].exists && app.buttons["builder.addDay"].isHittable) { app.swipeUp() }
        tap("builder.addDay")
        app.alerts.buttons["Create"].tap()
        for _ in 0..<4 where !(app.buttons["builder.addExercise.Day 5"].exists && app.buttons["builder.addExercise.Day 5"].isHittable) { app.swipeUp() }
        tap("builder.addExercise.Day 5")
        tap("exercise.search")
        app.typeText("Front squat")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise.pick.'")).firstMatch.tap()
        tap("exercise.addSelected")
        expectGone("exercise.addSelected")
        attach("own-day")
        tap("program.create")

        // The program's own screen opens the same weeks again.
        tap("program.weeks")
        expect("builder.week.5")
        attach("saved")
        let percent = app.buttons.matching(identifier: "builder.percent").firstMatch
        XCTAssertEqual(percent.label, "65%")
        percent.tap()
        expect("number.value")
        for key in ["6", "0"] { app.buttons[key].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        app.buttons["Done"].firstMatch.tap()
        expectGone("builder.week.5")
        tap("program.weeks")
        XCTAssertEqual(app.buttons.matching(identifier: "builder.percent").firstMatch.label, "60%")
    }

    func testABuiltProgramsExercisesSwapLinkAndMoveAsADaysDo() {
        launch(["--showcase", "--notice-seconds", "60"])
        func pick(_ name: String) {
            tap("exercise.search")
            app.typeText(name)
            app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise.pick.' AND label BEGINSWITH %@", name)).firstMatch.tap()
        }
        func enter(_ keys: [String]) {
            expect("number.value")
            for key in keys { app.buttons[key].firstMatch.tap() }
            app.buttons["Done"].firstMatch.tap()
            expectGone("number.value")
        }
        func header(_ name: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "identifier == 'builder.exercise.collapse' AND label ENDSWITH %@", name)).firstMatch }
        tap("train.program")
        tap("programs.new")
        tap("program.preset")
        app.buttons["5/3/1"].firstMatch.tap()

        // A swipe right on a name swaps it. An exercise with no history is asked for its max.
        XCTAssertTrue(header("Overhead press").waitForExistence(timeout: 5))
        attach("builder")
        drag(header("Overhead press"), by: 200, from: 0.1)
        tap("Swap Overhead press")
        expect("exercise.scope")
        pick("Front squat")
        enter(["2", "0", "0"])
        XCTAssertTrue(header("Front squat").waitForExistence(timeout: 5))
        XCTAssertEqual(expect("builder.max").label, "Max 200 lb")

        // Another beside it links by the same swipe, and runs a block of its own.
        for _ in 0..<3 where !app.buttons["builder.addExercise.Overhead press"].isHittable { moveRowsUp() }
        tap("builder.addExercise.Overhead press")
        pick("Leg press")
        tap("exercise.addSelected")
        expectGone("exercise.addSelected")
        for _ in 0..<3 where !header("Leg press").isHittable { moveRowsUp() }
        drag(header("Leg press"), by: 260, from: 0.1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Superset or circuit with Leg press'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'link.member.' AND label == 'Front squat'")).firstMatch.tap()
        tap("link.save")
        expectGone("link.save")
        XCTAssertTrue((header("Leg press").value as? String ?? "").contains("Superset"))
        attach("builder-linked")
        app.buttons["Options for Leg press"].firstMatch.tap()
        app.buttons["Weeks"].firstMatch.tap()
        app.buttons["Smolov"].firstMatch.tap()
        enter(["4", "0", "0"])
        XCTAssertTrue(expect("builder.session").label.contains("1 of "))
        attach("builder-block")

        // Held and dragged, it moves.
        tap("builder.undo")
        app.buttons["Options for Leg press"].firstMatch.tap()
        app.buttons["Superset / Circuit"].firstMatch.tap()
        app.buttons["Unlink Exercises"].firstMatch.tap()
        expectGone("link.save")
        for name in ["Front squat", "Leg press"] { header(name).tap() }
        app.swipeDown()
        let squat = header("Front squat"), press = header("Leg press")
        XCTAssertTrue(press.frame.minY > squat.frame.minY)
        press.press(forDuration: 0.7, thenDragTo: squat, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(header("Leg press").frame.minY < header("Front squat").frame.minY)
        tap("program.create")

        // The day made from it swaps the same way, and keeps its weeks.
        expect("program.addDay")
        tap("Squat")
        expect("Week 1 of 4")
        drag(element("Collapse Squat"), by: 200, from: 0.1)
        tap("Swap Squat")
        pick("Hack squat")
        enter(["2", "0", "0"])
        expect("Week 1 of 4")
        expect("Set 1, weight, 130 lb")
        attach("day-swapped")
    }

    func testAWeightTypedInANewProgramIsChangedClearedAndBroughtBack() {
        launch(["--showcase", "--notice-seconds", "60"])
        tap("train.program")
        tap("programs.new")
        tap("builder.addDay")
        app.alerts.buttons["Create"].tap()
        tap("builder.addExercise.Day 1")
        tap("exercise.search")
        app.typeText("Bench press")
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'exercise.pick.'")).firstMatch.tap()
        tap("exercise.addSelected")
        expectGone("exercise.addSelected")
        XCTAssertEqual(expect("builder.weight").label, "–")
        func type(_ keys: [String]) {
            tap("builder.weight")
            expect("number.value")
            for key in keys { app.buttons[key].firstMatch.tap() }
            app.buttons["Done"].firstMatch.tap()
            expectGone("number.value")
        }
        type(["1", "4", "5"])
        XCTAssertEqual(app.buttons.matching(identifier: "builder.weight").allElementsBoundByIndex.map(\.label), ["145"])
        type(["1", "5", "5"])
        XCTAssertEqual(expect("builder.weight").label, "155")
        type(["Clear"])
        XCTAssertEqual(expect("builder.weight").label, "–")
        tap("builder.undo")
        XCTAssertEqual(expect("builder.weight").label, "155")
    }

    func testWarmupEditsStayWhileAnotherPresetIsShownAndADeletedPresetComesBack() {
        launch()
        selectTab("Settings")
        tap("settings.warmups")
        tap("warmups.new")
        tap("warmups.name")
        app.typeText("Ramp")
        tap("warmups.addSet")
        tap("warmups.apply")
        let preset = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Ramp'")).firstMatch
        XCTAssertTrue(preset.waitForExistence(timeout: 5))
        drag(preset, by: -330, from: 0.95)
        if preset.waitForExistence(timeout: 1), app.buttons["Delete"].firstMatch.exists { app.buttons["Delete"].firstMatch.tap() }
        XCTAssertTrue(preset.waitForNonExistence(timeout: 5))
        tap("notice.undo")
        XCTAssertTrue(preset.waitForExistence(timeout: 5))

        selectTab("Train")
        startWorkout(collapsed: false)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Options for Bench press'")).firstMatch.tap()
        app.buttons["Warm-ups…"].firstMatch.tap()
        tap("Ramp")
        expect("Warm-up 2 details")
        tap("warmups.addSet")
        expect("Warm-up 3 details")
        tap("Standard")
        tap("Ramp")
        expect("Warm-up 3 details")
        tap("warmups.apply")
        expect("0 of 20")
    }

    private func addGym(_ name: String) {
        tap("gym.add")
        let alert = app.alerts["New Gym"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        app.typeText(name)
        // The alert moves while the simulator's keyboard comes and goes, which can carry Add out from under a tap.
        for _ in 0..<3 where alert.exists {
            alert.buttons["Add"].firstMatch.tap()
            _ = alert.waitForNonExistence(timeout: 2)
        }
        expect("gym.\(name)")
    }
    func testEachGymHasItsOwnHistory() {
        launch()
        selectTab("Settings")
        tap("settings.gyms")
        for name in ["Home", "Work"] {
            addGym(name)
        }
        XCTAssertTrue(expect("gym.Home").isSelected, "The first gym is the current one")
        XCTAssertTrue(expect("gym.Work").label.contains("0 workouts"))

        // The other gym is chosen on Train. Nothing was done there, so no set has a last time.
        selectTab("Train")
        tap("train.gym")
        app.buttons["Work"].firstMatch.tap()
        expect("Gym, Work")
        startWorkout(collapsed: false)
        let fill = app.buttons.matching(NSPredicate(format: "identifier ENDSWITH '.fillPrevious'")).firstMatch
        XCTAssertTrue(fill.waitForExistence(timeout: 5))
        XCTAssertFalse(fill.isEnabled, "Expected no last time at a new gym")
        // Moving the running workout to the first gym brings its history back, and leaving takes it away again.
        for (gym, has) in [("Home", true), ("Work", false)] {
            tap("workout.options")
            tap("workout.gym")
            app.buttons[gym].firstMatch.tap()
            XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: NSPredicate(format: "isEnabled == %d", has), evaluatedWith: fill)], timeout: 5), .completed)
        }
        tap(".complete")
        tap("workout.finish")
        tap("workout.save")
        expect("· Work")
        // Its editor moves it to the other gym.
        tap("history.edit")
        tap("history.gym")
        app.buttons["Home"].firstMatch.tap()
        tap("history.edit")
        expect("· Home")
    }

    func testProgramsBuiltTwiceFromImportedHistoryKeepTheirOwnDays() {
        let directory = temporaryRoot().path
        func importLog(_ rows: [String]) {
            let csv = (["Date,Workout Name,Exercise Name,Weight,Reps"] + rows).joined(separator: "\n")
            launch(["--data-directory", directory], environment: ["SETFORM_IMPORT_CSV": csv])
            tap("csv.previewExternal")
            // One tap should enable the program and leave the confirmation
            // in reach even when the workout preview spans several screens.
            let build = expect("csv.buildProgram")
            XCTAssertTrue(build.isHittable)
            tapSwitch(build)
            XCTAssertTrue(expect("Add History and Program").isHittable)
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
        let earlier = (10...29).map { "2026-09-\($0),Push,Bench Press (Barbell),35,8" }
        importLog(earlier + ["2026-10-18,Push,Bench Press (Barbell),40,8", "2026-10-25,Push,Bench Press (Barbell),45,8"])
        // A new library is in the region's unit, and the weights it imports are too, so only the number is checked.
        let newer = benchWeight(in: "Imported program (2)")
        XCTAssertTrue(newer.hasPrefix("Working sets, 45 "), newer)
        launch(["--data-directory", directory])
        let older = benchWeight(in: "Imported program")
        XCTAssertTrue(older.hasPrefix("Working sets, 40 "), older)
    }

    private func startWithNewLift() {
        tap("train.empty")
        tap("Add Exercise")
        tap("exercise.search")
        app.typeText("Rack squat")
        tap("Create \"Rack squat\"")
        expect("editor.save").doubleTap()
        tap("exercise.addSelected")
        expect("Collapse Rack squat")
        expect("0 of 3")
    }

    func testFirstEmptyWorkoutLogsANewLiftFromRepsAndKeepsItsWeight() {
        let directory = temporaryRoot().path
        let arguments = ["--data-directory", directory, "-AppleLocale", "en_US"]
        launch(arguments)
        startWithNewLift()
        // No plan or history supplies a weight. Confirming the count must wait for it.
        tap("Working set 1, Reps")
        expect("number.value")
        app.buttons["1"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectValue(expect("number.value"), "not set")
        app.buttons["2"].firstMatch.doubleTap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 3")
        backgroundAndTerminate()
        launch(arguments)
        expect("workout.finish")
        expect("Undo working set 1")
        expect("Working set 1, Reps, 11")
        expect("Working set 1, Weight, 225")
        expect("Working set 2, Weight, 225")
        expect("Complete working set 2")
        expect("1 of 3")
        app.terminate()
    }

    func testFinishPreviewsAndSavesTheOnlyTimedRun() throws {
        let directory = temporaryRoot().path
        launch(["--data-directory", directory, "-AppleLocale", "en_US"])
        app.swipeUp()
        tap("train.day.")
        startWorkout()
        tap("Expand Run")
        tap(".timerStart")
        expect(".timerLog")
        tap("workout.finish")
        expect("Set time")
        XCTAssertTrue(expect("workout.save").isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        expect("0 of 9")
        // The preview did not stop the timer. Pause it, then save the held time.
        expect(".timerLog")
        tap(".timerStart")
        tap("workout.finish")
        tap("workout.save")
        let set = try onlySavedSet(in: directory)
        // The recorded time, not the 20-minute target.
        let seconds = try XCTUnwrap(set["seconds"] as? Double)
        XCTAssertGreaterThan(seconds, 0)
        XCTAssertLessThan(seconds, 1200)
    }

    func testFinishCanFillTheMissingWeightOfATimedLift() throws {
        let directory = temporaryRoot().path
        launch(["--data-directory", directory, "-AppleLocale", "en_US"])
        startWithNewLift()
        tap("Working, set 1, change set type")
        tap("Set Details")
        let time = app.buttons["plan.seconds"].firstMatch
        for _ in 0..<3 where !time.exists || !time.isHittable { moveRowsUp() }
        tap("plan.seconds")
        expect("number.value")
        app.buttons["3"].firstMatch.tap()
        app.buttons["0"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        app.buttons["Done"].firstMatch.tap()
        tap(".timerStart")
        expect(".timerLog")
        tap("workout.finish")
        XCTAssertFalse(expect("workout.save").isEnabled)
        tap("finish.weight.")
        expect("number.value")
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        // Check and correct the load right here, without leaving Finish.
        tap("finish.weight.")
        expectValue(expect("number.value"), "55")
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Decimal point"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        XCTAssertTrue(expect("workout.save").isEnabled)
        tap("workout.save")
        let set = try onlySavedSet(in: directory)
        XCTAssertGreaterThan(try XCTUnwrap(set["seconds"] as? Double), 0)
        XCTAssertEqual(try XCTUnwrap(set["weight"] as? Double), 55.5 * 0.45359237, accuracy: 0.001)
    }

    private func onlySavedSet(in directory: String) throws -> [String: Any] {
        expect("history.edit")
        backgroundAndTerminate()
        let url = URL(fileURLWithPath: directory).appendingPathComponent("training.json")
        let library = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let workouts = try XCTUnwrap(library["sessions"] as? [[String: Any]])
        XCTAssertEqual(workouts.count, 1)
        let items = try XCTUnwrap(workouts.first?["exercises"] as? [[String: Any]])
        let sets = try items.flatMap { try XCTUnwrap($0["sets"] as? [[String: Any]]) }.filter { $0["completedAt"] != nil }
        XCTAssertEqual(sets.count, 1)
        return try XCTUnwrap(sets.first)
    }

    func testLoggedSetSurvivesTheAppBeingKilled() {
        let directory = temporaryRoot().path
        launch(["--data-directory", directory])
        startWorkout(collapsed: false)
        tap("Complete working set 1")
        expect("1 of 11")
        // Killed with no chance to tidy up: the set must already be on disk.
        app.terminate()
        launch(["--data-directory", directory])
        expect("workout.finish")
        expect("1 of 11")
        expect("Undo working set 1")
        app.terminate()
    }

    func testSwitchingAppsMidEntryKeepsTheOpenDecimalAndNextRepDigit() {
        launch(["--showcase", "-AppleLocale", "en_US"])
        startWorkout(collapsed: false)
        setCell("weight").tap()
        let display = expect("number.value")
        app.buttons["1"].firstMatch.tap()
        app.buttons["5"].firstMatch.doubleTap()
        app.buttons["Decimal point"].firstMatch.tap()
        expectValue(display, "155.")
        background()
        app.activate()
        expectValue(display, "155.")
        for key in ["6", "2", "5"] { app.buttons[key].firstMatch.tap() }
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expectLabel(setCell("weight"), holds: "155.625")
        setCell("reps").tap()
        expect("number.value")
        app.buttons["1"].firstMatch.tap()
        expectValue(display, "1")
        background()
        app.activate()
        expectValue(display, "1")
        app.buttons["2"].firstMatch.tap()
        expectValue(display, "12")
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        expect("1 of 19")
        expectLabel(setCell("weight"), holds: "155.625")
        expectLabel(setCell("reps"), holds: "12")
    }

    func testARunningWorkoutOpensAgainOnTheScreenItWasLeftOn() {
        let directory = temporaryRoot().path
        launch(["--data-directory", directory])
        startWorkout(collapsed: false)
        tap("Complete working set 1")
        expect("1 of 11")
        // iOS ends the app in the background with the workout up: the next launch opens on the workout, not Train.
        backgroundAndTerminate()
        launch(["--data-directory", directory])
        expect("workout.finish")
        expect("Undo working set 1")
        // Minimized first, it opens on Train with the workout in the bar.
        tap("Minimize workout")
        expect("workout.resume")
        backgroundAndTerminate()
        launch(["--data-directory", directory])
        expect("workout.resume")
        expectGone("workout.finish")
        app.terminate()
    }

    func testCorrectedWeightAndRepsSurviveBackgroundAndRelaunch() {
        let directory = temporaryRoot().path
        let arguments = ["--data-directory", directory, "-AppleLocale", "en_US"]
        launch(arguments)
        startWorkout(collapsed: false)
        tap("Complete working set 1")
        expect("1 of 11")
        tap("Working set 1, Weight")
        expect("number.value")
        app.buttons["1"].firstMatch.doubleTap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Decimal point"].firstMatch.tap()
        app.buttons["5"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        expectGone("number.value")
        tap("Working set 1, Reps")
        expect("number.value")
        app.buttons["1"].firstMatch.doubleTap()
        app.buttons["Done"].firstMatch.tap()
        backgroundAndTerminate()
        launch(arguments)
        expect("workout.finish")
        expect("1 of 11")
        expect("Undo working set 1")
        expect("Working set 1, Weight, 115.5")
        expect("Working set 1, Reps, 11")
        app.terminate()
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
        let directory = temporaryRoot().path
        func leaveRunning() throws {
            startWorkout(collapsed: false)
            tap(".complete")
            expect("1 of ")
            // Leaving the app finishes its save before the file is changed underneath it.
            backgroundAndTerminate()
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
        leaveSavedWorkout()
        selectTab("History")
        tap("Log")
        expect("Upper - Modified")
        selectTab("Train")

        // Finishing from the question saves the workout without opening it.
        try leaveRunning()
        tap("Finish at")
        expectGone("is still running")
        expectGone("workout.resume")
    }
}
