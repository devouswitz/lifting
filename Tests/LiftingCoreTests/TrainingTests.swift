#if !STANDALONE_CHECKS
import XCTest
@testable import LiftingCore
#else
import Foundation
#endif

final class TrainingTests: XCTestCase {
    func testRestoreRejectsUnrepresentableTimersAndUnboundedMiniSetCounts() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let far = Date(timeIntervalSince1970: 1e30)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        func reject(_ edit: (inout TrainingData) -> Void) throws {
            var broken = data
            edit(&broken)
            let bytes = try encoder.encode(broken)
            XCTAssertThrowsError(try LocalRepository.decode(bytes))
        }
        try reject { $0.restDeadline = far }
        try reject { $0.activeSession!.startedAt = far }
        try reject { $0.activeSession!.exercises[0].timerStartedAt = far }
        try reject { $0.activeSession!.exercises[0].timerOrigin = far }
        try reject { $0.activeSession!.exercises[0].warmupRestSeconds = .max }
        try reject { $0.activeSession!.exercises[0].failRestSeconds = -60 }
        try reject { $0.activeSession!.exercises[0].sets[0].completedAt = far }
        try reject { $0.bodyWeights = [BodyWeightEntry(date: far, kilograms: 80)] }
        try reject { $0.activeSession!.exercises[0].removedMiniSets = [UUID().uuidString: Int.max] }
        try reject { $0.activeSession!.exercises[0].removedMiniSets = ["first": 600, "second": 500] }
    }

    func testMissingMetricsDoNotOfferEmptyChartsOrOverflowPace() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let index = try XCTUnwrap(item.sets.firstIndex { $0.plan.kind == .working })
        try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id)
        try data.finish()
        let id = item.exerciseID
        data.sessions[0].exercises[0].sets[index].reps = 0
        data.sessions[0].exercises[0].sets[index].seconds = 0
        data.sessions[0].exercises[0].sets[index].meters = 0
        for metric in [Metric.weight, .duration, .distance, .pace] {
            XCTAssertFalse(data.loggedMetrics(exerciseID: id).contains(metric))
            XCTAssertTrue(data.points(exerciseID: id, metric: metric).isEmpty)
        }
        data.sessions[0].exercises[0].sets[index].seconds = 60
        data.sessions[0].exercises[0].sets[index].meters = 1e-300
        XCTAssertNil(data.cardioEfforts(exerciseID: id).first?.pace)
        XCTAssertTrue(data.points(exerciseID: id, metric: .pace).isEmpty)
        XCTAssertFalse(data.loggedMetrics(exerciseID: id).contains(.pace))
    }

    func testRepeatedMissesWithDeloadOffCanStillFinishAndSave() throws {
        var data = TrainingData.starter()
        let id = data.routines[0].slots[0].variantID
        let index = try XCTUnwrap(data.variants.firstIndex { $0.id == id })
        data.variants[index].progression.mode = .linear
        data.variants[index].progression.failures = 1000
        data.variants[index].progression.deloadAfter = 0
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for s in item.sets.indices {
            data.activeSession!.exercises[0].sets[s].reps = 1
            try data.toggleSet(exerciseID: item.id, setID: item.sets[s].id)
        }
        try data.finish()
        XCTAssertEqual(data.variants[index].progression.failures, 1000)
        XCTAssertNoThrow(try LocalRepository.encode(data))
    }

    func testLiveEditValidationChecksChangedHistoryReferencesAndActiveValues() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        try data.start(routineID: data.routines[1].id)
        XCTAssertNoThrow(try data.validated())

        var next = data
        next.activeSession!.exercises[0].sets[0].reps = 12
        XCTAssertNoThrow(try next.validateEdit(from: data))
        next.activeSession!.exercises[0].sets[0].reps = 10001
        XCTAssertThrowsError(try next.validateEdit(from: data))
        next = data
        next.sessions[0].exercises[0].sets[0].rpe = 11
        XCTAssertThrowsError(try next.validateEdit(from: data))
        next = data
        next.activeSession!.id = data.sessions[0].id
        XCTAssertThrowsError(try next.validateEdit(from: data))
        next = data
        let used = data.sessions[0].exercises[0].variantID
        let index = try XCTUnwrap(next.variants.firstIndex { $0.id == used })
        next.variants[index].exerciseID = try XCTUnwrap(next.exercises.first { $0.id != item.exerciseID }).id
        XCTAssertThrowsError(try next.validateEdit(from: data))
    }

    func testStepDragResistsJitterAndCanReturnToZero() {
        for direction in [-1, 1] {
            var drag = StepDrag()
            let samples = [(0, 0), (24, 0), (26, 1), (23, 1), (26, 1), (45, 1), (46, 2), (42, 2),
                           (37, 1), (80, 3), (20, 1), (15, 0), (-6, 0), (-26, -1), (0, 0)]
            for (translation, expected) in samples {
                drag.update(translation: Double(translation * direction))
                XCTAssertEqual(drag.steps, expected * direction)
            }
        }
    }

    func testEmptyDurationKeysDoNotSaveAnEdit() {
        var entry = DurationEntry(seconds: nil)
        entry.backspace()
        entry.clear()
        XCTAssertFalse(entry.changed)
        entry.insert("1")
        entry.backspace()
        XCTAssertTrue(entry.changed)
        XCTAssertNil(entry.seconds)
    }

    func testClearOnlyEditsABlankNumberWhenDecliningASuggestion() {
        var count = NumericEntry(value: nil, maximum: 10000, integer: true)
        count.clear()
        XCTAssertFalse(count.changed)
        count.clear(includingSuggestion: true)
        XCTAssertTrue(count.changed)
        XCTAssertNil(count.value)
    }

    func testNumericKeypadReplacesExistingValueAndPreservesZero() {
        var entry = NumericEntry(value: 100, maximum: 1000, integer: false)
        XCTAssertEqual(entry.text, "100"); XCTAssertFalse(entry.changed)
        entry.insert("0"); XCTAssertEqual(entry.value, 0)
        entry.insert("2"); XCTAssertEqual(entry.text, "2")
        entry.insert(","); entry.insert("5"); XCTAssertEqual(entry.value, 2.5)
        entry.backspace(); XCTAssertEqual(entry.text, "2.")
        entry.adjust(by: 5); XCTAssertEqual(entry.value, 7)
        entry.insert("1"); XCTAssertEqual(entry.value, 1)
        entry.clear(); XCTAssertNil(entry.value); XCTAssertTrue(entry.isValid)
    }

    func testLocalizedDigitsAndExactFractionalPlatesRoundTripOnTheKeypad() {
        var entry = NumericEntry(value: nil, maximum: 1000, integer: false)
        entry.insert("١٢٫٦٢٥")
        XCTAssertEqual(entry.text, "12.625")
        XCTAssertEqual(entry.value, 12.625)
        let reopened = NumericEntry(value: entry.value, maximum: 1000, integer: false)
        XCTAssertEqual(reopened.text, "12.625")
        entry.adjust(by: 2.5)
        XCTAssertEqual(entry.text, "15.125")
        entry.insert("１２,５")
        XCTAssertEqual(entry.text, "12.5")
        entry.insert("٣²")
        XCTAssertEqual(entry.text, "12.5")
        var rest = DurationEntry(seconds: nil)
        rest.insert("۹۰")
        XCTAssertEqual(rest.seconds, 90)
        rest.insert("⅓")
        XCTAssertEqual(rest.seconds, 90)
    }

    func testLocalizedAssistanceKeepsItsSignAndDigitsWhenReopenedOrPasted() {
        for mark in ["\u{200E}", "\u{200F}", "\u{061C}"] {
            let amount = mark + "−١٢٫٦٢٥"
            XCTAssertEqual(NumericEntry.editableText(amount), "-١٢٫٦٢٥")
            XCTAssertEqual(NumericEntry.normalized(amount), "-12.625")
            XCTAssertEqual(NumericEntry.normalized(mark + "-" + mark + "۰٫۶۲۵"), "-0.625")
            XCTAssertNil(Double(NumericEntry.normalized("1" + mark + "2")))
        }
        XCTAssertEqual(NumericEntry.normalized("\u{200F}-٠٫٦٢٥"), "-0.625")
        XCTAssertEqual(NumericEntry.normalized("−12,5"), "-12.5")
    }

    func testAdjustmentAtALimitDoesNotOverrideAnUntouchedValue() {
        var reps = NumericEntry(value: nil, maximum: 10000, integer: true)
        reps.adjust(by: -1)
        XCTAssertFalse(reps.changed)
        XCTAssertNil(reps.value)
        reps.adjust(by: -1, base: 1)
        XCTAssertTrue(reps.changed)
        XCTAssertEqual(reps.value, 0)
        var rpe = NumericEntry(value: nil, maximum: 10, integer: false)
        rpe.adjust(by: 0.5, base: 10)
        XCTAssertFalse(rpe.changed)
        rpe.adjust(by: -0.5, base: 10)
        XCTAssertEqual(rpe.value, 9.5)
        var time = DurationEntry(seconds: 86400)
        time.adjust(by: 15)
        XCTAssertFalse(time.changed)
    }

    func testNumericKeypadRejectsMalformedInputAndInvalidLimits() {
        var entry = NumericEntry(value: 8, maximum: 10, integer: true)
        entry.insert("."); XCTAssertEqual(entry.value, 8); XCTAssertFalse(entry.changed)
        entry.insert("11"); XCTAssertFalse(entry.isValid)
        entry.select(); entry.insert("9"); XCTAssertTrue(entry.isValid)
        entry.insert("-1"); XCTAssertEqual(entry.value, 9)
        var decimal = NumericEntry(value: nil, maximum: 100, integer: false)
        decimal.insert("."); XCTAssertEqual(decimal.text, "0.")
        decimal.insert("."); XCTAssertEqual(decimal.text, "0.")
        decimal.insert("25"); XCTAssertEqual(decimal.value, 0.25)
        // A load converted between units opens with two decimals at most, and is not an edit until a key is pressed.
        let converted = NumericEntry(value: WeightUnit.kg.display(WeightUnit.lb.kilograms(95)), maximum: 1000, integer: false)
        XCTAssertEqual(converted.text, "43.09"); XCTAssertFalse(converted.changed)
        XCTAssertEqual(NumericEntry(value: 61.25, maximum: 1000, integer: false).text, "61.25")
        XCTAssertEqual(NumericEntry(value: 190, maximum: 1000, integer: false).text, "190")
    }

    func testRepCountKeypadTakesTwoDecimalPlacesAndRepTargetsStayWhole() {
        var reps = NumericEntry(value: nil, maximum: 10000, integer: false, decimals: 2)
        for key in ["8", ".", "5"] { reps.insert(key) }
        XCTAssertEqual(reps.value, 8.5)
        reps.insert("2"); reps.insert("5")
        XCTAssertEqual(reps.text, "8.52")
        reps.adjust(by: 1)
        XCTAssertEqual(reps.text, "9.52")
        reps.insert("8,5")
        XCTAssertEqual(reps.value, 8.5)
        var target = NumericEntry(value: nil, maximum: 10000, integer: true)
        for key in ["8", ".", "5"] { target.insert(key) }
        XCTAssertEqual(target.value, 85)
    }

    func testCategoryChoicesReuseSpellingAndKeepCustomAndImportedLabels() throws {
        var exercise = Exercise(name: "Custom", muscle: "  chest ", equipment: "  BELT   SQUAT  ")
        exercise.secondaryMuscles = ["Biceps", "Rotator Cuff"]
        let muscles = ExerciseCategory.muscle.choices(in: [exercise])
        XCTAssertEqual(muscles.filter { ExerciseCategory.key($0) == "chest" }, ["Chest"])
        XCTAssertTrue(muscles.contains("Rotator Cuff"))
        let equipment = ExerciseCategory.equipment.choices(in: [exercise])
        XCTAssertEqual(ExerciseCategory.resolve("belt squat", choices: equipment), "BELT SQUAT")
        XCTAssertNil(ExerciseCategory.resolve(" \n ", choices: equipment))
        XCTAssertNil(ExerciseCategory.resolve(String(repeating: "a", count: 201), choices: equipment))
        var data = TrainingData(); data.exercises = [exercise]
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).exercises, [exercise])
    }

    func testCalendarPartialPeriodsUseEqualElapsedDaysWithoutDroppingCurrentDays() {
        let calendar = comparisonCalendar()
        let now = comparisonDate(2026, 10, 23, calendar)
        for period in ComparisonPeriod.allCases {
            let ranges = period.ranges(month: now, now: now, calendar: calendar)
            XCTAssertEqual(ranges.current.end, comparisonDate(2026, 10, 24, calendar))
            XCTAssertEqual(calendar.dateComponents([.day], from: ranges.current.start, to: ranges.current.end).day,
                           calendar.dateComponents([.day], from: ranges.previous.start, to: ranges.previous.end).day)
            XCTAssertTrue(ranges.previous.end <= ranges.current.start)
        }
        let march = comparisonDate(2026, 3, 30, calendar)
        let ranges = ComparisonPeriod.month.ranges(month: march, now: march, calendar: calendar)
        XCTAssertEqual(ranges.current.end, comparisonDate(2026, 3, 31, calendar))
        XCTAssertEqual(calendar.dateComponents([.day], from: ranges.previous.start, to: ranges.previous.end).day, 30)
        XCTAssertTrue(ranges.previous.end <= ranges.current.start)
    }

    func testCalendarCompletedLeapMonthAndFutureMonth() {
        let calendar = comparisonCalendar(), now = comparisonDate(2026, 10, 23, comparisonCalendar())
        let leap = ComparisonPeriod.month.ranges(month: comparisonDate(2024, 2, 15, calendar), now: now, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.day], from: leap.current.start, to: leap.current.end).day, 29)
        XCTAssertEqual(calendar.dateComponents([.day], from: leap.previous.start, to: leap.previous.end).day, 31)
        for period in ComparisonPeriod.allCases {
            let future = period.ranges(month: comparisonDate(2026, 11, 1, calendar), now: now, calendar: calendar)
            XCTAssertEqual(future.current.duration, 0); XCTAssertEqual(future.previous.duration, 0)
        }
    }

    func testCalendarEmptyHistoryIsUnknownAndCountsUniqueWorkoutDays() throws {
        let calendar = comparisonCalendar(), now = comparisonDate(2026, 3, 10, comparisonCalendar())
        let interval = ComparisonPeriod.month.ranges(month: now, now: now, calendar: calendar).current
        XCTAssertNil(HistoryPeriodStats(interval: interval, sessions: [], calendar: calendar, now: now).restDays)
        var data = TrainingData.starter()
        for date in [comparisonDate(2026, 3, 8, calendar), comparisonDate(2026, 3, 8, calendar), comparisonDate(2026, 3, 11, calendar)] {
            try data.start(routineID: data.dayTemplates[0].id, now: date)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: date)
            try data.finish(now: date.addingTimeInterval(60))
        }
        let stats = HistoryPeriodStats(interval: interval, sessions: data.sessions, calendar: calendar, now: now)
        // March 8 and 9, the days passed: the two workouts on the 8th are one day, and the days before the first
        // workout are unknown, not rest days.
        XCTAssertEqual(stats.workouts, 2); XCTAssertEqual(stats.restDays, 1)
        XCTAssertEqual(stats.duration, 120)
        // The year counts from the first workout too, not from twelve months back.
        let year = ComparisonPeriod.year.ranges(month: now, now: now, calendar: calendar).current
        XCTAssertEqual(calendar.dateComponents([.day], from: year.start, to: year.end).day, 344)
        XCTAssertEqual(HistoryPeriodStats(interval: year, sessions: data.sessions, calendar: calendar, now: now).restDays, 1)
        // With a workout before March, every day of March that has passed counts.
        var earlier = data.sessions[0]; earlier.id = UUID()
        earlier.startedAt = comparisonDate(2026, 2, 20, calendar); earlier.endedAt = earlier.startedAt.addingTimeInterval(60)
        XCTAssertEqual(HistoryPeriodStats(interval: interval, sessions: data.sessions + [earlier], calendar: calendar, now: now).restDays, 8)
    }

    func testTodayIsARestDayOnlyOnceItHasPassed() throws {
        let calendar = comparisonCalendar()
        let now = try XCTUnwrap(calendar.date(byAdding: .hour, value: 13, to: comparisonDate(2026, 3, 10, calendar)))
        let interval = ComparisonPeriod.month.ranges(month: now, now: now, calendar: calendar).current
        var data = TrainingData.starter()
        func train(_ date: Date) throws {
            try data.start(routineID: data.dayTemplates[0].id, now: date)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: date)
            try data.finish(now: date.addingTimeInterval(60))
        }
        try train(comparisonDate(2026, 3, 8, calendar))
        // March 8 trained, the 9th rested, and today, the 10th, not over yet.
        var stats = HistoryPeriodStats(interval: interval, sessions: data.sessions, calendar: calendar, now: now)
        XCTAssertEqual(stats.workouts, 1); XCTAssertEqual(stats.restDays, 1)
        // A workout this morning counts today as trained, and still not as a rest day.
        try train(try XCTUnwrap(calendar.date(byAdding: .hour, value: 9, to: comparisonDate(2026, 3, 10, calendar))))
        stats = HistoryPeriodStats(interval: interval, sessions: data.sessions, calendar: calendar, now: now)
        XCTAssertEqual(stats.workouts, 2); XCTAssertEqual(stats.restDays, 1)
        // Once today has passed it is a trained day.
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: now))
        XCTAssertEqual(HistoryPeriodStats(interval: interval, sessions: data.sessions, calendar: calendar, now: tomorrow).restDays, 1)
    }

    func testAPeriodsRestDaysCompareWithTheSameDaysOfThePeriodBefore() throws {
        let calendar = comparisonCalendar()
        // Sunday afternoon, not trained today. February and March 2026 start on the same weekday, so Monday,
        // Wednesday and Friday workouts in both give the same weeks and the same months so far.
        let now = try XCTUnwrap(calendar.date(byAdding: .hour, value: 13, to: comparisonDate(2026, 3, 15, calendar)))
        var data = TrainingData.starter()
        let days = [(1, 30)] + [2, 3].flatMap { month in [2, 4, 6, 9, 11, 13].map { (month, $0) } }
        for (month, day) in days {
            let date = comparisonDate(2026, month, day, calendar)
            try data.start(routineID: data.dayTemplates[0].id, now: date)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: date)
            try data.finish(now: date.addingTimeInterval(60))
        }
        for (period, rest) in [(ComparisonPeriod.week, 3), (.month, 8)] {
            let ranges = period.ranges(month: now, now: now, calendar: calendar)
            let (current, previous) = HistoryPeriodStats.compared(ranges, sessions: data.sessions, calendar: calendar, now: now)
            XCTAssertEqual([current.restDays, previous.restDays], [rest, rest])
        }
    }

    func testEditingAFinishedWorkoutAddsSetsAndRemovesEmptiedExercises() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1]
        let firstWork = try XCTUnwrap(first.sets.first { $0.plan.kind == .working })
        try data.toggleSet(exerciseID: first.id, setID: firstWork.id, now: start.addingTimeInterval(60))
        try data.finish(now: start.addingTimeInterval(600))
        var session = data.sessions[0]
        let sets = session.exercises[0].sets.count

        // A missed set is a completed copy of the last completed working set, placed right after it; the
        // unchecked sets after it are never the copy.
        let lastDone = session.exercises[0].sets.lastIndex { $0.completedAt != nil && $0.plan.kind != .warmup }!
        XCTAssertTrue(session.exercises[0].sets.contains { $0.completedAt == nil && $0.plan.kind == .working })
        let added = try XCTUnwrap(session.addSet(to: first.id))
        XCTAssertEqual(session.exercises[0].sets.count, sets + 1)
        XCTAssertEqual(session.exercises[0].sets[lastDone + 1].id, added)
        XCTAssertEqual(session.exercises[0].sets[lastDone + 1].weight, session.exercises[0].sets[lastDone].weight)
        XCTAssertEqual(session.exercises[0].sets[lastDone + 1].reps, session.exercises[0].sets[lastDone].reps)
        XCTAssertEqual(session.exercises[0].sets[lastDone + 1].completedAt, session.endedAt)
        XCTAssertNotEqual(session.exercises[0].sets[lastDone + 1].plan.id, session.exercises[0].sets[lastDone].plan.id)

        // An exercise with nothing done gets an unchecked set with the last working set's target.
        let lastPlanned = session.exercises[1].sets.lastIndex { $0.plan.kind == .working }!
        let pending = try XCTUnwrap(session.addSet(to: second.id))
        let pendingSet = session.exercises[1].sets[lastPlanned + 1]
        XCTAssertEqual(pendingSet.id, pending)
        XCTAssertNil(pendingSet.completedAt)
        XCTAssertEqual(pendingSet.plan.repTarget, session.exercises[1].sets[lastPlanned].plan.repTarget)
        XCTAssertEqual(pendingSet.reps, pendingSet.plan.initialReps)

        // Deleting every set of an exercise takes it out, and a planned exercise is listed as left out, ahead of the
        // planned one left with nothing done.
        session.removeSets(Set(session.exercises[1].sets.map(\.id)), from: second.id)
        XCTAssertFalse(session.exercises.contains { $0.id == second.id })
        XCTAssertEqual(session.planChanges.removed, [second.name, "Cable lateral raise"])
        session.removeExercise(first.id)
        XCTAssertTrue(session.exercises.allSatisfy { $0.id != first.id })
        XCTAssertEqual(session.planChanges.removed, [second.name, first.name, "Cable lateral raise"])

        data.sessions[0] = session
        XCTAssertNoThrow(try data.validated())
    }

    func testEditingAFinishedWorkoutsDurationMovesItsEndAndKeepsEarlierPauses() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var session = Session(name: "Test", startedAt: start, endedAt: start.addingTimeInterval(3600), exercises: [])
        session.pauses = [DateInterval(start: start.addingTimeInterval(600), duration: 300), DateInterval(start: start.addingTimeInterval(3000), duration: 120)]
        XCTAssertEqual(session.duration(), 3180)
        session.changeDuration(to: 1800)
        XCTAssertEqual(session.duration(), 1800)
        XCTAssertEqual(session.endedAt, start.addingTimeInterval(2100))
        XCTAssertEqual(session.pauses?.count, 1)
        session.changeDuration(to: 4200)
        XCTAssertEqual(session.duration(), 4200)
    }

    func testAWorkoutSavedToEndLaterCanStillBeShortened() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Saved to run from two to three hours from now: its hour is the most it can last, and anything shorter is allowed.
        let later = Session(name: "Test", startedAt: now.addingTimeInterval(7200), endedAt: now.addingTimeInterval(10800), exercises: [])
        XCTAssertEqual(later.longestDuration(endingBy: now), 3600)
        // An hour that ended two hours ago can run on until now.
        let earlier = Session(name: "Test", startedAt: now.addingTimeInterval(-10800), endedAt: now.addingTimeInterval(-7200), exercises: [])
        XCTAssertEqual(earlier.longestDuration(endingBy: now), 10800)
    }

    func testEditingAFinishedWorkoutAddsAnExerciseAsOneDoneSetOfItsPlan() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let bench = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets.first { $0.plan.kind == .working }!.id, now: start.addingTimeInterval(60))
        try data.finish(now: start.addingTimeInterval(600))
        let saved = data.sessions[0]
        // A workout running meanwhile is left as it is.
        try data.start(routineID: data.dayTemplates[1].id, now: start.addingTimeInterval(3600))
        let live = data.activeSession

        // An exercise new to the workout comes in as one set of its plan, done when the workout ended.
        let curl = data.exercises.first { $0.name == "Dumbbell curl" }!
        try data.addExercise(curl.id, toSaved: saved.id)
        XCTAssertEqual(data.activeSession, live)
        let added = try XCTUnwrap(data.sessions[0].exercises.last)
        XCTAssertEqual(added.exerciseID, curl.id)
        XCTAssertNil(added.slotID); XCTAssertNil(added.collapsed)
        XCTAssertEqual(added.sets.count, 1)
        XCTAssertEqual(added.sets[0].completedAt, saved.endedAt)
        XCTAssertNil(added.sets[0].skipped)
        XCTAssertEqual(added.sets[0].plan.kind, .working)
        let plan = try XCTUnwrap(data.variant(added.variantID))
        XCTAssertEqual(added.sets[0].plan.repTarget, plan.sets.first { $0.kind == .working }?.repTarget)
        XCTAssertEqual(data.sessions[0].planChanges.added, [curl.name])
        XCTAssertEqual(data.sessions[0].completedSets, saved.completedSets + 1)

        // An exercise the day plans is done with the day's plan.
        data.sessions[0].removeExercise(bench.id)
        try data.addExercise(bench.exerciseID, toSaved: saved.id)
        XCTAssertEqual(data.sessions[0].exercises.last?.variantID, bench.variantID)
        XCTAssertEqual(data.sessions[0].exercises.last?.sets.count, 1)
        XCTAssertNoThrow(try data.validated())

        // A skipped day keeps every set not done.
        try data.skipNextDay(in: try XCTUnwrap(data.activeProgramID), now: start.addingTimeInterval(86400))
        let skipped = try XCTUnwrap(data.sessions.last)
        try data.addExercise(curl.id, toSaved: skipped.id)
        let skippedSet = try XCTUnwrap(data.sessions.last?.exercises.last?.sets.first)
        XCTAssertNil(skippedSet.completedAt)
        XCTAssertEqual(skippedSet.skipped, true)
        XCTAssertNoThrow(try data.validated())
        XCTAssertThrowsError(try data.addExercise(curl.id, toSaved: UUID()))
    }

    func testEditingAFinishedWorkoutAddsAnExerciseWithNothingToLogAsOneUncheckedSet() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let template = data.dayTemplates[0].id
        try data.start(routineID: template, now: start)
        let bench = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets.first { $0.plan.kind == .working }!.id, now: start.addingTimeInterval(60))
        try data.finish(now: start.addingTimeInterval(600))
        let saved = data.sessions[0]
        // A bodyweight exercise the day now plans with No count: its set has no reps, weight or RPE to log.
        let pullUp = data.exercises.first { $0.name == "Pull-up" }!
        try data.addExercises([pullUp.id], to: template)
        let plan = data.routine(template)!.slots.last!.variantID
        let v = data.variants.firstIndex { $0.id == plan }!
        for s in data.variants[v].sets.indices { data.variants[v].sets[s].reps = nil; data.variants[v].sets[s].repCeiling = nil }

        try data.addExercise(pullUp.id, toSaved: saved.id)
        let added = try XCTUnwrap(data.sessions[0].exercises.last)
        XCTAssertEqual(added.exerciseID, pullUp.id)
        XCTAssertEqual(added.variantID, plan)
        XCTAssertEqual(added.sets.count, 1)
        XCTAssertNil(added.sets[0].completedAt)
        XCTAssertEqual(added.sets[0].skipped, true)
        XCTAssertEqual(data.sessions[0].completedSets, saved.completedSets)
        XCTAssertNoThrow(try data.validated())
    }

    func testDeletingAnExerciseNeedsNothingToReferToItAndTakesItsPlansAlong() throws {
        var data = TrainingData.starter()
        let template = data.dayTemplates[0]
        // An exercise a day plans, or a workout has, running or finished, stays.
        let bench = data.exercises.first { $0.name == "Bench press" }!
        XCTAssertFalse(data.canDeleteExercise(bench.id))
        XCTAssertThrowsError(try data.deleteExercise(bench.id))
        let curl = data.exercises.first { $0.name == "Dumbbell curl" }!
        XCTAssertTrue(data.canDeleteExercise(curl.id))
        try data.start(routineID: template.id)
        try data.addExerciseToSession(curl.id)
        XCTAssertFalse(data.canDeleteExercise(curl.id))
        let item = data.activeSession!.exercises.last!
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        XCTAssertFalse(data.canDeleteExercise(curl.id))
        XCTAssertThrowsError(try data.deleteExercise(curl.id))
        XCTAssertFalse(data.canDeleteExercise(UUID()))

        // One planned once and swapped out of its day, with imported history linked to it, goes with its plans.
        let press = data.exercises.first { $0.name == "Seated dumbbell press" }!
        try data.addExercises([press.id], to: template.id)
        let slot = data.routine(template.id)!.slots.last!
        let pressPlan = slot.variantID
        try data.swapSlotExercise(routineID: template.id, slotID: slot.id, to: data.exercises.first { $0.name == "Overhead press" }!.id)
        let swappedIn = data.routine(template.id)!.slots.last!.variantID
        XCTAssertEqual(data.variant(swappedIn)?.substitutionSourceID, pressPlan)
        data.historyImports.append(HistoryImportLink(sourceVariantID: UUID(), variantID: pressPlan, sourceExerciseID: UUID(), exerciseID: press.id))
        var sync = DeviceSyncState()
        try sync.capture(data)
        XCTAssertTrue(data.canDeleteExercise(press.id))
        try data.deleteExercise(press.id)
        XCTAssertNil(data.exercise(press.id))
        XCTAssertFalse(data.variants.contains { $0.exerciseID == press.id })
        XCTAssertFalse(data.historyImports.contains { $0.exerciseID == press.id })
        // The plan swapped in for it stays in the day as a track of its own.
        XCTAssertNotNil(data.variant(swappedIn))
        XCTAssertNil(data.variant(swappedIn)?.substitutionSourceID)
        XCTAssertNoThrow(try data.validated())
        // Device sync records the deletion.
        try sync.capture(data)
        XCTAssertNotNil(sync.records["exercise/\(press.id.uuidString)"])
        XCTAssertNil(sync.records["exercise/\(press.id.uuidString)"]?.payload)
        XCTAssertNil(sync.records["variant/\(pressPlan.uuidString)"]?.payload)
    }

    func testEveryQuickActionAssignmentSurvivesBackup() throws {
        var data = TrainingData.starter()
        for raw in ["drop", "myo", "warmup", "failure", "working", "myoActivation", "myoMini"] {
            data.settings.quickAdd = [raw, "myo"]
            XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).settings.quickAdd, [raw, "myo"])
        }
    }

    private func comparisonCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }
    private func comparisonDate(_ year: Int, _ month: Int, _ day: Int, _ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    func testTimedStrengthImportsRemainStrengthAndMatchCatalog() throws {
        let bytes = CSVCodec.render([["title", "start_time", "exercise_title", "duration_seconds", "weight_kg", "reps"],
            ["Upper", "2026-10-18T10:00:00Z", "Plank", "60", "", ""],
            ["Upper", "2026-10-18T10:00:00Z", "Bench Press (Barbell)", "30", "60", "8"]])
        let bundle = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]))
        let items = bundle.content.sessions[0].exercises
        XCTAssertEqual(items[0].mode, .bodyweight); XCTAssertEqual(items[1].mode, .strength)
        var local = TrainingData.starter(); try local.importHistory(bundle)
        XCTAssertEqual(local.muscleSummary().reduce(0) { $0 + $1.directSets }, 2)
        XCTAssertEqual(local.muscleSummary().first { $0.name == "Chest" }?.volume, 480)
    }
    func testFailureTagUsesCompletedRepsForProgression() throws {
        for reps in [4, 5] {
            var data = TrainingData.starter(); let day = data.dayTemplates[0], v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
            data.variants[v].sets = [SetPlan(kind: .failure, reps: 5, repCeiling: nil)]
            data.variants[v].progression.mode = .linear; data.variants[v].workingWeight = 100
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            data.activeSession!.exercises[0].sets[0].reps = reps
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id); try data.finish()
            XCTAssertEqual(data.variants[v].workingWeight, reps == 5 ? 100 + data.variants[v].progression.increment : 100)
        }
    }
    func testAHalfRepCountsTowardALiftsVolumeBestAsOnTheChart() {
        var (data, id) = liftHistory([[(100, 5, .working), (100, 0, .working)]])
        data.sessions[0].exercises[0].sets[1].repCount = 0.5
        let sessions = data.liftSessions(exerciseID: id)
        XCTAssertEqual(data.sessions[0].volume(), 550)
        XCTAssertEqual(data.points(exerciseID: id, metric: .volume).map(\.value), [550])
        XCTAssertEqual(sessions.map(\.volume), [550])
        XCTAssertEqual(TrainingData.liftBests(sessions, mode: .strength).volume?.value, 550)
        // Under one rep is still no set for the top weight, estimate or records.
        XCTAssertEqual(sessions[0].sets.count, 1)
    }
    func testAWeightBestFromBeforeATypeChangeKeepsTheTypeItWasLoggedAs() throws {
        // Two workouts as Strength, then the exercise becomes Bodyweight and two more are logged with added weight.
        var (data, id) = liftHistory([[(100, 8, .working)], [(110, 8, .working)], [(5, 8, .working)], [(10, 8, .working)]])
        let index = try XCTUnwrap(data.exercises.firstIndex { $0.id == id })
        data.exercises[index].mode = .bodyweight
        for s in 2...3 { data.sessions[s].exercises[0].mode = .bodyweight }
        let sessions = data.liftSessions(exerciseID: id)
        XCTAssertEqual(sessions.flatMap(\.sets).map(\.mode), [.strength, .strength, .bodyweight, .bodyweight])
        let best = try XCTUnwrap(TrainingData.liftBests(sessions, mode: .bodyweight).weight)
        XCTAssertEqual(best.value, 110)
        XCTAssertEqual(best.set?.mode, .strength)
    }
    func testChangingOneEndOfAVolumeTargetKeepsTheOtherAsKept() {
        // 100 to 200 kg reads 220 to 441 lb. Raising High to 500 lb leaves Low at 100 kg, not at 220 lb's 99.79.
        let kept = MuscleTarget(low: 100, high: 200)
        XCTAssertEqual(kept.shown(in: .lb), MuscleTarget(low: 220, high: 441))
        let raised = MuscleTarget(low: 220, high: 500).kilograms(from: .lb, keeping: kept)
        XCTAssertEqual(raised.low, 100)
        XCTAssertEqual(raised.high, WeightUnit.lb.kilograms(500), accuracy: 0.000001)
        XCTAssertEqual(MuscleTarget(low: 300, high: 441).kilograms(from: .lb, keeping: kept), MuscleTarget(low: WeightUnit.lb.kilograms(300), high: 200))
        // Both ends changed convert as typed, and an end lowered to the other's shown value never leaves Low above High.
        XCTAssertEqual(MuscleTarget(low: 300, high: 500).kilograms(from: .lb, keeping: kept), MuscleTarget(low: 300, high: 500).kilograms(from: .lb))
        let met = MuscleTarget(low: 220, high: 220).kilograms(from: .lb, keeping: kept)
        XCTAssertEqual(met.low, met.high)
        XCTAssertEqual(met.high, WeightUnit.lb.kilograms(220), accuracy: 0.000001)
    }
    func testAllHistoryChartsPastTheirCapKeepTheLatestPeriods() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!; calendar.firstWeekday = 2
        func day(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 10))! }
        let now = day(2026, 12, 14), thisMonth = calendar.dateInterval(of: .month, for: now)!.start
        // A workout in January 1980 and one this month, more than 520 months apart: the latest 520 months are drawn.
        let credits = [day(1980, 1, 15), day(2026, 12, 7)].map {
            MuscleCredit(date: $0, exerciseID: UUID(), primary: "Chest", secondary: [], sets: 5, volume: 500)
        }
        let months = credits.periods(since: .distantPast, until: now, monthly: true, calendar: calendar)
        XCTAssertEqual(months.count, 520)
        XCTAssertEqual(months.last?.start, thisMonth); XCTAssertEqual(months.last?.inProgress, true)
        XCTAssertEqual(months.last?.muscles["Chest"]?.direct, 5)
        var data = TrainingData.starter()
        let run = try XCTUnwrap(data.exercises.first { $0.mode == .cardio })
        let variant = Variant(exerciseID: run.id, label: "Run")
        data.variants.append(variant)
        for date in [day(1980, 1, 15), day(2026, 12, 7)] {
            var item = SessionExercise(variant: variant, exercise: run)
            var set = LoggedSet(plan: SetPlan(), variant: variant)
            set.meters = 5000; set.completedAt = date
            item.sets = [set]
            data.sessions.append(Session(name: "Run", startedAt: date, endedAt: date.addingTimeInterval(1800), exercises: [item]))
        }
        let cardio = data.cardioBuckets(since: .distantPast, until: now, distance: true, monthly: true, calendar: calendar)
        XCTAssertEqual(cardio.count, 520)
        XCTAssertEqual(cardio.last?.start, thisMonth); XCTAssertEqual(cardio.last?.volume, 5000)
        // Under the cap the periods run from the first one's month to the one in progress; one starting at `until` has
        // not begun.
        XCTAssertEqual(calendar.periods(from: day(2026, 10, 3), until: now, monthly: true).map(\.start),
                       [calendar.dateInterval(of: .month, for: day(2026, 10, 3))!.start, calendar.dateInterval(of: .month, for: day(2026, 11, 3))!.start, thisMonth])
        XCTAssertEqual(calendar.periods(from: day(2026, 10, 3), until: thisMonth, monthly: true).count, 2)
    }
    func testACardioRangeStartingMidweekCountsThatWeekWholeFromItsFirstDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!; calendar.firstWeekday = 2
        func day(_ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10))! }
        var data = TrainingData.starter()
        let run = try XCTUnwrap(data.exercises.first { $0.mode == .cardio })
        let variant = Variant(exerciseID: run.id, label: "Run")
        data.variants.append(variant)
        // A 5 km run on Monday, November 9, before a range starting Wednesday the 11th.
        var item = SessionExercise(variant: variant, exercise: run)
        var set = LoggedSet(plan: SetPlan(), variant: variant)
        set.meters = 5000; set.completedAt = day(11, 9)
        item.sets = [set]
        data.sessions.append(Session(name: "Run", startedAt: day(11, 9), endedAt: day(11, 9).addingTimeInterval(1800), exercises: [item]))
        let since = day(11, 11), week = try XCTUnwrap(calendar.period(holding: since, monthly: false))
        XCTAssertEqual(week.start, calendar.startOfDay(for: day(11, 9)))
        // The first bar is that week from Monday, the day the range's exercises are taken from, so the run is in both.
        let buckets = data.cardioBuckets(since: since, until: day(12, 9), exerciseID: run.id, distance: true, monthly: false, calendar: calendar)
        XCTAssertEqual(buckets.first?.start, week.start); XCTAssertEqual(buckets.first?.volume, 5000)
        XCTAssertEqual(data.cardioEfforts(exerciseID: run.id).filter { $0.date >= week.start }.count, 1)
    }
    func testAdHocWarmupsKeepScopeAndDoNotCreateLibraryRecords() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0], variantID = day.slots[0].variantID
        let original = data.variant(variantID)!, other = data.variant(day.slots[1].variantID)!
        let plans = [(50.0, 8), (70.0, 5), (85.0, 2)].map {
            SetPlan(kind: .warmup, load: .percent, percent: $0.0, reps: $0.1, repCeiling: nil)
        }
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let completed = data.activeSession!.exercises[0].sets[0]
        try data.applyWarmups(plans, toSessionExercises: [item.id], saveFuture: false)
        let live = data.activeSession!.exercises[0]
        XCTAssertEqual(live.sets[0], completed)
        XCTAssertEqual(live.sets.filter { $0.plan.kind == .warmup && $0.completedAt == nil }.map { $0.plan.percent }, [50, 70, 85])
        XCTAssertEqual(data.variant(variantID), original)
        XCTAssertTrue(data.warmupPresets.isEmpty)
        try data.applyWarmups(plans, toVariants: [variantID])
        XCTAssertEqual(data.variant(variantID)!.sets.prefix(3).map(\.percent), [50, 70, 85])
        XCTAssertEqual(data.variant(other.id), other)
        let before = data
        var invalid = plans; invalid[0].percent = .nan
        XCTAssertThrowsError(try data.applyWarmups(invalid, toVariants: [variantID]))
        XCTAssertEqual(data, before)
        XCTAssertNoThrow(try LocalRepository.decode(LocalRepository.encode(data)).validated())
    }

    func testWarmupsAddedAfterWorkIsLoggedGoAheadOfItAndKeepADropWithItsSet() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        let working = try XCTUnwrap(item.sets.first { $0.plan.kind == .working })
        try data.toggleSet(exerciseID: item.id, setID: working.id)
        let logged = try XCTUnwrap(data.activeSession!.exercises[0].sets.first { $0.id == working.id }?.completedAt)
        try data.applyTechnique(to: item.id, plans: SetTechniques.drops(workingWeight: 50, rounding: 2.5, count: 1), isDrop: true, replaceRemaining: false, saveFuture: false)
        let plans = [50.0, 70].map { SetPlan(kind: .warmup, load: .percent, percent: $0, reps: 5, repCeiling: nil) }
        try data.applyWarmups(plans, toSessionExercises: [item.id], replacing: false)
        let sets = data.activeSession!.exercises[0].sets
        // Every warm-up comes before the work, the logged set included, and a drop still follows the set it came off.
        let firstWork = try XCTUnwrap(sets.firstIndex { $0.plan.kind != .warmup })
        XCTAssertFalse(sets[firstWork...].contains { $0.plan.kind == .warmup })
        XCTAssertEqual(sets.filter { $0.plan.kind == .warmup && $0.completedAt == nil }.suffix(2).map(\.plan.percent), [50, 70])
        XCTAssertEqual(sets.first { $0.id == working.id }?.completedAt, logged)
        for (set, next) in zip(sets, sets.dropFirst()) where next.plan.kind == .drop { XCTAssertNotEqual(set.plan.kind, .warmup) }
    }

    func testAnExerciseLeftAloneInItsSupersetIsUnlinkedWhereverItIsRead() throws {
        var data = TrainingData.starter()
        data.settings.ordersExercisesAsLogged = true
        let day = data.dayTemplates[0]
        XCTAssertTrue(day.slots.count >= 3)
        // A circuit in the day, of which the workout keeps two exercises; unlinking those and saving it to the day
        // leaves the third alone, so it is unlinked too.
        try data.linkRoutineExercises(routineID: day.id, slots: Set(day.slots.prefix(3).map(\.id)), rest: 90)
        try data.start(routineID: day.id)
        let third = data.activeSession!.exercises[2]
        data.removeSessionExercise(third.id)
        data.unlinkSessionGroup(try XCTUnwrap(data.activeSession!.exercises[0].group), saveFuture: true)
        XCTAssertTrue(data.routine(day.id)!.slots.allSatisfy { $0.group.isEmpty })
        // A superset whose partner was taken out of the workout links nothing: its exercise moves up when first logged.
        try data.linkSessionExercises([data.activeSession!.exercises[0].id, data.activeSession!.exercises[1].id], rest: 90)
        let second = data.activeSession!.exercises[1]
        data.removeSessionExercise(data.activeSession!.exercises[0].id)
        data.restoreSessionExercise(third, at: 0)
        XCTAssertNotNil(data.activeSession!.exercises.first { $0.id == second.id }?.group)
        XCTAssertNil(data.activeSession!.linkTitle(for: second.id))
        try data.toggleSet(exerciseID: second.id, setID: try XCTUnwrap(second.sets.first { $0.completedAt == nil }).id)
        XCTAssertEqual(data.activeSession!.exercises.first?.id, second.id)
    }

    func testNamedWarmupPresetsApplyIndependentCopiesAndKeepCompletedSets() throws {
        var data = TrainingData.starter()
        let preset = WarmupPreset(name: "Descending", sets: [80.0, 60, 40].map { SetPlan(kind: .warmup, load: .percent, percent: $0, reps: 5, repCeiling: 8, rpe: 6) })
        try data.saveWarmupPreset(preset)
        let day = data.dayTemplates[0], variantID = day.slots[0].variantID
        let originalWork = data.variant(variantID)!.sets.filter { $0.kind != .warmup }
        try data.applyWarmups(data.warmupPresets.first { $0.id == preset.id }!.sets, toVariants: [variantID])
        XCTAssertEqual(data.variant(variantID)!.sets.prefix(3).map(\.percent), [80, 60, 40])
        XCTAssertEqual(data.variant(variantID)!.sets.filter { $0.kind != .warmup }, originalWork)
        XCTAssertTrue(Set(data.variant(variantID)!.sets.map(\.id)).isDisjoint(with: Set(preset.sets.map(\.id))))
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let completed = data.activeSession!.exercises[0].sets[0]
        try data.applyWarmups(data.warmupPresets.first { $0.id == preset.id }!.sets, toSessionExercises: [item.id], replacing: true, saveFuture: false)
        let live = data.activeSession!.exercises[0]
        XCTAssertEqual(live.sets.first?.id, completed.id); XCTAssertEqual(live.sets.first?.completedAt, completed.completedAt)
        XCTAssertEqual(live.sets.filter { $0.plan.kind == .warmup && $0.completedAt == nil }.count, 3)
        XCTAssertNil(live.sets.first { $0.completedAt == nil }?.reps)
        XCTAssertEqual(data.variant(variantID)!.sets.filter { $0.kind == .warmup }.count, 3)
        var edited = preset; edited.sets[0].percent = 25; try data.saveWarmupPreset(edited)
        XCTAssertEqual(data.variant(variantID)!.sets[0].percent, 80)
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).warmupPresets[0].sets[0].percent, 25)
    }

    func testWarmupPresetSyncAndFutureScope() throws {
        var a = TrainingData.starter(), state = DeviceSyncState()
        let preset = WarmupPreset(name: "RPE only", sets: [SetPlan(kind: .warmup, load: .none, reps: nil, repCeiling: nil, rpe: 5)])
        try a.saveWarmupPreset(preset)
        let day = a.dayTemplates[0]
        try a.start(routineID: day.id)
        let item = a.activeSession!.exercises[0], otherVariant = day.slots[1].variantID, original = a.variant(otherVariant)!
        try a.applyWarmups(a.warmupPresets.first { $0.id == preset.id }!.sets, toSessionExercises: [item.id], replacing: true, saveFuture: true)
        XCTAssertEqual(a.variant(item.variantID)!.sets[0].rpe, 5); XCTAssertNil(a.variant(item.variantID)!.sets[0].reps)
        XCTAssertEqual(a.variant(otherVariant), original)
        try state.capture(a)
        var receiver = DeviceSyncState(); let b = try receiver.merge([state], into: TrainingData())
        XCTAssertEqual(b.warmupPresets, a.warmupPresets)
        XCTAssertNil(b.activeSession)
        XCTAssertNoThrow(try b.validated())
    }

    func testAWeighInDoesNotOverwriteAnotherDevicesCorrectionOfAWorkout() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var phoneData = TrainingData.starter(unit: .kg)
        let workout = try finishSession(&phoneData, day: 0, at: start, minutes: 30)
        var phone = DeviceSyncState(), ipad = DeviceSyncState()
        phoneData = try phone.synchronize(phoneData, with: [])
        var ipadData = try ipad.synchronize(.starter(unit: .kg), with: [DeviceSyncState.decode(phone.encoded())])
        // The phone corrects the workout's first set. The iPad has not read that when it logs its first weigh-in and
        // corrects it, publishing each without a pull, as during a workout.
        let index = try XCTUnwrap(phoneData.sessions.firstIndex { $0.id == workout })
        let corrected = try XCTUnwrap(phoneData.sessions[index].exercises[0].sets[0].reps) + 3
        phoneData.sessions[index].exercises[0].sets[0].reps = corrected
        try phone.capture(phoneData)
        var weighIn = BodyWeightEntry(date: start - 86_400, kilograms: 80)
        try ipadData.saveBodyWeight(weighIn); try ipad.capture(ipadData)
        weighIn.kilograms = 81
        try ipadData.saveBodyWeight(weighIn); try ipad.capture(ipadData)
        phoneData = try phone.synchronize(phoneData, with: [DeviceSyncState.decode(ipad.encoded())])
        ipadData = try ipad.synchronize(ipadData, with: [DeviceSyncState.decode(phone.encoded())])
        for library in [phoneData, ipadData] {
            let session = try XCTUnwrap(library.sessions.first { $0.id == workout })
            XCTAssertEqual(session.exercises[0].sets[0].reps, corrected)
            XCTAssertEqual(session.bodyWeight, 81)
        }
    }

    func testAWeighInCorrectedInARecoveredLibraryDoesNotOverwriteAnotherDevicesCorrection() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var phoneData = TrainingData.starter(unit: .kg)
        let workout = try finishSession(&phoneData, day: 0, at: start, minutes: 30)
        var weighIn = BodyWeightEntry(date: start - 86_400, kilograms: 80)
        try phoneData.saveBodyWeight(weighIn)
        var phone = DeviceSyncState(), ipad = DeviceSyncState()
        phoneData = try phone.synchronize(phoneData, with: [])
        var ipadData = try ipad.synchronize(.starter(unit: .kg), with: [DeviceSyncState.decode(phone.encoded())])
        // A later edit on the phone puts its clock ahead of the iPad's.
        phoneData.routines[0].notes = "Phone"
        try phone.capture(phoneData)
        let index = try XCTUnwrap(ipadData.sessions.firstIndex { $0.id == workout })
        let corrected = try XCTUnwrap(ipadData.sessions[index].exercises[0].sets[0].reps) + 3
        ipadData.sessions[index].exercises[0].sets[0].reps = corrected
        try ipad.capture(ipadData)
        // The phone recovers its library and corrects the weigh-in before the pull that reconciles it.
        phoneData.markForSyncRecovery()
        weighIn.kilograms = 81
        try phoneData.saveBodyWeight(weighIn)
        phoneData = try phone.synchronize(phoneData, with: [DeviceSyncState.decode(ipad.encoded())])
        ipadData = try ipad.synchronize(ipadData, with: [DeviceSyncState.decode(phone.encoded())])
        for library in [phoneData, ipadData] {
            let session = try XCTUnwrap(library.sessions.first { $0.id == workout })
            XCTAssertEqual(session.exercises[0].sets[0].reps, corrected)
            XCTAssertEqual(session.bodyWeight, 81)
        }
    }

    func testAWorkoutRestoredAfterItsDeletionSyncedStaysOnEveryDevice() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func replica(_ state: DeviceSyncState) throws -> DeviceSyncState { try DeviceSyncState.decode(state.encoded()) }
        var phoneData = TrainingData.starter(unit: .kg)
        let workout = try finishSession(&phoneData, day: 0, at: start, minutes: 30)
        var phone = DeviceSyncState(), ipad = DeviceSyncState()
        phoneData = try phone.synchronize(phoneData, with: [])
        var ipadData = try ipad.synchronize(.starter(unit: .kg), with: [replica(phone)])
        // The phone backs up, deletes the workout and syncs, and the iPad takes the deletion.
        let backup = phoneData
        phoneData.deleteSession(workout)
        phoneData = try phone.synchronize(phoneData, with: [replica(phone), replica(ipad)])
        ipadData = try ipad.synchronize(ipadData, with: [replica(phone), replica(ipad)])
        XCTAssertFalse(ipadData.sessions.contains { $0.id == workout })
        // The backup is restored on the phone. The sync that follows brings the workout back on both devices.
        phoneData = backup
        for _ in 0..<2 {
            phoneData = try phone.synchronize(phoneData, with: [replica(phone), replica(ipad)])
            ipadData = try ipad.synchronize(ipadData, with: [replica(phone), replica(ipad)])
        }
        for library in [phoneData, ipadData] { XCTAssertTrue(library.sessions.contains { $0.id == workout }) }
    }

    func testABackupWithAnOutOfRangeLastWarmUpIsRefused() throws {
        var data = TrainingData.starter()
        // The Warm-ups sheet can change a row's type before applying, so the warm-ups applied last can hold one.
        var working = SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil)
        working.changeType(to: .working)
        data.settings.lastWarmups = WarmupPreset(name: "Last Warm-ups", sets: [working])
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).settings.lastWarmups, data.settings.lastWarmups)
        data.settings.lastWarmups!.sets[0].seconds = 1e30
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .millisecondsSince1970
        XCTAssertThrowsError(try LocalRepository.decode(encoder.encode(data)))
    }

    func testAPauseWithANegativeDurationIsRefusedWhenRead() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter()
        _ = try finishSession(&data, day: 0, at: start, minutes: 30)
        data.sessions[0].pauses = [DateInterval(start: start + 60, duration: 120)]
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .millisecondsSince1970
        decoder.dateDecodingStrategy = .millisecondsSince1970
        // The pause's duration as JSON writes it, and as a CSV cell quotes it.
        func negative(_ bytes: Data) -> Data {
            Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: #"duration":120"#, with: #"duration":-120"#)
                .replacingOccurrences(of: #"duration"":120"#, with: #"duration"":-120"#).utf8)
        }
        // A backup, a device's sync record of the workout, and a logged-set CSV read as before.
        let backup = try LocalRepository.encode(data), record = try encoder.encode(data.sessions[0]), csv = HistoryCSV.export(data)
        XCTAssertEqual(try LocalRepository.decode(backup).sessions[0].pauses, data.sessions[0].pauses)
        XCTAssertEqual(try decoder.decode(Session.self, from: record), data.sessions[0])
        XCTAssertEqual(try HistoryCSV.decode(csv).content.sessions[0].pauses, data.sessions[0].pauses)
        // Edited to a negative duration, each is refused.
        XCTAssertEqual(failure { try LocalRepository.decode(negative(backup)) }, "Invalid workout pauses.")
        XCTAssertEqual(failure { try decoder.decode(Session.self, from: negative(record)) }, "Invalid workout pauses.")
        XCTAssertEqual(failure { try HistoryCSV.decode(negative(csv)) }, "Invalid workout pauses.")
    }

    func testMovingAWorkoutLaterDeletesTheHealthCopyOfItsOldTime() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60), later: TimeInterval = 4 * 3600
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        XCTAssertEqual(data.reconcileHealth([copy], now: end.addingTimeInterval(20 * 60)), HealthPlan())
        // The only workout is moved four hours later. Health is still read over the whole lookback, so the copy of its
        // old time is returned and deleted, and the new time is saved.
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].startedAt += later
        data.sessions[index].endedAt! += later
        let now = end.addingTimeInterval(later + 20 * 60)
        XCTAssertTrue(try XCTUnwrap(data.healthRange(now: now)).contains(copy.start))
        let plan = data.reconcileHealth([copy], now: now)
        XCTAssertEqual(plan.deletions, [copy.id])
        XCTAssertEqual(plan.saves.map(\.start), [start + later])
        XCTAssertNil(data.sessions[index].health?.savedWorkoutIDs)
        // While Health still has it, each pass deletes it again; once Health has deleted it, nothing is left to do.
        XCTAssertEqual(data.reconcileHealth([copy], now: now).deletions, [copy.id])
        data.forgetDeletedHealthCopies([copy.id])
        XCTAssertEqual(data.reconcileHealth([], now: now).deletions, [])
    }

    func testMovingAWorkoutBeforeTheHealthLookbackDeletesTheCopyOfItsOldTime() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        // The only recent workout is moved to before the lookback. No session can match Health any more, but the copy
        // of its old time is still read and deleted.
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        let earlier = HealthMatching.lookback + 86_400 * 2
        data.sessions[index].startedAt -= earlier
        data.sessions[index].endedAt! -= earlier
        let now = end.addingTimeInterval(3600)
        XCTAssertTrue(try XCTUnwrap(data.healthRange(now: now)).contains(copy.start))
        XCTAssertEqual(data.reconcileHealth([copy], now: now).deletions, [copy.id])
        XCTAssertNil(data.sessions[index].health?.savedWorkoutIDs)
        // With no copy listed and no recent workout, Health is not read.
        XCTAssertNil(data.healthRange(now: now))
    }

    func testHealthKeepsACopyTheReadDidNotReturnAndLooksItUp() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60), now = end.addingTimeInterval(3600)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        // A busy Health history can leave the copy out of what one read returns. It is looked up by its id, and never
        // deleted or queued because the read missed it.
        XCTAssertEqual(data.healthWorkoutsToLookUp(among: [], now: now), [copy.id])
        XCTAssertEqual(data.healthWorkoutsToLookUp(among: [copy], now: now), [])
        var missed = data
        XCTAssertEqual(missed.reconcileHealth([], now: now).deletions, [])
        XCTAssertNil(missed.healthCopiesToDelete)
        XCTAssertEqual(data.reconcileHealth([copy], now: now), HealthPlan())
        XCTAssertEqual(data.sessions.last!.health?.savedWorkoutIDs, [copy.id])
        // A copy an earlier pass queued in error is looked up too, and kept rather than deleted when it still fits.
        data.sessions[data.sessions.count - 1].health?.savedWorkoutIDs = nil
        data.healthCopiesToDelete = [copy.id]
        XCTAssertEqual(data.healthWorkoutsToLookUp(among: [], now: now), [copy.id])
        XCTAssertEqual(data.reconcileHealth([copy], now: now), HealthPlan())
        XCTAssertNil(data.healthCopiesToDelete)
        XCTAssertEqual(data.sessions.last!.health?.savedWorkoutIDs, [copy.id])
        // With saving off, a copy that still fits is kept the same way.
        data.settings.health?.write = false
        data.sessions[data.sessions.count - 1].health?.savedWorkoutIDs = nil
        data.healthCopiesToDelete = [copy.id]
        XCTAssertEqual(data.reconcileHealth([copy], now: now), HealthPlan())
        XCTAssertNil(data.healthCopiesToDelete)
    }

    func testAMatchedWatchWorkoutTheReadMissedIsLookedUpBeforeItsTimeIsSavedOver() throws {
        var (data, _, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60), now = end.addingTimeInterval(3600)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let watch = HealthWorkout(start: start.addingTimeInterval(-120), end: end.addingTimeInterval(60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 412, averageHeartRate: 128)
        XCTAssertEqual(data.reconcileHealth([watch], now: now), HealthPlan())
        // Newer workouts fill the read past its limit, so it misses the watch workout. It is looked up by its id.
        let newer = HealthWorkout(start: now.addingTimeInterval(-600), end: now, sourceName: "Apple Watch", activityName: "Walk", activeKcal: 40)
        XCTAssertEqual(data.healthWorkoutsToLookUp(among: [newer], now: now), [watch.id])
        XCTAssertEqual(data.healthWorkoutsToLookUp(among: [newer, watch], now: now), [])
        // Found, it keeps its calories on the workout, and nothing is saved over its time.
        XCTAssertEqual(data.reconcileHealth([newer, watch], now: now), HealthPlan())
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 412, accuracy: 0.001)
    }

    func testAHealthCopyChosenForDeletionStaysQueuedUntilHealthDeletesIt() throws {
        var (data, id, start) = try healthLibrary()
        let now = start.addingTimeInterval(3 * 3600)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        // The workout is shortened to 30 minutes, so its 70-minute copy is deleted and the 30 minutes saved.
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].endedAt = start.addingTimeInterval(30 * 60)
        let plan = data.reconcileHealth([copy], now: now)
        XCTAssertEqual(plan.deletions, [copy.id])
        XCTAssertEqual(plan.saves.map(\.end), [start.addingTimeInterval(30 * 60)])
        XCTAssertNil(data.sessions[index].health?.savedWorkoutIDs)
        // Health fails to delete it, and the workout is deleted before the next check. The copy is still deleted.
        data.deleteSession(id)
        XCTAssertEqual(data.reconcileHealth([copy], now: now).deletions, [copy.id])
        // Once Health has deleted it, it is forgotten.
        data.forgetDeletedHealthCopies([copy.id])
        XCTAssertEqual(data.reconcileHealth([], now: now).deletions, [])
    }

    func testUndoingASkippedDayKeepsALaterChoiceOfNextWorkout() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let programID = data.programs.last!.id, days = data.programs.last!.dayIDs
        XCTAssertGreaterThan(days.count, 2)
        // Skip A, then make C next: undoing the skip removes its workout and leaves C next.
        let skip = try data.skipNextDay(in: programID)
        try data.selectNextDay(days[2], in: programID)
        try data.undoSkip(skip)
        XCTAssertFalse(data.sessions.contains { $0.id == skip.sessionID })
        XCTAssertEqual(data.program(programID)?.nextDayID, days[2])
        // With Next as the skip left it, undo makes the skipped day next again, also after the days were reordered.
        let again = try data.skipNextDay(in: programID)
        try data.reorderDays(days.reversed(), in: programID)
        try data.undoSkip(again)
        XCTAssertEqual(data.program(programID)?.nextDayID, days[2])
        XCTAssertFalse(data.sessions.contains { $0.id == again.sessionID })
    }

    func testUndoingASkipKeepsAWorkoutLoggedOnTheSkippedDaySince() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let programID = data.programs.last!.id
        let skip = try data.skipNextDay(in: programID)
        let next = data.program(programID)?.nextDayID
        // A set logged on the skipped day in History makes it a workout, which the undo keeps, with Next as it is.
        data.editSavedSession(skip.sessionID) { session in
            session.exercises[0].sets[0].completedAt = session.endedAt
            session.exercises[0].sets[0].skipped = nil
        }
        let logged = data.sessions
        XCTAssertThrowsError(try data.undoSkip(skip))
        XCTAssertEqual(data.sessions, logged)
        XCTAssertEqual(data.program(programID)?.nextDayID, next)
        // So does a skipped workout deleted since: Next stays where the skip moved it.
        data.sessions.removeAll { $0.id == skip.sessionID }
        XCTAssertThrowsError(try data.undoSkip(skip))
        XCTAssertEqual(data.program(programID)?.nextDayID, next)
    }

    func testASkipCanBeUndoneAfterTheSkippedWorkoutTakesItsBodyWeight() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let programID = data.programs.last!.id
        try data.saveBodyWeight(BodyWeightEntry(date: Date(timeIntervalSince1970: 1_700_000_000), kilograms: 80))
        let next = data.program(programID)?.nextDayID
        // Every edit in the app fills in each workout's body weight from the weigh-ins, the skipped one's included.
        let skip = try data.skipNextDay(in: programID)
        data.refreshSessionBodyWeights()
        XCTAssertEqual(data.sessions.last?.bodyWeight, 80)
        try data.undoSkip(skip)
        XCTAssertFalse(data.sessions.contains { $0.id == skip.sessionID })
        XCTAssertEqual(data.program(programID)?.nextDayID, next)
        // A change to the skipped workout itself still keeps the skip.
        let again = try data.skipNextDay(in: programID)
        data.editSavedSession(again.sessionID) { $0.notes = "Sick" }
        data.refreshSessionBodyWeights()
        XCTAssertThrowsError(try data.undoSkip(again))
    }

    func testAnUnreadablePreviousSaveWithoutALibraryGivesTheRecoveryMessage() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let partial = Data("partial".utf8)
        try partial.write(to: repo.backupURL)
        XCTAssertEqual(failure { try repo.load() }, "Local data could not be read. Your files were preserved. Use Restore Backup in Settings to recover.")
        XCTAssertEqual(try keptCopies(of: "training.json.previous", in: dir), [partial])
    }

    func testJSONConversionEnforcesLimitsOnTheExpandedTable() throws {
        let sparse = (0...CSVCodec.columnLimit).map { ["field\($0)": $0] }
        let wide = try JSONSerialization.data(withJSONObject: sparse)
        XCTAssertThrowsError(try ExternalHistoryJSON.csv(wide))
        let long = try JSONSerialization.data(withJSONObject: [["notes": String(repeating: "é", count: CSVCodec.fieldByteLimit / 2 + 1)]])
        XCTAssertThrowsError(try ExternalHistoryJSON.csv(long))

        // Each echoed note needs twice as many bytes once quotes are escaped.
        let note = String(repeating: "\"", count: 100_000)
        let sets = Array(repeating: ["reps": 5], count: 130)
        let workout: [String: Any] = ["notes": note, "exercises": [["sets": sets]]]
        let expanded = try JSONSerialization.data(withJSONObject: [workout])
        XCTAssertLessThan(expanded.count, 250_000)
        XCTAssertEqual(failure { try ExternalHistoryJSON.csv(expanded) }, "The converted JSON exceeds 25 MB.")
    }

    func testJSONConversionKeepsSignedLoadsQuotesAndMissingCells() throws {
        let notes = "@A, B \"slow\"\r\n× 6"
        let records: [[String: Any]] = [
            ["weight_kg": -12.5, "reps": 6, "notes": notes],
            ["reps": 7, "rpe": 8.5, "notes": NSNull()]
        ]
        let file = try ExternalHistoryJSON.csv(JSONSerialization.data(withJSONObject: records))
        XCTAssertEqual(file, CSVCodec.render([["notes", "reps", "rpe", "weight_kg"],
                                              [notes, "6", "", "-12.5"], ["", "7", "8.5", ""]]))
        XCTAssertEqual(CSVCodec.unprotect(try CSVCodec.parse(file)[1][0]), notes)
    }

    func testNestedJSONAndFitNotesImportsUseTheSameValidatedPipeline() throws {
        let json = Data("""
        {"workouts":[{"id":"abc","title":"Lower","start_time":"2026-10-18T09:00:00Z","end_time":"2026-10-18T10:00:00Z","exercises":[{"title":"Run","sets":[{"type":"normal","distance_meters":2500,"duration_seconds":900,"rpe":7}]}]}]}
        """.utf8)
        let bytes = try ExternalHistoryJSON.csv(json), options = ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0])
        let imported = try ExternalHistoryCSV.decode(bytes, options: options).content
        XCTAssertEqual(imported.sessions[0].exercises[0].sets[0].meters, 2500)
        XCTAssertEqual(imported.sessions[0].exercises[0].sets[0].seconds, 900)
        let fit = CSVCodec.render([["Date", "Exercise", "Category", "Weight", "Weight Unit", "Reps", "Distance", "Distance Unit", "Time", "Comment"], ["2026-10-18", "Curl", "Biceps", "10", "kg", "8", "", "", "", "note"]])
        let fitOptions = ExternalHistoryCSV.detect(try CSVCodec.parse(fit)[0])
        XCTAssertEqual(fitOptions.source, "FitNotes")
        let fitBundle = try ExternalHistoryCSV.decode(fit, options: fitOptions)
        XCTAssertEqual(fitBundle.content.sessions[0].exercises[0].muscle, "Biceps")
        XCTAssertThrowsError(try ExternalHistoryJSON.csv(Data("{\"schemaVersion\":1}".utf8)))
    }

    func testForeignImportMatchesKnownEquipmentAndKeepsDayTracksSeparate() throws {
        let bytes = CSVCodec.render([["Date", "Workout Name", "Exercise Name", "Weight", "Reps"],
            ["2026-10-18", "Upper", "Bench Press (Barbell)", "40", "8"], ["2026-10-19", "Push", "Bench Press (Barbell)", "50", "5"]])
        let bundle = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]))
        var local = TrainingData.starter()
        let bench = local.exercises.first { $0.name == "Bench press" }!
        try local.importHistory(bundle)
        XCTAssertEqual(Set(local.sessions.flatMap(\.exercises).map(\.exerciseID)), [bench.id])
        XCTAssertEqual(Set(local.sessions.flatMap(\.exercises).map(\.variantID)).count, 2)
        XCTAssertEqual(local.muscleSummary().first?.name, "Chest")
    }

    func testWorkoutsPlacedOnTheDaysBuiltFromThemListOnlyWhatDepartsFromTheDay() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]
        let rows = [["2026-10-11", "Push", "Bench Press (Barbell)", "40", "8"], ["2026-10-11", "Push", "Overhead Press (Barbell)", "30", "8"],
                    ["2026-10-11", "Push", "Bicep Curl (Dumbbell)", "12", "10"],
                    ["2026-10-18", "Pull", "Deadlift (Barbell)", "100", "5"],
                    ["2026-10-25", "Push", "Bench Press (Barbell)", "45", "8"], ["2026-10-25", "Push", "Overhead Press (Barbell)", "30", "8"]]
        let bundle = try externalImport([header] + rows)
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(bundle), 3)
        try data.createProgramFromHistory(bundle, name: "Imported")
        XCTAssertTrue(data.sessions.allSatisfy { $0.routineID != nil })
        // Each day is built from its latest workout, which keeps to it; the earlier push day also had curls.
        let byDate = data.sessions.sorted { $0.startedAt < $1.startedAt }
        let changes = byDate.map { $0.planChanges }
        XCTAssertEqual(changes.map(\.added), [[byDate[0].exercises[2].name], [], []])
        XCTAssertTrue(changes.allSatisfy { $0.swapped.isEmpty && $0.removed.isEmpty })
    }

    func testProgramsBuiltTwiceFromHistoryDoNotShareExercisePlans() throws {
        func bundle(_ rows: [[String]]) throws -> HistoryBundle {
            let bytes = CSVCodec.render([["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]] + rows)
            return try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]))
        }
        var data = TrainingData.starter()
        let first = try bundle([["2026-10-18", "Push", "Bench Press (Barbell)", "40", "8"]])
        try data.importHistory(first); try data.createProgramFromHistory(first, name: "Imported")
        // A later export of the same log holds the old workout and a new one.
        let second = try bundle([["2026-10-18", "Push", "Bench Press (Barbell)", "40", "8"], ["2026-10-25", "Push", "Bench Press (Barbell)", "45", "8"]])
        try data.importHistory(second); try data.createProgramFromHistory(second, name: "Imported again")
        let days = data.programs.suffix(2).map { data.routine($0.dayIDs[0])! }
        XCTAssertNotEqual(days[0].slots[0].variantID, days[1].slots[0].variantID)
        let used = data.routines.flatMap(\.slots).map(\.variantID)
        XCTAssertEqual(Set(used).count, used.count)
        // The first program's day keeps the plan it was built with.
        XCTAssertEqual(data.variant(days[0].slots[0].variantID)?.workingWeight, 40)
        XCTAssertEqual(data.variant(days[1].slots[0].variantID)?.workingWeight, 45)
        XCTAssertNoThrow(try data.validated())
    }

    func testLoadingSeparatesAPlanSharedByTwoDays() throws {
        var data = TrainingData.starter()
        let source = data.dayTemplates[0], plan = source.slots[0].variantID
        let programID = try data.createProgram(name: "Block")
        let dayID = try data.addDay(to: programID, name: "Heavy")
        let r = data.routines.firstIndex { $0.id == dayID }!
        data.routines[r].slots.append(RoutineSlot(variantID: plan))
        // The program's day is the one that has logged the plan, so it keeps it.
        try data.start(routineID: dayID, now: Date(timeIntervalSince1970: 1000))
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: Date(timeIntervalSince1970: 1100))
        try data.finish(now: Date(timeIntervalSince1970: 2000))
        let bytes = try LocalRepository.encode(data)

        let loaded = try LocalRepository.decode(bytes)
        XCTAssertEqual(loaded.routine(dayID)?.slots[0].variantID, plan)
        let copy = loaded.routine(source.id)!.slots[0].variantID
        XCTAssertNotEqual(copy, plan)
        XCTAssertEqual(loaded.variant(copy)?.sets.count, loaded.variant(plan)?.sets.count)
        XCTAssertEqual(loaded.variant(copy)?.exerciseID, loaded.variant(plan)?.exerciseID)
        // Every device makes the same copy, and loading again changes nothing.
        XCTAssertEqual(try LocalRepository.decode(bytes), loaded)
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(loaded)), loaded)
    }

    func testLinkedFlowWarmupsRoundsUnevenSetsAndDropChains() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0], ids = Set(day.slots.prefix(2).map(\.id))
        try data.linkRoutineExercises(routineID: day.id, slots: ids, rest: 75, transition: 5)
        for slot in day.slots.prefix(2) {
            let i = data.variants.firstIndex { $0.id == slot.variantID }!
            data.variants[i].sets = [SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil)]
        }
        let first = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[first].sets.insert(SetPlan(kind: .warmup, reps: 5, repCeiling: nil), at: 0)
        data.variants[first].sets.insert(SetPlan(kind: .drop, reps: 8, repCeiling: nil), at: 2)
        data.variants[first].sets.append(SetPlan(reps: 8, repCeiling: nil))
        try data.start(routineID: day.id)
        let a = data.activeSession!.exercises[0], b = data.activeSession!.exercises[1], now = Date(timeIntervalSince1970: 1000)
        XCTAssertEqual(data.activeSession!.linkTitle(for: a.id), "Superset")
        try data.toggleSet(exerciseID: a.id, setID: a.sets[0].id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        try data.toggleSet(exerciseID: a.id, setID: a.sets[1].id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        try data.toggleSet(exerciseID: a.id, setID: a.sets[2].id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, false)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(5))
        try data.toggleSet(exerciseID: b.id, setID: b.sets[0].id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(75))
        try data.toggleSet(exerciseID: a.id, setID: a.sets[3].id, now: now)
        try data.toggleSet(exerciseID: b.id, setID: b.sets[1].id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(75))
        try data.toggleSet(exerciseID: a.id, setID: a.sets[4].id, now: now)
        XCTAssertNoThrow(try data.validated())
        try data.toggleSet(exerciseID: b.id, setID: b.sets[1].id, now: now)
        XCTAssertNil(data.restDeadline)
    }

    func testCircuitSettingsSurviveCopiesCSVAndSubstitution() throws {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        try data.linkRoutineExercises(routineID: day.id, slots: Set(day.slots.map(\.id)), rest: 63, transition: 7)
        let copyID = try data.saveDayAsTemplate(day.id)
        XCTAssertEqual(data.routine(copyID)!.slots[0].groupRestSeconds, 63)
        let csv = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content
        XCTAssertEqual(csv.routines[0].slots[0].transitionSeconds, 7)
        var imported = TrainingData(); try imported.importRoutines(RoutineBundle(content: csv))
        XCTAssertEqual(imported.routines[0].slots[0].groupRestSeconds, 63)
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0]
        XCTAssertEqual(data.activeSession!.linkTitle(for: first.id), "Circuit")
        let alternate = data.exercises.first { $0.name == "Dumbbell lateral raise" }!
        try data.substitute(sessionExerciseID: first.id, with: alternate.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises[0].group, first.group)
        XCTAssertEqual(data.activeSession!.exercises[0].groupRestSeconds, 63)
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).activeSession!.exercises[0].transitionSeconds, 7)
        data.unlinkSessionGroup(first.group!, saveFuture: true)
        XCTAssertTrue(data.activeSession!.exercises.allSatisfy { $0.group == nil })
        XCTAssertTrue(data.routine(day.id)!.slots.allSatisfy { $0.group.isEmpty })
        XCTAssertFalse(data.routine(copyID)!.slots[0].group.isEmpty)
    }

    /// Exercises A, B and C as long as `out` has rows, linked with 90 seconds between rounds and 5 between exercises,
    /// each resting 120, 150 or 100 on its own. A `true` is a set taken out of the rounds.
    private func linkedDay(_ out: [[Bool]], plans: [[SetPlan]]? = nil) -> (TrainingData, Routine) {
        let names = ["A", "B", "C"], rests = [120, 150, 100]
        let exercises = out.indices.map { Exercise(name: names[$0]) }
        let variants = out.indices.map { i -> Variant in
            var sets = plans?[i] ?? out[i].map { _ in SetPlan(reps: 8, repCeiling: nil) }
            for s in sets.indices where out[i].indices.contains(s) && out[i][s] { sets[s].setOutOfGroup(true) }
            return Variant(exerciseID: exercises[i].id, label: "Day", workingWeight: 50, restSeconds: rests[i], sets: sets)
        }
        var (data, day) = oneDayLibrary(exercises, variants, group: "g")
        for s in day.slots.indices { day.slots[s].groupRestSeconds = 90; day.slots[s].transitionSeconds = 5 }
        data.routines = [day]
        return (data, day)
    }

    /// Logs the set the workout offers next until none is left. Each reads as its exercise and place, then the rest
    /// that started: "A1 120".
    private func linkedRun(_ data: inout TrainingData) throws -> [String] {
        var log: [String] = [], now = Date(timeIntervalSince1970: 1_000_000)
        while let next = data.activeSession?.nextSet, log.count < 40 {
            now += 1000
            try data.toggleSet(exerciseID: next.exercise.id, setID: next.set.id, now: now)
            let place = (next.exercise.sets.firstIndex { $0.id == next.set.id } ?? 0) + 1
            log.append("\(next.exercise.name)\(place) \(data.restDeadline.map { Int($0.timeIntervalSince(now)) } ?? 0)")
        }
        return log
    }

    private func linkedOrder(_ out: [[Bool]], plans: [[SetPlan]]? = nil) throws -> [String] {
        var (data, day) = linkedDay(out, plans: plans)
        try data.start(routineID: day.id)
        return try linkedRun(&data)
    }

    func testSupersetSetsOutOfTheRoundsRunStraightInTheExercisesOrder() throws {
        let o = true, i = false
        // The first two bench sets straight with the bench's rest, the last two alternating with flys.
        XCTAssertEqual(try linkedOrder([[o, o, i, i], [i, i]]), ["A1 120", "A2 120", "A3 5", "B1 90", "A4 5", "B2 90"])
        // Both exercises' first sets out: each exercise's straight sets, then the rounds from the first exercise.
        XCTAssertEqual(try linkedOrder([[o, o, i, i], [o, o, i, i]]),
                       ["A1 120", "A2 120", "B1 150", "B2 150", "A3 5", "B3 90", "A4 5", "B4 90"])
        // The last sets out come after the rounds, after the round's rest.
        XCTAssertEqual(try linkedOrder([[i, i, o, o], [i, i]]), ["A1 5", "B1 90", "A2 5", "B2 90", "A3 120", "A4 120"])
        // A partner's last sets out wait for the longer exercise to carry on alone.
        XCTAssertEqual(try linkedOrder([[i, i, i, i], [i, i, o, o]]),
                       ["A1 5", "B1 90", "A2 5", "B2 90", "A3 90", "A4 90", "B3 150", "B4 150"])
        // One in the middle sits between the rounds either side of it.
        XCTAssertEqual(try linkedOrder([[i, o, i], [i, i]]), ["A1 5", "B1 90", "A2 120", "A3 5", "B2 90"])
        // A partner's first set out comes when the round reaches it, and the round goes on with its next set.
        XCTAssertEqual(try linkedOrder([[i, i, i], [o, i, i]]), ["A1 5", "B1 150", "B2 90", "A2 5", "B3 90", "A3 90"])
        // Every set of one exercise out: it is done on its own, before or after the other's sets as it comes.
        XCTAssertEqual(try linkedOrder([[o, o, o], [i, i, i]]), ["A1 120", "A2 120", "A3 120", "B1 90", "B2 90", "B3 90"])
        XCTAssertEqual(try linkedOrder([[i, i, i], [o, o, o]]), ["A1 90", "A2 90", "A3 90", "B1 150", "B2 150", "B3 150"])
        // With none out, the rounds are as before.
        XCTAssertEqual(try linkedOrder([[i, i], [i, i]]), ["A1 5", "B1 90", "A2 5", "B2 90"])
    }

    func testCircuitSetsOutOfTheRoundsRunStraightBetweenRounds() throws {
        let o = true, i = false
        // The middle exercise's second set falls between the first and second rounds.
        XCTAssertEqual(try linkedOrder([[i, i, i], [i, o, i], [i, i, i]]),
                       ["A1 5", "B1 5", "C1 90", "B2 150", "A2 5", "B3 5", "C2 90", "A3 5", "C3 90"])
        // The first exercise's first set before the first round.
        XCTAssertEqual(try linkedOrder([[o, i, i], [i, i], [i, i]]), ["A1 120", "A2 5", "B1 5", "C1 90", "A3 5", "B2 5", "C2 90"])
        // The last exercise's last set after the last round.
        XCTAssertEqual(try linkedOrder([[i, i], [i, i], [i, o]]), ["A1 5", "B1 5", "C1 90", "A2 5", "B2 90", "C2 100"])
        // Every set of the middle exercise out: the rounds pass over it, and its sets follow them.
        XCTAssertEqual(try linkedOrder([[i, i], [o, o], [i, i]]), ["A1 5", "C1 90", "A2 5", "C2 90", "B1 150", "B2 150"])
    }

    func testASetsOwnRestInTheRoundsIsTheRestThatRuns() throws {
        let i = false, plain = SetPlan(reps: 8, repCeiling: nil)
        // The rest shown under a set takes the place of the transition after it and of the round's rest; No rest starts none.
        let a = [SetPlan(reps: 8, repCeiling: nil, restSeconds: 45), plain], b = [SetPlan(reps: 8, repCeiling: nil, restSeconds: 30), plain]
        XCTAssertEqual(try linkedOrder([[i, i], [i, i]], plans: [a, b]), ["A1 45", "B1 30", "A2 5", "B2 90"])
        XCTAssertEqual(try linkedOrder([[i, i], [i, i]], plans: [a, [SetPlan(reps: 8, repCeiling: nil, restSeconds: 0), plain]]), ["A1 45", "B1 0", "A2 5", "B2 90"])
        // A miss does not lengthen it.
        var (data, day) = linkedDay([[i, i], [i, i]], plans: [a, b])
        data.settings.failRest = 240
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0], now = Date(timeIntervalSince1970: 1_000_000)
        data.activeSession!.exercises[0].sets[0].reps = 6
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(45))
    }

    func testSetsOutOfASupersetKeepTheirRestsSkipsAndUnevenCounts() throws {
        let o = true, i = false
        // A set's own rest runs after it; a miss takes the longer rest as it would unlinked, and starts no transition.
        var own = [SetPlan(reps: 8, repCeiling: nil, restSeconds: 200), SetPlan(reps: 8, repCeiling: nil)]
        XCTAssertEqual(try linkedOrder([[o, i], [i]], plans: [own, [SetPlan(reps: 8, repCeiling: nil)]]), ["A1 200", "A2 5", "B1 90"])
        own[0].restSeconds = nil
        var (data, day) = linkedDay([[o, i], [i]], plans: [own, [SetPlan(reps: 8, repCeiling: nil)]])
        data.settings.failRest = 240
        try data.start(routineID: day.id)
        let a = data.activeSession!.exercises[0], now = Date(timeIntervalSince1970: 1_000_000)
        data.activeSession!.exercises[0].sets[0].reps = 6
        try data.toggleSet(exerciseID: a.id, setID: a.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(240))
        XCTAssertEqual(data.activeSession?.nextSet?.set.id, a.sets[1].id)
        // Correcting the miss brings back the exercise's rest, not the round's.
        try data.setLoggedReps(8, exerciseID: a.id, setID: a.sets[0].id, now: now.addingTimeInterval(1))
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(120))

        // A skipped set out is passed over; the rounds start with the exercise's next set.
        (data, day) = linkedDay([[o, o, i, i], [i, i]])
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0]
        data.skipSessionSet(exerciseID: first.id, setID: first.sets[1].id)
        XCTAssertEqual(try linkedRun(&data), ["A1 120", "A3 5", "B1 90", "A4 5", "B2 90"])
        // A skipped set in the rounds leaves the set out after it with no round to wait for: it follows the rounds.
        (data, day) = linkedDay([[i, i, i], [i, o, i]])
        try data.start(routineID: day.id)
        let partner = data.activeSession!.exercises[1]
        data.skipSessionSet(exerciseID: partner.id, setID: partner.sets[2].id)
        XCTAssertEqual(try linkedRun(&data), ["A1 5", "B1 90", "A2 90", "A3 90", "B2 150"])
        // Uneven counts: the longer exercise carries on alone after the partner's rounds, its sets out included.
        XCTAssertEqual(try linkedOrder([[i, i, o], [i]]), ["A1 5", "B1 90", "A2 90", "A3 120"])
        // Warm-ups still come first for both, and are never out.
        let warm = SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil)
        (data, day) = linkedDay([[i, o, i], [i, i]], plans: [[warm, SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil)], [warm, SetPlan(reps: 8, repCeiling: nil)]])
        try data.start(routineID: day.id)
        XCTAssertEqual(try linkedRun(&data), ["A1 60", "B1 60", "A2 120", "A3 5", "B2 90"])
    }

    func testDropAndMyoChainsGoWithTheSetBeforeThem() throws {
        let o = true, i = false, work = SetPlan(reps: 8, repCeiling: nil)
        let drop = SetPlan(kind: .drop, load: .percent, percent: 80, reps: 8, repCeiling: nil)
        // A drop after a set out runs straight on with no rest; the exercise's rest follows the chain.
        XCTAssertEqual(try linkedOrder([[o, i, i], [i, i]], plans: [[work, drop, work], [work, work]]),
                       ["A1 0", "A2 120", "A3 5", "B1 90", "B2 90"])
        // A drop after a set in the rounds stays in them, and a set out after it waits for the rounds to end.
        XCTAssertEqual(try linkedOrder([[i, i, o], [i, i]], plans: [[work, drop, work], [work, work]]),
                       ["A1 0", "A2 5", "B1 90", "B2 90", "A3 120"])
        // A MYO activation out takes its mini-sets with it, at the MYO rest, then the exercise's rest.
        XCTAssertEqual(try linkedOrder([[o, i, i], [i]], plans: [SetTechniques.myo(activationReps: 12, miniReps: 4, miniSets: 2, rest: 20), [work]]),
                       ["A1 20", "A2 20", "A3 120", "B1 90"])
        // Drops, mini-sets and warm-ups cannot leave; a set that becomes one goes back in the rounds.
        var (data, day) = linkedDay([[i, i], [i]], plans: [[SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil), work], [work]])
        try data.start(routineID: day.id)
        let a = data.activeSession!.exercises[0]
        XCTAssertThrowsError(try data.setSessionSetOutOfGroup(true, exerciseID: a.id, setID: a.sets[0].id))
        try data.setSessionSetOutOfGroup(true, exerciseID: a.id, setID: a.sets[1].id)
        var plan = data.activeSession!.exercises[0].sets[1].plan
        XCTAssertTrue(plan.isOutOfGroup)
        plan.changeType(to: .drop)
        XCTAssertNil(plan.outOfGroup)
        var free = SetPlan(kind: .myoMini); free.setOutOfGroup(true)
        XCTAssertNil(free.outOfGroup)
        // Converted to a drop, an out set goes back in; converted to a MYO activation, it stays out.
        try data.convertSessionSet(exerciseID: a.id, setID: a.sets[1].id, to: .myo)
        XCTAssertTrue(data.activeSession!.exercises[0].sets[1].plan.isOutOfGroup)
        try data.convertSessionSet(exerciseID: a.id, setID: a.sets[1].id, to: .drop)
        XCTAssertNil(data.activeSession!.exercises[0].sets[1].plan.outOfGroup)
        // An exercise that is not linked has no rounds to leave.
        (data, day) = oneDayLibrary([Exercise(name: "Solo")], [Variant(exerciseID: UUID(), label: "Day")])
        data.variants[0].exerciseID = data.exercises[0].id
        try data.start(routineID: day.id)
        let solo = data.activeSession!.exercises[0]
        XCTAssertThrowsError(try data.setSessionSetOutOfGroup(true, exerciseID: solo.id, setID: solo.sets[0].id))
    }

    func testASetOutOfASupersetSavesToTheDayAndSurvivesUndoBackupsSyncAndCSV() throws {
        var (data, day) = linkedDay([[false, false], [false, false]])
        try data.start(routineID: day.id)
        let a = data.activeSession!.exercises[0], before = data.activeSession!
        try data.setSessionSetOutOfGroup(true, exerciseID: a.id, setID: a.sets[0].id)
        let after = data.activeSession!
        XCTAssertTrue(after.exercises[0].sets[0].plan.isOutOfGroup)
        let reopened = try LocalRepository.decode(LocalRepository.encode(data)).activeSession
        XCTAssertEqual(reopened?.exercises.map { $0.sets.map(\.plan) }, after.exercises.map { $0.sets.map(\.plan) })
        // Undo puts it back in the rounds.
        data.undoSessionChange(from: before, to: after)
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].plan.outOfGroup)
        try data.setSessionSetOutOfGroup(true, exerciseID: a.id, setID: a.sets[0].id)
        // Save to Plan carries it to the day, and the next workout starts with it out.
        try data.saveSessionPlan(a.id)
        XCTAssertEqual(data.variant(a.variantID)?.sets.map(\.outOfGroup), [true, nil])
        try data.setSessionSetOutOfGroup(false, exerciseID: a.id, setID: a.sets[0].id)
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].plan.outOfGroup)
        try data.setSessionSetOutOfGroup(true, exerciseID: a.id, setID: a.sets[0].id)
        XCTAssertEqual(try linkedRun(&data), ["A1 120", "A2 5", "B1 90", "B2 90"])
        try data.finish(now: Date(timeIntervalSince1970: 2_000_000))
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.outOfGroup), [true, nil])
        data.activeSession = nil

        // Backups, sync, the day CSV and the history CSV keep it.
        let backup = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(backup.variant(a.variantID)?.sets.map(\.outOfGroup), [true, nil])
        var sync = DeviceSyncState(); try sync.capture(data)
        var receiver = DeviceSyncState()
        let synced = try receiver.merge([try DeviceSyncState.decode(sync.encoded())], into: TrainingData())
        XCTAssertEqual(synced.variant(a.variantID)?.sets.map(\.outOfGroup), [true, nil])
        let shared = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content
        XCTAssertEqual(shared.variant(a.variantID)?.sets.map(\.outOfGroup), [true, nil])
        let logged = data.sessions.flatMap(\.exercises).flatMap(\.sets).filter { $0.completedAt != nil }
        let history = try HistoryCSV.decode(HistoryCSV.export(data)).content
        let read = Dictionary(uniqueKeysWithValues: history.sessions.flatMap(\.exercises).flatMap(\.sets).map { ($0.id, $0.plan.outOfGroup) })
        XCTAssertEqual(logged.filter { $0.plan.outOfGroup == true }.count, 1)
        for set in logged { XCTAssertEqual(read[set.id] ?? nil, set.plan.outOfGroup) }

        // Files from earlier builds have no field and read as in the rounds.
        let plain = try JSONEncoder().encode(SetPlan())
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("outOfGroup"))
        XCTAssertNil(try JSONDecoder().decode(SetPlan.self, from: plain).outOfGroup)
    }

    func testMuscleAnalyticsUsesCompletedSnapshotsAndNoInventedVolume() throws {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        let exerciseID = data.variant(day.slots[0].variantID)!.exerciseID
        let e = data.exercises.firstIndex { $0.id == exerciseID }!
        data.exercises[e].secondaryMuscles = ["Triceps", "Chest", "triceps"]
        try data.start(routineID: day.id)
        var session = data.activeSession!; session.endedAt = session.startedAt
        session.exercises = [session.exercises[0]]
        for s in session.exercises[0].sets.indices {
            session.exercises[0].sets[s].completedAt = session.startedAt
            session.exercises[0].sets[s].weight = 100; session.exercises[0].sets[s].reps = s == 2 ? nil : 5
        }
        data.sessions = [session]; data.activeSession = nil
        let result = data.muscleSummary()
        let chest = result.first { $0.name == "Chest" }!, triceps = result.first { $0.name == "Triceps" }!
        XCTAssertEqual(chest.directSets, 3); XCTAssertEqual(chest.volume, 1000)
        XCTAssertEqual(triceps.secondarySets, 3)
        XCTAssertTrue(data.muscleSummary(since: session.startedAt.addingTimeInterval(1)).isEmpty)
        XCTAssertTrue(data.muscleSummary(programID: UUID()).isEmpty)
    }

    func testTechniqueRangesAndRPEOnlyUseSharedTargets() throws {
        let drops = SetTechniques.drops(workingWeight: 100, rounding: 0, reductionPercent: 12.5, count: 2, reps: 12, repCeiling: 15, rpe: 8)
        XCTAssertEqual(drops[0].percent, 87.5); XCTAssertEqual(drops[1].percent, 76.5625)
        XCTAssertEqual(drops[0].repTarget, "12-15"); XCTAssertNil(drops[0].initialReps)
        let myo = SetTechniques.myo(activation: SetPlan(reps: nil, repCeiling: nil, rpe: 9), mini: SetPlan(reps: 3, repCeiling: 5, rpe: 8), miniSets: 3, rest: 17)
        XCTAssertNil(myo[0].reps); XCTAssertEqual(myo[0].rpe, 9)
        XCTAssertEqual(myo[1].repTarget, "3-5"); XCTAssertEqual(myo[1].restSeconds, 17)
    }

    func testStrongImportUnitsTypesNotesAndStableDeduplication() throws {
        let bytes = CSVCodec.render([
            ["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Reps", "Distance", "Seconds", "Notes", "Workout Notes", "RPE"],
            ["2026-10-18 09:30:00", "Upper", "1h 2m 3s", "Bench press", "W", "45", "5", "", "", "warm", "session", ""],
            ["2026-10-18 09:30:00", "Upper", "1h 2m 3s", "Bench press", "F", "135", "8", "", "", "quoted, note\nsecond line", "session", "9"]])
        var options = ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]); options.weightUnit = .lb
        let bundle = try ExternalHistoryCSV.decode(bytes, options: options)
        let session = bundle.content.sessions[0], sets = session.exercises[0].sets
        XCTAssertEqual(options.source, "Strong"); XCTAssertEqual(session.endedAt!.timeIntervalSince(session.startedAt), 3723)
        XCTAssertEqual(sets[1].weight!, WeightUnit.lb.kilograms(135), accuracy: 0.00001)
        XCTAssertEqual(sets[0].plan.kind, .warmup); XCTAssertEqual(sets[1].plan.kind, .failure)
        XCTAssertEqual(sets[1].sourceFields?["Notes"], "quoted, note\nsecond line")
        var local = TrainingData(); XCTAssertEqual(try local.importHistory(bundle), 1)
        XCTAssertEqual(try local.importHistory(ExternalHistoryCSV.decode(bytes, options: options)), 0)
        try local.createProgramFromHistory(bundle, name: "Migrated")
        XCTAssertEqual(local.activeProgram?.dayIDs.count, 1)
        XCTAssertEqual(local.sessions(inProgram: local.activeProgramID).count, 1)
        XCTAssertEqual(local.activeProgram?.dayIDs.first.flatMap(local.routine)?.slots.count, 1)
        let migratedVariant = local.variant(local.activeProgram!.dayIDs.first.flatMap(local.routine)!.slots[0].variantID)!
        XCTAssertEqual(migratedVariant.workingWeight, WeightUnit.lb.kilograms(135), accuracy: 0.00001)
        XCTAssertEqual(migratedVariant.sets[0].load, .percent)
        let roundTrip = try HistoryCSV.decode(HistoryCSV.export(local)).content
        XCTAssertEqual(roundTrip.sessions[0].exercises[0].sets[1].sourceFields, sets[1].sourceFields)
    }

    func testHevyAndMappedCSVImportPreserveCardioAndRejectBadValues() throws {
        let bytes = CSVCodec.render([
            ["title", "start_time", "end_time", "description", "exercise_title", "superset_id", "exercise_notes", "set_index", "set_type", "weight_kg", "reps", "distance_km", "duration_seconds", "rpe"],
            ["Legs", "18 Oct 2026, 09:00", "18 Oct 2026, 10:00", "Day note", "Run", "", "Exercise note", "0", "normal", "", "", "3.2", "1200", "7"]])
        let options = ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]), bundle = try ExternalHistoryCSV.decode(bytes, options: options)
        let item = bundle.content.sessions[0].exercises[0]
        XCTAssertEqual(options.source, "Hevy"); XCTAssertEqual(item.mode, .cardio)
        XCTAssertEqual(item.sets[0].meters, 3200); XCTAssertEqual(item.sets[0].seconds, 1200); XCTAssertEqual(item.sets[0].rpe, 7)
        let generic = CSVCodec.render([["When", "Move", "Load", "Count"], ["18/10/2026", "Curl", "12,5", "10"]])
        var map = ExternalCSVOptions(columns: [.date: "When", .exercise: "Move", .weight: "Load", .reps: "Count"]); map.dateFormat = "dd/MM/yyyy"
        XCTAssertEqual(try ExternalHistoryCSV.decode(generic, options: map).content.sessions[0].exercises[0].sets[0].weight, 12.5)
        XCTAssertThrowsError(try ExternalHistoryCSV.decode(CSVCodec.render([["When", "Move", "Load", "Count"], ["18/10/2026", "Curl", "nan", "10"]]), options: map))
    }

    private func externalImport(_ rows: [[String]], _ change: (inout ExternalCSVOptions) -> Void = { _ in }) throws -> HistoryBundle {
        let bytes = CSVCodec.render(rows)
        var options = ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]); change(&options)
        return try ExternalHistoryCSV.decode(bytes, options: options)
    }
    private func failure<T>(_ body: () throws -> T) -> String {
        do { _ = try body(); return "" } catch { return error.localizedDescription }
    }

    func testTypedProgramNameDoesNotDuplicateReimportedWorkouts() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]
        let old = ["2026-10-18 09:30:00", "Upper", "Bench Press (Barbell)", "100", "5"], new = ["2026-10-25 09:30:00", "Upper", "Bench Press (Barbell)", "105", "5"]
        func bundle(_ rows: [[String]], program: String) throws -> HistoryBundle { try externalImport([header] + rows) { $0.programName = program } }
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(bundle([old], program: "PPL")), 1)
        XCTAssertEqual(data.sessions[0].programName, "PPL")
        let tracks = data.variants.count
        // The same export with the name left blank, then a later one: only the new workout is added, to the same track.
        XCTAssertEqual(try data.importHistory(bundle([old], program: "")), 0)
        XCTAssertEqual(try data.importHistory(bundle([old, new], program: "")), 1)
        XCTAssertEqual(data.variants.count, tracks)
        // Earlier builds keyed workouts and tracks by the typed name; typing it again still finds both.
        var older = TrainingData()
        let lower = ["2026-10-19 09:30:00", "Lower", "Squat (Barbell)", "140", "5"], first = try bundle([old, lower], program: "PPL")
        try older.importHistory(first)
        for session in first.content.sessions {
            let s = older.sessions.firstIndex { $0.id == session.id }!, item = session.exercises[0]
            older.sessions[s].id = ExternalHistoryCSV.stableID("strong|session|\(session.name == "Upper" ? old[0] : lower[0])|\(session.name)|PPL")
            let link = older.historyImports.firstIndex { $0.sourceVariantID == item.variantID }!
            older.historyImports[link].sourceVariantID = ExternalHistoryCSV.stableID("strong|variant|\(item.exerciseID)|\(session.name)|PPL")
        }
        let olderTracks = older.variants.count
        let again = try bundle([old, lower, new], program: "PPL")
        XCTAssertEqual(older.historyAdditions(in: again).workouts.count, 1)
        XCTAssertEqual(try older.importHistory(again), 1)
        XCTAssertEqual(older.variants.count, olderTracks)
        XCTAssertEqual(Set(older.sessions.filter { $0.name == "Upper" }.flatMap(\.exercises).map(\.variantID)).count, 1)
        // A program built from the file finds them too, for a day last trained before the update.
        try older.createProgramFromHistory(again, name: "Imported")
        let squat = older.sessions.first { $0.name == "Lower" }!.exercises[0].variantID
        XCTAssertTrue(older.activeProgram!.dayIDs.compactMap(older.routine).contains { $0.slots.contains { $0.variantID == squat } })
        // The workouts imported under the earlier ids join their days too.
        XCTAssertTrue(older.sessions.allSatisfy { $0.routineID != nil && $0.programName == "Imported" })
    }

    func testRepMaximumColumnKeepsTheLoggedCount() throws {
        let sets = try externalImport([["Date", "Workout", "Exercise", "Weight", "Reps", "Rep Max"],
            ["2026-10-18", "Upper", "Bench Press (Barbell)", "60", "13", "12"], ["2026-10-18", "Upper", "Bench Press (Barbell)", "60", "10", "12"]]).content.sessions[0].exercises[0].sets
        XCTAssertEqual(sets.map(\.reps), [13, 10])
        XCTAssertNil(sets[0].plan.repCeiling); XCTAssertEqual(sets[1].plan.repTarget, "10-12")
        // A minimum column holds a target, not a count.
        let target = try externalImport([["Date", "Exercise", "Weight", "Rep Min", "Rep Max"], ["2026-10-18", "Curl", "10", "8", "12"]]).content.sessions[0].exercises[0].sets[0]
        XCTAssertNil(target.reps); XCTAssertEqual(target.plan.repTarget, "8-12")
        XCTAssertEqual(failure { try externalImport([["Date", "Exercise", "Weight", "Reps", "RPE"], ["2026-10-18", "Curl", "10", "8", "11"]]) }, "Invalid rpe on row 2.")
    }

    func testDateFormatChoicesReadSpreadsheetTimes() throws {
        let calendar = Calendar.current
        for (format, text, hour) in [("MM/dd/yyyy", "1/15/2023 8:30", 8), ("dd/MM/yyyy HH:mm:ss", "15/01/2023 08:30", 8), ("dd.MM.yyyy", "15.01.2023 08:30", 8),
                                     ("MM/dd/yyyy", "1/15/2023 8:30 PM", 20), ("", "2023-01-15T08:30:00", 8), ("", "2023-01-15T08:30", 8), ("dd/MM/yyyy", "15/01/2023", 0)] {
            let start = try externalImport([["Date", "Exercise", "Weight", "Reps"], [text, "Curl", "10", "8"]]) { $0.dateFormat = format }.content.sessions[0].startedAt
            let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: start)
            XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute], [2023, 1, 15, hour, hour == 0 ? 0 : 30])
        }
    }

    func testDateOnlyImportOnADayWithoutMidnight() throws {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        // Egypt's clocks go from 00:00 to 01:00 on 26 April 2024.
        NSTimeZone.default = TimeZone(identifier: "Africa/Cairo")!
        let sessions = try externalImport([["Date", "Exercise", "Category", "Weight", "Weight Unit", "Reps"],
            ["2024-04-26", "Curl", "Biceps", "10", "kg", "8"], ["2024-04-25", "Curl", "Biceps", "10", "kg", "8"]]).content.sessions
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "Africa/Cairo")!
        XCTAssertEqual(sessions.map { calendar.component(.day, from: $0.startedAt) }, [26, 25])
        XCTAssertEqual(sessions.map { calendar.component(.hour, from: $0.startedAt) }, [1, 0])
    }

    func testSpreadsheetPaddedColumnsStillImport() throws {
        let strong = Data("Date,Workout Name,Exercise Name,Weight,Reps,,\n2026-10-18 09:30:00,Upper,Bench Press (Barbell),100,5,,\n".utf8)
        let headers = try CSVCodec.parse(strong)[0]
        XCTAssertEqual(try ExternalHistoryCSV.mappingHeaders(strong), headers)
        XCTAssertEqual(headers, ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"])
        let bundle = try ExternalHistoryCSV.decode(strong, options: ExternalHistoryCSV.detect(headers))
        XCTAssertEqual(bundle.content.sessions.count, 1)
        // The app's own logged-set CSV, saved the same way.
        let own = String(decoding: HistoryCSV.export(bundle.content), as: UTF8.self).components(separatedBy: "\r\n").map { $0 + ",," }.joined(separator: "\r\n")
        XCTAssertEqual(try HistoryCSV.decode(Data(own.utf8)).content.sessions.count, 1)
        // A blank header over values is named by its place; a repeated name is reported by name.
        XCTAssertEqual(try CSVCodec.parse(Data("Date,Exercise,Weight,\n2026-10-18,Curl,10,left\n".utf8))[0].last, "Column 4")
        let twice = CSVCodec.render([["Date", "Exercise", "Weight", "Weight"], ["2026-10-18", "Curl", "10", "12"]])
        XCTAssertThrowsError(try ExternalHistoryCSV.mappingHeaders(twice))
        let unnamed = Data("Date,Exercise,Weight, ,,\n2026-10-18,Curl,10,7,,".utf8)
        let columns = try ExternalHistoryCSV.mappingHeaders(unnamed)
        XCTAssertEqual(columns, ["Date", "Exercise", "Weight", "Column 4"])
        var options = ExternalHistoryCSV.detect(columns)
        options.columns[.reps] = "Column 4"
        let decoded = try ExternalHistoryCSV.decode(unnamed, options: options)
        XCTAssertEqual(decoded.content.sessions.first?.exercises.first?.sets.first?.reps, 7)
        XCTAssertEqual(failure { try ExternalHistoryCSV.decode(twice, options: ExternalHistoryCSV.detect(try CSVCodec.parse(twice)[0])) }, "The header has two Weight columns.")
        XCTAssertEqual(failure { try HistoryCSV.decode(CSVCodec.render([["date", "workout", "exercise", "weight_kg", "Weight KG"]])) }, "The header has two Weight KG columns.")
    }

    func testGroupedThousandsAreRefusedAndDecimalCommasRead() throws {
        func set(_ column: String, _ value: String) throws -> LoggedSet {
            try externalImport([["Date", "Exercise", "Reps", column], ["2026-10-18", "Leg press", "10", value]]).content.sessions[0].exercises[0].sets[0]
        }
        XCTAssertEqual(try set("Weight", "102,5").weight, 102.5)
        XCTAssertEqual(try set("Weight", "1500").weight, 1500)
        XCTAssertEqual(try set("Distance", "0,125").meters, 0.125)
        XCTAssertEqual(failure { try set("Weight", "1,000") }, "Invalid weight on row 2. Remove the thousands separators.")
        XCTAssertEqual(failure { try set("Distance", "1,500") }, "Invalid distance on row 2. Remove the thousands separators.")
        XCTAssertEqual(failure { try set("Seconds", "3,600") }, "Invalid set duration on row 2. Remove the thousands separators.")
        // Logged-set and day CSVs read numbers the same way.
        func history(_ weight: String) throws -> HistoryBundle {
            try HistoryCSV.decode(CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps"], ["2026-10-18T09:00:00Z", "Upper", "Leg press", weight, "10"]]))
        }
        XCTAssertEqual(try history("102,5").content.sessions[0].exercises[0].sets[0].weight, 102.5)
        XCTAssertThrowsError(try history("1,200"))
    }

    func testRowsWithNoValuesAreLeftOut() throws {
        let bundle = try externalImport([["Date", "Exercise", "Weight", "Reps", "Notes"], ["2026-10-18", "Curl", "10", "8", ""], ["2026-10-18", "Stretch", "", "", "easy"]])
        XCTAssertEqual(bundle.content.sessions.flatMap(\.exercises).map(\.name), ["Curl"])
        XCTAssertEqual(bundle.content.exercises.map(\.name), ["Curl"])
        XCTAssertTrue(bundle.warnings.contains("1 row with no values was left out."))
        XCTAssertEqual(failure { try externalImport([["Date", "Exercise", "Weight"], ["2026-10-18", "Stretch", ""]]) }, "The file has no logged sets.")
        // Maximum reps alone is a target, not a logged value.
        let ranged = try externalImport([["Date", "Exercise", "Weight", "Reps", "Rep Max"], ["2026-10-18", "Curl", "10", "10", "12"], ["2026-10-18", "Curl", "", "", "12"]])
        XCTAssertEqual(ranged.content.sessions[0].exercises[0].sets.map(\.reps), [10])
        XCTAssertTrue(ranged.warnings.contains("1 row with no values was left out."))
        XCTAssertEqual(failure { try externalImport([["Date", "Exercise", "Rep Max"], ["2026-10-18", "Curl", "12"]]) }, "The file has no logged sets.")
    }

    func testARowWithNoValuesIsLeftOutWhateverItsTypeCellSays() throws {
        let header = ["Date", "Exercise", "Exercise Type", "Weight", "Reps"]
        let bundle = try externalImport([header, ["2026-10-18", "Curl", "strength", "10", "8"], ["2026-10-18", "Curl", "planned", "", ""]])
        XCTAssertEqual(bundle.content.sessions[0].exercises[0].sets.count, 1)
        XCTAssertTrue(bundle.warnings.contains("1 row with no values was left out."))
        // A row that logs something still needs a type the import knows.
        XCTAssertEqual(failure { try externalImport([header, ["2026-10-18", "Curl", "planned", "10", "8"]]) }, "Unknown exercise type on row 2.")
    }

    func testLoggedSetImportInfersAssistanceByExerciseAcrossAllRows() throws {
        let header = ["date", "workout", "exercise", "weight_kg", "reps", "seconds", "equipment"]
        let date = "2026-10-18T09:30:00Z"
        let rows = [
            [date, "Upper", "Pull", "10", "7", "", "Rings"],
            [date, "Upper", "Pull", "50", "6", "", "Cable"],
            [date, "Upper", "Pull", "-12.5", "8", "", "Rings"],
            [date, "Upper", "Pull", "", "5", "", "Rings"],
            [date, "Upper", "Pull", "0", "0", "90", "Rower"]
        ]
        for sequence in [rows, Array(rows.reversed())] {
            let csv = CSVCodec.render([header] + sequence)
            guard case .history(let history) = try CSVImport.read(csv) else { throw TrainingError.invalid("Expected logged sets.") }
            let library = history.content
            XCTAssertEqual(library.exercises.first { $0.equipment == "Cable" }?.mode, .strength)
            XCTAssertEqual(library.exercises.first { $0.equipment == "Rower" }?.mode, .cardio)
            let rings = try XCTUnwrap(library.exercises.first { $0.equipment == "Rings" })
            let item = try XCTUnwrap(library.sessions.first?.exercises.first { $0.exerciseID == rings.id })
            XCTAssertEqual(rings.mode, .bodyweight)
            XCTAssertEqual(item.mode, .bodyweight)
            XCTAssertEqual(item.sets.compactMap(\.weight).sorted(), [-12.5, 10])
            XCTAssertEqual(item.sets.count, 3)
        }
    }

    func testExternalImportReadsAssistedLoads() throws {
        let bundle = try externalImport([["Date", "Exercise", "Weight", "Reps"], ["2026-10-18", "Band dip", "-20", "8"], ["2026-10-18", "Assisted pull-up", "-25", "6"]])
        let items = bundle.content.sessions[0].exercises
        XCTAssertEqual(items.map(\.mode), [.bodyweight, .bodyweight])
        XCTAssertEqual(items[0].sets[0].plan.fixedWeight, -20); XCTAssertEqual(items[0].sets[0].weight, -20)
        var data = TrainingData.starter()
        XCTAssertEqual(try data.importHistory(bundle), 1)
        XCTAssertEqual(data.sessions[0].exercises.map { $0.sets[0].weight }, [-20, -25])
    }

    func testANegativeLoadOnACatalogLiftKeepsItsExerciseAcrossReimports() throws {
        // A Strong export with one negative Lat Pulldown row, then the same export with one more workout.
        let header = ["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Reps", "Distance", "Seconds", "Notes", "Workout Notes", "RPE"]
        let first = [["2026-11-01 18:02:11", "Push Day", "1h", "Lat Pulldown (Cable)", "1", "-10", "8", "0", "0", "", "", ""],
                     ["2026-11-01 18:02:11", "Push Day", "1h", "Lat Pulldown (Cable)", "2", "50", "8", "0", "0", "", "", ""]]
        let later = ["2026-11-05 18:00:00", "Push Day", "1h", "Lat Pulldown (Cable)", "1", "55", "8", "0", "0", "", "", ""]
        // The catalog lists Lat pulldown as strength, and that type picks the exercise, as it did in Build 42.
        XCTAssertEqual(try externalImport([header] + first).content.exercises.map(\.mode), [.strength])
        var data = TrainingData.starter(unit: .kg)
        XCTAssertEqual(try data.importHistory(externalImport([header] + first)), 1)
        XCTAssertEqual(try data.importHistory(externalImport([header] + first + [later])), 1)
        let items = data.sessions.flatMap(\.exercises)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(Set(items.map(\.exerciseID)).count, 1)
        XCTAssertEqual(Set(items.map(\.variantID)).count, 1)
        XCTAssertEqual(items.map(\.mode), [.strength, .strength])
        XCTAssertEqual(items.last?.sets.map(\.weight), [55])
        XCTAssertEqual(data.exercises.filter { $0.name.lowercased().contains("lat pull") }.map(\.mode), [.strength])
    }

    func testStress_importers_blankWeightOnALaterRowDoesNotSplitAnExercise() throws {
        let bundle = try externalImport([["Date", "Workout", "Exercise", "Weight", "Reps"],
            ["2026-10-18", "Upper", "Custom lift", "50", "5"], ["2026-10-18", "Upper", "Custom lift", "", "10"], ["2026-10-25", "Upper", "Custom lift", "", "12"]])
        XCTAssertEqual(bundle.content.exercises.map(\.mode), [.strength])
        XCTAssertEqual(bundle.content.sessions.map { $0.exercises.count }, [1, 1])
        XCTAssertEqual(bundle.content.sessions[0].exercises[0].sets.map(\.reps), [5, 10])
        // A row of zeros does not turn a cardio lift into a lifted one.
        let rows = try externalImport([["Date", "Exercise", "Weight", "Reps", "Distance", "Seconds"], ["2026-10-18", "Sled row", "", "", "2000", "480"], ["2026-10-19", "Sled row", "0", "0", "0", "0"]])
        XCTAssertEqual(rows.content.exercises.map(\.mode), [.cardio])
    }

    func testStress_importers_jsonNullDateFieldFallsBackToTheNextDateKey() throws {
        let json = Data("""
        {"workouts":[{"title":null,"name":"Push","start_time":null,"started_at":"2026-10-18T09:30:00Z","exercises":[{"title":null,"name":"Bench","sets":[{"index":null,"type":null,"set_type":"warmup","weight_kg":60,"reps":8}]}]}]}
        """.utf8)
        let bytes = try ExternalHistoryJSON.csv(json)
        let session = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0])).content.sessions[0]
        XCTAssertEqual(session.name, "Push"); XCTAssertEqual(session.startedAt, ISO8601DateFormatter().date(from: "2026-10-18T09:30:00Z"))
        XCTAssertEqual(session.exercises[0].name, "Bench")
        XCTAssertEqual(session.exercises[0].sets[0].plan.kind, .warmup); XCTAssertEqual(session.exercises[0].sets[0].sourceFields?["set_index"], "0")
        XCTAssertEqual(failure { try ExternalHistoryJSON.csv(Data("{\"schemaVersion\":1}".utf8)) }, "Use Restore Backup in Settings for a Setform backup.")
        XCTAssertEqual(failure { try HistoryCSV.decode(CSVCodec.render([["date", "exercise"]])) }, "Use a Setform day/program CSV or logged-set CSV with date, workout, exercise, and weight_kg columns.")
    }

    func testDeviceSyncMergesIndependentEditsAndKeepsLocalPreferences() throws {
        let original = TrainingData.starter(); var a = original, b = original
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(original); _ = try right.merge([left], into: original)
        a.routines[0].notes = "A"; b.routines[1].notes = "B"; b.settings.unit = .kg
        try left.capture(a); try right.capture(b)
        a = try left.merge([right], into: a); b = try right.merge([left], into: b)
        XCTAssertEqual(a.routines.first { $0.id == original.routines[0].id }?.notes, "A")
        XCTAssertEqual(a.routines.first { $0.id == original.routines[1].id }?.notes, "B")
        XCTAssertEqual(b.settings.unit, .kg); XCTAssertEqual(a.settings.unit, .lb)
        XCTAssertEqual(left.records, right.records)
        XCTAssertEqual(try DeviceSyncState.decode(left.encoded()), left)
    }

    func testSyncTombstonesAndConcurrentEditsConvergeWithoutResurrection() throws {
        var a = TrainingData.starter(), b = a
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(a); b = try right.merge([left], into: b)
        let stale = right, removed = a.routines[0].id
        a.removeDay(removed); try left.capture(a)
        b = try right.merge([left], into: b)
        XCTAssertNil(b.routine(removed))
        b = try right.merge([stale], into: b); XCTAssertNil(b.routine(removed))
        let key = a.variants[0].id
        a.variants[0].notes = "left"; b.variants[b.variants.firstIndex { $0.id == key }!].notes = "right"
        try left.capture(a); try right.capture(b)
        a = try left.merge([right], into: a); b = try right.merge([left], into: b)
        XCTAssertEqual(a.variant(key)?.notes, b.variant(key)?.notes)
    }

    func testThreeOfflineWorkoutsKeepTheirOwnCorrectionsAfterStaleReplicasAndRestart() throws {
        let plan = TrainingData.starter()
        var libraries = Array(repeating: plan, count: 3)
        var devices = libraries.map { _ in DeviceSyncState() }
        var expected: [UUID: (weight: Double, reps: Int)] = [:]
        for i in devices.indices {
            try devices[i].capture(libraries[i])
            libraries[i].settings.fillsRepsOnCheck = i != 1
        }
        let stale = devices
        // All three used the same routine offline. Edits to a completed set belong only to its workout.
        for i in devices.indices {
            var data = libraries[i]
            let now = Date(timeIntervalSince1970: 1_777_777_777.125 + Double(i * 3600))
            try data.start(routineID: plan.routines[0].id, now: now)
            let session = try XCTUnwrap(data.activeSession), row = session.exercises[0], set = row.sets[0]
            try data.setLoggedWeight(40, exerciseID: row.id, setID: set.id)
            try data.toggleSet(exerciseID: row.id, setID: set.id, now: now.addingTimeInterval(10))
            let weight = Double(i + 41) + 0.625
            try data.setLoggedWeight(weight, exerciseID: row.id, setID: set.id)
            data.activeSession!.exercises[0].sets[0].reps = i + 7
            expected[session.id] = (weight, i + 7)
            try data.finish(now: now.addingTimeInterval(60))
            libraries[i] = try LocalRepository.decode(LocalRepository.encode(data))
            try devices[i].capture(data)
        }
        let restored = try devices.map { try DeviceSyncState.decode($0.encoded()) }
        for i in devices.indices {
            var device = restored[i]
            let peers = i == 1 ? Array(restored.reversed()) : restored
            var library = try device.synchronize(libraries[i], with: peers)
            library = try device.synchronize(library, with: stale)
            XCTAssertEqual(library.settings.fillsRepsOnCheck, i != 1)
            XCTAssertEqual(library.sessions.count, expected.count)
            XCTAssertEqual(Set(library.sessions.map(\.id)), Set(expected.keys))
            for session in library.sessions {
                let set = session.exercises[0].sets[0]
                XCTAssertNotNil(set.completedAt)
                XCTAssertEqual(set.weight, expected[session.id]?.weight)
                XCTAssertEqual(set.reps, expected[session.id]?.reps)
            }
        }
    }

    func testSyncRejectsBrokenReferencesAtomically() throws {
        var data = TrainingData.starter(), state = DeviceSyncState()
        try state.capture(data)
        var remote = state
        // A plan of an exercise no device has.
        var broken = data.variants[0]; broken.exerciseID = UUID()
        remote.clock += 1
        remote.records["variant/\(broken.id.uuidString)"] = SyncRecord(revision: SyncRevision(counter: remote.clock, device: remote.deviceID), payload: try JSONEncoder().encode(broken))
        let before = state
        XCTAssertThrowsError(try state.merge([remote], into: data))
        XCTAssertEqual(state, before)
        try data.start(routineID: data.dayTemplates[0].id)
        var same = before; let restored = try same.merge([before], into: data)
        XCTAssertEqual(restored.activeSession?.id, data.activeSession?.id)
    }

    func testSyncKeepsAnExerciseOneDeviceDeletedWhileAnotherPutItToUse() throws {
        var a = TrainingData.starter(), b = a
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(a); b = try right.merge([left], into: b)
        let press = a.exercises.first { $0.name == "Seated dumbbell press" }!, curl = a.exercises.first { $0.name == "Dumbbell curl" }!
        let template = a.dayTemplates[0].id
        // One device deletes two unused exercises while the other puts one of them in a saved day.
        try a.deleteExercise(press.id); try a.deleteExercise(curl.id); try left.capture(a)
        try b.addExercises([press.id], to: template); try right.capture(b)
        b = try right.merge([left], into: b)
        XCTAssertNotNil(b.exercise(press.id))
        XCTAssertNil(b.exercise(curl.id))
        // The replica that merge leaves gives the one in use back to the device that deleted it.
        a = try left.merge([right], into: a)
        XCTAssertNotNil(a.exercise(press.id))
        XCTAssertNil(a.exercise(curl.id))
        XCTAssertEqual(a.routine(template)?.slots, b.routine(template)?.slots)
        XCTAssertEqual(Set(a.exercises.map(\.id)), Set(b.exercises.map(\.id)))
    }

    func testSyncKeepsAnExerciseInUseWhenTheDeviceThatDeletedItMergesTheUseFirst() throws {
        // A pass captures the library, then merges the other device's replica, as a folder sync does.
        func pass(_ data: inout TrainingData, _ state: inout DeviceSyncState, from other: DeviceSyncState) throws {
            try state.capture(data); data = try state.merge([other], into: data)
        }
        for workout in [false, true] {
            var a = TrainingData.starter(), b = a
            var left = DeviceSyncState(), right = DeviceSyncState()
            try pass(&a, &left, from: right); try pass(&b, &right, from: left)
            let press = a.exercises.first { $0.name == "Seated dumbbell press" }!
            let template = a.dayTemplates[0].id
            // One device deletes an unused exercise. The other, before it hears of that, puts the exercise in a
            // saved day or finishes a workout with it, and syncs first.
            try a.deleteExercise(press.id)
            if workout {
                try b.start(routineID: template)
                try b.addExerciseToSession(press.id)
                let item = b.activeSession!.exercises.last!
                try b.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
                try b.finish()
            } else { try b.addExercises([press.id], to: template) }
            try pass(&b, &right, from: left)
            // The device that deleted it has no copy of its own; it keeps the one the other device's replica holds.
            try pass(&a, &left, from: right)
            XCTAssertNotNil(a.exercise(press.id))
            try pass(&b, &right, from: left); try pass(&a, &left, from: right)
            XCTAssertNotNil(b.exercise(press.id))
            XCTAssertEqual(Set(a.exercises.map(\.id)), Set(b.exercises.map(\.id)))
            XCTAssertEqual(Set(a.variants.map(\.id)), Set(b.variants.map(\.id)))
            XCTAssertEqual(a.routine(template)?.slots, b.routine(template)?.slots)
            XCTAssertEqual(a.sessions.map(\.id), b.sessions.map(\.id))
        }
    }

    func testSyncKeepsAPlanInUseWithThePlanItWasSwappedInFor() throws {
        var a = TrainingData.starter(), b = a
        var left = DeviceSyncState(), right = DeviceSyncState()
        let template = a.dayTemplates[0].id
        let press = a.exercises.first { $0.name == "Seated dumbbell press" }!, curl = a.exercises.first { $0.name == "Dumbbell curl" }!
        // A day plans one exercise swapped for another.
        try a.addExercises([press.id], to: template)
        let slot = a.routine(template)!.slots.last!
        try a.swapSlotExercise(routineID: template, slotID: slot.id, to: curl.id)
        let swappedIn = a.routine(template)!.slots.last!.variantID
        try left.capture(a); b = try right.merge([left], into: b)
        // One device takes it out of the day, then deletes both exercises. The other finishes the day's workout first.
        let r = a.routines.firstIndex { $0.id == template }!
        a.routines[r].slots.removeAll { $0.id == slot.id }; try left.capture(a)
        try a.deleteExercise(press.id); try a.deleteExercise(curl.id); try left.capture(a)
        try b.start(routineID: template)
        let item = b.activeSession!.exercises.first { $0.variantID == swappedIn }!
        try b.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try b.finish(); try right.capture(b)
        let used = right
        a = try left.merge([used], into: a)
        b = try right.merge([left], into: b)
        a = try left.merge([right], into: a)
        for data in [a, b] {
            XCTAssertNotNil(data.exercise(press.id)); XCTAssertNotNil(data.exercise(curl.id))
            XCTAssertEqual(data.variant(swappedIn)?.substitutionSourceID, slot.variantID)
        }
        XCTAssertEqual(Set(a.variants.map(\.id)), Set(b.variants.map(\.id)))
    }

    func testRepRangesCanBeCompletedWithoutInventingAnActualCount() throws {
        for rule in [LoadRule.none, .working] {
            var data = TrainingData.starter()
            // With Fill Reps When a Set Is Checked off.
            data.settings.fillsRepsOnCheck = false
            let day = data.dayTemplates[0]
            let id = day.slots[0].variantID
            let v = data.variants.firstIndex { $0.id == id }!
            data.variants[v].workingWeight = 100
            data.variants[v].progression.mode = .double
            data.variants[v].sets = [SetPlan(load: rule, reps: 12, repCeiling: 15)]
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            XCTAssertNil(item.sets[0].reps)
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
            try data.finish()
            XCTAssertEqual(data.variant(id)!.workingWeight, 100)
            XCTAssertTrue(data.points(exerciseID: item.exerciseID, metric: .reps).isEmpty)
            XCTAssertTrue(data.points(exerciseID: item.exerciseID, metric: .volume).isEmpty)
            let restored = try LocalRepository.decode(LocalRepository.encode(data))
            XCTAssertEqual(restored.sessions[0].exercises[0].sets[0].plan.repTarget, "12-15")
            XCTAssertNil(restored.sessions[0].exercises[0].sets[0].reps)
            let csv = try HistoryCSV.decode(HistoryCSV.export(data)).content
            XCTAssertNil(csv.sessions[0].exercises[0].sets[0].reps)
            XCTAssertEqual(csv.sessions[0].exercises[0].sets[0].plan.repTarget, "12-15")
            data.sessions[0].exercises[0].sets[0].reps = 14
            XCTAssertEqual(data.points(exerciseID: item.exerciseID, metric: .reps).first?.value, 14)
            XCTAssertEqual(data.sessions[0].exercises[0].sets[0].plan.repTarget, "12-15")
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testAddingAndSubstitutingRangeSetsKeepTargetsSeparateFromActualCounts() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].sets = [SetPlan(reps: 12, repCeiling: 15)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].reps = 13
        try data.addSessionSet(to: item.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[0].reps, 13)
        XCTAssertNil(data.activeSession!.exercises[0].sets[1].reps)
        try data.substitute(sessionExerciseID: item.id, with: data.exercises.first { $0.name == "Incline dumbbell press" }!.id, future: false)
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[0].reps, 13)
        XCTAssertNil(sets[1].reps)
        XCTAssertEqual(sets.map { $0.plan.repTarget }, ["12-15", "12-15"])
        XCTAssertNoThrow(try data.validated())
    }

    func testAPartRepCarriesThroughSwapFillUndoAndHistoryCopies() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].sets = [SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 6, repCeiling: 10)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0], first = item.sets[0].id, second = item.sets[1].id
        func set(_ id: UUID) -> LoggedSet { data.activeSession!.exercises[0].sets.first { $0.id == id }! }
        try data.setLoggedReps(8.5, exerciseID: item.id, setID: first)
        XCTAssertEqual(set(first).repCount, 8.5); XCTAssertEqual(set(first).reps, 8)
        // A copy starts at its target, with nothing of the count it was copied from.
        let copy = try data.duplicateSessionSet(exerciseID: item.id, setID: first)
        XCTAssertEqual(set(copy).repCount, 8)
        data.removeSessionSet(exerciseID: item.id, setID: copy)
        // Undo puts back the part rep while a later edit elsewhere stays.
        let before = data.activeSession!
        try data.setLoggedReps(9.25, exerciseID: item.id, setID: first)
        let after = data.activeSession!
        try data.setLoggedWeight(70, exerciseID: item.id, setID: second)
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(set(first).repCount, 8.5); XCTAssertEqual(set(second).weight, 70)
        // Previous fills, and checking a range set fills, with the exact count.
        var previous = set(second)
        previous.repCount = 7.5; previous.weight = 80; previous.completedAt = Date()
        XCTAssertEqual(set(second).filledReps(previous: previous), 7.5)
        try data.toggleSet(exerciseID: item.id, setID: second, previous: previous)
        XCTAssertEqual(set(second).repCount, 7.5)
        try data.toggleSet(exerciseID: item.id, setID: second)
        try data.fillSessionSet(exerciseID: item.id, setID: second, from: previous)
        XCTAssertEqual(set(second).repCount, 7.5)
        // A swap keeps both counts.
        try data.substitute(sessionExerciseID: item.id, with: data.exercises.first { $0.name == "Incline dumbbell press" }!.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.repCount), [8.5, 7.5])
        // A set added in History copies the last one done, part rep included.
        let swapped = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: swapped.id, setID: swapped.sets[0].id)
        try data.finish()
        var session = data.sessions.last!
        let added = try XCTUnwrap(session.addSet(to: swapped.id))
        XCTAssertEqual(session.exercises.first { $0.id == swapped.id }?.sets.first { $0.id == added }?.repCount, 8.5)
        XCTAssertNoThrow(try data.validated())
    }

    func testRPEOnlyTargetsAndLiveRangeEditsRemainIndependent() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].sets = [SetPlan(load: .none, reps: nil, repCeiling: nil, rpe: 7)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertNil(item.sets[0].reps)
        XCTAssertNil(item.sets[0].weight)
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[0].id, plan: SetPlan(load: .none, reps: 12, repCeiling: 15, rpe: 8))
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].reps)
        try data.substitute(sessionExerciseID: item.id, with: data.exercises.first { $0.name == "Dumbbell lateral raise" }!.id, future: false)
        let replacement = data.activeSession!.exercises[0]
        XCTAssertEqual(replacement.sets[0].plan.repTarget, "12-15")
        XCTAssertNil(replacement.sets[0].reps)
        try data.replaceSetPlan(exerciseID: replacement.id, setID: replacement.sets[0].id, plan: SetPlan(load: .none, reps: nil, repCeiling: nil, rpe: 7))
        // The target RPE is not logged as the actual one; an RPE-only set still checks off.
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].rpe)
        data.activeSession!.exercises[0].sets[0].rpe = 7.5
        try data.toggleSet(exerciseID: replacement.id, setID: replacement.sets[0].id)
        try data.finish()
        XCTAssertEqual(data.points(exerciseID: replacement.exerciseID, metric: .rpe).first?.value, 7.5)
        XCTAssertTrue(data.points(exerciseID: replacement.exerciseID, metric: .reps).isEmpty)
        XCTAssertNoThrow(try HistoryCSV.decode(HistoryCSV.export(data)))
    }

    func testProgramHistoryFilteringAndTitlesSurviveRenameRemovalAndCSV() throws {
        var data = TrainingData.starter()
        let program = data.activeProgram!
        let dayID = program.dayIDs[0]
        try data.start(routineID: dayID)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        let recorded = data.sessions[0]
        XCTAssertEqual(data.title(for: recorded), "Starter - Upper")
        var legacy = recorded; legacy.id = UUID(); legacy.programID = nil; legacy.programName = nil
        var other = recorded; other.id = UUID(); other.programID = UUID(); other.programName = "Other"
        data.sessions += [legacy, other]
        XCTAssertEqual(data.sessions(inProgram: program.id).count, 2)
        XCTAssertEqual(data.sessions(inProgram: other.programID).count, 1)
        XCTAssertEqual(data.sessions(inProgram: nil).count, 3)
        data.programs[0].name = "Renamed"
        XCTAssertEqual(data.title(for: recorded), "Starter - Upper")
        let csv = try HistoryCSV.decode(HistoryCSV.export(data))
        var target = TrainingData.starter()
        XCTAssertEqual(try target.importHistory(csv), 3)
        XCTAssertEqual(target.sessions(inProgram: program.id).count, 1)
        XCTAssertEqual(target.title(for: target.sessions.first { $0.id == recorded.id }!), "Starter - Upper")
        XCTAssertEqual(target.recordedPrograms.first { $0.id == program.id }?.name, "Starter")
        data.removeProgram(program.id)
        XCTAssertEqual(data.sessions(inProgram: program.id).count, 1)
        XCTAssertEqual(data.title(for: recorded), "Starter - Upper")
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.recordedPrograms.first { $0.id == program.id }?.name, "Starter")
    }

    func testSubstitutionDoesNotBorrowAnUnrelatedTrackWithTheSameLabel() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let original = data.variant(day.slots.last!.variantID)!
        let target = data.exercises.first { $0.name == "Dumbbell lateral raise" }!
        let foreign = Variant(exerciseID: target.id, label: original.label, workingWeight: 80, notes: "Other day", sets: [SetPlan(reps: 3, repCeiling: nil)])
        data.variants.append(foreign)
        let otherDay = Routine(name: "Other", slots: [RoutineSlot(variantID: foreign.id)])
        data.routines.append(otherDay)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises.last!
        try data.substitute(sessionExerciseID: item.id, with: target.id, future: true)
        let replacement = data.activeSession!.exercises.last!
        XCTAssertNotEqual(replacement.variantID, foreign.id)
        XCTAssertNil(replacement.sets[0].weight)
        try editFirstWorkingWeight(&data, weight: 10, exerciseID: replacement.id, saveFuture: true)
        XCTAssertEqual(data.variant(foreign.id), foreign)
        let storedID = replacement.variantID
        try data.substitute(sessionExerciseID: replacement.id, with: original.exerciseID, future: true)
        let returned = data.activeSession!.exercises.last!
        XCTAssertEqual(returned.variantID, original.id)
        try data.substitute(sessionExerciseID: returned.id, with: target.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.last!.variantID, storedID)
        XCTAssertEqual(data.activeSession!.exercises.last!.workingWeight, 10)
        XCTAssertEqual(data.routine(otherDay.id), otherDay)
        XCTAssertNoThrow(try data.validated())
    }

    func testIncrementalHistoryImportsKeepOneTrackAcrossRenamesAndBackupReload() throws {
        var source = TrainingData.starter()
        var target = TrainingData.starter()
        let day = source.dayTemplates[0]
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try source.start(routineID: day.id, now: start)
        var item = source.activeSession!.exercises[0]
        try source.toggleSet(exerciseID: item.id, setID: item.sets.first { $0.plan.kind == .working }!.id, now: start)
        try source.finish(now: start.addingTimeInterval(600))
        XCTAssertEqual(try target.importHistory(HistoryCSV.decode(HistoryCSV.export(source))), 1)
        let first = target.sessions[0].exercises[0]
        target = try LocalRepository.decode(LocalRepository.encode(target))
        let e = source.exercises.firstIndex { $0.id == item.exerciseID }!
        source.exercises[e].name = "Renamed press"
        try source.start(routineID: day.id, now: start.addingTimeInterval(86400))
        item = source.activeSession!.exercises[0]
        try source.toggleSet(exerciseID: item.id, setID: item.sets.first { $0.plan.kind == .working }!.id, now: start.addingTimeInterval(86400))
        try source.finish(now: start.addingTimeInterval(87000))
        // Import just the new workout, without overlapping rows to infer from.
        var delta = source; delta.sessions = [source.sessions[1]]
        XCTAssertEqual(try target.importHistory(HistoryCSV.decode(HistoryCSV.export(delta))), 1)
        let second = target.sessions[1].exercises[0]
        XCTAssertEqual(second.variantID, first.variantID)
        XCTAssertEqual(second.exerciseID, first.exerciseID)
        XCTAssertEqual(second.name, "Renamed press")
        XCTAssertEqual(target.points(exerciseID: first.exerciseID, variantID: first.variantID, metric: .weight).count, 2)
        XCTAssertEqual(try target.importHistory(HistoryCSV.decode(HistoryCSV.export(source))), 0)
        XCTAssertNoThrow(try target.validated())
    }

    func testLiveAddedExerciseUsesItsDayTrackRatherThanMatchingLabels() throws {
        var data = TrainingData.starter()
        let upper = data.dayTemplates[0], lower = data.dayTemplates[1]
        let exercise = data.exercises.first { $0.name == "Dumbbell curl" }!
        let foreign = Variant(exerciseID: exercise.id, label: upper.name, workingWeight: 90)
        data.variants.append(foreign)
        try data.start(routineID: upper.id)
        try data.addExerciseToSession(exercise.id)
        let added = data.activeSession!.exercises.last!
        XCTAssertNotEqual(added.variantID, foreign.id)
        try editFirstWorkingWeight(&data, weight: 12, exerciseID: added.id, saveFuture: true)
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.finish()
        try data.start(routineID: lower.id)
        try data.addExerciseToSession(exercise.id)
        let other = data.activeSession!.exercises.last!
        XCTAssertNotEqual(other.variantID, added.variantID)
        // A new day's plan starts from the one the exercise was last done with.
        XCTAssertEqual(other.workingWeight, 12)
        data.activeSession = nil
        try data.start(routineID: upper.id)
        data.activeSession!.name = "Renamed session"
        try data.addExerciseToSession(exercise.id)
        XCTAssertEqual(data.activeSession!.exercises.last!.variantID, added.variantID)
        XCTAssertEqual(data.activeSession!.exercises.last!.workingWeight, 12)
        data.activeSession = Session(name: upper.name)
        try data.addExerciseToSession(exercise.id)
        XCTAssertNotEqual(data.activeSession!.exercises.last!.variantID, added.variantID)
        XCTAssertNotEqual(data.activeSession!.exercises.last!.variantID, foreign.id)
        XCTAssertEqual(data.variant(foreign.id), foreign)
        XCTAssertNoThrow(try data.validated())
    }

    func testLiveAddedExerciseUsesLatestDatedTrackWhenHistoryIsUnsorted() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let exercise = data.exercises.first { $0.name == "Dumbbell curl" }!
        let older = Variant(exerciseID: exercise.id, label: "Older", workingWeight: 9)
        let newer = Variant(exerciseID: exercise.id, label: "Newer", workingWeight: 17)
        data.variants += [older, newer]
        func historical(_ variant: Variant, at time: Double) -> Session {
            let date = Date(timeIntervalSince1970: time)
            var item = SessionExercise(variant: variant, exercise: exercise)
            item.sets[0].completedAt = date
            return Session(routineID: day.id, name: day.name, startedAt: date, endedAt: date.addingTimeInterval(60), exercises: [item])
        }
        data.sessions = [historical(newer, at: 200), historical(older, at: 100)]
        try data.start(routineID: day.id)
        try data.addExerciseToSession(exercise.id)
        XCTAssertEqual(data.activeSession!.exercises.last!.variantID, newer.id)
        XCTAssertEqual(data.activeSession!.exercises.last!.workingWeight, 17)
        XCTAssertEqual(data.variant(older.id), older)
        XCTAssertNoThrow(try data.validated())
    }

    func testCopiedSubstitutedDayStartsAnIndependentSubstitutionFamily() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let original = data.variant(day.slots.last!.variantID)!
        let target = data.exercises.first { $0.name == "Dumbbell lateral raise" }!
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises.last!
        data.activeSession!.exercises[data.activeSession!.exercises.count - 1].notes = "Shoulder note before swapping"
        try data.substitute(sessionExerciseID: item.id, with: target.id, future: true)
        XCTAssertEqual(data.activeSession!.exercises.last!.notes, "Shoulder note before swapping")
        let replacementID = data.activeSession!.exercises.last!.variantID
        let copyID = try data.saveDayAsTemplate(day.id, name: "Copied day")
        data.activeSession = nil
        try data.start(routineID: copyID)
        let copied = data.activeSession!.exercises.last!
        XCTAssertNotEqual(copied.variantID, replacementID)
        try data.substitute(sessionExerciseID: copied.id, with: original.exerciseID, future: true)
        XCTAssertNotEqual(data.activeSession!.exercises.last!.variantID, original.id)
        XCTAssertEqual(data.routine(day.id)!.slots.last!.variantID, replacementID)
        XCTAssertNoThrow(try data.validated())
    }

    func testLegacyHistoryImportRecoversTrackIdentityFromOverlappingSessions() throws {
        var source = TrainingData.starter()
        let dayID = source.dayTemplates[0].id
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var target = TrainingData.starter()
        var firstID: UUID?
        for index in 0..<2 {
            let now = start.addingTimeInterval(Double(index) * 86400)
            try source.start(routineID: dayID, now: now)
            let item = source.activeSession!.exercises[0]
            try source.toggleSet(exerciseID: item.id, setID: item.sets.first { $0.plan.kind == .working }!.id, now: now)
            try source.finish(now: now.addingTimeInterval(600))
            XCTAssertEqual(try target.importHistory(HistoryCSV.decode(HistoryCSV.export(source))), 1)
            if index == 0 { firstID = target.sessions[0].exercises[0].variantID; target.historyImports = [] }
        }
        XCTAssertEqual(target.sessions[1].exercises[0].variantID, firstID)
        XCTAssertEqual(target.historyImports.count, 1)
        let before = target
        var broken = target
        broken.historyImports[0].variantID = UUID()
        XCTAssertThrowsError(try broken.validated())
        XCTAssertEqual(target, before)
    }

    func testHistoryCSVTransfersSnapshotsAndNotesWithoutChangingExistingPlans() throws {
        var source = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try source.start(routineID: source.routines[0].id, now: start)
        source.activeSession!.notes = "Workout \"note\", =literal"
        source.activeSession!.exercises[0].notes = "=1+1\nSeat 4"
        source.activeSession!.exercises[0].recurringNotes = "Recurring note"
        let exercise = source.activeSession!.exercises[0]
        try source.toggleSet(exerciseID: exercise.id, setID: exercise.sets[0].id, now: start.addingTimeInterval(30))
        try source.finish(now: start.addingTimeInterval(1200))
        let original = source.sessions[0]
        let bundle = try HistoryCSV.decode(HistoryCSV.export(source))
        let log = bundle.content.sessions[0]
        XCTAssertEqual(log.id, original.id)
        XCTAssertEqual(log.startedAt, original.startedAt)
        XCTAssertEqual(log.endedAt, original.endedAt)
        XCTAssertEqual(log.notes, original.notes)
        XCTAssertEqual(log.exercises[0].notes, original.exercises[0].notes)
        XCTAssertEqual(log.exercises[0].recurringNotes, original.exercises[0].recurringNotes)
        XCTAssertEqual(log.exercises[0].sets[0].weight, original.exercises[0].sets[0].weight)
        XCTAssertEqual(log.exercises[0].sets[0].completedAt, original.exercises[0].sets[0].completedAt)
        let plans = source.variants
        XCTAssertEqual(try source.importHistory(bundle), 0)
        XCTAssertEqual(source.variants, plans)
        var target = TrainingData.starter()
        let before = target.variants
        XCTAssertEqual(try target.importHistory(bundle), 1)
        XCTAssertEqual(try target.importHistory(bundle), 0)
        XCTAssertEqual(Array(target.variants.prefix(before.count)), before)
        XCTAssertNoThrow(try target.validated())
    }

    func testHistoryCSVInterleavedWorkoutsKeepTheirOrderAndLatestPlan() throws {
        let a = UUID(), b = UUID()
        let rows = [
            "date,workout,session_id,exercise,weight_kg,reps,notes",
            "2026-10-18T12:00:00Z,Upper,\(a),Press,50,8,First",
            "2026-10-25T12:00:00Z,Upper,\(b),Row,35,12,Second",
            "2026-10-18T12:00:00Z,Upper,\(a),Row,30,10,",
            "2026-10-25T12:00:00Z,Upper,\(b),Press,55.625,11,",
            "2026-10-18T12:00:00Z,Upper,\(a),Press,45,7,First"
        ]
        let read = try HistoryCSV.decode(Data(rows.joined(separator: "\n").utf8)).content
        XCTAssertEqual(read.sessions.map(\.id), [a, b])
        let first = read.sessions[0].exercises
        XCTAssertEqual(first.map(\.name), ["Press", "Row"])
        XCTAssertEqual(first[0].sets.map(\.reps), [8, 7])
        XCTAssertEqual(first[1].notes, "")
        XCTAssertEqual(read.variant(first[0].variantID)?.sets.map(\.reps), [11])
        XCTAssertEqual(read.variant(first[1].variantID)?.sets.map(\.reps), [12])
        XCTAssertEqual(read.sessions[1].exercises.map(\.name), ["Row", "Press"])
        XCTAssertEqual(read.sessions[1].exercises.last?.sets.first?.weight, 55.625)
        let conflict = rows + ["2026-10-18T12:00:00Z,Lower,\(a),Press,45,7,First"]
        XCTAssertThrowsError(try HistoryCSV.decode(Data(conflict.joined(separator: "\n").utf8)))
    }

    func testHistoryCSVKeepsEachPinnedNoteAndRestWhenTheyChange() throws {
        var source = TrainingData.starter()
        let epoch = Date(timeIntervalSince1970: 1_700_000_000)
        for index in 0..<3 {
            let date = epoch.addingTimeInterval(86400 * Double(index))
            try source.start(routineID: source.routines[0].id, now: date)
            source.activeSession!.exercises[0].recurringNotes = "Seat \(index + 1)"
            source.activeSession!.exercises[0].restSeconds = 60 + 30 * index
            let item = source.activeSession!.exercises[0]
            for set in item.sets.prefix(index + 1) {
                try source.toggleSet(exerciseID: item.id, setID: set.id, now: date.addingTimeInterval(120))
            }
            try source.finish(now: date.addingTimeInterval(600))
        }
        let history = try HistoryCSV.decode(HistoryCSV.export(source)).content
        XCTAssertEqual(history.sessions.map { $0.exercises[0].recurringNotes }, ["Seat 1", "Seat 2", "Seat 3"])
        XCTAssertEqual(history.sessions.map { $0.exercises[0].restSeconds }, [60, 90, 120])
        XCTAssertEqual(history.variants.first?.notes, "Seat 3")
        XCTAssertEqual(history.variants.first?.restSeconds, 120)
    }

    func testProgramFromHistoryUsesLatestExerciseTypeInEitherFileOrder() throws {
        let header = ["date", "workout", "exercise", "weight_kg", "reps", "mode"]
        let earlier = ["2026-10-18T09:30:00Z", "Upper", "Pull", "80", "5", "strength"]
        let later = ["2026-10-19T09:30:00Z", "Upper", "Pull", "-12.5", "8", "bodyweight"]
        for rows in [[earlier, later], [later, earlier]] {
            let history = try HistoryCSV.decode(CSVCodec.render([header] + rows))
            let sessions = history.content.sessions.sorted { $0.startedAt < $1.startedAt }
            XCTAssertEqual(sessions.map { $0.exercises[0].mode }, [.strength, .bodyweight])
            var data = TrainingData()
            try data.importHistory(history)
            try data.createProgramFromHistory(history, name: "Imported")
            try data.start(routineID: XCTUnwrap(data.routines.first?.id))
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            XCTAssertEqual(item.mode, .bodyweight)
            XCTAssertEqual(item.sets[0].weight, -12.5)
        }
    }

    func testHistoryCSVKeepsRenamedExerciseSnapshotsAndLegacyImportIsStable() throws {
        var source = TrainingData.starter()
        let dayID = source.routines[0].id
        for index in 0..<2 {
            try source.start(routineID: dayID, now: Date(timeIntervalSince1970: 1_800_000_000 + Double(index * 86400)))
            let item = source.activeSession!.exercises[0]
            if index == 1 { source.activeSession!.exercises[0].name = "Renamed movement"; source.activeSession!.exercises[0].label = "Renamed track" }
            try source.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
            try source.finish()
        }
        let bundle = try HistoryCSV.decode(HistoryCSV.export(source))
        XCTAssertEqual(bundle.content.sessions[1].exercises[0].name, "Renamed movement")
        XCTAssertEqual(bundle.content.sessions[1].exercises[0].label, "Renamed track")
        let csv = Data("date,workout,exercise,variant,weight_kg,reps,seconds,meters,rpe,notes\n2026-10-18T12:00:00Z,Upper,Press,Heavy,50,5,,,8,Test".utf8)
        let legacy = try HistoryCSV.decode(csv)
        XCTAssertEqual(legacy.warnings.count, 1)
        var target = TrainingData.starter()
        XCTAssertEqual(try target.importHistory(legacy), 1)
        XCTAssertEqual(try target.importHistory(HistoryCSV.decode(csv)), 0)
        XCTAssertNoThrow(try target.validated())
    }

    func testLongContextNamesAndClampedDropCountsStayValid() throws {
        var data = TrainingData.starter()
        let template = data.dayTemplates[0]
        let name = String(repeating: "A", count: 200)
        let id = try data.createProgram(name: name, templateIDs: [template.id])
        _ = try data.duplicateProgram(id)
        XCTAssertNoThrow(try data.validated())
        XCTAssertNil(SetTechniques.drops(workingWeight: 50, rounding: 1, count: 0).last!.restSeconds)
        XCTAssertNil(SetTechniques.drops(workingWeight: 50, rounding: 1, count: 100).last!.restSeconds)
    }

    func testProgramsCopyTemplatesAndKeepIndependentPositions() throws {
        var data = TrainingData.starter()
        let template = data.dayTemplates[0]
        let programID = try data.createProgram(name: "Custom", templateIDs: [template.id, data.dayTemplates[1].id])
        let otherID = try data.createProgram(name: "Other", templateIDs: [template.id])
        let first = data.routine(data.program(programID)!.dayIDs[0])!
        XCTAssertNotEqual(first.id, template.id)
        XCTAssertNotEqual(first.slots[0].variantID, template.slots[0].variantID)
        XCTAssertEqual(data.variant(first.slots[0].variantID)!.sets.map(\.kind), data.variant(template.slots[0].variantID)!.sets.map(\.kind))
        try data.loadProgram(programID)
        try data.start(routineID: first.id)
        let exercise = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: exercise.id, setID: exercise.sets[0].id)
        try data.loadProgram(otherID)
        try data.finish()
        XCTAssertEqual(data.program(programID)!.nextDayIndex, 1)
        XCTAssertEqual(data.program(otherID)!.nextDayIndex, 0)
        try data.loadProgram(programID)
        XCTAssertEqual(data.activeProgram!.nextDayIndex, 1)
        XCTAssertNoThrow(try data.validated())
    }

    func testOutOfOrderProgramDayDoesNotSkipRotation() throws {
        var data = TrainingData.starter()
        let p = data.activeProgram!
        try data.start(routineID: p.dayIDs[1])
        let exercise = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: exercise.id, setID: exercise.sets[0].id)
        try data.finish()
        XCTAssertEqual(data.program(p.id)!.nextDayIndex, 0)
        let reversed = Array(p.dayIDs.reversed())
        try data.reorderDays(reversed, in: p.id)
        XCTAssertEqual(data.program(p.id)!.nextDayID, p.dayIDs[0])
        data.removeDay(p.dayIDs[0])
        XCTAssertNoThrow(try data.validated())
    }

    func testProgramDeleteAndTemplateSavePreserveHistory() throws {
        var data = TrainingData.starter()
        let p = data.activeProgram!
        let dayID = p.dayIDs[0]
        let copy = try data.saveDayAsTemplate(dayID)
        XCTAssertTrue(data.dayTemplates.contains { $0.id == copy })
        try data.start(routineID: dayID)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        data.removeProgram(p.id)
        try data.finish()
        XCTAssertEqual(data.sessions.count, 1)
        XCTAssertEqual(data.sessions[0].programID, p.id)
        XCTAssertNoThrow(try data.validated())
    }

    func testRoutineCSVRoundTripPreservesTechniquesAndAddsIndependentCopies() throws {
        var data = TrainingData.starter()
        let p = data.activeProgram!
        let vID = data.routine(p.dayIDs[0])!.slots[0].variantID
        let v = data.variants.firstIndex { $0.id == vID }!
        data.variants[v].notes = "=1+1\nSeat \"4\", right side"
        data.variants[v].sets += SetTechniques.myo(miniReps: 4, miniSets: 3, rest: 15)
        data.variants[v].sets += SetTechniques.drops(workingWeight: 100, rounding: 1, count: 2)
        let csv = try RoutineCSV.export(data, programID: p.id)
        let imported = try RoutineCSV.decode(csv)
        XCTAssertEqual(imported.content.programs.count, 1)
        XCTAssertEqual(imported.dayCount, 3)
        let originalVariant = data.variant(vID)!
        let transferredVariant = imported.content.variant(vID)!
        XCTAssertEqual(transferredVariant.sets, originalVariant.sets)
        XCTAssertEqual(transferredVariant.notes, originalVariant.notes)
        let before = data.sessions
        let ids = try data.importRoutines(imported, loadFirst: true)
        XCTAssertEqual(data.sessions, before)
        XCTAssertEqual(data.activeProgramID, ids.first)
        XCTAssertNotEqual(ids.first, p.id)
        let day = data.routine(data.program(ids[0])!.dayIDs[0])!
        XCTAssertNotEqual(day.slots[0].variantID, vID)
        XCTAssertEqual(data.variant(day.slots[0].variantID)!.sets.map(\.kind), originalVariant.sets.map(\.kind))
        XCTAssertNoThrow(try data.validated())
    }

    func testCSVHandlesQuotesNewlinesBOMSemicolonsAndSimpleDays() throws {
        let rows = [["day", "exercise", "reps_min", "working_weight_kg", "exercise_notes"], ["Upper", "Cable raise", "12", "5.5", "'literal\n\"quoted\", note"], ["Upper", "Cable raise", "15", "5.5", "'literal\n\"quoted\", note"]]
        let bytes = CSVCodec.render(rows)
        let parsed = try CSVCodec.parse(bytes)
        XCTAssertEqual(CSVCodec.unprotect(parsed[1][4]), rows[1][4])
        let bundle = try RoutineCSV.decode(bytes)
        XCTAssertEqual(bundle.dayCount, 1)
        XCTAssertEqual(bundle.setCount, 2)
        let alternate = Data("\u{FEFF}day;exercise;reps_min;working_weight_kg\r\nLower;Squat;5;20".utf8)
        XCTAssertEqual(try RoutineCSV.decode(alternate).setCount, 1)
        XCTAssertThrowsError(try CSVCodec.parse(Data("day,exercise\nUpper,\"bad".utf8)))
        XCTAssertThrowsError(try CSVCodec.parse(Data("day,exercise\nUpper,Squat,extra".utf8)))
        XCTAssertThrowsError(try RoutineCSV.decode(Data("day,exercise,rpe\nUpper,Press,11".utf8)))
    }

    func testCSVPreservesEmptyProgramsAndDaysAndRejectsInvalidReferences() throws {
        var data = TrainingData.starter()
        let id = try data.createProgram(name: "Blank")
        XCTAssertEqual(try RoutineCSV.decode(RoutineCSV.export(data, programID: id)).content.programs[0].dayIDs.count, 0)
        let dayID = try data.addDay(to: id, name: "Recovery")
        let bundle = try RoutineCSV.decode(RoutineCSV.export(data, programID: id))
        XCTAssertEqual(bundle.dayCount, 1)
        XCTAssertEqual(bundle.content.routine(dayID)!.slots.count, 0)
        var bad = bundle
        bad.content.programs[0].dayIDs = [UUID()]
        let before = data
        XCTAssertThrowsError(try data.importRoutines(bad))
        XCTAssertEqual(data, before)
    }

    func testWorkingWeightShadowsOnlyUntouchedSetsAndUpdatesWarmups() throws {
        var data = TrainingData.starter()
        data.settings.unit = .kg // Kilogram plates make these bench loads exactly.
        let id = data.routines[0].slots[0].variantID
        let v = data.variants.firstIndex { $0.id == id }!
        data.variants[v].workingWeight = 0
        data.variants[v].rounding = 2.5
        data.variants[v].sets = [
            SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil),
            SetPlan(kind: .warmup, load: .percent, percent: 75, reps: 3, repCeiling: nil),
            SetPlan(), SetPlan(), SetPlan(), SetPlan(load: .fixed, fixedWeight: 60)
        ]
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: Date(timeIntervalSince1970: 100000))
        try data.setLoggedWeight(120, exerciseID: item.id, setID: item.sets[4].id)
        try data.setLoggedWeight(100, exerciseID: item.id, setID: item.sets[2].id)
        let updated = data.activeSession!.exercises[0]
        XCTAssertEqual(updated.workingWeight, 100)
        // The warm-up was logged before any weight existed, so its load stays unknown rather than zero.
        XCTAssertEqual(updated.sets.map(\.weight), [nil, 75, 100, 100, 120, 60])
        XCTAssertEqual(updated.sets[3].weightIsEdited, false)
        XCTAssertEqual(updated.sets[4].weightIsEdited, true)
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.activeSession!.exercises[0], updated)
        try data.setLoggedWeight(90, exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[4].weight, 120)
        XCTAssertThrowsError(try data.setLoggedWeight(.nan, exerciseID: item.id, setID: item.sets[2].id))
        XCTAssertEqual(data.activeSession!.exercises[0].workingWeight, 90)
    }

    func testLegacyManualWeightsAndCompletedEditsStayIndependent() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let work = item.sets.indices.filter { item.sets[$0].plan.load == .working }
        XCTAssertTrue(work.count >= 2)
        data.activeSession!.exercises[0].sets[work[1]].weight = 77
        data.activeSession!.exercises[0].sets[work[1]].weightIsEdited = nil
        try data.setLoggedWeight(100, exerciseID: item.id, setID: item.sets[work[0]].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[work[1]].weight, 77)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[work[0]].id)
        try data.setLoggedWeight(105, exerciseID: item.id, setID: item.sets[work[0]].id)
        XCTAssertEqual(data.activeSession!.exercises[0].workingWeight, 105)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[work[0]].weight, 105)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[work[1]].weight, 77)
    }

    func testTemplateLoadResolvesAllLinkedSetsAndKeepsFixedLoads() throws {
        var variant = Variant(exerciseID: UUID(), label: "Day", rounding: 2.5, sets: [SetPlan(kind: .warmup, load: .percent, percent: 50), SetPlan(), SetPlan(), SetPlan(load: .fixed, fixedWeight: 30)])
        variant.setWeight(85, for: variant.sets[1].id)
        XCTAssertEqual(variant.sets.map { $0.resolvedWeight(working: variant.workingWeight, increment: variant.rounding) }, [42.5, 85, 85, 30])
    }

    private func editFirstWorkingWeight(_ data: inout TrainingData, weight: Double, exerciseID: UUID, saveFuture: Bool) throws {
        let item = data.activeSession!.exercises.first { $0.id == exerciseID }!
        let first = item.sets.first { $0.plan.kind != .warmup && $0.plan.load == .working && $0.completedAt == nil }!
        try data.setLoggedWeight(weight, exerciseID: exerciseID, setID: first.id)
        if saveFuture { try data.saveSessionPlan(exerciseID) }
    }

    func testAdvancedTargetEditingKeepsEnteredWeightsAndResults() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let index = item.sets.firstIndex { $0.plan.load == .working }!
        let set = item.sets[index]
        try data.setLoggedWeight(120, exerciseID: item.id, setID: set.id)
        data.activeSession!.exercises[0].sets[index].reps = 2
        var plan = set.plan
        plan.reps = 8; plan.repCeiling = 12; plan.rpe = 9
        try data.replaceSetPlan(exerciseID: item.id, setID: set.id, plan: plan)
        let changed = data.activeSession!.exercises[0].sets[index]
        XCTAssertEqual(changed.weight, 120)
        XCTAssertEqual(changed.weightIsEdited, true)
        XCTAssertEqual(changed.reps, 2)
        XCTAssertEqual(changed.plan.repRange, 8...12)
        XCTAssertEqual(changed.plan.rpe, 9)
        XCTAssertNil(changed.rpe)
    }

    func testIndependentWeightChainsMatchTemplatesAndWorkouts() throws {
        var data = TrainingData.starter()
        data.settings.unit = .kg // Kilogram plates make these bench loads exactly.
        let day = data.routines[0]
        let index = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        var variant = data.variants[index]
        variant.workingWeight = 0
        variant.rounding = 2.5
        variant.sets = [SetPlan(kind: .warmup, load: .percent), SetPlan(), SetPlan(), SetPlan()]
        let ids = variant.sets.map(\.id)
        variant.setWeight(100, for: ids[1])
        XCTAssertEqual(variant.resolvedWeights, [50, 100, 100, 100])
        variant.setWeight(110, for: ids[2])
        XCTAssertEqual(variant.resolvedWeights, [50, 100, 110, 110])
        variant.setWeight(105, for: ids[1])
        XCTAssertEqual(variant.resolvedWeights, [52.5, 105, 110, 110])
        data.variants[index] = variant
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.variants[index].resolvedWeights, variant.resolvedWeights)
        let imported = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id))
        XCTAssertEqual(imported.content.variant(variant.id)?.resolvedWeights, variant.resolvedWeights)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.sets.map(\.weight), variant.resolvedWeights)
        try data.setLoggedWeight(120, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [60, 120, 110, 110])
        try data.setLoggedWeight(115, exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [60, 120, 115, 115])
        try data.saveSessionPlan(item.id)
        XCTAssertEqual(data.variants[index].resolvedWeights, [60, 120, 115, 115])
        XCTAssertNil(data.variants[index].sets[3].weightOverride)
    }

    func testExplicitWeightAnchorsKeepProgressionAndRejectInvalidImports() throws {
        var data = TrainingData.starter()
        let day = data.routines[0]
        let index = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[index].sets = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil)]
        data.variants[index].progression.mode = .linear
        data.variants[index].progression.increment = 5
        data.variants[index].setWeight(100, for: data.variants[index].sets[0].id)
        data.variants[index].workingWeight = 0 // An imported explicit anchor can differ from the legacy base.
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.variants[index].resolvedWeights, [105, 105])
        data.variants[index].sets[0].weightOverride = -.infinity
        XCTAssertThrowsError(try data.validated())
    }

    func testBatchAddingExercisesKeepsOrderAndIndependentTracks() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id
        let exercises = [data.exercises[0].id, data.exercises[1].id, data.exercises[0].id]
        try data.addExercises(exercises, to: day)
        let added = Array(data.routine(day)!.slots.suffix(3))
        XCTAssertEqual(added.compactMap { data.variant($0.variantID)?.exerciseID }, exercises)
        XCTAssertEqual(Set(added.map(\.variantID)).count, 3)
        XCTAssertNotEqual(data.variant(added[0].variantID)!.label, data.variant(added[2].variantID)!.label)
        let before = data
        XCTAssertThrowsError(try data.addExercises([exercises[0], UUID()], to: day))
        XCTAssertEqual(data, before)
        _ = try data.validated()
    }

    func testRepTargetEditingPreservesLoggedValuesAndWeightOverrides() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let set = item.sets[0]
        try data.setLoggedWeight(35, exerciseID: item.id, setID: set.id)
        try data.toggleSet(exerciseID: item.id, setID: set.id)
        let before = data.activeSession!.exercises[0].sets[0]
        var target = set.plan; target.reps = 6; target.repCeiling = 10
        try data.setRepTarget(target, exerciseID: item.id, setID: set.id)
        let after = data.activeSession!.exercises[0].sets[0]
        XCTAssertEqual(after.plan.repRange, 6...10)
        XCTAssertEqual(after.weight, before.weight)
        XCTAssertEqual(after.reps, before.reps)
        XCTAssertEqual(after.completedAt, before.completedAt)
        XCTAssertEqual(after.weightIsEdited, before.weightIsEdited)
    }

    func testDefaultCollapseAndExplicitOptOutSurviveMigration() throws {
        var data = TrainingData.starter()
        XCTAssertTrue(data.settings.collapsesCompletedExercises)
        XCTAssertTrue(try LocalRepository.decode(LocalRepository.encode(data)).settings.collapsesCompletedExercises)
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        XCTAssertNotNil(data.collapseCompletedExercise(item.id))
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, true)
        data.settings.autoCollapseCompleted = false
        XCTAssertFalse(try LocalRepository.decode(LocalRepository.encode(data)).settings.collapsesCompletedExercises)
    }

    func testPauseDurationFinishAndReminderScheduleSurviveRestart() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: data.routines[0].id, now: start)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        data.setWorkoutPaused(true, now: start.addingTimeInterval(600))
        XCTAssertEqual(data.activeSession!.duration(at: start.addingTimeInterval(1000)), 600)
        XCTAssertNil(data.restDeadline)
        XCTAssertEqual(WorkoutReminder.dates(for: data.activeSession!)[0], start.addingTimeInterval(2400))
        data = try LocalRepository.decode(LocalRepository.encode(data))
        data.setWorkoutPaused(false, now: start.addingTimeInterval(900))
        XCTAssertEqual(data.activeSession!.duration(at: start.addingTimeInterval(1200)), 900)
        XCTAssertFalse(WorkoutReminder.isOverdue(data.activeSession!, at: start.addingTimeInterval(1000)))
        data.setWorkoutPaused(true, now: start.addingTimeInterval(1200))
        try data.finish(now: start.addingTimeInterval(1800))
        XCTAssertEqual(data.sessions.last!.duration(), 900)
        XCTAssertNil(data.sessions.last!.pausedAt)
        XCTAssertTrue(WorkoutReminder.dates(for: data.sessions.last!).isEmpty)
        _ = try data.validated()
    }

    func testAClockSetBackKeepsAPausedWorkoutPausableAndFinishable() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: data.routines[0].id, now: start)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        data.setWorkoutPaused(true, now: start.addingTimeInterval(600))
        data.setWorkoutPaused(false, now: start.addingTimeInterval(900))
        // The device's clock steps back before the next pause.
        data.setWorkoutPaused(true, now: start.addingTimeInterval(800))
        _ = try data.validated()
        data.setWorkoutPaused(false, now: start.addingTimeInterval(850))
        data.setWorkoutPaused(true, now: start.addingTimeInterval(1200))
        // And again before the finish.
        try data.finish(now: start.addingTimeInterval(1100))
        XCTAssertEqual(data.sessions.last?.endedAt, start.addingTimeInterval(1200))
        XCTAssertEqual(data.sessions.last?.duration(), 900)
        _ = try data.validated()
    }

    func testASetTypeThatStopsCountingMovesItsLiveSetsAheadOfTheWork() throws {
        var data = TrainingData.starter()
        let backoff = CustomSetType(name: "Back-off", badge: "b", countsAs: .working)
        try data.saveSetType(backoff)
        try data.start(routineID: data.routines[0].id, now: Date(timeIntervalSince1970: 1_000_000))
        let item = data.activeSession!.exercises[0]
        var set = try XCTUnwrap(item.sets.last)
        set.id = UUID(); set.plan.id = UUID(); set.plan.customTypeID = backoff.id; set.completedAt = nil
        data.activeSession!.exercises[0].sets.append(set)
        var feeder = data.customSetTypes[0]; feeder.countsAs = .warmup
        try data.saveSetType(feeder)
        let sets = data.activeSession!.exercises[0].sets
        let moved = try XCTUnwrap(sets.firstIndex { $0.id == set.id })
        XCTAssertEqual(sets[moved].plan.kind, .warmup)
        XCTAssertFalse(sets[..<moved].contains { $0.plan.kind != .warmup })
    }

    func testAClockSetBackPastAPauseLeavesARunningTimerItsOwnTime() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: data.routines[0].id, now: start)
        data.setWorkoutPaused(true, now: start.addingTimeInterval(1200))
        data.setWorkoutPaused(false, now: start.addingTimeInterval(1800))
        // The clock steps back 25 minutes before the start; a timer runs a minute from there, then the workout pauses.
        data.activeSession!.exercises[0].timerStartedAt = start.addingTimeInterval(-1500)
        data.setWorkoutPaused(true, now: start.addingTimeInterval(-1440))
        XCTAssertEqual(data.activeSession!.exercises[0].timerElapsed, 60)
        XCTAssertEqual(data.activeSession!.pausedAt, start.addingTimeInterval(1800))
    }

    func testForgottenWorkoutKeepsTimeUpToItsLastTouch() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: data.routines[0].id, now: start)
        let item = data.activeSession!.exercises[0]
        let touched = start.addingTimeInterval(3900), later = start.addingTimeInterval(24000)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: touched)
        data.activeSession!.lastActivityAt = touched
        XCTAssertNil(data.activeSession!.forgottenSince(at: touched.addingTimeInterval(WorkoutReminder.idleDelay - 1)))
        XCTAssertEqual(data.activeSession!.forgottenSince(at: later), touched)

        var timing = data
        timing.activeSession!.exercises[0].timerStartedAt = touched
        XCTAssertNil(timing.activeSession!.forgottenSince(at: later))
        var paused = data
        paused.setWorkoutPaused(true, now: touched)
        XCTAssertNil(paused.activeSession!.forgottenSince(at: later))

        var resumed = data
        resumed.resumeForgotten(now: later)
        XCTAssertEqual(resumed.activeSession!.duration(at: later.addingTimeInterval(60)), 3960)
        XCTAssertEqual(resumed.activeSession!.pauses, [DateInterval(start: touched, end: later)])
        XCTAssertNil(resumed.activeSession!.forgottenSince(at: later.addingTimeInterval(60)))
        _ = try LocalRepository.decode(LocalRepository.encode(resumed)).validated()

        try data.finishForgotten(now: later)
        XCTAssertEqual(data.sessions.last!.endedAt, touched)
        XCTAssertEqual(data.sessions.last!.duration(), 3900)
        XCTAssertNil(data.activeSession)
        _ = try data.validated()
    }

    func testDragReorderPreservesExerciseResultsAndSupportsBothDirections() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let items = data.activeSession!.exercises
        let first = items.first!, last = items.last!
        data.moveSessionExercise(first.id, relativeTo: last.id, after: true)
        XCTAssertEqual(data.activeSession!.exercises.last, first)
        data.moveSessionExercise(first.id, relativeTo: items[1].id)
        XCTAssertEqual(data.activeSession!.exercises, items)
        data.moveSessionExercise(UUID(), relativeTo: first.id)
        XCTAssertEqual(data.activeSession!.exercises, items)
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).activeSession!.exercises, items)
    }

    func testCompletedExerciseStaysOpenWhenDisabledAndManualFocusPreservesResults() throws {
        var data = TrainingData.starter()
        data.settings.autoCollapseCompleted = false
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        let completed = data.activeSession!.exercises[0].sets
        XCTAssertNil(data.collapseCompletedExercise(item.id))
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        let next = data.activeSession!.exercises[1]
        data.setExerciseExpanded(next.id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, true)
        data.setExerciseExpanded(item.id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises[0].sets, completed)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, true)
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.activeSession!.completedSets, item.sets.count)
        XCTAssertEqual(restored.activeSession!.exercises[0].collapsed, false)
        XCTAssertEqual(restored.activeSession!.exercises[1].collapsed, true)
        XCTAssertEqual(restored.activeSession!.exercises[0].sets.map(\.weight), completed.map(\.weight))
        XCTAssertEqual(restored.activeSession!.exercises[0].sets.map(\.reps), completed.map(\.reps))
    }

    func testCollapseFocusAndManualExpansionDoNotChangeLoggedSets() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false // Exercises are addressed by position.
        data.settings.autoCollapseCompleted = true
        try data.start(routineID: data.routines[0].id)
        let items = data.activeSession!.exercises
        XCTAssertEqual(items[0].collapsed, false)
        XCTAssertEqual(items[1].collapsed, true)
        data.setExerciseExpanded(items[1].id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, true)
        for set in items[1].sets { try data.toggleSet(exerciseID: items[1].id, setID: set.id) }
        let next = data.collapseCompletedExercise(items[1].id)
        XCTAssertEqual(next, items[2].id)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, true)
        data.setExerciseExpanded(items[1].id, expanded: true)
        XCTAssertNil(data.collapseCompletedExercise(items[1].id))
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, false)
        XCTAssertEqual(data.activeSession!.completedSets, items[1].sets.count)
    }

    func testLiveWarmupUsesTodayWeightAndSetFormulaEditing() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try editFirstWorkingWeight(&data, weight: 100, exerciseID: item.id, saveFuture: false)
        let addedID = try data.addSessionSet(to: item.id, warmup: true)
        let added = data.activeSession!.exercises[0].sets.first { $0.id == addedID }!
        let increment = data.variant(item.variantID)!.rounding
        XCTAssertEqual(added.weight!, floor(50 / increment) * increment, accuracy: 0.00001)
        var plan = added.plan; plan.percent = 75; plan.rpe = 5; plan.reps = nil
        try data.replaceSetPlan(exerciseID: item.id, setID: added.id, plan: plan)
        let updated = data.activeSession!.exercises[0].sets.first { $0.id == addedID }!
        XCTAssertEqual(updated.weight!, floor(75 / increment) * increment, accuracy: 0.00001)
        XCTAssertNil(updated.reps); XCTAssertEqual(updated.plan.rpe, 5); XCTAssertNil(updated.rpe)
    }

    func testLegacyBackupLoadsWithoutNewProgramAndSessionFields() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        var json = try JSONSerialization.jsonObject(with: LocalRepository.encode(data)) as! [String: Any]
        json.removeValue(forKey: "programs"); json.removeValue(forKey: "activeProgramID"); json.removeValue(forKey: "historyImports")
        var session = json["activeSession"] as! [String: Any]
        session.removeValue(forKey: "programID"); session.removeValue(forKey: "advancesProgram")
        var exercises = session["exercises"] as! [[String: Any]]
        for i in exercises.indices { for key in ["workingWeight", "roundingIncrement", "collapsed", "keepExpanded"] { exercises[i].removeValue(forKey: key) } }
        session["exercises"] = exercises; json["activeSession"] = session
        let loaded = try LocalRepository.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertTrue(loaded.programs.isEmpty)
        XCTAssertEqual(loaded.activeSession!.exercises[0].workingLoad(fallback: 0), itemWeight(data))
    }
    private func itemWeight(_ data: TrainingData) -> Double { data.activeSession!.exercises[0].sets.first { $0.plan.load == .working }!.weight! }
    func testSubstitutionKeepsPendingMyoAndDropStructure() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false // Exercises are addressed by position.
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises.last!
        try data.applyTechnique(to: item.id, plans: SetTechniques.myo(miniSets: 3, rest: 15), isDrop: false, replaceRemaining: true, saveFuture: false)
        let activation = data.activeSession!.exercises.last!.sets[0]
        try data.toggleSet(exerciseID: item.id, setID: activation.id)
        let alternate = data.exercises.first { $0.name == "Dumbbell lateral raise" }!
        try data.substitute(sessionExerciseID: item.id, with: alternate.id, future: false)
        let replacement = data.activeSession!.exercises.last!
        XCTAssertEqual(replacement.sets.count, 3)
        XCTAssertTrue(replacement.sets.allSatisfy { $0.plan.kind == .myoMini })
        XCTAssertEqual(replacement.sets[0].plan.restSeconds, 15)
        XCTAssertEqual(replacement.sets[0].reps, 5)
        XCTAssertNotNil(data.activeSession!.exercises[data.activeSession!.exercises.count - 2].sets[0].completedAt)
        XCTAssertNoThrow(try data.validated())
    }

    func testLiveWorkingWeightRecalculatesPendingWarmupsAndKeepsCompletedAndOtherDays() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let originalWeight = item.sets[0].weight
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let before = data.variant(item.variantID)!
        try editFirstWorkingWeight(&data, weight: 100, exerciseID: item.id, saveFuture: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[0].weight, originalWeight)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].weight, 100)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[1].weight!, floor(75 / before.rounding) * before.rounding, accuracy: 0.00001)
        XCTAssertEqual(data.variant(item.variantID), before)
        try editFirstWorkingWeight(&data, weight: 110, exerciseID: item.id, saveFuture: true)
        XCTAssertEqual(data.variant(item.variantID)!.workingWeight, 110)
        XCTAssertThrowsError(try editFirstWorkingWeight(&data, weight: .nan, exerciseID: item.id, saveFuture: true))
    }
    func testLiveDropUsesActualLoadAndLeavesRoutineAlone() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false // Exercises are addressed by position.
        let routine = data.routines[0]
        try data.start(routineID: routine.id)
        let e = data.activeSession!.exercises.count - 1
        let item = data.activeSession!.exercises[e]
        data.activeSession!.exercises[e].sets[0].weight = 50
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let before = data.variants
        let plans = SetTechniques.drops(workingWeight: 50, rounding: 2.5)
        try data.applyTechnique(to: item.id, plans: plans, isDrop: true, replaceRemaining: false, saveFuture: false)
        XCTAssertEqual(data.variants, before)
        XCTAssertEqual(data.activeSession!.exercises[e].sets.last!.plan.kind, .drop)
        let rounding = data.variant(item.variantID)!.rounding
        XCTAssertEqual(data.activeSession!.exercises[e].sets.last!.weight!, floor(40 / rounding) * rounding, accuracy: 0.00001)
        XCTAssertEqual(data.activeSession!.exercises[e].sets[2].plan.restSeconds, 0)
        // The rest of the set just logged keeps running.
        XCTAssertNotNil(data.restDeadline)
        XCTAssertNoThrow(try data.validated())
    }

    func testMyoReplacementKeepsCompletedSetsAndOnlyUpdatesVariantWhenRequested() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false // Exercises are addressed by position.
        try data.start(routineID: data.routines[0].id)
        let e = data.activeSession!.exercises.count - 1
        let item = data.activeSession!.exercises[e]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let otherID = data.routines[2].slots[1].variantID
        let other = data.variant(otherID)
        let plans = SetTechniques.myo(miniSets: 3, rest: 15)
        try data.applyTechnique(to: item.id, plans: plans, isDrop: false, replaceRemaining: true, saveFuture: true)
        XCTAssertEqual(data.activeSession!.exercises[e].sets.count, 5)
        XCTAssertNotNil(data.activeSession!.exercises[e].sets[0].completedAt)
        // The day keeps the working set logged before the cluster, as today does.
        XCTAssertEqual(data.variant(item.variantID)!.sets.count, 5)
        XCTAssertEqual(data.variant(otherID), other)
        try data.addSessionSet(to: item.id)
        XCTAssertEqual(data.activeSession!.exercises[e].sets.count, 6)
        XCTAssertEqual(data.activeSession!.exercises[e].sets[4].plan.restSeconds, 15)
        XCTAssertNil(data.activeSession!.exercises[e].sets[5].plan.restSeconds)
        XCTAssertEqual(data.activeSession!.exercises[e].sets[5].plan.kind, .myoMini)
        XCTAssertNoThrow(try data.validated())
    }

    func testMyoAndDropVolumeIncludedAndWarmupsExcluded() throws {
        var data = TrainingData.starter()
        data.settings.unit = .kg // Kilogram plates make these bench loads exactly.
        let id = data.routines[0].slots[0].variantID
        let v = data.variants.firstIndex { $0.id == id }!
        data.variants[v].workingWeight = 100; data.variants[v].rounding = 1
        data.variants[v].sets = [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 10, repCeiling: nil)] + SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 2) + SetTechniques.drops(workingWeight: 100, rounding: 1, reps: 10)
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        // The AMRAP activation set starts empty; log what was done.
        XCTAssertNil(item.sets[1].reps)
        data.activeSession!.exercises[0].sets[1].reps = 15
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.points(exerciseID: item.exerciseID, metric: .volume).first?.value, 3300)
        XCTAssertEqual(data.points(exerciseID: item.exerciseID, metric: .reps).first?.value, 35)
    }

    func testPersistedCardioStopwatchAndMyoState() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[1].id)
        let i = data.activeSession!.exercises.count - 1
        data.activeSession!.exercises[i].timerStartedAt = Date(timeIntervalSince1970: 1000)
        data.activeSession!.exercises[i].timerElapsed = 20
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.activeSession!.exercises[i].timerStartedAt, Date(timeIntervalSince1970: 1000))
        XCTAssertEqual(restored.activeSession!.exercises[i].timerElapsed, 20)
        XCTAssertThrowsError(try data.applyTechnique(to: data.activeSession!.exercises[i].id, plans: SetTechniques.myo(), isDrop: false, replaceRemaining: true, saveFuture: false))
    }
    func testDropsRemainRelativeAndMyoRestOverrides() throws {
        let drops = SetTechniques.drops(workingWeight: 50, rounding: 2.5, count: 2)
        XCTAssertEqual(drops.count, 2)
        XCTAssertEqual(drops[0].kind, .drop)
        XCTAssertEqual(drops[0].resolvedWeight(working: 50, increment: 2.5), 40)
        XCTAssertEqual(drops[1].resolvedWeight(working: 50, increment: 2.5), 30)
        XCTAssertEqual(drops[0].resolvedWeight(working: 100, increment: 2.5), 80)
        let myo = SetTechniques.myo(activationReps: 20, miniReps: 4, miniSets: 3, rest: 15)
        XCTAssertEqual(myo.count, 4)
        XCTAssertEqual(myo[0].kind, .myoActivation)
        XCTAssertEqual(myo[1].kind, .myoMini)
        XCTAssertEqual(myo[0].reps, 20)
        XCTAssertEqual(myo[1].reps, 4)
        XCTAssertNil(myo.last!.restSeconds)
        var data = TrainingData.starter()
        let id = data.routines[0].slots.last!.variantID
        let v = data.variants.firstIndex { $0.id == id }!
        data.variants[v].sets = myo
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises.last!
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(15))
        try data.finish(now: now.addingTimeInterval(100))
        XCTAssertNoThrow(try LocalRepository.decode(LocalRepository.encode(data)))
    }
    func testVariantsAreIndependentAndSnapshotsDoNotChange() throws {
        var data = TrainingData.starter()
        let upper = data.routines[0], push = data.routines[2]
        let upperID = upper.slots.last!.variantID, pushID = push.slots[1].variantID
        XCTAssertNotEqual(upperID, pushID)
        XCTAssertEqual(data.variant(upperID)?.exerciseID, data.variant(pushID)?.exerciseID)
        try data.start(routineID: upper.id)
        let snapshot = data.activeSession!
        data.variants[data.variants.firstIndex { $0.id == upperID }!].workingWeight = 999
        XCTAssertEqual(data.activeSession, snapshot)
        XCTAssertEqual(data.variant(pushID)?.workingWeight, WeightUnit.lb.kilograms(15))
        XCTAssertNoThrow(try data.validated())
    }

    func testPercentWarmupAndMixedTargets() throws {
        let plan = SetPlan(kind: .warmup, load: .percent, percent: 65, reps: 5, repCeiling: nil, seconds: 30, rpe: 4)
        XCTAssertEqual(plan.resolvedWeight(working: 100, increment: 2.5), 65)
        XCTAssertEqual(plan.resolvedWeight(working: 95, increment: 2.5), 60)
        let v = Variant(exerciseID: UUID(), label: "Test", workingWeight: 100, rounding: 2.5, sets: [plan])
        let set = LoggedSet(plan: plan, variant: v)
        XCTAssertNil(set.rpe); XCTAssertEqual(set.seconds, 30); XCTAssertEqual(set.reps, 5)
    }

    func testSubstitutionPreservesLoggedSetsAndDayScope() throws {
        var data = TrainingData.starter()
        let routine = data.routines[0]
        try data.start(routineID: routine.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let target = data.exercises.first { $0.name == "Incline dumbbell press" }!
        try data.substitute(sessionExerciseID: item.id, with: target.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 1)
        XCTAssertNotNil(data.activeSession!.exercises[0].sets[0].completedAt)
        XCTAssertEqual(data.activeSession!.exercises[1].exerciseID, target.id)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.count, 4)
        // The substitute has no working weight yet, so its loads are unknown rather than zero.
        XCTAssertTrue(data.activeSession!.exercises[1].sets.allSatisfy { $0.weight == nil })
        XCTAssertFalse(data.activeSession!.exercises[0].progressionEligible)
        XCTAssertFalse(data.activeSession!.exercises[1].progressionEligible)
        XCTAssertEqual(data.routines[0], routine)
        XCTAssertNoThrow(try data.validated())
    }

    func testSwapMidExerciseKeepsTheSetsDoneOpenAboveTheExerciseSwappedIn() throws {
        // Warm-ups, working sets and a drop. The warm-ups and two working sets are checked and a note written, then the swap.
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let bench = data.activeSession!.exercises[0]
        try data.applyTechnique(to: bench.id, plans: data.techniqueDefaults(for: bench.exerciseID).plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        for set in data.activeSession!.exercises[0].sets.prefix(4) { try data.toggleSet(exerciseID: bench.id, setID: set.id) }
        data.activeSession!.exercises[0].notes = "Left shoulder"
        let done = Array(data.activeSession!.exercises[0].sets.prefix(4))
        XCTAssertEqual(done.map(\.plan.kind), [.warmup, .warmup, .working, .working])
        let incline = data.exercises.first { $0.name == "Incline dumbbell press" }!
        try data.substitute(sessionExerciseID: bench.id, with: incline.id, future: false)
        var exercises = data.activeSession!.exercises
        // What was done stays as it was, open where it was, and the exercise swapped in opens below it with what is left.
        XCTAssertEqual(exercises[0].id, bench.id)
        XCTAssertEqual(exercises[0].sets, done)
        XCTAssertEqual(exercises[0].notes, "Left shoulder")
        XCTAssertEqual(exercises[1].exerciseID, incline.id)
        XCTAssertEqual(exercises[1].sets.map(\.plan.kind), [.working, .drop])
        XCTAssertEqual(exercises.filter { $0.collapsed != true }.map(\.id), [bench.id, exercises[1].id])
        // Opening another card closes both; opening the exercise swapped in again opens the sets done with it.
        data.setExerciseExpanded(exercises[2].id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.id), [exercises[2].id])
        data.setExerciseExpanded(exercises[1].id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.id), [bench.id, exercises[1].id])
        // Done, it does not close on its own while the exercise swapped in is under way.
        XCTAssertNil(data.collapseCompletedExercise(bench.id))
        XCTAssertNotEqual(data.activeSession!.exercises[0].collapsed, true)
        // Once the exercise swapped in is done, both close and the next exercise opens.
        let swapped = exercises[1]
        try data.setLoggedWeight(20, exerciseID: swapped.id, setID: swapped.sets[0].id)
        for set in swapped.sets { try data.toggleSet(exerciseID: swapped.id, setID: set.id) }
        XCTAssertEqual(data.collapseCompletedExercise(swapped.id), exercises[2].id)
        exercises = data.activeSession!.exercises
        XCTAssertEqual(exercises.filter { $0.collapsed != true }.map(\.id), [exercises[2].id])
        // History keeps the sets done before the swap under the exercise they were done on.
        try data.finish()
        let saved = try XCTUnwrap(data.sessions.last)
        XCTAssertEqual(saved.exercises[0].name, "Bench press")
        XCTAssertEqual(saved.exercises[0].sets.map(\.id), done.map(\.id))
        XCTAssertEqual(saved.exercises[0].sets.map(\.weight), done.map(\.weight))
        XCTAssertTrue(saved.exercises[0].sets.allSatisfy { $0.completedAt != nil })
        XCTAssertEqual(saved.exercises[1].sets.filter { $0.completedAt != nil }.count, 2)
    }

    func testAPlannedExerciseIsLeftOutOnlyOnceNoCardOfItsPlaceRemains() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let bench = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[0].id)
        let inclineID = try XCTUnwrap(data.substitute(sessionExerciseID: bench.id, with: data.exercises.first { $0.name == "Incline dumbbell press" }!.id, future: false))
        let swapped = data.activeSession!
        XCTAssertEqual(swapped.exercises.filter { $0.place == bench.place }.map(\.id), [bench.id, inclineID])
        // Taking out either card leaves the other in the place, so nothing is left out; taking out both leaves the
        // planned exercise out once. Each undo puts the list back as it was.
        for order in [[inclineID, bench.id], [bench.id, inclineID]] {
            let first = try XCTUnwrap(data.removeSessionExercise(order[0]))
            XCTAssertNil(data.activeSession!.removedExercises)
            let second = try XCTUnwrap(data.removeSessionExercise(order[1]))
            XCTAssertEqual(data.activeSession!.removedExercises, ["Bench press"])
            data.restoreSessionExercise(second.item, at: second.index)
            XCTAssertNil(data.activeSession!.removedExercises)
            data.restoreSessionExercise(first.item, at: first.index)
            XCTAssertNil(data.activeSession!.removedExercises)
            XCTAssertEqual(data.activeSession!.exercises.map(\.id), swapped.exercises.map(\.id))
        }
        // In History, the same: the incline press taken out of the finished workout leaves Bench press in its place,
        // and only the planned exercises left with nothing done are left out.
        data.removeSessionExercise(inclineID)
        try data.finish()
        let finished = try XCTUnwrap(data.sessions.last)
        XCTAssertEqual(finished.planChanges.removed, ["Barbell row", "Cable lateral raise"])
        var edited = swapped
        edited.removeExercise(inclineID)
        XCTAssertNil(edited.removedExercises)
        edited.removeExercise(bench.id)
        XCTAssertEqual(edited.removedExercises, ["Bench press"])
    }

    func testPlanChangesRecordAddedSwappedAndRemovedExercises() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        XCTAssertTrue(data.activeSession!.planChanges.added.isEmpty && data.activeSession!.planChanges.removed.isEmpty)
        // Added: an exercise that is not in the day.
        try data.addExerciseToSession(data.exercises.first { $0.name == "Squat" }!.id)
        // Swapped: the first exercise for another.
        let first = data.activeSession!.exercises[0]
        try data.substitute(sessionExerciseID: first.id, with: data.exercises.first { $0.name == "Incline dumbbell press" }!.id, future: false)
        // Removed: a planned exercise, then put back, then removed again.
        let row = data.activeSession!.exercises[1]
        let removed = try XCTUnwrap(data.removeSessionExercise(row.id))
        XCTAssertEqual(data.activeSession!.removedExercises, ["Barbell row"])
        data.restoreSessionExercise(removed.item, at: removed.index)
        XCTAssertNil(data.activeSession!.removedExercises)
        XCTAssertEqual(data.activeSession!.exercises[1].id, row.id)
        data.removeSessionExercise(row.id)
        // Removing an exercise that was added on the day is not a change from the plan.
        let added = data.activeSession!.exercises.last!
        data.removeSessionExercise(added.id)
        try data.addExerciseToSession(data.exercises.first { $0.name == "Squat" }!.id)
        let changes = data.activeSession!.planChanges
        XCTAssertEqual(changes.added, ["Squat"])
        XCTAssertEqual(changes.swapped.map(\.name), ["Incline dumbbell press"])
        XCTAssertEqual(changes.swapped.map(\.from), ["Bench press"])
        XCTAssertEqual(changes.removed, ["Barbell row"])
        // Kept through a save and reload, and a workout without a day has no plan to change.
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.activeSession?.removedExercises, ["Barbell row"])
        var empty = Session(name: "Workout")
        empty.exercises = data.activeSession!.exercises
        XCTAssertTrue(empty.planChanges.added.isEmpty)
    }

    func testNewSettingsDefaults() throws {
        var settings = Settings()
        XCTAssertTrue(settings.completesSetOnReps); XCTAssertNil(settings.trainSummary)
        settings.completesSetOnReps = false; settings.trainSummary = .volume
        var changed = TrainingData.starter(); changed.settings = settings
        let restored = try LocalRepository.decode(LocalRepository.encode(changed))
        XCTAssertFalse(restored.settings.completesSetOnReps); XCTAssertEqual(restored.settings.trainSummary, .volume)
        // Gesture hints are on until turned off, and learned gestures survive a save.
        XCTAssertTrue(settings.showsGestureHints)
        settings.learnedGestures = ["swipe", "reps"]
        changed.settings = settings
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(changed)).settings.learnedGestures, ["swipe", "reps"])
    }

    func testFutureSubstitutionOnlyChangesThisSlot() throws {
        var data = TrainingData.starter()
        let original = data.routines
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises.last!
        let target = data.exercises.first { $0.name == "Dumbbell lateral raise" }!
        try data.substitute(sessionExerciseID: item.id, with: target.id, future: true)
        XCTAssertNotEqual(data.routines[0].slots.last!.variantID, original[0].slots.last!.variantID)
        XCTAssertEqual(data.routines[2], original[2])
        XCTAssertNotEqual(data.activeSession!.exercises.last!.variantID, item.variantID)
        XCTAssertNil(data.activeSession!.exercises.last!.sets[0].weight)
    }

    func testCardioCanLiveAlongsideStrength() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[1].id)
        let run = data.activeSession!.exercises.last!
        XCTAssertEqual(run.mode, .cardio)
        XCTAssertEqual(run.sets[0].seconds, 1200)
        XCTAssertNil(run.sets[0].weight)
        try data.toggleSet(exerciseID: run.id, setID: run.sets[0].id)
        try data.finish()
        XCTAssertEqual(data.points(exerciseID: run.exerciseID, metric: .duration).first?.value, 20)
        XCTAssertTrue(data.points(exerciseID: run.exerciseID, metric: .estimatedMax).isEmpty)
    }

    func testProgressionIsVariantSpecificAndWarmupsExcluded() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false // Exercises are addressed by position.
        let id = data.routines[0].slots.last!.variantID
        let otherID = data.routines[2].slots[1].variantID
        let i = data.variants.firstIndex { $0.id == id }!
        data.variants[i].progression.mode = .double
        let before = data.variants[i].workingWeight
        let other = data.variant(otherID)!
        try data.start(routineID: data.routines[0].id)
        let exercise = data.activeSession!.exercises.last!
        for set in exercise.sets {
            let e = data.activeSession!.exercises.count - 1
            let index = data.activeSession!.exercises[e].sets.firstIndex { $0.id == set.id }!
            data.activeSession!.exercises[e].sets[index].reps = 15
            try data.toggleSet(exerciseID: exercise.id, setID: set.id)
        }
        try data.finish()
        XCTAssertEqual(data.variants[i].workingWeight, before + data.variants[i].progression.increment)
        XCTAssertEqual(data.variant(otherID), other)
        let points = data.points(exerciseID: exercise.exerciseID, variantID: id, metric: .volume)
        XCTAssertEqual(points.count, 1)
        XCTAssertEqual(points[0].value, before * 45, accuracy: 0.001)
        XCTAssertTrue(data.points(exerciseID: exercise.exerciseID, variantID: otherID, metric: .weight).isEmpty)
    }

    func testDoubleProgressionWithinRangeDoesNotDeload() throws {
        var data = TrainingData.starter()
        let id = data.routines[0].slots.last!.variantID
        let i = data.variants.firstIndex { $0.id == id }!
        data.variants[i].progression.mode = .double
        data.variants[i].progression.deloadAfter = 1
        let before = data.variants[i].workingWeight
        try data.start(routineID: data.routines[0].id)
        let e = data.activeSession!.exercises.count - 1
        for s in data.activeSession!.exercises[e].sets.indices {
            data.activeSession!.exercises[e].sets[s].reps = 12
            let item = data.activeSession!.exercises[e]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[s].id)
        }
        try data.finish()
        XCTAssertEqual(data.variants[i].workingWeight, before)
        XCTAssertEqual(data.variants[i].progression.failures, 0)
    }

    func testFailureDeloadAndPartialSessionDoesNotProgress() throws {
        var data = TrainingData.starter()
        let id = data.routines[0].slots[0].variantID
        let i = data.variants.firstIndex { $0.id == id }!
        data.variants[i].progression.mode = .linear; data.variants[i].progression.deloadAfter = 1
        let before = data.variants[i].workingWeight
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for s in item.sets.indices {
            data.activeSession!.exercises[0].sets[s].reps = 2
            try data.toggleSet(exerciseID: item.id, setID: item.sets[s].id)
        }
        try data.finish()
        XCTAssertLessThan(data.variants[i].workingWeight, before)
        let after = data.variants[i].workingWeight
        try data.start(routineID: data.routines[0].id)
        let next = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: next.id, setID: next.sets[0].id)
        try data.finish()
        XCTAssertEqual(data.variants[i].workingWeight, after)
    }

    func testEditingAnotherExerciseKeepsTheRunningRest() throws {
        var data = TrainingData.starter()
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1]
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id, now: now)
        let rest = try XCTUnwrap(data.restDeadline)
        // Swap, warm-ups, link, and unlink on the next exercise leave the rest of the set just logged running.
        let other = data.exercises.first { $0.id != second.exerciseID && $0.mode == second.mode }!
        try data.substitute(sessionExerciseID: second.id, with: other.id, future: false)
        XCTAssertEqual(data.restDeadline, rest)
        let swapped = data.activeSession!.exercises[1]
        try data.applyWarmups([SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 8, repCeiling: nil)], toSessionExercises: [swapped.id])
        XCTAssertEqual(data.restDeadline, rest)
        try data.linkSessionExercises([first.id, swapped.id], rest: 90)
        XCTAssertEqual(data.restDeadline, rest)
        data.unlinkSessionGroup(data.activeSession!.exercises[0].group!)
        XCTAssertEqual(data.restDeadline, rest)
        XCTAssertNoThrow(try data.validated())
    }

    func testUncheckingAnEarlierSetKeepsTheRestOfTheLatestOne() throws {
        var data = TrainingData.starter()
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now.addingTimeInterval(60))
        let rest = try XCTUnwrap(data.restDeadline)
        // The first set was not the latest, so the rest after the second keeps running.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now.addingTimeInterval(70))
        XCTAssertEqual(data.restDeadline, rest)
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].completedAt)
        // Unchecking the latest set ends its rest.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now.addingTimeInterval(80))
        XCTAssertNil(data.restDeadline)
    }

    func testUndoingASecondCheckResumesOnlyALiveRestAfterRelaunch() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises[0]
        func toggle(_ index: Int, at second: Double) throws {
            try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id, now: now.addingTimeInterval(second))
        }
        try toggle(0, at: 0)
        let firstRest = try XCTUnwrap(data.restDeadline)
        try toggle(1, at: 5)
        XCTAssertNotEqual(data.restDeadline, firstRest)
        let second = data
        data = try LocalRepository.decode(LocalRepository.encode(second))
        try toggle(1, at: 10)
        XCTAssertEqual(data.restDeadline, firstRest)
        // The first rest can expire or its set can be unchecked before the second.
        data = second
        try toggle(1, at: 90)
        XCTAssertNil(data.restDeadline)
        data = second
        try toggle(0, at: 10)
        XCTAssertEqual(data.restDeadline, second.restDeadline)
        try toggle(1, at: 15)
        XCTAssertNil(data.restDeadline)
    }

    func testRemovingTheRestingSetOrItsExerciseCancelsItsTimer() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let rest = try XCTUnwrap(data.restDeadline)
        let logged = data
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.restDeadline, rest)
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertNil(data.restDeadline)
        data = logged
        data.removeSessionExercise(item.id)
        XCTAssertNil(data.restDeadline)
    }

    func testClearedRepsDoNotRefillFromHistoryOnCheckOrRelaunch() throws {
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60, sets: [
            SetPlan(reps: 6, repCeiling: 8), SetPlan(reps: 10, repCeiling: nil, amrap: true)
        ])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        var previous = item.sets[0]
        previous.reps = 8
        previous.completedAt = Date()
        for (index, set) in item.sets.enumerated() {
            XCTAssertEqual(set.filledReps(previous: previous), 8)
            data.activeSession!.exercises[0].sets[index].enterReps(nil)
            data = try LocalRepository.decode(LocalRepository.encode(data))
            XCTAssertNil(data.activeSession!.exercises[0].sets[index].filledReps(previous: previous))
            try data.toggleSet(exerciseID: item.id, setID: set.id, previous: previous)
            XCTAssertNil(data.activeSession!.exercises[0].sets[index].reps)
        }
    }

    /// A logged set as Build 44 decodes it: reps are whole.
    private struct Build44Set: Decodable { var reps: Int? }
    private struct Build44Exercise: Decodable { var sets: [Build44Set] }
    private struct Build44Session: Decodable { var exercises: [Build44Exercise] }
    private struct Build44Library: Decodable { var activeSession: Build44Session?; var sessions: [Build44Session] }

    func testAPartRepSavesAndSyncsAndEarlierBuildsReadItsWholePart() throws {
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60, sets: [SetPlan(reps: 8, repCeiling: 10), SetPlan(reps: 8, repCeiling: 10)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedReps(8.5, exerciseID: item.id, setID: item.sets[0].id)
        try data.setLoggedReps(9, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.repCount), [8.5, 9])
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.reps), [8, 9])
        // The file keeps the whole part where earlier builds read it; a whole count is stored as before.
        let bytes = try LocalRepository.encode(data)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        let stored = try XCTUnwrap(((json["activeSession"] as? [String: Any])?["exercises"] as? [[String: Any]])?.first?["sets"] as? [[String: Any]])
        XCTAssertEqual(stored[0]["reps"] as? Int, 8); XCTAssertEqual(stored[0]["exactReps"] as? Double, 8.5)
        XCTAssertEqual(stored[1]["reps"] as? Int, 9); XCTAssertNil(stored[1]["exactReps"])
        XCTAssertEqual(try LocalRepository.decode(bytes).activeSession!.exercises[0].sets.map(\.repCount), [8.5, 9])
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        XCTAssertEqual(try decoder.decode(Build44Library.self, from: bytes).activeSession?.exercises[0].sets.map(\.reps), [8, 9])
        // A fraction in "reps" itself would fail Build 44's whole decode.
        XCTAssertThrowsError(try decoder.decode(Build44Set.self, from: Data(#"{"reps":8.5}"#.utf8)))

        // Setting the whole part, as earlier code paths do, drops the fraction; a fraction that no longer matches it is ignored.
        var set = data.activeSession!.exercises[0].sets[0]
        set.reps = 9
        XCTAssertEqual(set.repCount, 9)
        set.repCount = 8.256
        XCTAssertEqual(set.repCount, 8.26); XCTAssertEqual(set.reps, 8)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(set)) as? [String: Any])
        fields["reps"] = 10
        XCTAssertEqual(try JSONDecoder().decode(LoggedSet.self, from: JSONSerialization.data(withJSONObject: fields)).repCount, 10)
        fields["reps"] = 8; fields["exactReps"] = nil
        XCTAssertEqual(try JSONDecoder().decode(LoggedSet.self, from: JSONSerialization.data(withJSONObject: fields)).repCount, 8)

        // Sync carries the exact count, and Build 44 reads the synced workout's whole part.
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        var state = DeviceSyncState()
        try state.capture(data)
        var receiver = DeviceSyncState()
        let synced = try receiver.merge([state], into: TrainingData())
        XCTAssertEqual(synced.sessions.last?.exercises[0].sets.map(\.repCount), [8.5, 9])
        let payload = try XCTUnwrap(state.records["session/\(data.sessions.last!.id.uuidString)"]?.payload)
        XCTAssertEqual(try decoder.decode(Build44Session.self, from: payload).exercises[0].sets.map(\.reps), [8, 9])
    }

    func testUndoAfterRelaunchClearsOnlyAutomaticallyFilledCounts() throws {
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60, sets: [
            SetPlan(reps: 6, repCeiling: 10), SetPlan(reps: 6, repCeiling: nil, amrap: true)
        ])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        var previous = item.sets[0]
        previous.reps = 8
        previous.completedAt = Date()
        for set in item.sets {
            try data.toggleSet(exerciseID: item.id, setID: set.id, previous: previous)
        }
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.reps), [8, 8])
        // A correction can match the suggestion exactly.
        data.activeSession!.exercises[0].sets[0].enterReps(8)
        data = try LocalRepository.decode(LocalRepository.encode(data))
        for set in item.sets.reversed() {
            try data.toggleSet(exerciseID: item.id, setID: set.id)
        }
        let pending = data.activeSession!.exercises[0].sets
        XCTAssertEqual(pending.map(\.reps), [8, nil])
        XCTAssertEqual(pending[1].filledReps(previous: previous), 8)
        try data.setLoggedWeight(65, exerciseID: item.id, setID: pending[1].id)
        let heavier = data.activeSession!.exercises[0].sets[1]
        XCTAssertNil(heavier.reps)
        XCTAssertNil(heavier.filledReps(previous: previous))
    }

    func testEnteredRepsEqualToTheTargetSurviveLaterTargetChanges() throws {
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60,
                           sets: (0..<3).map { _ in SetPlan(reps: 8, repCeiling: nil) })
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[1].enterReps(8)
        try data.fillSessionSet(exerciseID: item.id, setID: item.sets[2].id, from: item.sets[0])
        try data.duplicateSessionSet(exerciseID: item.id, setID: item.sets[2].id)
        var target = item.sets[0].plan
        target.reps = 12
        try data.setRepTarget(target, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.reps), [12, 8, 8, 12])
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[1].id, to: .myo)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[1].reps, 8)
    }

    func testNewSetOfAnotherTypeDoesNotInheritThePreviousRepEntry() throws {
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60, sets: [SetPlan(reps: 8, repCeiling: 12)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].enterReps(9)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.addTypedSet(to: item.id, kind: .failure)
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertNil(sets[1].reps)
        var previous = sets[0]
        previous.reps = 11
        XCTAssertEqual(sets[1].filledReps(previous: previous), 11)
        try data.toggleSet(exerciseID: item.id, setID: sets[1].id, previous: previous)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.reps), [9, 11])
    }

    func testRangeAndAMRAPSetsTakeACountWhenChecked() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].workingWeight = 100
        data.variants[v].sets = [SetPlan(reps: 6, repCeiling: 8), SetPlan(reps: 6, repCeiling: 8), SetPlan(reps: 5, repCeiling: nil, amrap: true),
                                 SetPlan(reps: nil, repCeiling: nil, amrap: true), SetPlan(reps: 5, repCeiling: nil)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        var last = item.sets[0]; last.weight = 100; last.reps = 7; last.completedAt = Date()
        var heavier = last; heavier.weight = 90
        func reps(_ index: Int) -> Int? { data.activeSession!.exercises[0].sets[index].reps }
        // Last time's count at the same weight; no count when today is heavier than last time, rather than the
        // bottom of the range.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, previous: last)
        XCTAssertEqual(reps(0), 7)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, previous: heavier)
        XCTAssertNil(reps(1))
        // An AMRAP set with nothing to go on is logged without a count, with a goal or without.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertNil(reps(2))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[3].id)
        XCTAssertNil(reps(3))
        // A lighter day takes last time's count, even above the range.
        var lighter = item.sets[0]; lighter.weight = 100; lighter.reps = 9
        XCTAssertEqual(item.sets[1].filledReps(previous: lighter), 9)
        // Exact targets and typed counts are left alone.
        XCTAssertNil(item.sets[4].filledReps(previous: last))
        var typed = item.sets[0]; typed.reps = 8
        XCTAssertNil(typed.filledReps(previous: last))
        // Off, a range set is logged without a count even with last time's to go on.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        data.settings.fillsRepsOnCheck = false
        data.activeSession!.exercises[0].sets[1].reps = nil
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, previous: last)
        XCTAssertNil(reps(1))
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).settings.fillsRepsOnCheck, false)
        XCTAssertNoThrow(try data.validated())
    }

    func testTargetRPEIsNotLoggedAsTheActualRPE() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].sets = [SetPlan(reps: 8, repCeiling: nil, rpe: 8), SetPlan(reps: 8, repCeiling: nil, rpe: 8)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.sets.map(\.rpe), [nil, nil])
        XCTAssertEqual(item.sets.map(\.plan.rpe), [8, 8])
        data.activeSession!.exercises[0].sets[1].rpe = 9
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        // A new target leaves the entered RPE alone and does not fill an empty one.
        var plan = item.sets[0].plan; plan.rpe = 7
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[0].id, plan: plan)
        XCTAssertNil(data.activeSession!.exercises[0].sets[0].rpe)
        try data.finish()
        XCTAssertEqual(data.points(exerciseID: item.exerciseID, metric: .rpe).map(\.value), [9])
        // Logged-set CSV keeps the entered RPE and leaves the other empty.
        let restored = try HistoryCSV.decode(HistoryCSV.export(data))
        XCTAssertEqual(restored.content.sessions.last!.exercises.first { $0.name == item.name }!.sets.map(\.rpe), [nil, 9])
    }

    func testRestDeadlineAndUndo() throws {
        var data = TrainingData.starter()
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        // The first set is a warm-up, which rests for the warm-up default.
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(60))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertNil(data.restDeadline)
        XCTAssertThrowsError(try data.finish())
    }

    func testAtomicRoundTripActiveRecoveryAndCorruptionFallback() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("data.json"))
        var data = TrainingData.starter()
        try repo.save(data)
        try data.start(routineID: data.routines[0].id)
        try repo.save(data)
        let restored = try XCTUnwrap(repo.load())
        XCTAssertEqual(restored.data.activeSession?.id, data.activeSession?.id)
        XCTAssertFalse(restored.recoveredBackup)
        try Data("broken".utf8).write(to: repo.url)
        XCTAssertTrue(try XCTUnwrap(repo.load()).recoveredBackup)
        XCTAssertNil(try XCTUnwrap(repo.load()).data.activeSession)
        try Data("broken".utf8).write(to: repo.backupURL)
        XCTAssertThrowsError(try repo.load())
    }

    func testBackupRejectsBadReferencesVersionsAndValues() throws {
        var data = TrainingData.starter()
        data.schemaVersion = 2
        XCTAssertThrowsError(try data.validated())
        data.schemaVersion = 1; data.variants[0].exerciseID = UUID()
        XCTAssertThrowsError(try data.validated())
        data = .starter(); data.variants[0].sets[0].rpe = 11
        XCTAssertThrowsError(try data.validated())
        data = .starter(); data.variants[0].sets[0].repCeiling = -1
        XCTAssertThrowsError(try data.validated())
        data = .starter(); data.exercises.append(data.exercises[0])
        XCTAssertThrowsError(try data.validated())
        data = .starter(); data.variants[0].sets[0].fixedWeight = .nan
        XCTAssertThrowsError(try data.validated())
    }

    func testCSVQuotesNotesAndDefusesFormulas() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        data.activeSession!.exercises[0].notes = "=1+1\n\"quoted\", note"
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        let csv = String(data: HistoryCSV.export(data), encoding: .utf8)!
        XCTAssertTrue(csv.contains("'=1+1")); XCTAssertTrue(csv.contains("\"\"quoted\"\""))
    }

    func testPlateMathAndUnitRoundTrip() {
        let lb = WeightUnit.lb
        let result = PlateSet(bar: lb.kilograms(45), plates: [45, 25, 10, 5, 2.5], unit: .lb).loading(lb.kilograms(225))
        XCTAssertEqual(result?.plates, [45, 45]); XCTAssertEqual(result?.short ?? 1, 0, accuracy: 0.001)
        // Settings > Plate Calculator reads the same plates as the keypad: with only 20s and 15s, 80 kg is 15 + 15 a side.
        let gaps = PlateSet(bar: 20, plates: [20, 15], unit: .kg).loading(80)
        XCTAssertEqual(gaps?.plates, [15, 15]); XCTAssertEqual(gaps?.exact, true)
        XCTAssertEqual(WeightUnit.lb.display(WeightUnit.lb.kilograms(135)), 135, accuracy: 0.00001)
    }

    func testDemoUsesSameValidatedModelAndGraphFilters() throws {
        let data = TrainingData.demo()
        XCTAssertEqual(data.sessions.count, 30)
        XCTAssertNoThrow(try data.validated())
        let exercise = data.exercises.first { $0.name == "Cable lateral raise" }!
        let variantID = data.sessions.flatMap(\.exercises).first { $0.exerciseID == exercise.id }!.variantID
        XCTAssertEqual(data.points(exerciseID: exercise.id, metric: .weight).count, 20)
        XCTAssertEqual(data.points(exerciseID: exercise.id, variantID: variantID, metric: .weight).count, 10)
        // Each week is two pounds on the week before: ten weeks take the 10 lb raise to 28, not to 100.
        let raises = data.points(exerciseID: exercise.id, variantID: variantID, metric: .weight).map { WeightUnit.lb.display($0.value) }
        XCTAssertEqual(raises.first ?? 0, 10, accuracy: 0.001); XCTAssertEqual(raises.last ?? 0, 28, accuracy: 0.001)
        XCTAssertEqual(data.sessions(inProgram: data.activeProgramID).count, 30)
        let bytes = try LocalRepository.encode(data)
        XCTAssertEqual(try LocalRepository.decode(bytes).sessions.count, 30)
    }

    func testColorThemeOverridesDefaultsPerAppearanceAndValidates() throws {
        var theme = ColorTheme()
        XCTAssertEqual(theme.hex(.action, dark: false), ColorRole.action.defaultHex(dark: false))
        theme.set(.warmup, dark: true, hex: 0x123456)
        XCTAssertEqual(theme.hex(.warmup, dark: true), 0x123456)
        XCTAssertEqual(theme.hex(.warmup, dark: false), ColorRole.warmup.defaultHex(dark: false))
        // Increase Contrast gives a role left at its default Apple's increased-contrast color; the lifter's own still
        // wins, and the surfaces stay as they are.
        XCTAssertEqual(theme.hex(.warmup, dark: false, increased: true), 0xC93400)
        XCTAssertEqual(theme.hex(.action, dark: true, increased: true), 0x409CFF)
        XCTAssertEqual(theme.hex(.warmup, dark: true, increased: true), 0x123456)
        XCTAssertEqual(theme.hex(.card, dark: false, increased: true), ColorRole.card.defaultHex(dark: false))
        XCTAssertTrue(theme.isCustomized(.warmup, dark: true))
        theme.set(.warmup, dark: true, hex: ColorRole.warmup.defaultHex(dark: true))
        XCTAssertFalse(theme.isCustomized(.warmup, dark: true))
        // Under Increase Contrast, Settings > Colors shows the increased default, and picking it stores nothing, so the
        // role still follows the setting when it is turned off. The standard default is then a color of the lifter's own.
        theme.set(.action, dark: false, increased: true, hex: ColorRole.action.defaultHex(dark: false, increased: true))
        XCTAssertFalse(theme.isCustomized(.action, dark: false))
        XCTAssertTrue(theme.light.isEmpty)
        XCTAssertEqual(theme.hex(.action, dark: false), ColorRole.action.defaultHex(dark: false))
        theme.set(.action, dark: false, increased: true, hex: ColorRole.action.defaultHex(dark: false))
        XCTAssertEqual(theme.hex(.action, dark: false, increased: true), ColorRole.action.defaultHex(dark: false))
        theme.set(.action, dark: false, hex: nil)
        XCTAssertEqual(ColorTheme.parse("#0A84FF"), 0x0A84FF)
        XCTAssertNil(ColorTheme.parse("#12345"))
        // A sign is not a digit, though UInt32(_:radix:) would read "+FFFFF" as 0x0FFFFF.
        XCTAssertNil(ColorTheme.parse("+FFFFF")); XCTAssertNil(ColorTheme.parse("#+FFFFF"))
        var data = TrainingData.starter()
        data.settings.colors = theme
        XCTAssertNoThrow(try data.validated())
        let decoded = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(decoded.settings.colors, theme)
        data.settings.colors?.light["action"] = "blue"
        XCTAssertThrowsError(try data.validated())
        data.settings.colors?.light["action"] = "+FFFFF"
        XCTAssertThrowsError(try data.validated())
        data.settings.colors?.light = ["unknown": "#FFFFFF"]
        XCTAssertThrowsError(try data.validated())
        let partial = try JSONDecoder().decode(ColorTheme.self, from: Data(##"{"dark":{"action":"#112233","future":"#FFFFFF","rest":"teal"}}"##.utf8))
        XCTAssertEqual(partial.dark, ["action": "#112233"])
        XCTAssertTrue(partial.light.isEmpty)
    }

    func testCustomSetTypeRulesRebuildEveryBuiltInType() {
        func fields(_ plans: [SetPlan]) -> [String] {
            plans.map { plan in
                let load = plan.load == .percent ? String(format: "%.3f", plan.percent) : "-"
                return "\(plan.kind.rawValue) \(plan.load.rawValue) \(load) \(plan.reps.map(String.init) ?? "-")-\(plan.repCeiling.map(String.init) ?? "-") \(plan.amrap) \(plan.rpe.map { String($0) } ?? "-") \(plan.restSeconds.map(String.init) ?? "-")"
            }
        }
        let blank = CustomSetType(name: "Mine", badge: "M")
        let source = SetPlan(reps: 8, repCeiling: 12)
        // Warm-up as Add Warm-up makes it, Working as planned, Failure as the built-in Failure set.
        XCTAssertEqual(fields(blank.starting(from: .warmup).plans(after: source)), fields([SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil)]))
        XCTAssertEqual(fields(blank.starting(from: .working).plans(after: source)), fields([source]))
        var failure = source; failure.changeType(to: .failure)
        XCTAssertEqual(fields(blank.starting(from: .failure).plans(after: source)), fields([failure]))
        // Drop and MYO as their buttons add them, with the default setup and a lifter's own.
        let setup = TechniqueDefaults()
        XCTAssertEqual(fields(blank.starting(from: .drop).plans(after: source)), fields(setup.plans(.drop)))
        XCTAssertEqual(fields(blank.starting(from: .myo).plans(after: source)), fields(setup.plans(.myo)))
        var own = setup; own.dropCount = 3; own.dropPercent = 25; own.miniCount = 2; own.myoRest = 15; own.mini.reps = 4
        XCTAssertEqual(fields(blank.starting(from: .drop, setup: own).plans(after: source)), fields(own.plans(.drop)))
        XCTAssertEqual(fields(blank.starting(from: .myo, setup: own).plans(after: source)), fields(own.plans(.myo)))
        for preset in CustomSetType.Preset.allCases {
            let type = blank.starting(from: preset)
            XCTAssertTrue(type.isValid); XCTAssertEqual(type.counts, preset != .warmup)
        }
        // A type made before the rules reads as it behaved.
        XCTAssertEqual(CustomSetType(name: "Old", badge: "O", countsAs: .warmup).withRules.weight, .ofWorking)
        XCTAssertEqual(CustomSetType(name: "Old", badge: "O", countsAs: .failure).withRules.toFailure, true)
    }

    func testCustomSetTypesWithRulesAddTheirSetsInAWorkoutAndADay() throws {
        var data = TrainingData.starter()
        let lb = WeightUnit.lb
        var strip = CustomSetType(name: "Strip", badge: "S").starting(from: .drop); strip.more = 1
        var ramp = CustomSetType(name: "Ramp", badge: "R").starting(from: .warmup); ramp.percent = 70
        let cluster = CustomSetType(name: "Rest-pause", badge: "RP").starting(from: .myo)
        for type in [strip, ramp, cluster] { try data.saveSetType(type) }
        // A lift without a bar, so the weights are the plain percentages rounded to 2.5 lb.
        let lateral = data.exercises.first { $0.name == "Cable lateral raise" }!
        let plan = Variant(exerciseID: lateral.id, label: "Day", workingWeight: lb.kilograms(40), rounding: lb.kilograms(2.5),
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 10, repCeiling: nil), SetPlan(reps: 12, repCeiling: nil)])
        data.variants.append(plan)
        var day = Routine(name: "Arms"); day.slots = [RoutineSlot(variantID: plan.id)]
        data.routines.append(day)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)

        // Two drops off the 40 lb set, straight after it: 32 and 25.6 lb round down to 30 and 25.
        try data.addTypedSet(to: item.id, kind: strip.countsAs, customTypeID: strip.id)
        var sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.suffix(2).map(\.plan.kind), [.drop, .drop])
        XCTAssertEqual(sets.suffix(2).map { (lb.display($0.weight ?? 0) * 100).rounded() / 100 }, [30, 25])
        XCTAssertEqual(sets.suffix(2).map(\.plan.customTypeID), [strip.id, strip.id])
        XCTAssertEqual(sets[1].plan.restSeconds, 0)
        XCTAssertEqual(sets.suffix(2).map(\.plan.restSeconds), [0, nil])

        // A warm-up type joins the warm-ups ahead of the work: 70% of 40 lb is 28, which rounds down to 27.5.
        try data.addTypedSet(to: item.id, kind: ramp.countsAs, customTypeID: ramp.id)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[1].plan.customTypeID, ramp.id); XCTAssertEqual(sets[1].plan.kind, .warmup)
        XCTAssertEqual(lb.display(sets[1].weight ?? 0), 27.5, accuracy: 0.0001)

        // A cluster: the first set to failure, then its mini-sets 20 s apart.
        try data.addTypedSet(to: item.id, kind: cluster.countsAs, customTypeID: cluster.id)
        let added = Array(data.activeSession!.exercises[0].sets.suffix(5))
        XCTAssertEqual(added.map(\.plan.kind), [.myoActivation] + Array(repeating: .myoMini, count: 4))
        XCTAssertEqual(added[0].plan.repTarget, "15+"); XCTAssertEqual(added[1].plan.repTarget, "5")
        XCTAssertEqual(added.map(\.plan.restSeconds), [20, 20, 20, 20, nil])

        // A saved day adds them the same way.
        var saved = plan
        saved.addCustomSets(cluster, mode: .strength)
        XCTAssertEqual(saved.sets.suffix(5).map(\.kind), [.myoActivation] + Array(repeating: .myoMini, count: 4))

        // New rules move the pending sets that use the type: without following sets, each is a failure set.
        var single = cluster; single.more = 0
        try data.saveSetType(single)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.suffix(5).map(\.plan.kind), Array(repeating: .failure, count: 5))

        // Giving one set the type takes its first set's rules.
        var one = SetPlan(reps: 8, repCeiling: 12)
        data.setType(strip.id)!.assign(to: &one)
        XCTAssertEqual(one.kind, .drop); XCTAssertEqual(one.load, .percent); XCTAssertEqual(one.percent, 80, accuracy: 0.0001); XCTAssertEqual(one.reps, 10)
    }

    func testCustomSetTypesKeepBodyweightLoadsCopyTheLastSetAndKeepTheirClusters() throws {
        var data = TrainingData.starter()
        let lb = WeightUnit.lb
        let top = CustomSetType(name: "Top", badge: "T").starting(from: .working)
        let last = CustomSetType(name: "Last", badge: "L").starting(from: .failure)
        var easier = CustomSetType(name: "Easier", badge: "E").starting(from: .working); easier.weight = .lighter; easier.percent = 10
        let cluster = CustomSetType(name: "Cluster", badge: "C").starting(from: .myo)
        for type in [top, last, easier, cluster] { try data.saveSetType(type) }
        XCTAssertEqual(easier.kind(), .working)

        // A bodyweight lift at +20 lb: a type on the working weight keeps the added weight, adding and retyping;
        // a percentage on it is bodyweight only, as built-in drops are.
        let pull = data.exercises.first { $0.mode == .bodyweight }!
        let added = SetPlan(load: .fixed, fixedWeight: lb.kilograms(20), reps: 8, repCeiling: nil)
        let body = Variant(exerciseID: pull.id, label: "Day", workingWeight: 0, sets: [added, added, added].map { var plan = $0; plan.id = UUID(); return plan })
        // A lift without a bar: the second weighs 40 lb, then 50 lb is typed on its second set.
        let lateral = data.exercises.first { $0.name == "Cable lateral raise" }!
        let raise = Variant(exerciseID: lateral.id, label: "Day", workingWeight: lb.kilograms(40), rounding: lb.kilograms(2.5), sets: [SetPlan(reps: 12, repCeiling: nil), SetPlan(reps: 12, repCeiling: nil)])
        data.variants += [body, raise]
        var day = Routine(name: "Mixed"); day.slots = [RoutineSlot(variantID: body.id), RoutineSlot(variantID: raise.id)]
        data.routines.append(day)
        try data.start(routineID: day.id)
        let pullItem = data.activeSession!.exercises[0], raiseItem = data.activeSession!.exercises[1]
        try data.addTypedSet(to: pullItem.id, kind: top.countsAs, customTypeID: top.id)
        var sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.last!.plan.load, .fixed); XCTAssertEqual(lb.display(sets.last!.weight ?? 0), 20, accuracy: 0.0001)
        var retyped = sets[1].plan
        top.assign(to: &retyped)
        XCTAssertEqual(retyped.load, .fixed); XCTAssertEqual(lb.display(retyped.fixedWeight), 20, accuracy: 0.0001)
        try data.addTypedSet(to: pullItem.id, kind: easier.countsAs, customTypeID: easier.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last!.plan.load, .none)

        // A counted type repeats the last work set's weight, as the built-in buttons do: 50 lb, not the first set's 40.
        try data.setLoggedWeight(lb.kilograms(50), exerciseID: raiseItem.id, setID: raiseItem.sets[1].id)
        try data.addTypedSet(to: raiseItem.id, kind: last.countsAs, customTypeID: last.id)
        sets = data.activeSession!.exercises[1].sets
        XCTAssertEqual(lb.display(sets.last!.weight ?? 0), 50, accuracy: 0.0001)
        // Lighter with rest before it is a back-off set: 10% off 50 lb, and the set before keeps its rest.
        try data.addTypedSet(to: raiseItem.id, kind: easier.countsAs, customTypeID: easier.id)
        sets = data.activeSession!.exercises[1].sets
        XCTAssertEqual(sets.last!.plan.kind, .working); XCTAssertEqual(lb.display(sets.last!.weight ?? 0), 45, accuracy: 0.0001)
        XCTAssertNil(sets[sets.count - 2].plan.restSeconds)
        XCTAssertFalse(data.activeSession!.exercises[1].dropFollows(sets[sets.count - 2]))

        // Two clusters added back to back stay two when the type is saved again.
        try data.addTypedSet(to: raiseItem.id, kind: cluster.countsAs, customTypeID: cluster.id)
        try data.addTypedSet(to: raiseItem.id, kind: cluster.countsAs, customTypeID: cluster.id)
        let clusterKinds: [SetKind] = ([.myoActivation] + Array(repeating: .myoMini, count: 4)) + ([.myoActivation] + Array(repeating: .myoMini, count: 4))
        XCTAssertEqual(data.activeSession!.exercises[1].sets.suffix(10).map(\.plan.kind), clusterKinds)
        var recolored = cluster; recolored.color = "#FF9500"
        try data.saveSetType(recolored)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.suffix(10).map(\.plan.kind), clusterKinds)
    }

    func testChangingTheAppUnitCarriesPlanSteps() throws {
        var data = TrainingData.starter()
        let lb = WeightUnit.lb
        let index = data.variants.firstIndex { $0.sets.contains { $0.kind == .working } }!
        XCTAssertEqual(data.variants[index].rounding, lb.defaultRounding, accuracy: 0.000001)
        XCTAssertEqual(data.variants[index].progression.increment, lb.defaultIncrement, accuracy: 0.000001)
        data.setAppUnit(.kg)
        XCTAssertEqual(data.settings.unit, .kg)
        XCTAssertEqual(data.variants[index].rounding, 2.5, accuracy: 0.000001)
        XCTAssertEqual(data.variants[index].progression.increment, 2.5, accuracy: 0.000001)
        data.setAppUnit(.lb)
        XCTAssertEqual(data.variants[index].rounding, lb.defaultRounding, accuracy: 0.000001)
        XCTAssertEqual(data.variants[index].progression.increment, lb.defaultIncrement, accuracy: 0.000001)
    }

    func testSaveToPlanPutsASwapOrAnAddedExerciseInTheDay() throws {
        var data = TrainingData.starter()
        let program = data.activeProgram!
        let dayID = program.dayIDs[0]
        try data.start(routineID: dayID)
        let first = data.activeSession!.exercises[0]
        let plannedSlots = data.routine(dayID)!.slots
        // A swap for today only leaves the day as it was until Save to Plan.
        let other = data.exercises.first { exercise in exercise.id != first.exerciseID && exercise.mode == first.mode && !plannedSlots.contains { data.variant($0.variantID)?.exerciseID == exercise.id } }!
        try data.substitute(sessionExerciseID: first.id, with: other.id, future: false)
        let swapped = data.activeSession!.exercises.first { $0.exerciseID == other.id }!
        XCTAssertEqual(data.routine(dayID)!.slots[0].variantID, plannedSlots[0].variantID)
        try data.saveSessionPlan(swapped.id)
        let day = data.routine(dayID)!
        XCTAssertEqual(day.slots.count, plannedSlots.count)
        XCTAssertEqual(day.slots[0].id, plannedSlots[0].id)
        XCTAssertEqual(data.variant(day.slots[0].variantID)?.exerciseID, other.id)
        XCTAssertEqual(data.variant(day.slots[0].variantID)?.sets.count, swapped.sets.count)
        // An exercise added today joins the day at its place in the workout.
        let extra = data.exercises.first { exercise in exercise.mode == .strength && !data.activeSession!.exercises.contains { $0.exerciseID == exercise.id } }!
        try data.addExerciseToSession(extra.id)
        let added = data.activeSession!.exercises.last!
        XCTAssertNil(added.slotID)
        try data.saveSessionPlan(added.id)
        let after = data.routine(dayID)!
        XCTAssertEqual(after.slots.count, plannedSlots.count + 1)
        XCTAssertEqual(data.variant(after.slots.last!.variantID)?.exerciseID, extra.id)
        XCTAssertEqual(data.activeSession!.exercises.last!.slotID, after.slots.last!.id)
        // Saving it again changes the same slot rather than adding another.
        try data.saveSessionPlan(added.id)
        XCTAssertEqual(data.routine(dayID)!.slots.count, plannedSlots.count + 1)
    }

    func testCustomSetTypesCountAsTheirBaseKindAndTravelThroughCSVAndSync() throws {
        var data = TrainingData.starter()
        let backoff = CustomSetType(name: "Back-off", badge: "b", countsAs: .working)
        try data.saveSetType(backoff)
        XCTAssertEqual(data.customSetTypes[0].badge, "B")
        XCTAssertThrowsError(try data.saveSetType(CustomSetType(name: "back-off", badge: "X")))
        XCTAssertThrowsError(try data.saveSetType(CustomSetType(name: "Warm-up", badge: "X")))
        let day = data.dayTemplates[0], v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        var plan = data.variants[v].sets.last { $0.kind == .working }!
        plan.id = UUID(); plan.customTypeID = backoff.id; data.variants[v].sets.append(plan)
        XCTAssertEqual(data.setType(plan.customTypeID)?.name, "Back-off")

        // Changing what a type counts as updates saved prescriptions, and a set that becomes a warm-up goes ahead of
        // the work, as the set tables show it.
        var feeder = data.customSetTypes[0]; feeder.countsAs = .warmup
        try data.saveSetType(feeder)
        let moved = try XCTUnwrap(data.variants[v].sets.firstIndex { $0.id == plan.id })
        XCTAssertEqual(data.variants[v].sets[moved].kind, .warmup)
        XCTAssertFalse(data.variants[v].sets[..<moved].contains { $0.kind != .warmup })
        feeder.countsAs = .working; try data.saveSetType(feeder)

        // Day CSV keeps the type and matches it by name on import.
        let csv = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content
        XCTAssertEqual(csv.customSetTypes.map(\.name), ["Back-off"])
        var other = TrainingData(); try other.importRoutines(RoutineBundle(content: csv))
        let imported = other.variants.flatMap(\.sets).first { $0.customTypeID != nil }!
        XCTAssertEqual(other.setType(imported.customTypeID)?.name, "Back-off"); XCTAssertEqual(imported.kind, .working)
        try other.importRoutines(RoutineBundle(content: csv))
        XCTAssertEqual(other.customSetTypes.count, 1)

        // Live add copies the last work set and counts toward volume.
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.addTypedSet(to: item.id, kind: .working, customTypeID: backoff.id)
        let added = data.activeSession!.exercises[0].sets.last!
        XCTAssertEqual(added.plan.customTypeID, backoff.id); XCTAssertEqual(added.plan.kind, .working); XCTAssertNil(added.completedAt)
        try data.toggleSet(exerciseID: item.id, setID: added.id)
        XCTAssertGreaterThan(data.activeSession!.volume(), 0)
        try data.addTypedSet(to: item.id, kind: .warmup)
        // A warm-up joins the warm-ups ahead of the work.
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.filter { $0.plan.kind == .warmup }.count, item.sets.filter { $0.plan.kind == .warmup }.count + 1)
        XCTAssertEqual(sets.lastIndex { $0.plan.kind == .warmup }! + 1, sets.firstIndex { $0.plan.kind != .warmup }!)
        try data.finish()

        // History CSV keeps the type name; sync carries the type record.
        let history = try HistoryCSV.decode(HistoryCSV.export(data)).content
        XCTAssertTrue(history.customSetTypes.contains { $0.name == "Back-off" })
        var state = DeviceSyncState(); try state.capture(data)
        var receiver = DeviceSyncState(); let synced = try receiver.merge([state], into: TrainingData())
        XCTAssertEqual(synced.customSetTypes, data.customSetTypes)

        // Removing a type leaves sets counting as before, under the built-in name.
        data.removeSetType(backoff.id)
        XCTAssertNil(data.variants[v].sets.last!.customTypeID)
        XCTAssertEqual(data.variants[v].sets.last!.kind, .working)
        XCTAssertNoThrow(try data.validated())
        let legacy = try LocalRepository.decode(LocalRepository.encode(TrainingData.starter()))
        XCTAssertTrue(legacy.customSetTypes.isEmpty)
    }

    func testSkipRecordsUncheckedDayAndAdvancesProgram() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let program = data.programs.last!
        let first = program.dayIDs[0], second = program.dayIDs[1]
        try data.skipNextDay(in: program.id)
        XCTAssertEqual(data.program(program.id)!.nextDayID, second)
        let skipped = data.sessions.last!
        XCTAssertEqual(skipped.skipped, true); XCTAssertEqual(skipped.routineID, first)
        XCTAssertEqual(skipped.completedSets, 0); XCTAssertGreaterThan(skipped.totalSets, 0)
        XCTAssertTrue(data.muscleSummary().isEmpty)
        XCTAssertNoThrow(try data.validated())
        let decoded = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(decoded.sessions.last!.skipped, true)
        try data.start(routineID: second)
        XCTAssertThrowsError(try data.skipNextDay(in: program.id))
        let templates = data.dayTemplates.map(\.id)
        try data.reorderTemplates(templates.reversed())
        XCTAssertEqual(data.dayTemplates.map(\.id), templates.reversed())
        XCTAssertThrowsError(try data.reorderTemplates([templates[0]]))
    }

    func testMovingUpcomingDaysChangesWhatComesNext() throws {
        var data = TrainingData()
        let id = try data.createProgram(name: "Four", templateIDs: [])
        for name in ["A", "B", "C", "D"] { _ = try data.addDay(to: id, name: name) }
        let names = { data.upcomingDays(id).compactMap { data.routine($0)?.name } }
        let day = { (name: String) in data.routines.first { $0.name == name }!.id }
        try data.selectNextDay(day("B"), in: id)
        XCTAssertEqual(names(), ["B", "C", "D", "A"])
        try data.moveUpcomingDay(day("B"), by: 1, in: id)
        XCTAssertEqual(names(), ["C", "B", "D", "A"])
        XCTAssertEqual(data.program(id)!.nextDayID, day("C"))
        try data.moveUpcomingDay(day("A"), by: -1, in: id)
        XCTAssertEqual(names(), ["C", "B", "A", "D"])
        XCTAssertThrowsError(try data.moveUpcomingDay(day("C"), by: -1, in: id))
        XCTAssertThrowsError(try data.moveUpcomingDay(day("D"), by: 1, in: id))
        XCTAssertNoThrow(try data.validated())
    }

    func testShowcaseIsValidHistoryWithPushNext() throws {
        let data = TrainingData.showcase(now: Date(timeIntervalSince1970: 1_792_300_000))
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(data.activeProgram?.name, "Push Pull Legs")
        XCTAssertEqual(data.activeProgram?.nextDayID.flatMap(data.routine)?.name, "Push")
        XCTAssertGreaterThan(data.sessions.count, 60)
        XCTAssertEqual(data.sessions.filter { $0.skipped == true }.count, 1)
        XCTAssertEqual(data.programs.count, 2); XCTAssertEqual(data.dayTemplates.map(\.name), ["Arms", "Conditioning", "Easy run"])
        // Cardio history: pace in seconds per km, getting quicker over the weeks.
        let run = data.exercises.first { $0.name == "Run" }!
        let pace = data.points(exerciseID: run.id, metric: .pace)
        XCTAssertGreaterThan(pace.count, 10)
        XCTAssertLessThan(pace.last!.value, pace.first!.value)
        let kilometers = data.cardioBuckets(since: .distantPast, until: Date(timeIntervalSince1970: 1_792_300_000), exerciseID: run.id, distance: true, monthly: false).reduce(0) { $0 + $1.volume } / 1000
        let efforts = data.cardioEfforts(exerciseID: run.id)
        XCTAssertEqual(efforts.count, pace.count)
        XCTAssertEqual(efforts.reduce(0) { $0 + $1.meters } / 1000, kilometers, accuracy: 0.001)
        XCTAssertEqual(efforts.last!.pace!, pace.last!.value, accuracy: 0.001)
        let logged = data.sessions.flatMap(\.exercises).filter { $0.exerciseID == run.id }.flatMap(\.sets).compactMap(\.meters).reduce(0, +) / 1000
        XCTAssertEqual(kilometers, logged, accuracy: 0.001)
        XCTAssertTrue(data.sessions.flatMap(\.exercises).flatMap(\.sets).contains { $0.plan.customTypeID != nil && $0.completedAt != nil })
        let bench = data.exercises.first { $0.name == "Bench press" }!
        XCTAssertGreaterThan(data.points(exerciseID: bench.id, metric: .weight).count, 15)
    }

    /// One finished strength session from 18:00 to 19:10 on a fixed day, with a logged set.
    private func healthLibrary() throws -> (TrainingData, UUID, Date) {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let first = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id, now: start.addingTimeInterval(120))
        try data.finish(now: start.addingTimeInterval(70 * 60))
        return (data, data.sessions.last!.id, start)
    }

    func testHealthAddsWatchCaloriesAndNeverSavesOverAWatchWorkout() throws {
        var (data, id, start) = try healthLibrary()
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start.addingTimeInterval(-86_400))
        let watch = HealthWorkout(start: start.addingTimeInterval(-120), end: start.addingTimeInterval(72 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 412, averageHeartRate: 128)
        let walk = HealthWorkout(start: start.addingTimeInterval(-3 * 3600), end: start.addingTimeInterval(-2.5 * 3600), sourceName: "Apple Watch", activeKcal: 90)
        let plan = data.reconcileHealth([watch, walk], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(plan, HealthPlan())
        let link = try XCTUnwrap(data.sessions.last!.health)
        XCTAssertEqual(link.workoutIDs, [watch.id]); XCTAssertEqual(link.sourceName, "Apple Watch")
        XCTAssertEqual(link.activeKcal ?? 0, 412, accuracy: 0.001); XCTAssertEqual(link.averageHeartRate ?? 0, 128, accuracy: 0.001)
        XCTAssertNoThrow(try data.validated())
        // Values stay in Lifting's log when Health stops sharing them, for example after access is turned off.
        _ = data.reconcileHealth([], now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 412, accuracy: 0.001)
        // A cardio warm-up and the strength workout recorded separately both count.
        var (two, _, twoStart) = try healthLibrary()
        let bike = HealthWorkout(start: twoStart.addingTimeInterval(-5 * 60), end: twoStart.addingTimeInterval(10 * 60), sourceName: "Apple Watch", activeKcal: 100, averageHeartRate: 140)
        let lift = HealthWorkout(start: twoStart.addingTimeInterval(10 * 60), end: twoStart.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activeKcal: 300, averageHeartRate: 120)
        _ = two.reconcileHealth([bike, lift], now: twoStart.addingTimeInterval(3 * 3600))
        XCTAssertEqual(two.sessions.last!.health?.activeKcal ?? 0, 400, accuracy: 0.001)
        XCTAssertEqual(two.sessions.last!.health?.averageHeartRate ?? 0, 124, accuracy: 0.001)
        XCTAssertEqual(two.sessions.last!.health?.workoutIDs.count, 2)
        _ = id
    }

    func testHealthSavesOnlyWhenNothingElseRecordedAndRemovesItsCopyWhenTheWatchArrives() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        // Off by default, and never for sessions that ended before saving was turned on.
        XCTAssertEqual(data.reconcileHealth([], now: end.addingTimeInterval(3600)), HealthPlan())
        data.settings.health = HealthSettings(read: true, write: true, writeSince: end.addingTimeInterval(60))
        XCTAssertEqual(data.reconcileHealth([], now: end.addingTimeInterval(3600)), HealthPlan())
        data.settings.health?.writeSince = start
        // Waits for a watch workout to reach the phone before saving.
        XCTAssertEqual(data.reconcileHealth([], now: end.addingTimeInterval(5 * 60)), HealthPlan())
        XCTAssertEqual(data.reconcileHealth([], now: end.addingTimeInterval(11 * 60)), HealthPlan(saves: [HealthSave(sessionID: id, start: start, end: end, activity: .strength)]))
        let copy = HealthWorkout(start: start, end: end, sourceName: "Lifting", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        XCTAssertEqual(data.sessions.last!.health?.savedWorkoutIDs, [copy.id])
        // Already saved: nothing to do.
        XCTAssertEqual(data.reconcileHealth([copy], now: end.addingTimeInterval(20 * 60)), HealthPlan())
        // The watch workout shows up later: Lifting removes only its own copy and takes the watch's calories.
        let watch = HealthWorkout(start: start.addingTimeInterval(60), end: end.addingTimeInterval(60), sourceName: "Apple Watch", activeKcal: 380, averageHeartRate: 131)
        let plan = data.reconcileHealth([copy, watch], now: end.addingTimeInterval(30 * 60))
        XCTAssertEqual(plan, HealthPlan(deletions: [copy.id]))
        XCTAssertNil(data.sessions.last!.health?.savedWorkoutIDs)
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 380, accuracy: 0.001)
        // Health deletes the copy. Once the watch recorded the time, Lifting never saves it again.
        data.forgetDeletedHealthCopies([copy.id])
        XCTAssertEqual(data.reconcileHealth([watch], now: end.addingTimeInterval(3600)), HealthPlan())
        XCTAssertEqual(data.reconcileHealth([], now: end.addingTimeInterval(7200)), HealthPlan())
    }

    func testHealthTreatsAnotherAppsEmptyWorkoutAsRecordedAndRespectsUnlinking() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        // Another lifting app logged the time without calories: nothing to link, and nothing to save over it.
        let other = HealthWorkout(start: start.addingTimeInterval(30), end: end, sourceName: "Other App")
        XCTAssertEqual(data.reconcileHealth([other], now: end.addingTimeInterval(3600)), HealthPlan())
        XCTAssertNil(data.sessions.last!.health)
        // Unlinking a wrong match keeps the session unlinked until asked again.
        let watch = HealthWorkout(start: start, end: end, sourceName: "Apple Watch", activeKcal: 250)
        _ = data.reconcileHealth([watch], now: end.addingTimeInterval(3600))
        XCTAssertNotNil(data.sessions.last!.health?.activeKcal)
        data.unlinkHealth(id)
        _ = data.reconcileHealth([watch], now: end.addingTimeInterval(7200))
        XCTAssertNil(data.sessions.last!.health?.activeKcal); XCTAssertEqual(data.sessions.last!.health?.unlinked, true)
        data.relinkHealth(id)
        _ = data.reconcileHealth([watch], now: end.addingTimeInterval(7300))
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 250, accuracy: 0.001)
        // Skipped days and old sessions are left alone.
        try data.createProgram(name: "Skip test", templateIDs: [data.dayTemplates[0].id])
        try data.loadProgram(data.programs.last!.id)
        try data.skipNextDay(in: data.programs.last!.id, now: start.addingTimeInterval(86_400))
        let skippedStart = start.addingTimeInterval(86_400)
        _ = data.reconcileHealth([HealthWorkout(start: skippedStart, end: skippedStart.addingTimeInterval(3600), sourceName: "Apple Watch", activeKcal: 99)], now: skippedStart.addingTimeInterval(7200))
        XCTAssertNil(data.sessions.last!.health)
        XCTAssertNil(data.healthRange(now: start.addingTimeInterval(HealthMatching.lookback + 86_400 * 3)))
        // Invalid values are rejected.
        var bad = data; bad.sessions[0].health = HealthLink(activeKcal: -1)
        XCTAssertThrowsError(try bad.validated())
    }

    func testHealthValuesStayOutOfSharedFoldersButTravelInHistoryCSV() throws {
        var (data, id, start) = try healthLibrary()
        _ = data.reconcileHealth([HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activeKcal: 333, averageHeartRate: 125)], now: start.addingTimeInterval(3 * 3600))
        var state = DeviceSyncState()
        try state.capture(data)
        let payloads = state.records.values.compactMap(\.payload).map { String(decoding: $0, as: UTF8.self) }
        XCTAssertFalse(payloads.contains { $0.contains("activeKcal") })
        // Merging another device's copy keeps this device's health values.
        var other = DeviceSyncState(); other.clock = state.clock + 1
        var remote = data; remote.sessions[remote.sessions.count - 1].notes = "From the iPad"
        try other.capture(remote)
        let merged = try state.merge([other], into: data)
        XCTAssertEqual(merged.sessions.last!.notes, "From the iPad")
        XCTAssertEqual(merged.sessions.last!.health?.activeKcal ?? 0, 333, accuracy: 0.001)
        XCTAssertNil(data.withoutHealthData.sessions.last!.health)
        let bundle = try HistoryCSV.decode(HistoryCSV.export(data))
        let imported = try XCTUnwrap(bundle.content.sessions.first { $0.id == id }?.health)
        XCTAssertEqual(imported.activeKcal ?? 0, 333, accuracy: 0.001); XCTAssertEqual(imported.averageHeartRate ?? 0, 125, accuracy: 0.001)
        XCTAssertEqual(imported.sourceName, "Apple Watch")
    }

    func testHealthCountsEachWorkoutTowardOneSessionOnly() throws {
        var (data, first, start) = try healthLibrary()
        // A second session six minutes after the first one ended.
        let secondStart = start.addingTimeInterval(76 * 60)
        try data.start(routineID: data.dayTemplates[1].id, now: secondStart)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: secondStart.addingTimeInterval(60))
        try data.finish(now: secondStart.addingTimeInterval(40 * 60))
        let second = data.sessions.last!.id
        let early = HealthWorkout(start: start.addingTimeInterval(65 * 60), end: start.addingTimeInterval(72 * 60), sourceName: "Apple Watch", activeKcal: 150)
        let late = HealthWorkout(start: secondStart.addingTimeInterval(-2 * 60), end: secondStart.addingTimeInterval(41 * 60), sourceName: "Apple Watch", activeKcal: 320, averageHeartRate: 132)
        // The early workout is within ten minutes of both sessions but counts only toward the one it overlaps.
        _ = data.reconcileHealth([early, late], now: secondStart.addingTimeInterval(3 * 3600))
        XCTAssertEqual(data.sessions.first { $0.id == first }!.health?.activeKcal ?? 0, 150, accuracy: 0.001)
        XCTAssertEqual(data.sessions.first { $0.id == second }!.health?.activeKcal ?? 0, 320, accuracy: 0.001)
        // A workout first linked to the earlier session moves when a closer session appears, without counting twice.
        var (moving, firstID, movingStart) = try healthLibrary()
        let gapWorkout = HealthWorkout(start: movingStart.addingTimeInterval(74 * 60), end: movingStart.addingTimeInterval(79 * 60), sourceName: "Apple Watch", activeKcal: 60)
        _ = moving.reconcileHealth([gapWorkout], now: movingStart.addingTimeInterval(80 * 60))
        XCTAssertEqual(moving.sessions.first { $0.id == firstID }!.health?.activeKcal ?? 0, 60, accuracy: 0.001)
        let laterStart = movingStart.addingTimeInterval(76 * 60)
        try moving.start(routineID: moving.dayTemplates[1].id, now: laterStart)
        let laterItem = moving.activeSession!.exercises[0]
        try moving.toggleSet(exerciseID: laterItem.id, setID: laterItem.sets[0].id, now: laterStart.addingTimeInterval(60))
        try moving.finish(now: laterStart.addingTimeInterval(30 * 60))
        _ = moving.reconcileHealth([gapWorkout], now: laterStart.addingTimeInterval(3 * 3600))
        XCTAssertNil(moving.sessions.first { $0.id == firstID }!.health?.activeKcal)
        XCTAssertEqual(moving.sessions.last!.health?.activeKcal ?? 0, 60, accuracy: 0.001)
    }

    /// Finishes a session from a day template, completing the first set of each listed exercise.
    private func finishSession(_ data: inout TrainingData, day: Int, at start: Date, minutes: Double, exercises: [Int] = [0]) throws -> UUID {
        try data.start(routineID: data.dayTemplates[day].id, now: start)
        for e in exercises {
            let item = data.activeSession!.exercises[e]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(minutes * 60 - 60))
        }
        try data.finish(now: start.addingTimeInterval(minutes * 60))
        return data.sessions.last!.id
    }

    func testHealthSplitsOneWatchWorkoutAcrossBackToBackSessions() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let lift = try finishSession(&data, day: 0, at: start, minutes: 40)
        let cardio = try finishSession(&data, day: 1, at: start.addingTimeInterval(40 * 60), minutes: 30, exercises: [2])
        // One watch workout ran through both: 5 kcal a minute while lifting, 10 while running.
        let segments = (0..<70).map { minute in
            HealthSegment(start: start.addingTimeInterval(Double(minute) * 60), end: start.addingTimeInterval(Double(minute + 1) * 60), kcal: minute < 40 ? 5 : 10)
        }
        let watch = HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 500, averageHeartRate: 130, energySegments: segments)
        let plan = data.reconcileHealth([watch], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(plan, HealthPlan())
        let first = try XCTUnwrap(data.sessions.first { $0.id == lift }?.health), second = try XCTUnwrap(data.sessions.first { $0.id == cardio }?.health)
        XCTAssertEqual(first.activeKcal ?? 0, 200, accuracy: 0.001); XCTAssertEqual(second.activeKcal ?? 0, 300, accuracy: 0.001)
        XCTAssertEqual(first.parts?.first?.duration ?? 0, 40 * 60, accuracy: 0.001); XCTAssertEqual(second.parts?.first?.duration ?? 0, 30 * 60, accuracy: 0.001)
        XCTAssertEqual(first.averageHeartRate ?? 0, 130, accuracy: 0.001)
        // Without per-minute energy, calories are split by time.
        var timed = watch; timed.energySegments = nil
        _ = data.reconcileHealth([timed], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(data.sessions.first { $0.id == lift }!.health?.activeKcal ?? 0, 500 * 40 / 70, accuracy: 0.001)
        XCTAssertEqual(data.sessions.first { $0.id == cardio }!.health?.activeKcal ?? 0, 500 * 30 / 70, accuracy: 0.001)
    }

    func testHealthLiftAndRunRecordedSeparatelyCountAsOneSession() throws {
        var (data, id, start) = try healthLibrary()
        let lift = HealthWorkout(start: start.addingTimeInterval(-60), end: start.addingTimeInterval(50 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 280, averageHeartRate: 118)
        let run = HealthWorkout(start: start.addingTimeInterval(52 * 60), end: start.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activityName: "Run", activeKcal: 190, averageHeartRate: 150)
        _ = data.reconcileHealth([run, lift], now: start.addingTimeInterval(3 * 3600))
        let link = try XCTUnwrap(data.sessions.first { $0.id == id }?.health)
        XCTAssertEqual(link.activeKcal ?? 0, 470, accuracy: 0.001)
        XCTAssertEqual(link.parts?.map(\.activityName), ["Strength training", "Run"])
        XCTAssertEqual(link.workoutIDs, [lift.id, run.id])
    }

    func testHealthSavesOnlyTheTimeNoOtherSourceRecorded() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        // The watch recorded only the run at the end; Lifting saves the lifting before it.
        let run = HealthWorkout(start: start.addingTimeInterval(50 * 60), end: end, sourceName: "Apple Watch", activityName: "Run", activeKcal: 200)
        XCTAssertEqual(data.reconcileHealth([run], now: end.addingTimeInterval(11 * 60)), HealthPlan(saves: [HealthSave(sessionID: id, start: start, end: start.addingTimeInterval(50 * 60), activity: .strength)]))
        // A full-length copy saved before the run arrived is replaced by the uncovered part.
        let full = HealthWorkout(start: start, end: end, sourceName: "Lifting", isOwn: true, sessionID: id)
        XCTAssertEqual(data.reconcileHealth([full, run], now: end.addingTimeInterval(20 * 60)), HealthPlan(deletions: [full.id], saves: [HealthSave(sessionID: id, start: start, end: start.addingTimeInterval(50 * 60), activity: .strength)]))
        data.forgetDeletedHealthCopies([full.id])
        let trimmed = HealthWorkout(start: start, end: start.addingTimeInterval(50 * 60), sourceName: "Lifting", isOwn: true, sessionID: id)
        XCTAssertEqual(data.reconcileHealth([trimmed, run], now: end.addingTimeInterval(30 * 60)), HealthPlan())
        XCTAssertEqual(data.sessions.last!.health?.savedWorkoutIDs, [trimmed.id])
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 200, accuracy: 0.001)
        // With saving off, a copy that repeats another recording is still removed.
        data.settings.health?.write = false
        XCTAssertEqual(data.reconcileHealth([full, trimmed, run], now: end.addingTimeInterval(40 * 60)), HealthPlan(deletions: [full.id]))
    }

    func testPausedTimeSurvivesCSVDateEditingAndIsExcludedFromHealth() throws {
        var (data, id, start) = try healthLibrary()
        let pause = DateInterval(start: start.addingTimeInterval(20 * 60), duration: 10 * 60)
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].pauses = [pause]
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        // One workout for the session, with the pause marked in it.
        let plan = data.reconcileHealth([], now: start.addingTimeInterval(90 * 60))
        XCTAssertEqual(plan.saves, [HealthSave(sessionID: id, start: start, end: start.addingTimeInterval(70 * 60), activity: .strength, pauses: [pause])])
        // Copies an earlier build saved for each part between pauses are replaced by that one workout.
        let before = HealthWorkout(start: start, end: pause.start, sourceName: "Setform", isOwn: true, sessionID: id)
        let after = HealthWorkout(start: pause.end, end: start.addingTimeInterval(70 * 60), sourceName: "Setform", isOwn: true, sessionID: id)
        var earlier = data
        XCTAssertEqual(earlier.reconcileHealth([before, after], now: start.addingTimeInterval(90 * 60)), HealthPlan(deletions: [before.id, after.id], saves: plan.saves))
        // A short stretch after a pause near the end is still saved.
        var late = data
        let rest = DateInterval(start: start.addingTimeInterval(60 * 60), duration: 7 * 60)
        late.sessions[index].pauses = [rest]
        XCTAssertEqual(late.reconcileHealth([], now: start.addingTimeInterval(90 * 60)).saves, [HealthSave(sessionID: id, start: start, end: start.addingTimeInterval(70 * 60), activity: .strength, pauses: [rest])])
        // Time paused at the end, as when a workout is finished while paused, is left out of the workout.
        var ended = data
        let last = DateInterval(start: start.addingTimeInterval(64 * 60), end: start.addingTimeInterval(70 * 60))
        ended.sessions[index].pauses = [pause, last]
        XCTAssertEqual(ended.reconcileHealth([], now: start.addingTimeInterval(90 * 60)).saves, [HealthSave(sessionID: id, start: start, end: last.start, activity: .strength, pauses: [pause])])
        // Beside a watch workout, a stretch a pause leaves shorter than 5 minutes is not saved.
        var beside = data
        beside.sessions[index].pauses = [DateInterval(start: start.addingTimeInterval(40 * 60), end: start.addingTimeInterval(69.5 * 60))]
        let watch = HealthWorkout(start: start, end: start.addingTimeInterval(40 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 300)
        XCTAssertEqual(beside.reconcileHealth([watch], now: start.addingTimeInterval(90 * 60)), HealthPlan())
        let imported = try HistoryCSV.decode(HistoryCSV.export(data)).content
        XCTAssertEqual(imported.sessions.first { $0.id == id }?.pauses, [pause])
        XCTAssertEqual(imported.sessions.first { $0.id == id }?.duration(), 60 * 60)
        let completed = data.sessions[index].exercises[0].sets[0].completedAt
        data.sessions[index].changeStart(to: start.addingTimeInterval(86_400))
        XCTAssertEqual(data.sessions[index].pauses?.first?.start, pause.start.addingTimeInterval(86_400))
        XCTAssertEqual(data.sessions[index].exercises[0].sets[0].completedAt, completed?.addingTimeInterval(86_400))
        XCTAssertEqual(data.sessions[index].duration(), 60 * 60)
        _ = try data.validated()
        let duplicate = data.sessions[index].pauses![0]
        data.sessions[index].pauses?.append(duplicate)
        XCTAssertThrowsError(try data.validated())
    }

    func testPausedCSVAlignsFractionalTimestampsAtSessionBoundaries() throws {
        var (data, id, start) = try healthLibrary()
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].changeStart(to: start.addingTimeInterval(0.0004))
        let session = data.sessions[index]
        data.sessions[index].pauses = [DateInterval(start: session.startedAt.addingTimeInterval(1200), end: session.endedAt!)]
        let imported = try HistoryCSV.decode(HistoryCSV.export(data)).content
        let restored = try XCTUnwrap(imported.sessions.first { $0.id == id })
        XCTAssertEqual(restored.duration(), data.sessions[index].duration(), accuracy: 0.001)
        XCTAssertEqual(restored.pauses?.last?.end, restored.endedAt)
        _ = try imported.validated()
    }

    func testHealthSavesCardioSessionsAsTheirActivity() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let id = try finishSession(&data, day: 1, at: start, minutes: 21, exercises: [2])
        let plan = data.reconcileHealth([], now: start.addingTimeInterval(3600))
        XCTAssertEqual(plan.saves.map(\.activity), [.running]); XCTAssertEqual(plan.saves.first?.sessionID, id)
        XCTAssertEqual(HealthActivity.cardio(named: "Row"), .rowing); XCTAssertEqual(HealthActivity.cardio(named: "Stair climber"), .stairs)
        XCTAssertEqual(HealthActivity.cardio(named: "Bike"), .cycling); XCTAssertEqual(HealthActivity.cardio(named: "Jump rope"), .mixedCardio)
    }

    func testHealthKeepsOneCopyWhenTwoDevicesBothSavedTheSession() throws {
        let (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        // The phone and the iPad each saved the session before the other's copy reached them through Health.
        let ids = [UUID(), UUID()].sorted { $0.uuidString < $1.uuidString }
        let first = HealthWorkout(id: ids[0], start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        let second = HealthWorkout(id: ids[1], start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        var saving = data
        saving.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        // The device that saved the copy sorting last deletes it and keeps the other device's.
        var mine = saving
        mine.recordSavedHealthWorkout(second.id, for: id)
        XCTAssertEqual(mine.reconcileHealth([second, first], now: end.addingTimeInterval(3600)), HealthPlan(deletions: [second.id]))
        XCTAssertEqual(mine.sessions.last!.health?.savedWorkoutIDs, [first.id])
        // It stays queued, so a deletion that fails is asked for again.
        XCTAssertEqual(mine.healthCopiesToDelete, [second.id])
        XCTAssertEqual(mine.reconcileHealth([second, first], now: end.addingTimeInterval(7200)), HealthPlan(deletions: [second.id]))
        XCTAssertEqual(mine.healthCopiesToDelete, [second.id])
        mine.forgetDeletedHealthCopies([second.id])
        XCTAssertEqual(mine.reconcileHealth([first], now: end.addingTimeInterval(3 * 3600)), HealthPlan())
        // The device that saved the copy sorting first keeps it and leaves the other copy to the device that saved it.
        var theirs = saving
        theirs.recordSavedHealthWorkout(first.id, for: id)
        XCTAssertEqual(theirs.reconcileHealth([second, first], now: end.addingTimeInterval(3600)), HealthPlan())
        XCTAssertEqual(theirs.sessions.last!.health?.savedWorkoutIDs, [first.id])
    }

    func testHealthCountsTimeTwoSourcesRecordedOnce() throws {
        var (data, id, start) = try healthLibrary()
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        // The watch and a strap's app each recorded the same session as a workout.
        let watch = HealthWorkout(start: start.addingTimeInterval(-60), end: start.addingTimeInterval(71 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 410, averageHeartRate: 120)
        let strap = HealthWorkout(start: start.addingTimeInterval(2 * 60), end: start.addingTimeInterval(68 * 60), sourceName: "WHOOP", activityName: "Workout", activeKcal: 390, averageHeartRate: 140)
        XCTAssertEqual(data.reconcileHealth([strap, watch], now: start.addingTimeInterval(3 * 3600)), HealthPlan())
        let link = try XCTUnwrap(data.sessions.first { $0.id == id }?.health)
        XCTAssertEqual(link.activeKcal ?? 0, 410, accuracy: 0.001); XCTAssertEqual(link.averageHeartRate ?? 0, 120, accuracy: 0.001)
        XCTAssertEqual(link.workoutIDs, [watch.id]); XCTAssertEqual(link.parts?.count, 1)
        // A longer workout from another app with no calories, given heart rate from the watch, does not hide the watch's calories.
        var gym = data
        let logged = HealthWorkout(start: start.addingTimeInterval(-4 * 60), end: start.addingTimeInterval(72 * 60), sourceName: "Gym App", activityName: "Strength training", averageHeartRate: 121)
        _ = gym.reconcileHealth([logged, watch], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(gym.sessions.first { $0.id == id }?.health?.activeKcal ?? 0, 410, accuracy: 0.001)
        XCTAssertEqual(gym.sessions.first { $0.id == id }?.health?.workoutIDs, [watch.id])
        // A walk left running for five hours fits no session, so it does not hide the strap's workout.
        var walked = data
        let walk = HealthWorkout(start: start.addingTimeInterval(-2 * 3600), end: start.addingTimeInterval(3 * 3600), sourceName: "Apple Watch", activityName: "Walk", activeKcal: 900, averageHeartRate: 95)
        _ = walked.reconcileHealth([walk, strap], now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(walked.sessions.first { $0.id == id }?.health?.activeKcal ?? 0, 390, accuracy: 0.001)
        XCTAssertEqual(walked.sessions.first { $0.id == id }?.health?.sourceName, "WHOOP")
    }

    func testHealthKeepsCaloriesImportedFromHistoryCSV() throws {
        var (data, id, start) = try healthLibrary()
        _ = data.reconcileHealth([HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activeKcal: 333, averageHeartRate: 125)], now: start.addingTimeInterval(3 * 3600))
        // Restored from a logged-set CSV on a device whose Health does not have the watch workout.
        var restored = try HistoryCSV.decode(HistoryCSV.export(data)).content
        let walk = HealthWorkout(start: start.addingTimeInterval(-86_400), end: start.addingTimeInterval(-84_600), sourceName: "Apple Watch", activityName: "Walk", activeKcal: 90)
        _ = restored.reconcileHealth([], now: start.addingTimeInterval(4 * 3600))
        _ = restored.reconcileHealth([walk], now: start.addingTimeInterval(4 * 3600))
        let kept = try XCTUnwrap(restored.sessions.first { $0.id == id }?.health)
        XCTAssertEqual(kept.activeKcal ?? 0, 333, accuracy: 0.001); XCTAssertEqual(kept.averageHeartRate ?? 0, 125, accuracy: 0.001)
        // A matching workout in this device's Health replaces them.
        let watch = HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Apple Watch", activeKcal: 340)
        _ = restored.reconcileHealth([walk, watch], now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(restored.sessions.first { $0.id == id }?.health?.activeKcal ?? 0, 340, accuracy: 0.001)
        XCTAssertEqual(restored.sessions.first { $0.id == id }?.health?.workoutIDs, [watch.id])
        // The same from a JSON backup, which names the workouts that are not in this device's Health.
        var backup = try LocalRepository.decode(LocalRepository.encode(data))
        backup.keepRestoredHealthValues()
        _ = backup.reconcileHealth([walk], now: start.addingTimeInterval(4 * 3600))
        let restoredLink = try XCTUnwrap(backup.sessions.first { $0.id == id }?.health)
        XCTAssertEqual(restoredLink.activeKcal ?? 0, 333, accuracy: 0.001); XCTAssertEqual(restoredLink.averageHeartRate ?? 0, 125, accuracy: 0.001)
        _ = backup.reconcileHealth([walk, watch], now: start.addingTimeInterval(4 * 3600))
        XCTAssertEqual(backup.sessions.first { $0.id == id }?.health?.activeKcal ?? 0, 340, accuracy: 0.001)
        XCTAssertEqual(backup.sessions.first { $0.id == id }?.health?.workoutIDs, [watch.id])
    }

    func testHealthDropsAMatchedWorkoutDeletedInHealthAndSavesTheSession() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let walk = HealthWorkout(start: start.addingTimeInterval(-60), end: end.addingTimeInterval(60), sourceName: "Apple Watch", activityName: "Walk", activeKcal: 250)
        XCTAssertEqual(data.reconcileHealth([walk], now: end.addingTimeInterval(3600)), HealthPlan())
        XCTAssertEqual(data.sessions.last!.health?.activeKcal ?? 0, 250, accuracy: 0.001)
        // He deletes the walk in the Health app. Other watch workouts still show, so Health is still sharing them.
        let run = HealthWorkout(start: start.addingTimeInterval(-86_400), end: start.addingTimeInterval(-84_600), sourceName: "Apple Watch", activityName: "Run", activeKcal: 300)
        XCTAssertEqual(data.reconcileHealth([run], now: end.addingTimeInterval(2 * 3600)), HealthPlan(saves: [HealthSave(sessionID: id, start: start, end: end, activity: .strength)]))
        XCTAssertNil(data.sessions.last!.health)
    }

    func testHealthRemovesItsCopyWhenTheSessionNoLongerCoversIt() throws {
        var (data, id, start) = try healthLibrary()
        let end = start.addingTimeInterval(70 * 60)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: end, sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        // With saving off, a copy that still covers its session stays.
        var off = data
        off.settings.health?.write = false
        XCTAssertEqual(off.reconcileHealth([copy], now: end.addingTimeInterval(3600)), HealthPlan())
        XCTAssertEqual(off.sessions[index].health?.savedWorkoutIDs, [copy.id])
        // Moved three hours earlier with saving off.
        var moved = off
        moved.sessions[index].changeStart(to: start.addingTimeInterval(-3 * 3600))
        XCTAssertEqual(moved.reconcileHealth([copy], now: end.addingTimeInterval(3600)), HealthPlan(deletions: [copy.id]))
        XCTAssertNil(moved.sessions[index].health?.savedWorkoutIDs)
        // Every exercise removed.
        var emptied = data
        emptied.sessions[index].exercises = []
        XCTAssertEqual(emptied.reconcileHealth([copy], now: end.addingTimeInterval(3600)), HealthPlan(deletions: [copy.id]))
        XCTAssertNil(emptied.sessions[index].health?.savedWorkoutIDs)
        // Moved back past the 60 days Setform looks at, while an earlier session that day keeps the copy's time in range.
        var old = data
        _ = try finishSession(&old, day: 1, at: start.addingTimeInterval(-3 * 3600), minutes: 30)
        let oldIndex = try XCTUnwrap(old.sessions.firstIndex { $0.id == id })
        old.sessions[oldIndex].changeStart(to: start.addingTimeInterval(-90 * 86_400))
        XCTAssertEqual(old.reconcileHealth([copy], now: end.addingTimeInterval(3600)).deletions, [copy.id])
        XCTAssertNil(old.sessions[oldIndex].health?.savedWorkoutIDs)
    }

    func testHealthQueuesTheCopiesOfADeletedSessionUntilHealthDeletesThem() throws {
        var (data, id, start) = try healthLibrary()
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let copy = HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        data.deleteSession(id)
        XCTAssertNil(data.sessions.first { $0.id == id })
        XCTAssertEqual(data.healthCopiesToDelete, [copy.id])
        // A deletion that fails is asked for again.
        XCTAssertEqual(data.reconcileHealth([copy], now: start.addingTimeInterval(3 * 3600)).deletions, [copy.id])
        XCTAssertEqual(data.reconcileHealth([copy], now: start.addingTimeInterval(4 * 3600)).deletions, [copy.id])
        data.forgetDeletedHealthCopies([copy.id])
        XCTAssertEqual(data.reconcileHealth([], now: start.addingTimeInterval(5 * 3600)), HealthPlan())
        // A workout whose save finished after its session was deleted is queued too.
        let late = UUID()
        data.recordSavedHealthWorkout(late, for: id)
        XCTAssertEqual(data.healthCopiesToDelete, [late])
        XCTAssertNoThrow(try data.validated())
    }

    func testAmrapStartsEmptyCompletesWithoutRepsAndPassesProgression() throws {
        var goal = SetPlan(reps: 5, repCeiling: nil, amrap: true)
        XCTAssertEqual(goal.repTarget, "5+"); XCTAssertNil(goal.initialReps)
        goal.reps = nil
        XCTAssertEqual(goal.repTarget, "AMRAP")
        var data = TrainingData.starter()
        let id = data.routines[0].slots[0].variantID
        let v = try XCTUnwrap(data.variants.firstIndex { $0.id == id })
        data.variants[v].workingWeight = 100; data.variants[v].progression.mode = .linear; data.variants[v].progression.increment = 2.5
        data.variants[v].sets = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: nil, repCeiling: nil, amrap: true)]
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        XCTAssertNil(item.sets[1].reps)
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        XCTAssertNotNil(data.activeSession!.exercises[0].sets[1].completedAt)
        data.activeSession!.exercises.removeSubrange(1...)
        try data.finish()
        XCTAssertEqual(data.variants[v].workingWeight, 102.5)
    }

    func testTechniqueDefaultsResolvePerExerciseThenAppWide() throws {
        var data = TrainingData.starter()
        let bench = data.exercises[0].id
        XCTAssertEqual(data.techniqueDefaults(for: bench), TechniqueDefaults())
        var app = TechniqueDefaults(); app.miniCount = 3; app.myoRest = 15
        data.settings.techniques = app
        XCTAssertEqual(data.techniqueDefaults(for: bench).plans(.myo).count, 4)
        var own = app; own.dropCount = 3; own.dropPercent = 10
        data.exercises[0].techniques = own
        XCTAssertEqual(data.techniqueDefaults(for: bench).plans(.drop).map(\.percent).map { ($0 * 10).rounded() / 10 }, [90, 81, 72.9])
        XCTAssertEqual(data.techniqueDefaults(for: data.exercises[1].id), app)
        _ = try data.validated()
        data.exercises[0].techniques?.miniCount = 0
        XCTAssertThrowsError(try data.validated())
    }

    func testAnExercisesOtherTechniqueFollowsTheAppsSetup() throws {
        var data = TrainingData.starter()
        let bench = data.exercises[0].id, squat = data.exercises[1].id
        var drop = TechniqueDefaults(); drop.dropCount = 3
        var myo = TechniqueDefaults(); myo.miniCount = 2
        // Bench keeps a Drop setup of its own; its MYO setup is the app's.
        data.keepTechnique(.drop, setup: drop, .exercise, exerciseID: bench)
        // Squat keeps a MYO setup of its own.
        var squatMYO = TechniqueDefaults(); squatMYO.miniCount = 6
        data.keepTechnique(.myo, setup: squatMYO, .exercise, exerciseID: squat)
        // The app's MYO setup changes: Bench follows it and keeps its Drop setup; Squat keeps its own MYO setup.
        data.keepTechnique(.myo, setup: myo, .everywhere)
        XCTAssertEqual(data.techniqueDefaults(for: bench).miniCount, 2)
        XCTAssertEqual(data.techniqueDefaults(for: bench).dropCount, 3)
        XCTAssertEqual(data.techniqueDefaults(for: squat).miniCount, 6)
        // Once the app's Drop setup is Bench's too, Bench keeps it as its own: another device's app setup is its own.
        data.keepTechnique(.drop, setup: drop, .everywhere)
        XCTAssertEqual(data.exercise(bench)?.techniques?.dropCount, 3)
    }

    func testKeepingOneTechniqueSetupLeavesTheOtherAlone() throws {
        var custom = TechniqueDefaults()
        custom.dropCount = 3; custom.dropPercent = 10; custom.drop.reps = 8
        custom.miniCount = 2; custom.myoRest = 30; custom.mini.reps = 3; custom.activation.reps = 12
        let standard = TechniqueDefaults()
        let drop = standard.taking(.drop, from: custom)
        XCTAssertEqual(drop.plans(.drop).count, 3); XCTAssertEqual(drop.dropPercent, 10); XCTAssertEqual(drop.drop.reps, 8)
        XCTAssertEqual(drop.taking(.drop, from: standard), standard)
        let myo = standard.taking(.myo, from: custom)
        XCTAssertEqual(myo.taking(.drop, from: custom), custom)
        XCTAssertEqual(myo.dropCount, 1); XCTAssertEqual(myo.miniCount, 2); XCTAssertEqual(myo.activation.reps, 12)

        var data = TrainingData.starter()
        let bench = data.exercises[0].id
        // App-wide: saving Drop keeps the app's MYO setup.
        data.settings.techniques = myo
        data.keepTechnique(.drop, setup: drop, .everywhere)
        XCTAssertEqual(data.settings.techniques, custom)
        data.keepTechnique(.drop, setup: TechniqueDefaults(), .everywhere)
        XCTAssertEqual(data.settings.techniques, myo)

        // For one exercise: only that technique becomes its own.
        data.settings.techniques = nil
        data.keepTechnique(.drop, setup: custom, .exercise, exerciseID: bench)
        XCTAssertEqual(data.exercises[0].techniques, drop)
        data.keepTechnique(.myo, setup: custom, .exercise, exerciseID: bench)
        XCTAssertEqual(data.exercises[0].techniques, custom)
        // Back to the app's Drop setup keeps the exercise's own MYO setup.
        data.keepTechnique(.drop, setup: standard, .appDefaults, exerciseID: bench)
        XCTAssertEqual(data.exercises[0].techniques, myo)
        // Nothing of its own left: the exercise follows the app again.
        data.keepTechnique(.myo, setup: custom, .appDefaults, exerciseID: bench)
        XCTAssertNil(data.exercises[0].techniques)
        // Kept for every exercise: the app takes this technique, and the exercise drops its own for it only.
        data.exercises[0].techniques = custom
        data.keepTechnique(.myo, setup: myo, .everywhere, exerciseID: bench)
        XCTAssertEqual(data.settings.techniques, myo)
        XCTAssertEqual(data.exercises[0].techniques, custom)
        data.keepTechnique(.drop, setup: custom, .everywhere, exerciseID: bench)
        XCTAssertEqual(data.settings.techniques, custom)
        XCTAssertNil(data.exercises[0].techniques)
        // A setup kept for the exercise is its own even when it matches this device's app setup: another device's
        // app setup may differ, and the exercise keeps what was chosen for it there too.
        data.keepTechnique(.drop, setup: custom, .exercise, exerciseID: bench)
        XCTAssertEqual(data.exercises[0].techniques, custom)
        XCTAssertNil(data.exercises[1].techniques)
    }

    func testRemovedWarmupsComeBackOnUndo() throws {
        var data = TrainingData.starter()
        let a = data.variants[0].id, b = data.variants[1].id
        try data.applyWarmups(WarmupPreset.standard.sets, toVariants: [a, b])
        let before = data.variants
        let removed = data.removeWarmups(fromVariants: [a, b])
        XCTAssertEqual(Set(removed.keys), [a, b])
        XCTAssertFalse(data.variants.contains { [a, b].contains($0.id) && $0.sets.contains { $0.kind == .warmup } })
        data.restoreWarmups(removed)
        XCTAssertEqual(data.variants, before)
        // A plan given new warm-ups since keeps those.
        let again = data.removeWarmups(fromVariants: [a, b])
        try data.applyWarmups([SetPlan(kind: .warmup, load: .percent, percent: 40, reps: 10, repCeiling: nil)], toVariants: [b])
        let kept = try XCTUnwrap(data.variant(b)).sets
        data.restoreWarmups(again)
        XCTAssertEqual(data.variant(a), before.first { $0.id == a })
        XCTAssertEqual(data.variant(b)?.sets, kept)
    }

    func testBodyWeightRangeErrorsUseTheLiftersUnit() throws {
        func message(_ body: () throws -> Void) -> String? { do { try body(); return nil } catch { return error.localizedDescription } }
        var data = TrainingData.starter()
        data.settings.unit = .kg
        XCTAssertEqual(message { try data.saveBodyWeight(BodyWeightEntry(date: Date(), kilograms: 0)) }, "Enter a body weight between 1 and \(1000.formatted()) kg.")
        XCTAssertEqual(message { try data.setBodyWeightGoal(1001) }, "Enter a goal between 1 and \(1000.formatted()) kg.")
        data.settings.unit = .lb
        XCTAssertEqual(message { try data.logBodyWeight(2) }, "Enter a body weight between 3 and \(2204.formatted()) lb.")
        XCTAssertEqual(message { try data.setBodyWeightGoal(WeightUnit.lb.kilograms(2205)) }, "Enter a goal between 3 and \(2204.formatted()) lb.")
        // Each bound named is accepted.
        try data.logBodyWeight(3)
        try data.logBodyWeight(2204)
    }

    func testWorkoutErrorsSayCancel() throws {
        func message(_ body: () throws -> Void) -> String? { do { try body(); return nil } catch { return error.localizedDescription } }
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let programID = data.programs.last!.id
        try data.start(routineID: try XCTUnwrap(data.program(programID)?.nextDayID))
        XCTAssertEqual(message { try data.start(routineID: data.routines[0].id) }, "Finish or cancel the current workout first.")
        XCTAssertEqual(message { try data.finish() }, "Log a set before finishing, or cancel this workout.")
        XCTAssertEqual(message { try data.skipNextDay(in: programID) }, "Finish or cancel this workout before skipping it.")
    }

    func testConvertingASetToMyoOrDropChangesWhatItPrescribes() throws {
        var data = TrainingData.starter()
        var defaults = TechniqueDefaults(); defaults.miniCount = 2; defaults.myoRest = 15
        data.settings.techniques = defaults
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let last = item.sets.count - 1
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last].id, to: .myo)
        var sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.suffix(3).map(\.plan.kind), [.myoActivation, .myoMini, .myoMini])
        XCTAssertEqual(sets[last].plan.repTarget, "15+"); XCTAssertNil(sets[last].reps); XCTAssertEqual(sets[last].plan.restSeconds, 15)
        XCTAssertEqual(sets.last?.weight, sets[last].weight)
        // Converting again does not add a second run of mini-sets.
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last].id, to: .myo)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, sets.count)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last - 1].id, to: .drop)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[last - 1].plan.kind, .drop); XCTAssertEqual(sets[last - 1].plan.percent, 80)
        XCTAssertEqual(sets[last - 2].plan.restSeconds, 0)
        XCTAssertLessThan(try XCTUnwrap(sets[last - 1].weight), try XCTUnwrap(sets[last - 2].weight))
        var variant = data.variants[0]
        variant.convertSet(variant.sets.last!.id, to: .myo, defaults: defaults)
        XCTAssertEqual(variant.sets.suffix(3).map(\.kind), [.myoActivation, .myoMini, .myoMini])
    }

    func testMissedMyoMiniSetEndsTheCluster() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try data.applyTechnique(to: item.id, plans: SetTechniques.myo(miniReps: 5, miniSets: 4, rest: 20), isDrop: false, replaceRemaining: false, saveFuture: false)
        var sets = data.activeSession!.exercises[0].sets
        let firstMini = try XCTUnwrap(sets.firstIndex { $0.plan.kind == .myoMini })
        try data.toggleSet(exerciseID: item.id, setID: sets[firstMini].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.filter { $0.plan.kind == .myoMini }.count, 4)
        data.activeSession!.exercises[0].sets[firstMini + 1].reps = 3
        try data.toggleSet(exerciseID: item.id, setID: sets[firstMini + 1].id)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.filter { $0.plan.kind == .myoMini }.count, 2)
        XCTAssertNil(sets.last?.plan.restSeconds)
        XCTAssertEqual(data.restDeadline.map { Int($0.timeIntervalSinceNow.rounded()) }, item.restSeconds)
    }

    func testBodyWeightLogDrivesBodyweightVolumeAndAssistedLoads() throws {
        var data = TrainingData.starter()
        let pullup = try XCTUnwrap(data.exercises.first { $0.name == "Pull-up" })
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try data.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(-86400), kilograms: 80))
        XCTAssertThrowsError(try data.saveBodyWeight(BodyWeightEntry(date: start, kilograms: 0)))
        data.activeSession = Session(name: "Pull", startedAt: start)
        try data.addExerciseToSession(pullup.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(10, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [10, 10, 10])
        try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [10, 10, -20])
        for set in item.sets { data.activeSession!.exercises[0].sets[data.activeSession!.exercises[0].sets.firstIndex { $0.id == set.id }!].reps = 5; try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish(now: start.addingTimeInterval(1800))
        XCTAssertEqual(data.sessions.last?.bodyWeight, 80)
        XCTAssertEqual(data.sessions.last?.volume(), (90 + 90 + 60) * 5)
        try data.saveBodyWeight(BodyWeightEntry(date: start, kilograms: 82))
        XCTAssertEqual(data.sessions.last?.volume(), (92 + 92 + 62) * 5)
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.bodyWeights.count, 2)
        var sync = DeviceSyncState(); try sync.capture(data)
        var other = DeviceSyncState(); let merged = try other.merge([sync], into: TrainingData())
        XCTAssertEqual(merged.bodyWeights.map(\.kilograms), [80, 82])
        // A barbell exercise never takes a negative load.
        try data.start(routineID: data.routines[0].id)
        let bench = data.activeSession!.exercises[0]
        XCTAssertThrowsError(try data.setLoggedWeight(-5, exerciseID: bench.id, setID: bench.sets[0].id))
    }

    func testSignedAndDurationKeypadEntries() {
        var signed = NumericEntry(value: 25, maximum: 1000, integer: false, signed: true)
        signed.toggleSign(); XCTAssertEqual(signed.value, -25)
        // The sign does not stop the next digit from replacing the shown value.
        signed.insert("4"); signed.insert("0"); XCTAssertEqual(signed.value, -40); XCTAssertTrue(signed.isValid)
        signed.toggleSign(); XCTAssertEqual(signed.value, 40)
        var unsigned = NumericEntry(value: 5, maximum: 10, integer: false)
        unsigned.toggleSign(); XCTAssertEqual(unsigned.value, 5)
        var rest = DurationEntry(seconds: 90)
        XCTAssertEqual(rest.text, "1:30"); XCTAssertEqual(rest.seconds, 90)
        rest.insert("2"); XCTAssertEqual(rest.seconds, 2)
        rest.insert("1"); rest.insert("5"); XCTAssertEqual(rest.text, "2:15"); XCTAssertEqual(rest.seconds, 135)
        rest.adjust(by: 15); XCTAssertEqual(rest.text, "2:30")
        rest.backspace(); XCTAssertEqual(rest.text, "0:23")
        rest.set(0); XCTAssertEqual(rest.seconds, 0); XCTAssertEqual(rest.text, "0:00")
        rest.clear(); XCTAssertNil(rest.seconds)
        var long = DurationEntry(seconds: 3725)
        XCTAssertEqual(long.text, "1:02:05")
        long.insert("90"); XCTAssertEqual(long.seconds, 90)
    }

    func testEquipmentFamiliesGroupByMovementAndCreateMissingVersions() throws {
        var data = TrainingData.starter()
        let bench = try XCTUnwrap(data.exercises.first { $0.name == "Bench press" })
        XCTAssertEqual(data.equipmentFamily(of: bench.id).map(\.name), ["Bench press"])
        let dumbbell = try data.equipmentVersion(of: bench.id, equipment: "Dumbbell")
        XCTAssertEqual(dumbbell.name, "Dumbbell bench press"); XCTAssertEqual(dumbbell.muscle, "Chest")
        XCTAssertEqual(try data.equipmentVersion(of: bench.id, equipment: "dumbbell").id, dumbbell.id)
        data.exercises.append(Exercise(name: "Bench Press (Smith Machine)", muscle: "Chest"))
        XCTAssertEqual(data.equipmentFamily(of: dumbbell.id).map { EquipmentFamily.equipment($0) }, ["Barbell", "Dumbbell", "Smith Machine"])
        let incline = try XCTUnwrap(data.exercises.first { $0.name == "Incline dumbbell press" })
        XCTAssertEqual(EquipmentFamily.name(for: incline, equipment: "Barbell"), "Incline barbell press")
        XCTAssertEqual(EquipmentFamily.name(for: Exercise(name: "DB Row"), equipment: "Cable"), "Cable Row")
        let dip = try XCTUnwrap(data.exercises.first { $0.name == "Dip" })
        XCTAssertEqual(try data.equipmentVersion(of: dip.id, equipment: "Machine").mode, .strength)
        // Swapping a day's slot keeps one track per original, so swapping back resumes it.
        let slot = data.routines[0].slots[0]
        try data.swapSlotExercise(routineID: data.routines[0].id, slotID: slot.id, to: dumbbell.id)
        let swapped = try XCTUnwrap(data.variant(data.routines[0].slots[0].variantID))
        XCTAssertEqual(swapped.exerciseID, dumbbell.id); XCTAssertEqual(swapped.substitutionSourceID, slot.variantID)
        XCTAssertTrue(swapped.sets.allSatisfy { $0.weightOverride == nil })
        try data.swapSlotExercise(routineID: data.routines[0].id, slotID: slot.id, to: bench.id)
        XCTAssertEqual(data.routines[0].slots[0].variantID, slot.variantID)
        _ = try data.validated()
    }

    func testCatalogIdsAreStableAndStartWithTheStarterLibrary() {
        let catalog = ExerciseCatalog.exercises, starter = TrainingData.starter().exercises
        XCTAssertTrue((150...200).contains(catalog.count))
        XCTAssertEqual(catalog.map(\.id), catalog.map { ExternalHistoryCSV.stableID("starter|exercise|\($0.name)") })
        // The starter exercises lead, exactly as a fresh install holds them, so one added back matches other devices' copies.
        XCTAssertEqual(Array(catalog.prefix(starter.count)), starter)
        XCTAssertEqual(catalog.map(\.id), ExerciseCatalog.exercises.map(\.id))
    }

    func testCatalogHasNoDuplicatesAndOneVersionOfAMovementPerEquipment() {
        let catalog = ExerciseCatalog.exercises
        let names = catalog.map { ExternalHistoryCSV.normalized($0.name) }
        XCTAssertEqual(names.count - Set(names).count, 0)
        let versions = catalog.filter { $0.mode != .cardio }.map { "\(EquipmentFamily.movement($0))|\(ExerciseCategory.key(EquipmentFamily.equipment($0)))" }
        XCTAssertEqual(Dictionary(grouping: versions, by: { $0 }).filter { $0.value.count > 1 }.keys.sorted(), [])
        // No catalog exercise stands for another, or the picker would hide one of them.
        let keys = catalog.map(ExerciseCatalog.Key.init)
        let hidden = keys.indices.flatMap { i in keys.indices.filter { $0 != i && keys[i].covers(keys[$0]) }.map { "\(catalog[i].name) hides \(catalog[$0].name)" } }
        XCTAssertEqual(hidden, [])
        XCTAssertEqual(TrainingData().catalogExercisesNotInLibrary().count, catalog.count)
    }

    func testEveryCatalogExerciseHasAKnownSpecificMuscle() {
        // Back and Shoulders are areas the catalog names by their parts, as it does Legs and Arms.
        let muscles = Set(ExerciseCategory.muscle.defaults).subtracting(["Legs", "Arms", "Back", "Shoulders", "Other"])
        let equipment = Set(ExerciseCategory.equipment.defaults)
        let catalog = ExerciseCatalog.exercises
        XCTAssertEqual(catalog.filter { !muscles.contains($0.muscle) }.map(\.name), [])
        XCTAssertEqual(catalog.filter { exercise in (exercise.secondaryMuscles ?? []).contains { !muscles.contains($0) || $0 == exercise.muscle || $0 == "Cardio" } }.map(\.name), [])
        XCTAssertEqual(catalog.filter { $0.secondaryMuscles?.isEmpty == true }.map(\.name), [])
        XCTAssertEqual(catalog.filter { $0.equipment.isEmpty ? $0.mode != .cardio : !equipment.contains($0.equipment) }.map(\.name), [])
        XCTAssertEqual(catalog.filter { ($0.mode == .cardio) != ($0.muscle == "Cardio") }.map(\.name), [])
        XCTAssertEqual(catalog.filter { $0.mode != .cardio && EquipmentFamily.equipment($0).isEmpty }.map(\.name), [])
    }

    func testTheBackAndShoulderSplitKeepsEachLiftsWorkInItsAreas() throws {
        let earlier = ExerciseCatalog.beforeSplit.sorted { $0.key < $1.key }
        XCTAssertEqual(earlier.count, 74)
        XCTAssertEqual(earlier.filter { ExerciseCatalog.exercise(named: $0.key)?.name != $0.key }.map(\.key), [])
        let pairs = earlier.compactMap { name, old in ExerciseCatalog.exercise(named: name).map { (name, old, $0) } }
        // Each named Back or Shoulders and has changed; the catalog test above has no lift naming either now.
        XCTAssertEqual(pairs.filter { _, old, _ in !([old.muscle] + old.secondary).contains { $0 == "Back" || $0 == "Shoulders" } }.map(\.0), [])
        XCTAssertEqual(pairs.filter { _, old, now in now.muscle == old.muscle && (now.secondaryMuscles ?? []) == old.secondary }.map(\.0), [])
        // The work stays in the areas it was in: the primary muscle's, and its secondary muscles' or the primary's.
        // Rear delts, since counted with the back, are the one move: a face pull or reverse fly's Shoulders is Back now.
        XCTAssertEqual(pairs.filter { _, old, now in
            MuscleGroups.area(of: now.muscle) != MuscleGroups.area(of: old.muscle) && !(now.muscle == "Rear Delts" && old.muscle == "Shoulders")
        }.map(\.0), [])
        XCTAssertEqual(pairs.filter { _, old, now in
            let before = Set(old.secondary.map(MuscleGroups.area(of:)) + [MuscleGroups.area(of: old.muscle)])
            return !Set((now.secondaryMuscles ?? []).map(MuscleGroups.area(of:))).isSubset(of: before)
        }.map(\.0), [])
        // Rows train the upper back with the lats, pulldowns the reverse; raises and flys one head of the delts.
        let rows = ExerciseCatalog.exercise(named: "Seated cable row"), raise = ExerciseCatalog.exercise(named: "dumbbell LATERAL raise")
        XCTAssertEqual(rows?.muscle, "Upper Back"); XCTAssertEqual(rows?.secondaryMuscles, ["Lats", "Biceps"])
        XCTAssertEqual(raise?.muscle, "Side Delts"); XCTAssertNil(raise?.secondaryMuscles)
        XCTAssertEqual(ExerciseCatalog.exercise(named: "Face pull")?.muscle, "Rear Delts")
        XCTAssertEqual(ExerciseCatalog.exercise(named: "Barbell shrug")?.muscle, "Traps")
        XCTAssertEqual(ExerciseCatalog.exercise(named: "Back extension")?.muscle, "Lower Back")
        XCTAssertEqual(ExerciseCatalog.exercise(named: "Overhead press")?.secondaryMuscles, ["Triceps"])
    }

    func testCatalogExercisesJoinALibraryOnceAndTwoInstallsShareThem() throws {
        let starter = TrainingData.starter()
        XCTAssertEqual(starter.catalogExercisesNotInLibrary().count, ExerciseCatalog.exercises.count - starter.exercises.count)
        let shrug = ExerciseCatalog.id(named: "Dumbbell shrug"), hack = ExerciseCatalog.id(named: "Hack squat"), crunch = ExerciseCatalog.id(named: "Cable crunch")
        var phone = starter, tablet = starter
        phone.addCatalogExercises([shrug, hack])
        XCTAssertEqual(phone.exercises.count, starter.exercises.count + 2)
        XCTAssertFalse(phone.catalogExercisesNotInLibrary().contains { $0.id == shrug })
        let once = phone
        phone.addCatalogExercises([shrug, hack, UUID()])
        XCTAssertEqual(phone, once)
        // The whole catalog, added twice, is one copy of each.
        var full = starter
        full.addCatalogExercises(ExerciseCatalog.exercises.map(\.id))
        let all = full
        full.addCatalogExercises(ExerciseCatalog.exercises.map(\.id))
        XCTAssertEqual(full, all)
        XCTAssertEqual(full.exercises.count, ExerciseCatalog.exercises.count)
        XCTAssertTrue(full.catalogExercisesNotInLibrary().isEmpty)
        _ = try full.validated()
        // Both devices add Hack squat on their own; syncing leaves one of it.
        tablet.addCatalogExercises([hack, crunch])
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(phone); try right.capture(tablet)
        let onTablet = try right.merge([left], into: tablet), onPhone = try left.merge([right], into: phone)
        XCTAssertEqual(onTablet.exercises.count, starter.exercises.count + 3)
        XCTAssertEqual(onTablet.exercises.filter { $0.id == hack }.count, 1)
        XCTAssertEqual(Set(onPhone.exercises.map(\.id)), Set(onTablet.exercises.map(\.id)))
        XCTAssertEqual(onPhone.exercise(hack), ExerciseCatalog.exercise(hack))
        XCTAssertEqual(left.records, right.records)
    }

    func testACatalogExerciseDeletedAndPickedAgainReturnsOnOtherDevices() throws {
        var phone = TrainingData.starter(), tablet = phone
        var left = DeviceSyncState(), right = DeviceSyncState()
        let hack = ExerciseCatalog.id(named: "Hack squat")
        phone.addCatalogExercises([hack]); try left.capture(phone)
        tablet = try right.merge([left], into: tablet)
        XCTAssertNotNil(tablet.exercise(hack))
        // Deleted on the phone: the tablet drops it too, and it is offered again on both.
        phone.exercises.removeAll { $0.id == hack }; try left.capture(phone)
        tablet = try right.merge([left], into: tablet)
        XCTAssertNil(tablet.exercise(hack))
        XCTAssertTrue(tablet.catalogExercisesNotInLibrary().contains { $0.id == hack })
        // Picked again on the tablet, under the same id: the newer record wins over the deletion everywhere.
        tablet.addCatalogExercises([hack]); try right.capture(tablet)
        phone = try left.merge([right], into: phone)
        XCTAssertEqual(phone.exercise(hack), ExerciseCatalog.exercise(hack))
        tablet = try right.merge([left], into: tablet)
        XCTAssertNotNil(tablet.exercise(hack))
    }

    func testCatalogLeavesAnEditedStarterExerciseAlone() throws {
        var data = TrainingData.starter()
        let bench = try XCTUnwrap(data.exercises.firstIndex { $0.name == "Bench press" })
        data.exercises[bench].name = "Paused bench"; data.exercises[bench].muscle = "Triceps"; data.exercises[bench].secondaryMuscles = ["Chest"]
        let edited = data.exercises[bench], sprint = ExerciseCatalog.id(named: "Sprint")
        data.exercises.removeAll { $0.id == sprint }
        let offered = data.catalogExercisesNotInLibrary()
        XCTAssertFalse(offered.contains { $0.id == edited.id })
        // A starter exercise the lifter deleted is offered again, under its old id.
        XCTAssertTrue(offered.contains { $0.id == sprint })
        data.addCatalogExercises(ExerciseCatalog.exercises.map(\.id))
        XCTAssertEqual(data.exercises[bench], edited)
        XCTAssertEqual(data.exercises.filter { $0.id == edited.id }.count, 1)
        XCTAssertEqual(data.exercise(sprint), ExerciseCatalog.exercise(sprint))
        // A lifter's own exercise of a catalog name stands for it.
        var own = TrainingData.starter()
        own.exercises.append(Exercise(name: "Bench Press (Dumbbell)", muscle: "Chest"))
        own.exercises.append(Exercise(name: "hack squat", muscle: "Legs", mode: .strength))
        XCTAssertFalse(own.catalogExercisesNotInLibrary().contains { $0.name == "Dumbbell bench press" || $0.name == "Hack squat" })
        XCTAssertTrue(own.catalogExercisesNotInLibrary().contains { $0.name == "Smith machine bench press" })
    }

    func testImportsMatchCatalogExercisesOnceWithTheirIds() throws {
        func bundle(_ rows: [[String]]) throws -> HistoryBundle {
            let bytes = CSVCodec.render([["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]] + rows)
            return try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]))
        }
        let rows = [["2026-10-18", "Upper", "Bench Press (Dumbbell)", "30", "8"], ["2026-10-18", "Upper", "Lateral Raise (Dumbbell)", "10", "12"],
                    ["2026-10-18", "Upper", "Hack Squat", "100", "8"], ["2026-10-18", "Upper", "Shrug (Barbell)", "100", "10"],
                    ["2026-10-18", "Upper", "Incline Bench Press (Dumbbell)", "25", "10"], ["2026-10-18", "Upper", "Pull Up", "", "8"],
                    ["2026-10-18", "Upper", "Mystery Press", "20", "10"]]
        let first = try bundle(rows)
        XCTAssertEqual(first.content.sessions[0].exercises[5].mode, .bodyweight)
        var data = TrainingData.starter()
        let before = data.exercises.count
        try data.importHistory(first)
        func id(_ name: String) -> UUID { ExerciseCatalog.id(named: name) }
        XCTAssertEqual(data.sessions[0].exercises.prefix(6).map(\.exerciseID),
                       [id("Dumbbell bench press"), id("Dumbbell lateral raise"), id("Hack squat"), id("Barbell shrug"), id("Incline dumbbell press"), id("Pull-up")])
        XCTAssertEqual(data.exercises.count, before + 4)
        XCTAssertEqual(data.exercise(id("Barbell shrug")), ExerciseCatalog.exercise(id("Barbell shrug")))
        XCTAssertEqual(data.muscleSummary().first { $0.name == "Traps" }?.directSets, 1)
        // A later export adds its new workout and no exercise twice.
        try data.importHistory(try bundle(rows + [["2026-10-25", "Upper", "Shrug (Barbell)", "110", "10"], ["2026-10-25", "Upper", "Hack Squat", "110", "8"]]))
        XCTAssertEqual(data.sessions.count, 2)
        XCTAssertEqual(data.exercises.count, before + 4)
        // A day CSV names catalog exercises the same way.
        let csv = CSVCodec.render([["program", "day", "exercise", "equipment"], ["Block", "Day A", "Seated leg curl", ""], ["Block", "Day A", "Hack squat", "Machine"]])
        try data.importRoutines(RoutineCSV.decode(csv))
        XCTAssertEqual(data.exercises.count, before + 5)
        XCTAssertNotNil(data.exercise(id("Seated leg curl")))
    }

    func testEquipmentVersionsComeFromTheCatalogAndJoinOneMenu() throws {
        var data = TrainingData.starter(), other = TrainingData.starter()
        let press = try XCTUnwrap(data.exercises.first { $0.name == "Overhead press" })
        XCTAssertEqual(data.equipmentFamily(of: press.id).map(\.name), ["Overhead press"])
        let machine = try data.equipmentVersion(of: press.id, equipment: "Machine")
        XCTAssertEqual(machine.id, ExerciseCatalog.id(named: "Machine shoulder press"))
        XCTAssertEqual(try other.equipmentVersion(of: press.id, equipment: "Machine").id, machine.id)
        let incline = try XCTUnwrap(data.exercises.first { $0.name == "Incline dumbbell press" })
        XCTAssertEqual(try data.equipmentVersion(of: incline.id, equipment: "Barbell").name, "Incline bench press")
        let row = try XCTUnwrap(data.exercises.first { $0.name == "Barbell row" })
        data.addCatalogExercises(["Dumbbell row", "Machine row", "T-bar row"].map(ExerciseCatalog.id(named:)))
        XCTAssertEqual(data.equipmentFamily(of: row.id).map(\.name), ["Barbell row", "Seated cable row", "Dumbbell row", "Machine row"])
        // Equipment the catalog has no version on is still made new.
        let kettlebell = try data.equipmentVersion(of: row.id, equipment: "Kettlebell")
        XCTAssertEqual(kettlebell.name, "Kettlebell row"); XCTAssertNil(ExerciseCatalog.exercise(kettlebell.id))
        _ = try data.validated()
    }

    func testNoEquipmentMenuListsTheSameEquipmentTwice() throws {
        // Families with an equipment twice, as "movement: name [equipment], …".
        func repeated(_ data: TrainingData) -> [String] {
            var seen = Set<String>(), found: [String] = []
            for exercise in data.exercises where exercise.mode != .cardio && seen.insert(EquipmentFamily.movement(exercise)).inserted {
                let family = data.equipmentFamily(of: exercise.id)
                let keys = family.map { ExerciseCategory.key(EquipmentFamily.equipment($0)) }
                guard Set(keys).count < keys.count else { continue }
                found.append("\(EquipmentFamily.movement(exercise)): " + family.map { "\($0.name) [\(EquipmentFamily.equipment($0))]" }.joined(separator: ", "))
            }
            return found
        }
        // Every built-in exercise in one library.
        var catalog = TrainingData()
        catalog.exercises = ExerciseCatalog.exercises
        XCTAssertEqual(repeated(catalog), [])
        // A library from before the catalog: the starter exercises and every version New Version made of them then,
        // named from the source and grouped only by the name with its equipment word taken out. Overhead press on
        // Dumbbell made Dumbbell overhead press, which must not join Seated dumbbell press on Dumbbell.
        var early = TrainingData.starter()
        func earlyMovement(_ exercise: Exercise) -> String {
            var name = exercise.name
            while let word = EquipmentFamily.equipmentWord(in: name) { name.removeSubrange(word.range) }
            return name.lowercased().filter { $0.isLetter || $0.isNumber }
        }
        for source in early.exercises where source.mode != .cardio {
            for equipment in EquipmentFamily.choices {
                let family = early.exercises.filter { $0.mode != .cardio && earlyMovement($0) == earlyMovement(source) }
                guard !family.contains(where: { ExerciseCategory.key(EquipmentFamily.equipment($0)) == ExerciseCategory.key(equipment) }) else { continue }
                early.exercises.append(Exercise(name: EquipmentFamily.name(for: source, equipment: equipment), muscle: source.muscle, equipment: equipment,
                                                mode: equipment == "Bodyweight" ? .bodyweight : source.mode == .bodyweight ? .strength : source.mode))
            }
        }
        let press = try XCTUnwrap(early.exercises.first { $0.name == "Overhead press" })
        XCTAssertEqual(early.equipmentFamily(of: press.id).filter { EquipmentFamily.equipment($0) == "Dumbbell" }.map(\.name), ["Dumbbell overhead press"])
        // What is left is the row, where a seated row is the cable row: an early Seated cable row made Seated
        // dumbbell row beside Barbell row's Dumbbell row. The menu tells such versions apart by name.
        XCTAssertEqual(repeated(early).map { String($0.prefix { $0 != ":" }) }, ["row"])
        let repeatedTitles = early.exercises.filter { $0.mode != .cardio }.filter { exercise in
            let titles = EquipmentFamily.titles(early.equipmentFamily(of: exercise.id))
            return Set(titles).count < titles.count
        }.map(\.name)
        XCTAssertEqual(repeatedTitles, [])
        // A standing dumbbell press imported from another app is not the seated one.
        XCTAssertNil(ExerciseMatching.match(Exercise(name: "Overhead Press (Dumbbell)"), among: TrainingData.starter().exercises))
    }

    func testEquipmentMenuTellsVersionsOnOneEquipmentApartByName() throws {
        var data = TrainingData.starter()
        let row = try XCTUnwrap(data.exercises.first { $0.name == "Barbell row" })
        data.exercises.append(Exercise(name: "Cable row", muscle: "Upper Back", equipment: "Cable"))
        let family = data.equipmentFamily(of: row.id)
        XCTAssertEqual(family.map(\.name), ["Barbell row", "Seated cable row", "Cable row"])
        XCTAssertEqual(EquipmentFamily.titles(family), ["Barbell", "Seated cable row", "Cable row"])
        // Two of one name on one equipment, as two devices that each made the version can hold, are numbered.
        data.exercises.append(Exercise(name: "Cable row", muscle: "Upper Back", equipment: "Cable"))
        XCTAssertEqual(EquipmentFamily.titles(data.equipmentFamily(of: row.id)), ["Barbell", "Seated cable row", "Cable row 1", "Cable row 2"])
        XCTAssertEqual(EquipmentFamily.titles([Exercise(name: "Sled push")]), ["Equipment"])
    }

    func testCatalogExercisesCountTowardTheirMuscles() throws {
        var data = TrainingData.starter()
        let shrug = ExerciseCatalog.id(named: "Dumbbell shrug"), abduction = ExerciseCatalog.id(named: "Hip abduction")
        data.addCatalogExercises([shrug, abduction])
        let day = data.routines[0].id
        data.routines[0].slots = []
        try data.addExercises([shrug, abduction], to: day)
        try data.start(routineID: day)
        for item in data.activeSession!.exercises { for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) } }
        try data.finish()
        let summary = data.muscleSummary()
        XCTAssertEqual(summary.first { $0.name == "Traps" }?.directSets, 3)
        XCTAssertEqual(summary.first { $0.name == "Abductors" }?.directSets, 3)
        XCTAssertEqual(summary.first { $0.name == "Glutes" }?.secondarySets, 3)
    }

    func testCompletingASetRearmsAutoCollapseAfterAnOptOut() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        data.setExerciseExpanded(item.id, expanded: true)
        XCTAssertEqual(data.activeSession!.exercises[0].keepExpanded, true)
        XCTAssertNil(data.collapseCompletedExercise(item.id))
        try data.addSessionSet(to: item.id)
        try data.toggleSet(exerciseID: item.id, setID: data.activeSession!.exercises[0].sets.last!.id)
        XCTAssertNil(data.activeSession!.exercises[0].keepExpanded)
        XCTAssertNotNil(data.collapseCompletedExercise(item.id))
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, true)
    }

    func testReviewRegressions() throws {
        // Assisted loads survive a logged-set CSV round trip.
        var data = TrainingData.starter()
        let dip = try XCTUnwrap(data.exercises.first { $0.name == "Dip" })
        data.activeSession = Session(name: "Dips", startedAt: Date(timeIntervalSince1970: 1_792_000_000))
        try data.addExerciseToSession(dip.id)
        var item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish(now: Date(timeIntervalSince1970: 1_792_001_000))
        let imported = try HistoryCSV.decode(HistoryCSV.export(data)).content
        XCTAssertEqual(imported.sessions.first?.exercises.first?.sets.first?.weight, -20)

        // A missed mini-set ends the cluster; unchecking it restores the cluster.
        data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        item = data.activeSession!.exercises[0]
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
        var sets = data.activeSession!.exercises[0].sets
        let mini = try XCTUnwrap(sets.firstIndex { $0.plan.kind == .myoMini })
        data.activeSession!.exercises[0].sets[mini].reps = 2
        try data.toggleSet(exerciseID: item.id, setID: sets[mini].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.filter { $0.plan.kind == .myoMini }.count, 1)
        try data.toggleSet(exerciseID: item.id, setID: sets[mini].id)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.filter { $0.plan.kind == .myoMini }.count, 4)
        XCTAssertEqual(sets[mini].plan.restSeconds, 20); XCTAssertNil(sets.last?.plan.restSeconds)
        // MYO on the set after a MYO set continues the cluster.
        try data.addSessionSet(to: item.id)
        let next = data.activeSession!.exercises[0].sets.last!
        XCTAssertEqual(next.plan.kind, .myoMini)

        // Converting a set with an entered weight to a drop keeps that weight; rest is cleared only before a pending work set.
        data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        item = data.activeSession!.exercises[0]
        let last = item.sets.count - 1
        try data.setLoggedWeight(30, exerciseID: item.id, setID: item.sets[last].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[last - 1].id)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last].id, to: .drop)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[last].weight, 30); XCTAssertEqual(sets[last].plan.kind, .drop)
        XCTAssertNil(sets[last - 1].plan.restSeconds)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last].id, to: .myo)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.filter { $0.plan.kind == .myoMini }.count, 4)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[last].id, to: .drop)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.filter { $0.plan.kind == .myoMini }.count, 0)

        // A new AMRAP set starts empty even after a logged one.
        data.activeSession!.exercises[0].sets[last].plan.kind = .working
        data.activeSession!.exercises[0].sets[last].plan.amrap = true
        data.activeSession!.exercises[0].sets[last].plan.reps = 5
        data.activeSession!.exercises[0].sets[last].reps = 11
        try data.addSessionSet(to: item.id)
        XCTAssertNil(data.activeSession!.exercises[0].sets.last?.reps)

        // Records of a kind this version does not know are kept but do not block the merge.
        var sync = DeviceSyncState(); try sync.capture(TrainingData.starter())
        sync.records["future/\(UUID().uuidString)"] = SyncRecord(revision: SyncRevision(counter: sync.clock, device: sync.deviceID), payload: Data("{}".utf8))
        var local = DeviceSyncState()
        XCTAssertNoThrow(try local.merge([sync], into: TrainingData()))
    }

    func testAmrapShortOfItsGoalCountsAsAMiss() throws {
        var data = TrainingData.starter()
        let id = data.routines[0].slots[0].variantID
        let v = try XCTUnwrap(data.variants.firstIndex { $0.id == id })
        data.variants[v].workingWeight = 100; data.variants[v].progression.mode = .linear
        data.variants[v].sets = [SetPlan(reps: 5, repCeiling: nil, amrap: true)]
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].reps = 3
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        data.activeSession!.exercises.removeSubrange(1...)
        try data.finish()
        XCTAssertEqual(data.variants[v].workingWeight, 100); XCTAssertEqual(data.variants[v].progression.failures, 1)
    }

    func testRestDependsOnWarmupsAndMissedTargets() throws {
        var data = TrainingData.starter()
        let now = Date(timeIntervalSince1970: 1000)
        data.settings.warmupRest = 45
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises[0]
        let working = try XCTUnwrap(item.sets.firstIndex { $0.plan.kind == .working })
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(45))
        // A missed target uses the longer rest only once one is set.
        data.activeSession!.exercises[0].sets[working].reps = 3
        try data.toggleSet(exerciseID: item.id, setID: item.sets[working].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(Double(item.restSeconds)))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[working].id, now: now)
        data.settings.failRest = 300
        try data.toggleSet(exerciseID: item.id, setID: item.sets[working].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(300))
        // An exercise override wins over the app setting.
        data.activeSession!.exercises[0].failRestSeconds = 240
        try data.toggleSet(exerciseID: item.id, setID: item.sets[working].id, now: now)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[working].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(240))
        XCTAssertTrue(data.activeSession!.exercises[0].sets[working].missedTarget)
        _ = try data.validated()
    }

    func testFirstLoggedSetMovesAnExerciseUpToItsPlace() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let names = data.activeSession!.exercises.map(\.name)
        let last = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: last.id, setID: last.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises.map(\.name), [names[2], names[0], names[1]])
        // Logging a second exercise puts it right after the first one worked on.
        let row = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: row.id, setID: row.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises.map(\.name), [names[2], names[1], names[0]])
        // Later sets do not move anything.
        try data.toggleSet(exerciseID: last.id, setID: last.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises.map(\.name), [names[2], names[1], names[0]])
        data.settings.autoOrder = false
        let bench = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises.last?.name, names[0])
    }

    func testRepTargetsFollowDownLikeWeights() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[1]
        XCTAssertEqual(item.sets.map(\.plan.repTarget), ["8-10", "8-10", "8-10"])
        var plan = item.sets[1].plan; plan.reps = 6; plan.repCeiling = 8
        data.activeSession!.exercises[1].sets[2].plan.reps = 12; data.activeSession!.exercises[1].sets[2].plan.repCeiling = 15
        try data.setRepTarget(plan, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.map(\.plan.repTarget), ["6-8", "6-8", "12-15"])
        var variant = data.variants.first { $0.id == item.variantID }!
        var exact = variant.sets[0]; exact.reps = 5; exact.repCeiling = nil
        variant.setRepTarget(exact)
        XCTAssertEqual(variant.sets.map(\.repTarget), ["5", "5", "5"])
        // Failure aims past the previous target.
        var failure = SetPlan(reps: 8, repCeiling: 10); failure.markToFailure()
        XCTAssertEqual(failure.kind, .failure); XCTAssertEqual(failure.repTarget, "8+"); XCTAssertNil(failure.initialReps)
        failure.amrap = false
        XCTAssertEqual(failure.repTarget, "8-10")
    }

    func testAFailureSetsGoalKeepsTheRangeItAimsPast() {
        var failure = SetPlan(reps: 8, repCeiling: 12); failure.changeType(to: .failure)
        // The rep keypad closed without a change leaves the set as it was.
        var untouched = failure; untouched.setAMRAPGoal(8)
        XCTAssertEqual(untouched, failure)
        untouched.changeType(to: .working)
        XCTAssertEqual(untouched.repTarget, "8-12")
        // A goal within the range is its new minimum; a goal past it leaves no range.
        var raised = failure; raised.setAMRAPGoal(10); raised.changeType(to: .working)
        XCTAssertEqual(raised.repTarget, "10-12")
        var past = failure; past.setAMRAPGoal(15)
        XCTAssertTrue(past.isValid)
        past.changeType(to: .working)
        XCTAssertEqual(past.repTarget, "15")
        var open = failure; open.setAMRAPGoal(nil)
        XCTAssertEqual(open.repTarget, "AMRAP"); XCTAssertNil(open.repCeiling)
        // A range set turned to AMRAP leaves its range behind, as before.
        var range = SetPlan(reps: 8, repCeiling: 12); range.setAMRAPGoal(8)
        XCTAssertEqual(range.repTarget, "8+"); XCTAssertNil(range.repCeiling)
    }

    func testARepTargetChangeLeavesOtherSetTypesAndSkippedSets() throws {
        let tempo = CustomSetType(name: "Tempo", badge: "T")
        var tempoSet = SetPlan(reps: 8, repCeiling: nil); tempoSet.customTypeID = tempo.id
        let lift = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 60,
                           sets: [SetPlan(reps: 8, repCeiling: nil), tempoSet, SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil)])
        var day = plan, five = plan.sets[0]
        five.reps = 5
        day.setRepTarget(five)
        XCTAssertEqual(day.sets.map(\.repTarget), ["5", "8", "5", "5"])
        var (data, routine) = oneDayLibrary([lift], [plan])
        data.customSetTypes = [tempo]
        try data.start(routineID: routine.id)
        let item = data.activeSession!.exercises[0]
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[3].id)
        try data.setRepTarget(five, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.repTarget), ["5", "8", "5", "8"])
    }

    func testSavingAWorkoutExerciseToItsPlan() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[1]
        try data.setLoggedWeight(50, exerciseID: item.id, setID: item.sets[0].id)
        try data.addTypedSet(to: item.id, kind: .failure)
        data.activeSession!.exercises[1].restSeconds = 150
        data.activeSession!.exercises[1].warmupRestSeconds = 30
        try data.saveSessionPlan(item.id)
        let variant = try XCTUnwrap(data.variant(item.variantID))
        XCTAssertEqual(variant.sets.count, 4); XCTAssertEqual(variant.sets.last?.kind, .failure)
        XCTAssertEqual(variant.resolvedWeights, [50, 50, 50, 50]); XCTAssertNil(variant.sets[1].weightOverride)
        XCTAssertEqual(variant.restSeconds, 150); XCTAssertEqual(variant.warmupRestSeconds, 30)
        // Exercises added while another is open arrive collapsed.
        try data.addExerciseToSession(data.exercises.first { $0.name == "Face pull" }!.id)
        XCTAssertEqual(data.activeSession!.exercises.last?.collapsed, true)
    }

    func testWarmupVolumeIsSeparateFromVolume() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        for set in item.sets.prefix(3) { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        let session = data.activeSession!
        let warm = item.sets.prefix(2).reduce(0.0) { $0 + ($1.weight ?? 0) * Double($1.reps ?? 0) }
        XCTAssertEqual(session.warmupVolume(), warm, accuracy: 0.001)
        XCTAssertEqual(session.volume(), (item.sets[2].weight ?? 0) * Double(item.sets[2].reps ?? 0), accuracy: 0.001)
    }

    func testBuild8ReviewRegressions() throws {
        // A missed MYO mini-set ends its cluster with the normal rest, not the fail rest.
        var data = TrainingData.starter()
        data.settings.failRest = 300
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        let item = data.activeSession!.exercises[0]
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
        let mini = try XCTUnwrap(data.activeSession!.exercises[0].sets.first { $0.plan.kind == .myoMini })
        let index = data.activeSession!.exercises[0].sets.firstIndex { $0.id == mini.id }!
        data.activeSession!.exercises[0].sets[index].reps = 1
        try data.toggleSet(exerciseID: item.id, setID: mini.id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(Double(item.restSeconds)))
        // Auto order never lands inside a superset.
        data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let ids = data.activeSession!.exercises.map(\.id)
        try data.linkSessionExercises([ids[0], ids[1]], rest: 90)
        try data.toggleSet(exerciseID: ids[0], setID: data.activeSession!.exercises[0].sets[0].id)
        let last = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: last.id, setID: last.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), ids)
    }

    func testSupersetsMoveAsOneBlock() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id
        let variant = data.routines[0].slots[0].variantID
        let a = RoutineSlot(variantID: variant), b = RoutineSlot(variantID: variant, group: "g"), c = RoutineSlot(variantID: variant, group: "g"), d = RoutineSlot(variantID: variant)
        let order = { data.routines[0].slots.map(\.id) }
        data.routines[0].slots = [a, b, c, d]
        // Dragging one member carries its partner.
        data.moveSlot(b.id, routineID: day, relativeTo: d.id, after: true)
        XCTAssertEqual(order(), [a.id, d.id, b.id, c.id])
        // A drop on a member lands outside the group, never between its members.
        data.moveSlot(a.id, routineID: day, relativeTo: c.id, after: false)
        XCTAssertEqual(order(), [d.id, a.id, b.id, c.id])
        data.moveSlot(d.id, routineID: day, relativeTo: b.id, after: true)
        XCTAssertEqual(order(), [a.id, b.id, c.id, d.id])
        // Move Up and Move Down step past a whole group.
        data.moveSlot(d.id, routineID: day, offset: -1)
        XCTAssertEqual(order(), [a.id, d.id, b.id, c.id])
        data.moveSlot(c.id, routineID: day, offset: -1)
        XCTAssertEqual(order(), [a.id, b.id, c.id, d.id])
        // Members that drifted apart are gathered when the group moves.
        data.routines[0].slots = [b, a, c, d]
        data.moveSlot(b.id, routineID: day, relativeTo: d.id, after: true)
        XCTAssertEqual(order(), [a.id, d.id, b.id, c.id])
        // The live workout follows the same rule.
        try data.start(routineID: data.routines[1].id)
        var items = data.activeSession!.exercises
        XCTAssertTrue(items.count >= 3)
        data.activeSession!.exercises[1].group = "g"; data.activeSession!.exercises[2].group = "g"
        items = data.activeSession!.exercises
        data.moveSessionExercise(items[0].id, relativeTo: items[1].id, after: true)
        XCTAssertEqual(data.activeSession!.exercises.prefix(3).map(\.id), [items[1].id, items[2].id, items[0].id])
    }

    func testAnExerciseTakenOutOfADayComesBackInItsPlaceOnlyOnce() throws {
        var data = TrainingData.starter()
        let day = try XCTUnwrap(data.routines.first { $0.slots.count > 2 })
        let first = day.slots[0], second = day.slots[1], last = day.slots[day.slots.count - 1]
        data.removeSlot(second.id, from: day.id)
        try data.restoreSlot(second, at: 1, in: day.id)
        XCTAssertEqual(data.routine(day.id)?.slots, day.slots)
        // An exercise in the day again is not added twice.
        XCTAssertThrowsError(try data.restoreSlot(second, at: 1, in: day.id))
        XCTAssertEqual(data.routine(day.id)?.slots, day.slots)
        // In a day that is shorter now, the last exercise still goes last.
        data.removeSlot(last.id, from: day.id)
        data.removeSlot(first.id, from: day.id)
        try data.restoreSlot(last, at: day.slots.count - 1, in: day.id)
        XCTAssertEqual(data.routine(day.id)?.slots.last, last)
        // A deleted day brings nothing back.
        data.removeDay(day.id)
        XCTAssertThrowsError(try data.restoreSlot(first, at: 0, in: day.id))
        XCTAssertNil(data.routine(day.id))
    }

    func testMoveUpAndDownStepPastAnExerciseBetweenASupersetsMembers() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id
        let variant = data.routines[0].slots[0].variantID
        let a = RoutineSlot(variantID: variant, group: "g"), b = RoutineSlot(variantID: variant), c = RoutineSlot(variantID: variant, group: "g")
        let d = RoutineSlot(variantID: variant)
        let order = { data.routines[0].slots.map(\.id) }
        // Each member steps past the exercise beside it, and the superset gathers there.
        data.routines[0].slots = [a, b, c]
        data.moveSlot(a.id, routineID: day, offset: 1)
        XCTAssertEqual(order(), [b.id, a.id, c.id])
        data.routines[0].slots = [a, b, c]
        data.moveSlot(c.id, routineID: day, offset: -1)
        XCTAssertEqual(order(), [a.id, c.id, b.id])
        data.routines[0].slots = [a, b, c, d]
        data.moveSlot(a.id, routineID: day, offset: 1)
        XCTAssertEqual(order(), [b.id, a.id, c.id, d.id])
    }

    func testLiftBestsRepRecordsAndWeeklyTotalsAgreeWithRecords() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        let start = Date(timeIntervalSince1970: 1_000_000)
        func log(_ sets: [(Double, Int, SetKind)], at date: Date) throws {
            try data.start(routineID: data.routines[0].id, now: date)
            let item = data.activeSession!.exercises[0]
            let work = item.sets.indices.filter { item.sets[$0].plan.kind != .warmup }
            for (n, (weight, reps, kind)) in zip(work, sets) {
                data.activeSession!.exercises[0].sets[n].weight = weight
                data.activeSession!.exercises[0].sets[n].reps = reps
                data.activeSession!.exercises[0].sets[n].plan.kind = kind
                try data.toggleSet(exerciseID: item.id, setID: item.sets[n].id, now: date)
            }
            try data.finish(now: date.addingTimeInterval(3600))
        }
        try log([(100, 3, .working), (90, 6, .working), (80, 9, .working)], at: start)
        // A week later: 105 × 2 and 85 × 10, then a heavier drop that no best or record counts.
        try log([(105, 2, .working), (85, 10, .working), (120, 1, .drop)], at: start.addingTimeInterval(7 * 86_400))
        let exerciseID = data.sessions[0].exercises[0].exerciseID
        let sessions = data.liftSessions(exerciseID: exerciseID)
        let bests = TrainingData.liftBests(sessions, mode: .strength)
        XCTAssertEqual(bests.weight?.value, 105); XCTAssertEqual(bests.weight?.sessionID, data.sessions[1].id)
        XCTAssertEqual(bests.estimatedMax?.value ?? 0, 85 * (1 + 10.0 / 30), accuracy: 0.0001)
        XCTAssertEqual(bests.estimatedMax?.set?.reps, 10)
        XCTAssertEqual(bests.volume?.value ?? 0, 100 * 3 + 90 * 6 + 80 * 9, accuracy: 0.0001)
        XCTAssertEqual(bests.volume?.sessionID, data.sessions[0].id)
        XCTAssertNil(bests.reps)
        // The bests are where the records History marks say they are.
        let records = TrainingData.liftRecords(sessions, exerciseID: exerciseID, mode: .strength)
        XCTAssertEqual(records.last { $0.kind == .weight }?.sessionID, bests.weight?.sessionID)
        XCTAssertEqual(records.last { $0.kind == .estimatedMax }?.value ?? 0, bests.estimatedMax?.value ?? 0, accuracy: 0.0001)
        // Rep records leave the drop out and know their workout.
        let reps = data.repRecords(exerciseID: exerciseID)
        XCTAssertEqual(reps.first?.reps, 1); XCTAssertEqual(reps.first?.weight, 105); XCTAssertEqual(reps.first?.sessionID, data.sessions[1].id)
    }

    func testProgressAnalytics() throws {
        // A deload at 60% stays off the trend; a normal dip does not.
        let day = Date(timeIntervalSince1970: 0)
        let tops = [100.0, 105, 110, 66, 110, 100].enumerated().map { TopSet(sessionID: UUID(), date: day.addingTimeInterval(Double($0.offset) * 86_400), weight: $0.element, reps: 5) }
        XCTAssertEqual(TrainingData.lightSessions(tops), [tops[3].sessionID])

        // Rep records: the heaviest weight for at least each rep count, only up to the most reps logged.
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        let start = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: data.routines[0].id, now: start)
        let item = data.activeSession!.exercises[0]
        let work = item.sets.indices.filter { item.sets[$0].plan.kind != .warmup }
        for (n, (weight, reps)) in zip(work, [(100.0, 3), (90.0, 6), (80.0, 9)]) {
            data.activeSession!.exercises[0].sets[n].weight = weight
            data.activeSession!.exercises[0].sets[n].reps = reps
            try data.toggleSet(exerciseID: item.id, setID: item.sets[n].id, now: start)
        }
        try data.finish(now: start.addingTimeInterval(3600))
        let records = data.repRecords(exerciseID: item.exerciseID)
        XCTAssertEqual(records.map(\.reps), [3, 5, 8])
        XCTAssertEqual(records.map(\.weight), [100, 90, 80])
        XCTAssertEqual(data.topSets(exerciseID: item.exerciseID).map(\.weight), [100])

        // The body-weight trend averages the week up to each weigh-in.
        data.bodyWeights = [80, 82, 81].enumerated().map { BodyWeightEntry(date: start.addingTimeInterval(Double($0.offset) * 86_400), kilograms: $0.element) }
        XCTAssertEqual(data.bodyWeightTrend().map(\.average), [80, 81, 81])
    }

    func testRecordsTreatTheSameWeightReachedTwoWaysAsEqual() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id, start = Date(timeIntervalSince1970: 1_792_300_000)
        func workout(week: Int, weight: Double, reps: Int) throws -> Session {
            let now = start.addingTimeInterval(Double(week) * 604_800)
            try data.start(routineID: day, now: now)
            data.activeSession!.exercises[0].sets[2].weight = weight; data.activeSession!.exercises[0].sets[2].reps = reps
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[2].id, now: now)
            try data.finish(now: now.addingTimeInterval(1800))
            return data.sessions.last!
        }
        // 135 lb plus a 5 lb step and a typed 140 lb are not the same number of kilograms.
        let stepped = WeightUnit.lb.kilograms(135) + WeightUnit.lb.kilograms(5), typed = WeightUnit.lb.kilograms(140)
        _ = try workout(week: 0, weight: min(stepped, typed) - 1e-9, reps: 8)
        let fewer = try workout(week: 1, weight: max(stepped, typed) + 1e-9, reps: 6)
        let more = try workout(week: 2, weight: min(stepped, typed) - 2e-9, reps: 9)
        XCTAssertTrue(data.records(in: fewer).isEmpty)
        XCTAssertEqual(data.records(in: more).first?.reps, 9)
    }

    func testSwappingBackToThePlannedExerciseLeavesNoSwapInHistory() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let planned = data.activeSession!.exercises[0]
        let incline = data.exercises.first { $0.name == "Incline dumbbell press" }!, seated = data.exercises.first { $0.name == "Seated dumbbell press" }!
        try data.substitute(sessionExerciseID: planned.id, with: incline.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: seated.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises[0].substitutedFrom, planned.name)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: planned.exerciseID, future: false)
        XCTAssertNil(data.activeSession!.exercises[0].substitutedFrom)
    }

    func testSupersetMovesOnAfterSkippedWarmups() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        try data.linkRoutineExercises(routineID: day.id, slots: Set(day.slots.prefix(2).map(\.id)), rest: 75, transition: 5)
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0], now = Date(timeIntervalSince1970: 1000)
        // The first lift has two warm-ups; logging its first working set skips them.
        let working = try XCTUnwrap(first.sets.first { $0.plan.kind != .warmup })
        XCTAssertEqual(first.sets.filter { $0.plan.kind == .warmup }.count, 2)
        try data.toggleSet(exerciseID: first.id, setID: working.id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, false)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(5))
    }

    func testSupersetFinishesAChainAfterPassingOverWarmups() throws {
        let lift = Exercise(name: "Curl")
        let other = Exercise(name: "Row")
        let partner = Variant(exerciseID: other.id, label: "Day", workingWeight: 30, sets: [SetPlan()])
        let now = Date(timeIntervalSince1970: 1_000_000)
        let warmup = SetPlan(kind: .warmup, load: .percent, percent: 50)
        let drops = [SetPlan(reps: 8, repCeiling: nil), SetPlan(kind: .drop, load: .percent, percent: 70)]
        for chain in [drops, SetTechniques.myo(miniSets: 2, rest: 20)] {
            let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, sets: [warmup] + chain)
            var (data, day) = oneDayLibrary([lift, other], [plan, partner], group: "pair")
            try data.start(routineID: day.id, now: now)
            let item = data.activeSession!.exercises[0]
            for index in 1..<item.sets.count {
                try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id, now: now)
                if index < item.sets.count - 1 {
                    XCTAssertEqual(data.activeSession?.nextSet?.set.id, item.sets[index + 1].id)
                    XCTAssertEqual(data.restDeadline, chain[0].kind == .myoActivation ? now.addingTimeInterval(20) : nil)
                } else {
                    XCTAssertEqual(data.activeSession?.nextSet?.exercise.exerciseID, other.id)
                }
            }
        }
    }

    func testExplicitSetRestSurvivesTheTransitionToADropInASuperset() throws {
        let lift = Exercise(name: "Curl")
        let other = Exercise(name: "Row")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20,
                           sets: [SetPlan(restSeconds: 15), SetPlan(kind: .drop, load: .percent, percent: 70)])
        let partner = Variant(exerciseID: other.id, label: "Day", workingWeight: 30, sets: [SetPlan()])
        var (data, day) = oneDayLibrary([lift, other], [plan, partner], group: "pair")
        let now = Date(timeIntervalSince1970: 1_000_000)
        try data.start(routineID: day.id, now: now)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.activeSession?.nextSet?.set.id, item.sets[1].id)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(15))
    }

    func testDayCSVKeepsAnExercisesOwnRests() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0], v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].warmupRestSeconds = 45; data.variants[v].failRestSeconds = 240
        var other = TrainingData.starter()
        let ids = try other.importRoutines(RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)))
        XCTAssertTrue(ids.isEmpty)
        let copy = try XCTUnwrap(other.dayTemplates.last.flatMap { other.variant($0.slots[0].variantID) })
        XCTAssertEqual(copy.warmupRestSeconds, 45); XCTAssertEqual(copy.failRestSeconds, 240)
    }

    func testStarterExercisesHaveTheSameIdsOnEveryInstall() {
        XCTAssertEqual(TrainingData.starter().exercises.map(\.id), TrainingData.starter().exercises.map(\.id))
    }

    func testWorkoutSummaryFindsRecordsAndTheLastTimeOnTheSameDay() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id, start = Date(timeIntervalSince1970: 1_792_300_000)
        // Logs the first working set of the day's first lift, a week later each time.
        func workout(week: Int, pounds: Double, reps: Int, change: (inout SessionExercise) -> Void = { _ in }) throws -> Session {
            let now = start.addingTimeInterval(Double(week) * 604_800)
            try data.start(routineID: day, now: now)
            var item = data.activeSession!.exercises[0]
            item.sets[2].weight = WeightUnit.lb.kilograms(pounds); item.sets[2].reps = reps
            change(&item)
            data.activeSession!.exercises[0] = item
            try data.toggleSet(exerciseID: item.id, setID: item.sets[2].id, now: now)
            try data.finish(now: now.addingTimeInterval(1800))
            return data.sessions.last!
        }
        let first = try workout(week: 0, pounds: 100, reps: 5)
        let second = try workout(week: 1, pounds: 100, reps: 6)
        let third = try workout(week: 2, pounds: 90, reps: 10)
        // Nothing to beat the first time; more reps at the same weight raises the estimated 1RM; a lighter set
        // with the same estimate is not a record.
        XCTAssertTrue(data.records(in: first).isEmpty); XCTAssertNil(data.previousSession(before: first))
        XCTAssertEqual(data.records(in: second).count, 1)
        let record = try XCTUnwrap(data.records(in: second).first)
        XCTAssertEqual(record.setID, second.exercises[0].sets[2].id); XCTAssertEqual(record.name, "Bench press")
        XCTAssertEqual(record.kind, .estimatedMax); XCTAssertEqual(record.reps, 6)
        XCTAssertEqual(record.value, WeightUnit.lb.kilograms(120), accuracy: 0.001)
        XCTAssertEqual(record.previous, WeightUnit.lb.kilograms(100) * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertTrue(data.records(in: third).isEmpty)
        XCTAssertEqual(data.previousSession(before: third)?.id, second.id)
        // A heavier warm-up is not a record, and of two equal sets the first is the one marked.
        let fourth = try workout(week: 3, pounds: 105, reps: 3) { item in
            item.sets[0].weight = WeightUnit.lb.kilograms(200); item.sets[0].completedAt = start
            item.sets[3].weight = WeightUnit.lb.kilograms(105); item.sets[3].reps = 3; item.sets[3].completedAt = start
        }
        XCTAssertEqual(data.records(in: fourth).map(\.setID), [fourth.exercises[0].sets[2].id])
        XCTAssertEqual(data.records(in: fourth).first?.kind, .weight)
        XCTAssertEqual(data.records(in: fourth).first?.previous ?? 0, WeightUnit.lb.kilograms(100), accuracy: 0.001)
        // Records are judged against earlier workouts only, so a later best does not unmake one.
        XCTAssertEqual(data.records(in: second).count, 1)
        // A skipped day is not the last time. A workout with no day has none, unless it was given a name.
        data.sessions[2].skipped = true
        XCTAssertEqual(data.previousSession(before: fourth)?.id, second.id)
        let later = start.addingTimeInterval(3_000_000)
        XCTAssertNil(data.previousSession(before: Session(name: Session.unplannedName, startedAt: later)))
        let named = Session(name: "Garage", startedAt: start, endedAt: start.addingTimeInterval(600))
        data.sessions.append(named)
        XCTAssertEqual(data.previousSession(before: Session(name: "Garage", startedAt: later))?.id, named.id)
    }

    func testNextSetFollowsTheLastLoggedSetAndTheOpenExercise() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        // Bench press opens the day: two warm-ups, then three working sets.
        var next = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(next.exercise.name, "Bench press"); XCTAssertEqual(next.set.plan.kind, .warmup)
        XCTAssertEqual(next.number, 1); XCTAssertEqual(next.count, 2)
        // Logging the first working set passes over the warm-ups: the second working set is next.
        let bench = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[2].id)
        next = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(next.set.id, bench.sets[3].id); XCTAssertEqual(next.number, 2); XCTAssertEqual(next.count, 3)
        // With the working sets done, the warm-ups are what is left of the exercise.
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[3].id)
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[4].id)
        XCTAssertEqual(data.activeSession?.nextSet?.set.id, bench.sets[0].id)
        // Opening another exercise moves to it. With every set logged there is no next set.
        data.activeSession!.exercises[0].collapsed = true; data.activeSession!.exercises[1].collapsed = false
        XCTAssertEqual(data.activeSession?.nextSet?.exercise.name, "Barbell row")
        for e in data.activeSession!.exercises.indices {
            for s in data.activeSession!.exercises[e].sets.indices { data.activeSession!.exercises[e].sets[s].completedAt = Date() }
        }
        XCTAssertNil(data.activeSession?.nextSet)
    }

    func testLockScreenRestButtonsFollowOneRestThroughAdjustmentsRelaunchAndUndo() throws {
        var data = TrainingData.starter()
        let now = Date()
        try data.start(routineID: data.routines[0].id, now: now)
        let exercise = try XCTUnwrap(data.activeSession?.exercises.first)
        let first = exercise.sets[0].id, second = exercise.sets[1].id
        XCTAssertNil(data.currentRestID)
        try data.toggleSet(exerciseID: exercise.id, setID: first, now: now)
        let original = try XCTUnwrap(data.currentRestID)
        data.restDeadline = data.restDeadline?.addingTimeInterval(15)
        data = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(data.currentRestID, original)
        try data.toggleSet(exerciseID: exercise.id, setID: second, now: now.addingTimeInterval(2))
        let next = try XCTUnwrap(data.currentRestID)
        XCTAssertNotEqual(next, original)
        try data.toggleSet(exerciseID: exercise.id, setID: second, now: now.addingTimeInterval(3))
        XCTAssertEqual(data.currentRestID, original)
        try data.toggleSet(exerciseID: exercise.id, setID: first, now: now.addingTimeInterval(4))
        XCTAssertNil(data.currentRestID)
        try data.toggleSet(exerciseID: exercise.id, setID: first, now: now.addingTimeInterval(5))
        XCTAssertNotEqual(try XCTUnwrap(data.currentRestID), original)
    }

    func testCompleteSetLogsOnlyTheSetTheLockScreenNamed() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let named = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(data.activeSession?.pendingSet(exerciseID: named.exercise.id, setID: named.set.id)?.id, named.set.id)
        try data.toggleSet(exerciseID: named.exercise.id, setID: named.set.id)
        XCTAssertNotNil(data.activeSession?.exercises[0].sets[0].completedAt)
        // A second tap from an activity not yet redrawn finds nothing to log, so it cannot uncheck the set.
        XCTAssertNil(data.activeSession?.pendingSet(exerciseID: named.exercise.id, setID: named.set.id))
        let next = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(next.set.id, data.activeSession!.exercises[0].sets[1].id)
        XCTAssertEqual(data.activeSession?.pendingSet(exerciseID: next.exercise.id, setID: next.set.id)?.id, next.set.id)
        // A set removed in the app is not logged either.
        data.removeSessionExercise(next.exercise.id)
        XCTAssertNil(data.activeSession?.pendingSet(exerciseID: next.exercise.id, setID: next.set.id))
        // A range set logged from the Lock Screen fills its count as the check does: last time's, and no count
        // with nothing to go on.
        let row = data.activeSession!.exercises[0]
        var range = row.sets[0]
        range.plan.reps = 8; range.plan.repCeiling = 12; range.reps = nil
        data.activeSession!.exercises[0].sets[0] = range
        XCTAssertNil(data.activeSession?.pendingSet(exerciseID: row.id, setID: range.id)?.filledReps(previous: nil))
        var last = range; last.reps = 11; last.weight = range.weight; last.completedAt = Date()
        XCTAssertEqual(data.activeSession?.pendingSet(exerciseID: row.id, setID: range.id)?.filledReps(previous: last), 11)
        try data.toggleSet(exerciseID: row.id, setID: range.id)
        XCTAssertNil(data.activeSession?.exercises[0].sets[0].reps)
    }

    func testStartNextWorkoutStartsTheLoadedProgramsNextDayOrOpensTheRunningOne() throws {
        var data = TrainingData.starter()
        let program = try XCTUnwrap(data.activeProgram)
        let day = try XCTUnwrap(program.nextDayID)
        XCTAssertEqual(data.nextWorkout, .start(day))
        try data.start(routineID: day)
        XCTAssertEqual(data.nextWorkout, .resume)
        data.activeSession = Session(name: Session.unplannedName)
        XCTAssertEqual(data.nextWorkout, .resume)
        data.activeSession = nil
        let routine = try XCTUnwrap(data.routines.firstIndex { $0.id == day })
        data.routines[routine].slots = []
        XCTAssertEqual(data.nextWorkout, .unavailable("Add an exercise to \(data.routines[routine].name) first."))
        data.activeProgramID = nil
        XCTAssertEqual(data.nextWorkout, .unavailable("Load a program in Setform first."))
    }

    func testLogBodyWeightReadsTheAppsUnit() throws {
        var data = TrainingData.starter()
        data.settings.unit = .lb
        let date = Date(timeIntervalSince1970: 1_792_000_000)
        let entry = try data.logBodyWeight(180, at: date)
        XCTAssertEqual(entry.kilograms, 81.6466, accuracy: 0.0001)
        XCTAssertEqual(data.bodyWeight(at: date) ?? 0, 81.6466, accuracy: 0.0001)
        data.settings.unit = .kg
        try data.logBodyWeight(80, at: date.addingTimeInterval(60))
        XCTAssertEqual(data.bodyWeights.map(\.kilograms).last, 80)
        XCTAssertThrowsError(try data.logBodyWeight(0))
        XCTAssertEqual(data.bodyWeights.count, 2)
    }

    func testABodyWeightGoalIsALossOrAGainFromTheAverageAndStaysOnTheDevice() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        for (day, kilograms) in [84.0, 83, 82].enumerated() {
            try data.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(Double(day) * 86_400), kilograms: kilograms))
        }
        // The 7-day average is 83 kg, so 80 is a loss, 3 kg away, reached at 80 or below.
        XCTAssertEqual(data.currentBodyWeight ?? 0, 83, accuracy: 0.000001)
        try data.setBodyWeightGoal(80)
        let losing = try XCTUnwrap(data.settings.bodyWeightGoal)
        XCTAssertTrue(losing.losing)
        XCTAssertEqual(losing.progress(from: 83), .remaining(3))
        XCTAssertEqual(losing.progress(from: 80), .reached)
        XCTAssertEqual(losing.progress(from: 79.5), .reached)
        // Saved again once passed, it is still the same loss and still reached.
        try data.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(3 * 86_400), kilograms: 70))
        XCTAssertLessThan(data.currentBodyWeight ?? 99, 80)
        try data.setBodyWeightGoal(80)
        XCTAssertEqual(data.settings.bodyWeightGoal, losing)
        // 86 is a gain, reached at 86 or above.
        try data.setBodyWeightGoal(86)
        let gaining = try XCTUnwrap(data.settings.bodyWeightGoal)
        XCTAssertFalse(gaining.losing)
        XCTAssertEqual(gaining.progress(from: 83), .remaining(3))
        XCTAssertEqual(gaining.progress(from: 86.2), .reached)
        // Out of range is refused and leaves the goal as it was.
        XCTAssertThrowsError(try data.setBodyWeightGoal(0))
        XCTAssertThrowsError(try data.setBodyWeightGoal(1200))
        XCTAssertEqual(data.settings.bodyWeightGoal, gaining)
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).settings.bodyWeightGoal, gaining)
        // Settings stay on the device, as the unit does: a merge keeps this device's goal and gives another none.
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(data)
        XCTAssertNil(try right.merge([left], into: TrainingData.starter()).settings.bodyWeightGoal)
        XCTAssertEqual(try left.merge([right], into: data).settings.bodyWeightGoal, gaining)
        try data.setBodyWeightGoal(nil)
        XCTAssertNil(data.settings.bodyWeightGoal)
    }

    func testChangingSetTypeAcrossWarmupsDropsTheSetsOwnRest() {
        var plan = SetPlan(reps: 8, repCeiling: 12, restSeconds: 180)
        plan.changeType(to: .warmup)
        XCTAssertEqual(plan.kind, .warmup); XCTAssertNil(plan.restSeconds); XCTAssertEqual(plan.load, .percent)
        plan.restSeconds = 45
        plan.changeType(to: .working)
        XCTAssertNil(plan.restSeconds); XCTAssertEqual(plan.load, .working)
        plan.restSeconds = 120
        plan.changeType(to: .failure)
        XCTAssertEqual(plan.restSeconds, 120); XCTAssertTrue(plan.amrap); XCTAssertEqual(plan.repTarget, "8+")
        plan.changeType(to: .working)
        XCTAssertFalse(plan.amrap); XCTAssertEqual(plan.repTarget, "8-12")
    }

    func testADropChangedToAnotherTypeTakesThatTypesLoad() throws {
        // A swap mid-exercise brings only the drop that was left. Made a working set, it has no percentage of a set
        // before it; its weight is unknown until typed, and a typed weight stays through other edits.
        var swap = TrainingData.starter()
        try swap.start(routineID: swap.routines[0].id)
        let bench = swap.activeSession!.exercises[0]
        try swap.applyTechnique(to: bench.id, plans: swap.techniqueDefaults(for: bench.exerciseID).plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        for set in swap.activeSession!.exercises[0].sets where set.plan.kind != .drop { try swap.toggleSet(exerciseID: bench.id, setID: set.id) }
        try swap.substitute(sessionExerciseID: bench.id, with: swap.exercises.first { $0.name == "Incline dumbbell press" }!.id, future: false)
        let swapped = swap.activeSession!.exercises[1]
        XCTAssertEqual(swapped.sets.map(\.plan.kind), [.drop])
        var plan = swapped.sets[0].plan
        plan.changeType(to: .working)
        try swap.replaceSetPlan(exerciseID: swapped.id, setID: swapped.sets[0].id, plan: plan)
        XCTAssertEqual(swap.activeSession!.exercises[1].sets[0].plan.load, .working)
        XCTAssertNil(swap.activeSession!.exercises[1].sets[0].weight)
        try swap.setLoggedWeight(12, exerciseID: swapped.id, setID: swapped.sets[0].id)
        plan = swap.activeSession!.exercises[1].sets[0].plan; plan.reps = 8
        try swap.replaceSetPlan(exerciseID: swapped.id, setID: swapped.sets[0].id, plan: plan)
        XCTAssertEqual(swap.activeSession!.exercises[1].sets[0].weight, 12)

        // In its own exercise, a drop made a working set takes the working weight, and the set before it gets its rest back.
        let lift = Exercise(name: "Cable lateral raise", equipment: "Cable")
        let day = Variant(exerciseID: lift.id, label: "Day", workingWeight: 50, rounding: 2.5, sets: [
            SetPlan(reps: 10, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil, restSeconds: 0),
            SetPlan(kind: .drop, load: .percent, percent: 80, reps: 10, repCeiling: nil)
        ])
        var (data, routine) = oneDayLibrary([lift], [day])
        try data.start(routineID: routine.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.sets.map(\.weight), [50, 50, 40])
        plan = item.sets[2].plan; plan.changeType(to: .working)
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[2].id, plan: plan)
        var sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[2].plan.load, .working); XCTAssertEqual(sets[2].weight, 50)
        XCTAssertNil(sets[1].plan.restSeconds); XCTAssertNil(data.activeSession!.exercises[0].setRest(after: sets[1]))
        // Back to a drop, it is 80% of the set before again, which leads straight into it.
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[2].id, to: .drop)
        sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets[2].plan.load, .percent); XCTAssertEqual(sets[2].plan.percent, 80); XCTAssertEqual(sets[2].weight, 40)
        XCTAssertEqual(data.activeSession!.exercises[0].setRest(after: sets[1]), 0)
        // A weight typed for the drop stays with it as a working set.
        try data.setLoggedWeight(35, exerciseID: item.id, setID: item.sets[2].id)
        plan = data.activeSession!.exercises[0].sets[2].plan; plan.changeType(to: .working)
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[2].id, plan: plan)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].plan.load, .working)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].weight, 35)

        // The day's own sets, from the badge or Set Details.
        var saved = day
        var edited = saved.sets[2]; edited.changeType(to: .working); saved.replaceSet(edited)
        XCTAssertEqual(saved.sets[2].load, .working); XCTAssertEqual(saved.resolvedWeights[2], 50); XCTAssertNil(saved.sets[1].restSeconds)
        saved.convertSet(saved.sets[2].id, to: .drop, defaults: TechniqueDefaults())
        XCTAssertEqual(saved.sets[2].load, .percent); XCTAssertEqual(saved.resolvedWeights[2], 40); XCTAssertEqual(saved.sets[1].restSeconds, 0)
        edited = saved.sets[2]; edited.changeType(to: .failure)
        XCTAssertEqual(edited.load, .working); XCTAssertEqual(edited.repTarget, "10+")
        edited = saved.sets[2]; CustomSetType(name: "Top", badge: "T").assign(to: &edited)
        XCTAssertEqual(edited.load, .working)
        // As a warm-up it keeps its percentage, which a warm-up takes of the working weight.
        edited = saved.sets[2]; edited.changeType(to: .warmup)
        XCTAssertEqual(edited.load, .percent); XCTAssertEqual(edited.percent, 80)
        // MYO sets work from the working load and keep it.
        saved.convertSet(saved.sets[2].id, to: .myo, defaults: TechniqueDefaults())
        for index in 2..<saved.sets.count { edited = saved.sets[index]; edited.changeType(to: .working); XCTAssertEqual(edited.load, .working) }
    }

    func testLiveWarmupGoesAfterWarmupsAheadOfWork() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let row = data.activeSession!.exercises[1]
        XCTAssertFalse(row.sets.contains { $0.plan.kind == .warmup })
        let first = try data.addSessionSet(to: row.id, warmup: true)
        let second = try data.addSessionSet(to: row.id, warmup: true)
        let sets = data.activeSession!.exercises[1].sets
        XCTAssertEqual(sets.prefix(2).map(\.id), [first, second])
        XCTAssertTrue(sets.dropFirst(2).allSatisfy { $0.plan.kind == .working })
        // Add Set still copies a working set, not the warm-up.
        let set = try data.addSessionSet(to: row.id)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.last?.id, set)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.last?.plan.kind, .working)
    }

    func testExerciseAddedToAnotherDayStartsFromItsLastPlan() throws {
        var data = TrainingData.starter()
        let upper = data.dayTemplates[0], lower = data.dayTemplates[1]
        let exercise = Exercise(name: "Pull-up", muscle: "Back", equipment: "Bodyweight", mode: .bodyweight)
        data.exercises.append(exercise)
        try data.start(routineID: upper.id)
        try data.addExerciseToSession(exercise.id)
        let added = data.activeSession!.exercises.last!
        var plan = data.variant(added.variantID)!
        plan.sets = [SetPlan(load: .none, reps: 8, repCeiling: 12), SetPlan(kind: .failure, load: .none, reps: 8, repCeiling: 12, amrap: true)]
        plan.restSeconds = 150
        data.variants[data.variants.firstIndex { $0.id == plan.id }!] = plan
        data.activeSession = nil
        try data.start(routineID: upper.id)
        try data.addExerciseToSession(exercise.id)
        for set in data.activeSession!.exercises.last!.sets { try data.toggleSet(exerciseID: data.activeSession!.exercises.last!.id, setID: set.id) }
        try data.finish()
        try data.start(routineID: lower.id)
        try data.addExerciseToSession(exercise.id)
        let other = data.activeSession!.exercises.last!
        XCTAssertNotEqual(other.variantID, plan.id)
        XCTAssertEqual(other.sets.map(\.plan.kind), [.working, .failure])
        XCTAssertEqual(other.sets.last?.plan.repTarget, "8+")
        XCTAssertEqual(other.restSeconds, 150)
        XCTAssertTrue(Set(other.sets.map(\.plan.id)).isDisjoint(with: plan.sets.map(\.id)))
        XCTAssertNoThrow(try data.validated())
    }

    // MARK: Progress redesign

    /// One lift's workouts, three days apart, each a list of (weight in kg, reps, kind) sets.
    private func liftHistory(_ workouts: [[(Double?, Int, SetKind)]], exercise name: String = "Bench press", bodyWeight: Double? = nil) -> (TrainingData, UUID) {
        var data = TrainingData.starter()
        let exercise = data.exercises.first { $0.name == name }!
        let variant = Variant(exerciseID: exercise.id, label: "Test")
        data.variants.append(variant)
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        for (index, sets) in workouts.enumerated() {
            let date = start.addingTimeInterval(Double(index) * 3 * 86_400)
            var item = SessionExercise(variant: variant, exercise: exercise)
            item.sets = sets.map { weight, reps, kind in
                var set = LoggedSet(plan: SetPlan(kind: kind), variant: variant)
                set.weight = weight; set.reps = reps; set.completedAt = date
                return set
            }
            var session = Session(name: "Test", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [item])
            session.bodyWeight = bodyWeight
            data.sessions.append(session)
        }
        return (data, exercise.id)
    }

    private func lb(_ pounds: Double) -> Double { WeightUnit.lb.kilograms(pounds) }

    func testRepRecordsJudgeEachWeightByTheMostRepsDoneAtItOrHeavier() {
        // Sets over 12 reps have no estimate, so only weight and rep records come up. 50 × 15 and 50 × 13, then 50 × 14
        // (fewer than 15), 50 × 16 (reps), 60 × 13 (weight), 50 × 17 (reps over 16), 50 × 15 with 60 × 14 (reps at
        // 60), 55 × 16 (a new weight), 55 × 17 (reps over 16 at 55), 50 × 17 (60 and 55 held as many), 50 × 18 (reps).
        let workouts: [[(Double, Int)]] = [[(50, 15), (50, 13)], [(50, 14)], [(50, 16)], [(60, 13)], [(50, 17)], [(50, 15), (60, 14)],
                                           [(55, 16)], [(55, 17)], [(50, 17)], [(50, 18)]]
        let (data, id) = liftHistory(workouts.map { $0.map { (Optional($0.0), $0.1, SetKind.working) } })
        let sessions = data.liftSessions(exerciseID: id)
        let records = TrainingData.liftRecords(sessions, exerciseID: id, mode: .strength)
        XCTAssertEqual(records.map(\.sessionID), [2, 3, 4, 5, 7, 9].map { sessions[$0].id })
        XCTAssertEqual(records.map(\.kind), [.reps, .weight, .reps, .reps, .reps, .reps])
        XCTAssertEqual(records.map(\.value), [16, 60, 17, 14, 17, 18])
        XCTAssertEqual(records.map(\.previous), [15, 50, 16, 13, 16, 17])
    }

    func testEstimatedMaxUsesEpleyUpToTheRepCap() {
        XCTAssertEqual(estimatedMax(load: 100, reps: 10) ?? 0, 133.333, accuracy: 0.001)
        XCTAssertEqual(estimatedMax(load: 100, reps: 1), 100)
        XCTAssertNil(estimatedMax(load: 100, reps: 13))
        XCTAssertEqual(estimatedMax(load: 100, reps: 20, cap: 30) ?? 0, 166.667, accuracy: 0.001)
        XCTAssertNil(estimatedMax(load: 0, reps: 5))
    }

    func testPartRepsCountInVolumeEstimatesBestsAndRecords() {
        XCTAssertEqual(estimatedMax(load: 100, reps: 8.5) ?? 0, 128.333, accuracy: 0.001)
        XCTAssertNil(estimatedMax(load: 100, reps: 12.5))
        func history(_ counts: [Double]) -> (TrainingData, UUID) {
            var data = TrainingData.starter()
            let exercise = data.exercises.first { $0.name == "Bench press" }!
            let variant = Variant(exerciseID: exercise.id, label: "Test")
            data.variants.append(variant)
            for (index, count) in counts.enumerated() {
                let date = Date(timeIntervalSince1970: 1_700_000_000 + Double(index) * 3 * 86_400)
                var item = SessionExercise(variant: variant, exercise: exercise)
                var set = LoggedSet(plan: SetPlan(kind: .working), variant: variant)
                set.weight = 100; set.repCount = count; set.completedAt = date
                item.sets = [set]
                data.sessions.append(Session(name: "Test", startedAt: date, endedAt: date.addingTimeInterval(3600), exercises: [item]))
            }
            return (data, exercise.id)
        }
        let (data, id) = history([8, 8.5])
        XCTAssertEqual(data.sessions[1].volume(), 850)
        let sessions = data.liftSessions(exerciseID: id)
        XCTAssertEqual(sessions[1].estimatedMax ?? 0, 128.333, accuracy: 0.001)
        XCTAssertEqual(data.points(exerciseID: id, metric: .topReps).map(\.value), [8, 8.5])
        XCTAssertEqual(data.points(exerciseID: id, metric: .volume).map(\.value), [800, 850])
        XCTAssertEqual(TrainingData.liftBests(sessions, mode: .bodyweight).reps?.value, 8.5)
        XCTAssertEqual(data.repRecords(exerciseID: id).first { $0.reps == 8 }?.weight, 100)
        let start = data.sessions[0].startedAt
        let period = DateInterval(start: start, duration: 30 * 86_400)
        XCTAssertEqual(HistoryPeriodStats(interval: period, sessions: data.sessions, calendar: .current, now: period.end).reps, 16.5)
        // Past the estimate's cap, half a rep more is still a reps record.
        let (high, highID) = history([12, 12.5])
        let records = TrainingData.liftRecords(high.liftSessions(exerciseID: highID), exerciseID: highID, mode: .strength)
        XCTAssertEqual(records.map(\.kind), [.reps])
        XCTAssertEqual(records.first?.value, 12.5); XCTAssertEqual(records.first?.previous, 12)
        XCTAssertEqual(high.records(in: high.sessions[1]).first?.reps, 12.5)
    }

    func testLiftBasisFollowsTheRepsLifted() {
        func basis(_ workouts: [[(Double?, Int, SetKind)]], exercise: String = "Bench press") -> LiftBasis {
            let (data, id) = liftHistory(workouts, exercise: exercise)
            return TrainingData.liftBasis(data.liftSessions(exerciseID: id))
        }
        XCTAssertEqual(basis(Array(repeating: [(100, 8, .working)], count: 3)), .estimatedMax)
        XCTAssertEqual(basis([[(60, 15, .working)], [(60, 18, .working)], [(60, 20, .working)]]), .highRep)
        // A bodyweight lift with no weigh-in has no load to estimate from.
        XCTAssertEqual(basis(Array(repeating: [(nil, 10, .working)], count: 3), exercise: "Chin-up"), .reps)
        XCTAssertEqual(basis([[(100, 8, .working)], [(60, 15, .working)], [(100, 10, .working)], [(60, 20, .working)]]), .estimatedMax)
        // A drop set after sets above 12 reps does not make an estimate.
        let (drops, id) = liftHistory(Array(repeating: [(20, 15, .working), (20, 14, .working), (14, 12, .drop)], count: 3), exercise: "Cable lateral raise")
        XCTAssertTrue(drops.liftSessions(exerciseID: id).allSatisfy { $0.estimatedMax == nil })
        XCTAssertEqual(TrainingData.liftBasis(drops.liftSessions(exerciseID: id)), .highRep)
        XCTAssertTrue(drops.points(exerciseID: id, metric: .estimatedMax).isEmpty)
    }

    func testALiftCardOpensOnTheMeasureItsWorkoutsCarry() {
        // The measures the card offers, those with values, and the one it opens on.
        func opening(_ workouts: [[(Double?, Int, SetKind)]], exercise: String, bodyWeight: Double? = nil) -> (measures: [Metric], opens: Metric) {
            let (data, id) = liftHistory(workouts, exercise: exercise, bodyWeight: bodyWeight)
            let mode = data.exercise(id)!.mode
            let offered: [Metric] = mode == .bodyweight ? [.estimatedMax, .weight, .volume, .topReps] : [.estimatedMax, .weight, .volume, .bodyWeightRatio]
            let logged = data.loggedMetrics(exerciseID: id)
            let measures = offered.filter(logged.contains)
            return (measures, TrainingData.defaultMeasure(data.liftSessions(exerciseID: id), mode: mode, measures: measures))
        }
        // Twenty weeks at 60 × 15 and one early day at 10 reps: the estimate has only that day, so the card opens on
        // top weight, which every workout has.
        let isolation = opening([[(60, 10, .working)]] + Array(repeating: [(60, 15, .working)], count: 20), exercise: "Leg extension")
        XCTAssertTrue(isolation.measures.contains(.estimatedMax))
        XCTAssertEqual(isolation.opens, .weight)
        XCTAssertEqual(opening(Array(repeating: [(100, 5, .working)], count: 3), exercise: "Bench press").opens, .estimatedMax)
        // Bodyweight lifts: most reps without added weight, the estimate at low reps, and most reps again when the
        // added weight is the odd day out among sets above 12.
        XCTAssertEqual(opening(Array(repeating: [(nil, 10, .working)], count: 3), exercise: "Chin-up", bodyWeight: 80).opens, .topReps)
        XCTAssertEqual(opening([[(nil, 8, .working)], [(10, 6, .working)], [(nil, 9, .working)]], exercise: "Chin-up", bodyWeight: 80).opens, .estimatedMax)
        let dips = opening([[(10, 8, .working)]] + Array(repeating: [(nil, 15, .working)], count: 4), exercise: "Dip", bodyWeight: 80)
        XCTAssertTrue(dips.measures.contains(.weight))
        XCTAssertEqual(dips.opens, .topReps)
        // Weighted every time but never weighed in: no load to estimate from, so its added weight.
        XCTAssertEqual(opening(Array(repeating: [(20, 6, .working)], count: 3), exercise: "Pull-up").opens, .weight)
    }

    func testLoggedMetricsAreTheMetricsWithPoints() {
        func check(_ data: TrainingData, _ id: UUID, variantID: UUID? = nil) {
            let logged = data.loggedMetrics(exerciseID: id, variantID: variantID)
            for metric in Metric.allCases {
                XCTAssertEqual(logged.contains(metric), !data.points(exerciseID: id, variantID: variantID, metric: metric).isEmpty)
            }
        }
        let showcase = TrainingData.showcase(now: Date(timeIntervalSince1970: 1_792_300_000))
        for exercise in showcase.exercises { check(showcase, exercise.id) }
        for variant in showcase.variants { check(showcase, variant.exerciseID, variantID: variant.id) }
        // A drop set of 12 after a set of 15 gives no estimate; a set with weight and no reps gives a top weight only.
        let (drops, dropID) = liftHistory([[(20, 15, .working), (14, 12, .drop)], [(20, 0, .working)]], exercise: "Cable lateral raise")
        XCTAssertFalse(drops.loggedMetrics(exerciseID: dropID).contains(.estimatedMax))
        check(drops, dropID)
        var weightOnly = drops
        weightOnly.sessions[1].exercises[0].sets[0].reps = nil
        check(weightOnly, dropID)
        // A bodyweight lift has a load only with the workout's body weight. A workout with none divides its estimate
        // by the first weigh-in, logged after it here.
        let (unweighed, chinID) = liftHistory(Array(repeating: [(nil, 8, .working)], count: 2), exercise: "Chin-up")
        XCTAssertFalse(unweighed.loggedMetrics(exerciseID: chinID).contains(.volume))
        check(unweighed, chinID)
        let (chins, weighedChinID) = liftHistory(Array(repeating: [(nil, 8, .working)], count: 2), exercise: "Chin-up", bodyWeight: 80)
        XCTAssertTrue(chins.loggedMetrics(exerciseID: weighedChinID).contains(.bodyWeightRatio))
        check(chins, weighedChinID)
        let (benchHistory, benchID) = liftHistory(Array(repeating: [(100, 5, .working)], count: 2))
        var bench = benchHistory
        bench.bodyWeights = []
        XCTAssertFalse(bench.loggedMetrics(exerciseID: benchID).contains(.bodyWeightRatio))
        bench.bodyWeights = [BodyWeightEntry(date: Date(timeIntervalSince1970: 1_800_000_000), kilograms: 80)]
        XCTAssertTrue(bench.loggedMetrics(exerciseID: benchID).contains(.bodyWeightRatio))
        check(bench, benchID)
    }

    func testAChangedExerciseTypeMeasuresOnlyItsCurrentTypeAndRecordsKeepBoth() throws {
        // Two workouts as Strength, then the exercise becomes Bodyweight and two more are logged with added weight.
        var (data, id) = liftHistory([[(100, 5, .working)], [(110, 5, .working)], [(20, 10, .working)], [(25, 10, .working)]])
        let index = try XCTUnwrap(data.exercises.firstIndex { $0.id == id })
        data.exercises[index].mode = .bodyweight
        for s in 2...3 { data.sessions[s].exercises[0].mode = .bodyweight }
        // Measures read the type the lift is now; its workouts still include every type.
        XCTAssertEqual(data.points(exerciseID: id, metric: .weight).map(\.value), [20, 25])
        XCTAssertEqual(data.points(exerciseID: id, metric: .topReps).map(\.value), [10, 10])
        XCTAssertTrue(data.loggedMetrics(exerciseID: id).contains(.weight))
        XCTAssertEqual(data.topSets(exerciseID: id).map(\.weight), [20, 25])
        XCTAssertEqual(data.liftSessions(exerciseID: id).count, 4)
        // Back to Strength: added weights are not bar weights, so they set no rep record and no top weight.
        data.exercises[index].mode = .strength
        XCTAssertEqual(data.points(exerciseID: id, metric: .weight).map(\.value), [100, 110])
        XCTAssertEqual(data.repRecords(exerciseID: id).map(\.reps), [5])
        XCTAssertEqual(data.repRecords(exerciseID: id).map(\.weight), [110])
        // Records still judge bar weights and added weights apart.
        for (mode, weight) in [(ExerciseMode.strength, 110.0), (.bodyweight, 25)] {
            let sessions = data.liftSessions(exerciseID: id, mode: mode)
            XCTAssertEqual(sessions.count, 2)
            XCTAssertEqual(TrainingData.liftRecords(sessions, exerciseID: id, mode: mode).filter { $0.kind == .weight }.map(\.value), [weight])
        }
    }

    func testLightDaysOnEstimatesTellADeloadFromAHigherRepDay() {
        func light(_ history: (data: TrainingData, id: UUID)) -> [Bool] {
            let points = history.data.points(exerciseID: history.id, metric: .estimatedMax)
            let light = TrainingData.lightSessions(values: points.map { ($0.id, $0.date, $0.value) })
            return points.map { light.contains($0.id) }
        }
        XCTAssertEqual(light(liftHistory([[(100, 5, .working)], [(100, 5, .working)], [(60, 5, .working)]])), [false, false, true])
        XCTAssertEqual(light(liftHistory([[(100, 5, .working)], [(100, 5, .working)], [(80, 12, .working)]])), [false, false, false])
    }

    func testLightDaysAcceptASustainedLowerBaseline() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        // Three sessions at 100 kg, a twelve-week layoff, then sixteen sessions back at 80-81.5 kg.
        var tops: [TopSet] = (0..<3).map { TopSet(sessionID: UUID(), date: start.addingTimeInterval(Double($0) * 3 * 86_400), weight: 100, reps: 5) }
        let comeback = start.addingTimeInterval(90 * 86_400)
        tops += (0..<16).map { TopSet(sessionID: UUID(), date: comeback.addingTimeInterval(Double($0) * 3.5 * 86_400), weight: 80 + Double($0 / 4) * 0.5, reps: 5) }
        let light = TrainingData.lightSessions(tops)
        // The first session back may read as light; eight weeks of them are the new baseline, not deloads.
        XCTAssertLessThan(light.count, 4)
        XCTAssertFalse(light.contains(tops.last!.sessionID))
        // Without the break, three light sessions in a row make the fourth the baseline.
        let steady = [100.0, 100, 100, 80, 80, 80, 80].enumerated().map { TopSet(sessionID: UUID(), date: start.addingTimeInterval(Double($0.offset) * 3 * 86_400), weight: $0.element, reps: 5) }
        XCTAssertEqual(TrainingData.lightSessions(steady), Set(steady[3...5].map(\.sessionID)))
    }

    func testRecordsFollowWeightEstimateAndRepRules() {
        // 185×5, then 190×5 (weight), 185×8 (estimate 234.3 over 221.7), 190×6 (reps at 190), 135×12 (nothing:
        // 135 was not used before), 135×13 (reps at 135).
        let sets: [(Double, Int)] = [(185, 5), (190, 5), (185, 8), (190, 6), (135, 12), (135, 13)]
        let (data, id) = liftHistory(sets.map { [(lb($0.0), $0.1, .working)] })
        let sessions = data.liftSessions(exerciseID: id)
        let records = TrainingData.liftRecords(sessions, exerciseID: id, mode: .strength)
        XCTAssertEqual(records.map(\.sessionID), [sessions[1].id, sessions[2].id, sessions[3].id, sessions[5].id])
        XCTAssertEqual(records.map(\.kind), [.weight, .estimatedMax, .reps, .reps])
        XCTAssertEqual(records[0].previous, lb(185), accuracy: 0.001)
        XCTAssertEqual(WeightUnit.lb.display(records[1].value), 234.33, accuracy: 0.01)
        XCTAssertEqual(WeightUnit.lb.display(records[1].previous), 221.67, accuracy: 0.01)
        XCTAssertEqual(records[2].value, 6); XCTAssertEqual(records[2].previous, 5)
        XCTAssertEqual(records[3].value, 13); XCTAssertEqual(records[3].previous, 12)
        // The first session is the baseline.
        XCTAssertTrue(TrainingData.liftRecords(Array(sessions.prefix(1)), exerciseID: id, mode: .strength).isEmpty)
        // A drop set never holds one, however heavy or long.
        let (drops, dropID) = liftHistory([[(100, 5, .working)], [(100, 5, .working), (120, 12, .drop)]])
        XCTAssertTrue(TrainingData.liftRecords(drops.liftSessions(exerciseID: dropID), exerciseID: dropID, mode: .strength).isEmpty)
        // More reps at body weight is a record without a weigh-in.
        let (chins, chinID) = liftHistory([[(nil, 11, .working)], [(nil, 12, .working)]], exercise: "Chin-up")
        let bodyweight = TrainingData.liftRecords(chins.liftSessions(exerciseID: chinID), exerciseID: chinID, mode: .bodyweight)
        XCTAssertEqual(bodyweight.map(\.kind), [.reps]); XCTAssertEqual(bodyweight.first?.value, 12)
        // The workout summary lists the same records.
        let summary = data.records(in: data.sessions[3])
        XCTAssertEqual(summary.map(\.kind), [.reps]); XCTAssertEqual(summary.first?.reps, 6)
    }

    func testChangeAndBestPointLeaveOutLightDays() {
        // 100 × 5, 110 × 5, a deload at 60 × 5, then 105 × 5: estimated 1RM from sets of 12 or fewer.
        let (data, id) = liftHistory([[(100, 5, .working)], [(110, 5, .working)], [(60, 5, .working)], [(105, 5, .working)]])
        let points = data.points(exerciseID: id, metric: .estimatedMax)
        let light = TrainingData.lightSessions(values: points.map { ($0.id, $0.date, $0.value) })
        XCTAssertEqual(light, [points[2].id])
        XCTAssertEqual(TrainingData.change(points, light: light) ?? 0, 5 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(TrainingData.bestPoint(points, light: light)?.id, points[1].id)
        // From the deload on, one regular point is too few for a change.
        XCTAssertNil(TrainingData.change(Array(points.suffix(2)), light: light))
        XCTAssertNil(TrainingData.change([]))
        // A later session that matches the best is the best.
        let (equal, other) = liftHistory([[(100, 5, .working)], [(110, 5, .working)], [(110, 5, .working)]])
        let matched = equal.points(exerciseID: other, metric: .estimatedMax)
        XCTAssertEqual(TrainingData.bestPoint(matched)?.id, matched[2].id)
        XCTAssertEqual(TrainingData.change(matched) ?? 0, matched[2].value - matched[0].value, accuracy: 0.001)
        // Most reps for a bodyweight lift: the difference in reps.
        let (chins, chinID) = liftHistory([[(nil, 8, .working), (nil, 6, .working)], [(nil, 10, .working)]], exercise: "Chin-up")
        XCTAssertEqual(TrainingData.change(chins.points(exerciseID: chinID, metric: .topReps)), 2)
    }

    func testDropAndMyoSetsCountAsTheSettingSays() throws {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        try data.start(routineID: day.id)
        var session = data.activeSession!; session.endedAt = session.startedAt
        session.exercises = [session.exercises[0]]
        // A top set with two drops, then a MYO activation with three minis.
        let kinds: [SetKind] = [.working, .drop, .drop, .myoActivation, .myoMini, .myoMini, .myoMini]
        let template = session.exercises[0].sets[0]
        session.exercises[0].sets = kinds.map { kind in
            var set = template; set.id = UUID(); set.plan.id = UUID(); set.plan.kind = kind
            set.completedAt = session.startedAt; set.weight = 100; set.reps = 5
            return set
        }
        data.sessions = [session]; data.activeSession = nil
        let muscle = data.muscles(of: session.exercises[0], exercise: data.exercise(session.exercises[0].exerciseID)).primary
        func direct() -> Double { data.muscleSummary().first { $0.name == muscle }!.directSets }
        XCTAssertEqual(direct(), 7)
        data.settings.clusterSets = .half
        XCTAssertEqual(direct(), 4.5)
        data.settings.clusterSets = .cluster
        XCTAssertEqual(direct(), 2)
        // A drop whose top set was skipped is its cluster's one set.
        var orphan = template; orphan.plan.kind = .drop; orphan.completedAt = session.startedAt
        XCTAssertEqual([orphan, orphan].countedSets(.cluster), 1)
        XCTAssertEqual([LoggedSet]().countedSets(.half), 0)
    }

    func testOncePerClusterCountsAClusterWhoseTopSetWasSkipped() throws {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        try data.start(routineID: day.id)
        var session = data.activeSession!; session.endedAt = session.startedAt
        session.exercises = [session.exercises[0]]
        // A top set and its drop, then a second top set skipped with its drop done.
        let template = session.exercises[0].sets[0]
        session.exercises[0].sets = [(SetKind.working, true), (.drop, true), (.working, false), (.drop, true)].map { kind, done in
            var set = template; set.id = UUID(); set.plan.id = UUID(); set.plan.kind = kind
            set.completedAt = done ? session.startedAt : nil; set.skipped = done ? nil : true; set.weight = 100; set.reps = 5
            return set
        }
        data.sessions = [session]; data.activeSession = nil
        let sets = session.exercises[0].sets
        XCTAssertEqual(sets.countedSets(.each), 3); XCTAssertEqual(sets.countedSets(.half), 2); XCTAssertEqual(sets.countedSets(.cluster), 2)
        data.settings.clusterSets = .cluster
        XCTAssertEqual(data.muscleCredits().first?.sets, 2)
    }

    func testRenamingAMuscleRelabelsItEverywhereAndMergingJoinsTwo() throws {
        var data = TrainingData()
        var raise = Exercise(name: "Lateral raise", muscle: "Delts"); raise.secondaryMuscles = ["Traps"]
        var press = Exercise(name: "Overhead press", muscle: "Shoulders"); press.secondaryMuscles = ["Delts", "Triceps"]
        data.exercises = [raise, press]
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func logged(_ exercise: Exercise) -> SessionExercise {
            let plan = Variant(exerciseID: exercise.id, label: "Day")
            data.variants.append(plan)
            var item = SessionExercise(variant: plan, exercise: exercise)
            item.sets = [LoggedSet(plan: SetPlan(reps: 10, repCeiling: nil), variant: plan)]
            item.sets[0].completedAt = start; item.sets[0].reps = 10
            return item
        }
        data.sessions = [Session(name: "Shoulders", startedAt: start, endedAt: start, exercises: [logged(raise), logged(raise), logged(press)])]
        data.moveMuscle("Delts", to: "Arms")
        data.settings.setMuscleTarget(MuscleTarget(low: 6, high: 12), for: "Delts")
        let before = data

        // A new name: every mention follows, and the logged workouts with them, with its area and target.
        let rename = try XCTUnwrap(data.renameMuscle("Delts", to: " side delts "))
        XCTAssertFalse(rename.merged)
        XCTAssertEqual(data.exercise(raise.id)?.muscle, "Side Delts")
        XCTAssertEqual(data.exercise(press.id)?.secondaryMuscles, ["Side Delts", "Triceps"])
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Side Delts"), "Arms")
        XCTAssertEqual(data.settings.muscleTarget(for: "Side Delts"), MuscleTarget(low: 6, high: 12))
        XCTAssertNil(data.muscleSummary().first { $0.name == "Delts" })
        XCTAssertEqual(data.muscleSummary().first { $0.name == "Side Delts" }?.directSets, 2)
        XCTAssertNoThrow(try data.validated())
        data.undoRename(rename)
        XCTAssertEqual(data, before)

        // A name in use: the two become one, keeping that muscle's own area and target.
        let merge = try XCTUnwrap(data.renameMuscle("Delts", to: "Shoulders"))
        XCTAssertTrue(merge.merged)
        XCTAssertEqual(data.exercise(press.id)?.muscle, "Shoulders")
        XCTAssertEqual(data.exercise(press.id)?.secondaryMuscles, ["Triceps"])
        XCTAssertEqual(data.settings.muscleTarget(for: "Shoulders"), .standard)
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Shoulders"), "Shoulders")
        XCTAssertNil(data.settings.muscleAreas)
        XCTAssertEqual(data.muscleSummary().first { $0.name == "Shoulders" }?.directSets, 3)
        data.undoRename(merge)
        XCTAssertEqual(data, before)

        // Nothing to do: the same name, an empty one, or a muscle nothing names.
        XCTAssertNil(data.renameMuscle("Delts", to: "delts"))
        XCTAssertNil(data.renameMuscle("Delts", to: "  "))
        XCTAssertNil(data.renameMuscle("Calves", to: "Lower legs"))
    }

    func testStress_muscles_renameCollapsesInternalSpacesSoItMergesWithTheSameMuscle() throws {
        var data = TrainingData()
        let raise = Exercise(name: "Lateral raise", muscle: "Delts"), cable = Exercise(name: "Cable raise", muscle: "Side Delts")
        data.exercises = [raise, cable]
        // Two spaces typed or pasted name the muscle already in use, so the two become one row.
        let rename = try XCTUnwrap(data.renameMuscle("Delts", to: "side  delts"))
        XCTAssertTrue(rename.merged)
        XCTAssertEqual(data.exercise(raise.id)?.muscle, "Side Delts")
        XCTAssertEqual(data.musclesInUse(), ["Side Delts"])
        // A name saved with a run of spaces reads as the same muscle.
        data.exercises[1].muscle = "Side \t Delts"
        XCTAssertEqual(data.musclesInUse(), ["Side Delts"])
        XCTAssertEqual(MuscleGroups.clean("  rear   delts "), "Rear Delts")
    }

    func testStress_muscles_undoKeepsAnExercisePrimaryMuscleChangedAfterTheRename() throws {
        var data = TrainingData()
        let raise = Exercise(name: "Lateral raise", muscle: "Delts")
        var press = Exercise(name: "Overhead press", muscle: "Delts"); press.secondaryMuscles = ["Triceps"]
        var row = Exercise(name: "Upright row", muscle: "Traps"); row.secondaryMuscles = ["Delts", "Biceps"]
        data.exercises = [raise, press, row]
        let rename = try XCTUnwrap(data.renameMuscle("Delts", to: "Side Delts"))
        // With the pill still up, the press is given Chest and the row's secondary muscles are edited.
        data.exercises[1].muscle = "Chest"
        data.exercises[2].secondaryMuscles = ["Side Delts", "Forearms"]
        data.undoRename(rename)
        XCTAssertEqual(data.exercise(press.id)?.muscle, "Chest")
        XCTAssertEqual(data.exercise(press.id)?.secondaryMuscles, ["Triceps"])
        XCTAssertEqual(data.exercise(row.id)?.secondaryMuscles, ["Side Delts", "Forearms"])
        XCTAssertEqual(data.exercise(row.id)?.muscle, "Traps")
        // What was left as the rename made it goes back.
        XCTAssertEqual(data.exercise(raise.id)?.muscle, "Delts")
    }

    func testStress_muscles_undoLeavesAnUnrelatedMuscleTargetAlone() throws {
        var data = TrainingData()
        data.exercises = [Exercise(name: "Lateral raise", muscle: "Delts"), Exercise(name: "Pulldown", muscle: "Lats")]
        data.settings.setMuscleTarget(MuscleTarget(low: 6, high: 12), for: "Delts")
        data.moveMuscle("Delts", to: "Arms")
        let rename = try XCTUnwrap(data.renameMuscle("Delts", to: "Side Delts"))
        // Lats is given a target and moved while the pill is up; Undo puts Delts back and leaves Lats as set.
        data.settings.setMuscleTarget(MuscleTarget(low: 8, high: 16), for: "Lats")
        data.moveMuscle("Lats", to: "Shoulders")
        data.undoRename(rename)
        XCTAssertEqual(data.settings.muscleTarget(for: "Lats"), MuscleTarget(low: 8, high: 16))
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Lats"), "Shoulders")
        XCTAssertEqual(data.settings.muscleTarget(for: "Delts"), MuscleTarget(low: 6, high: 12))
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Delts"), "Arms")
        XCTAssertFalse(data.settings.hasOwnMuscleTarget("Side Delts"))
        XCTAssertNil(data.settings.muscleAreaMap.moved[ExerciseCategory.key("Side Delts")])
    }

    func testABlankSecondaryMuscleNamesNoMuscle() throws {
        // A file's "Triceps|" or "Triceps||Biceps" leaves blank entries: import drops them and trims the rest.
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        let exerciseID = data.variant(day.slots[0].variantID)!.exerciseID
        let e = data.exercises.firstIndex { $0.id == exerciseID }!
        data.exercises[e].secondaryMuscles = ["Triceps", "", " Biceps "]
        XCTAssertEqual(try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content.exercise(exerciseID)?.secondaryMuscles, ["Triceps", "Biceps"])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        XCTAssertEqual(try HistoryCSV.decode(HistoryCSV.export(data)).content.sessions[0].exercises[0].secondaryMuscles, ["Triceps", "Biceps"])
        // One already saved is no muscle, rather than half a set of Other.
        let logged = data.sessions[0].exercises[0]
        XCTAssertEqual(data.muscles(of: logged, exercise: data.exercise(logged.exerciseID)).secondary, ["Triceps", "Biceps"])
        var library = TrainingData()
        var press = Exercise(name: "Press", muscle: "Chest"); press.secondaryMuscles = ["Triceps", " "]
        library.exercises = [press]
        XCTAssertEqual(library.musclesInUse(), ["Chest", "Triceps"])
        // Renaming Other names the exercise whose muscle is Other, never the blank entry.
        let neck = Exercise(name: "Neck curl", muscle: "Other")
        library.exercises.append(neck)
        let before = library
        let rename = try XCTUnwrap(library.renameMuscle("Other", to: "Neck"))
        XCTAssertEqual(library.exercise(neck.id)?.muscle, "Neck")
        XCTAssertEqual(library.exercise(press.id)?.secondaryMuscles, ["Triceps", " "])
        XCTAssertEqual(library.musclesInUse(), ["Chest", "Triceps", "Neck"])
        library.undoRename(rename)
        XCTAssertEqual(library, before)
    }

    func testAMuscleTakesItsOwnTargetOrNone() {
        var settings = Settings()
        // A muscle with no default target gets one, and clearing it leaves nothing stored.
        XCTAssertNil(settings.muscleTarget(for: "Lower Back"))
        settings.setMuscleTarget(MuscleTarget(low: 8, high: 14), for: "Lower Back")
        XCTAssertEqual(settings.muscleTarget(for: "lower back"), MuscleTarget(low: 8, high: 14))
        settings.setMuscleTarget(nil, for: "Lower Back")
        XCTAssertNil(settings.muscleTarget(for: "Lower Back"))
        XCTAssertNil(settings.muscleTargets)
        // A muscle with the default keeps an explicit none, and Use Default brings the default back.
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        settings.setMuscleTarget(nil, for: "Chest")
        XCTAssertNil(settings.muscleTarget(for: "Chest"))
        XCTAssertTrue(settings.hasOwnMuscleTarget("Chest"))
        settings.useDefaultMuscleTarget(for: "Chest")
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        XCTAssertFalse(settings.hasOwnMuscleTarget("Chest"))
        // Two typed ends are saved in order and within 0 to 100; one end alone, or none, still makes sense.
        XCTAssertEqual(MuscleTarget(typedLow: 14, typedHigh: 8), MuscleTarget(low: 8, high: 14))
        XCTAssertEqual(MuscleTarget(typedLow: 6, typedHigh: 400), MuscleTarget(low: 6, high: 100))
        XCTAssertEqual(MuscleTarget(typedLow: 12, typedHigh: nil), MuscleTarget(low: 12, high: 12))
        XCTAssertEqual(MuscleTarget(typedLow: nil, typedHigh: 9), MuscleTarget(low: 0, high: 9))
        XCTAssertNil(MuscleTarget(typedLow: nil, typedHigh: nil)); XCTAssertNil(MuscleTarget(typedLow: 0, typedHigh: 0))
        XCTAssertTrue(settings.muscleTargetsAreValid)
    }

    func testVolumeTargetsAreKeptInKilogramsApartFromSetTargets() throws {
        var settings = Settings()
        // Volume has no default: a main muscle with a set target has no volume target until one is set.
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        XCTAssertNil(settings.muscleVolumeTarget(for: "Chest"))
        // Typed in pounds, kept in kilograms, and shown again in either unit to the whole number.
        let typed = try XCTUnwrap(MuscleTarget(typedLow: 12_000, typedHigh: 8000, limit: WeightUnit.lb.display(MuscleTarget.volumeLimit)))
        XCTAssertEqual(typed, MuscleTarget(low: 8000, high: 12_000))
        settings.setMuscleVolumeTarget(typed.kilograms(from: .lb), for: "chest")
        let kept = try XCTUnwrap(settings.muscleVolumeTarget(for: "Chest"))
        XCTAssertEqual(kept.low, 3628.73896, accuracy: 0.0001)
        XCTAssertEqual(kept.high, 5443.10844, accuracy: 0.0001)
        XCTAssertEqual(kept.shown(in: .lb), MuscleTarget(low: 8000, high: 12_000))
        XCTAssertEqual(kept.shown(in: .kg), MuscleTarget(low: 3629, high: 5443))
        XCTAssertEqual(MuscleTarget(low: 4000, high: 6000).kilograms(from: .kg), MuscleTarget(low: 4000, high: 6000))
        // A typed end past the limit is kept at it, in either unit.
        XCTAssertEqual(MuscleTarget(low: 0, high: 3_000_000).kilograms(from: .lb).high, MuscleTarget.volumeLimit)
        // The set targets are untouched, and the other way round.
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        XCTAssertNil(settings.muscleTargets)
        settings.setMuscleTarget(MuscleTarget(low: 8, high: 12), for: "Chest")
        XCTAssertEqual(settings.muscleVolumeTarget(for: "Chest"), kept)
        // An area keeps its own, apart from its set target and from a muscle of its name; only the screen's areas take one.
        settings.setAreaVolumeTarget(MuscleTarget(low: 9000, high: 15_000), for: "Chest")
        XCTAssertEqual(settings.areaVolumeTarget(for: "Chest"), MuscleTarget(low: 9000, high: 15_000))
        XCTAssertNil(settings.areaTarget(for: "Chest"))
        XCTAssertEqual(settings.muscleVolumeTarget(for: "Chest"), kept)
        settings.setAreaVolumeTarget(MuscleTarget(low: 100, high: 200), for: "Neck")
        XCTAssertNil(settings.areaVolumeTarget(for: "Neck"))
        XCTAssertTrue(settings.volumeTargetsAreValid)
        // No Target, or 0 to 0, leaves nothing stored.
        settings.setMuscleVolumeTarget(nil, for: "Chest")
        settings.setAreaVolumeTarget(.noTarget, for: "Chest")
        XCTAssertNil(settings.muscleVolumeTarget(for: "Chest"))
        XCTAssertNil(settings.muscleVolumeTargets)
        XCTAssertNil(settings.areaVolumeTargets)

        // A volume target may reach past 100, which a set target may not; out of order, past the limit, or on a name
        // that is no area, it fails validation.
        var data = TrainingData.starter()
        data.settings.muscleVolumeTargets = ["chest": MuscleTarget(low: 5000, high: 4000)]
        XCTAssertThrowsError(try data.validated())
        data.settings.muscleVolumeTargets = ["chest": MuscleTarget(low: 5000, high: MuscleTarget.volumeLimit + 1)]
        XCTAssertThrowsError(try data.validated())
        data.settings.muscleVolumeTargets = nil
        data.settings.areaVolumeTargets = ["Neck": MuscleTarget(low: 100, high: 200)]
        XCTAssertThrowsError(try data.validated())
        data.settings.muscleVolumeTargets = ["chest": MuscleTarget(low: 4000, high: 6000)]
        data.settings.areaVolumeTargets = ["Legs": MuscleTarget(low: 10_000, high: 16_000)]
        XCTAssertNoThrow(try data.validated())

        // Settings saved by Builds 44 and 45 have no volume targets and read with none; saved ones read back.
        let plain = String(decoding: try LocalRepository.encode(TrainingData.starter()), as: UTF8.self)
        XCTAssertFalse(plain.contains("VolumeTargets"))
        let old = try LocalRepository.decode(Data(plain.utf8)).settings
        XCTAssertNil(old.muscleVolumeTargets); XCTAssertNil(old.areaVolumeTargets)
        let read = try LocalRepository.decode(LocalRepository.encode(data)).settings
        XCTAssertEqual(read.muscleVolumeTarget(for: "Chest"), MuscleTarget(low: 4000, high: 6000))
        XCTAssertEqual(read.areaVolumeTarget(for: "Legs"), MuscleTarget(low: 10_000, high: 16_000))
        // Those builds decode settings as this one does, skipping keys they do not know, so a library with volume
        // targets still opens there: a key this build does not know reads the same way here.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: LocalRepository.encode(data)) as? [String: Any])
        var saved = try XCTUnwrap(object["settings"] as? [String: Any])
        saved["aLaterBuildsTargets"] = ["chest": ["low": 1, "high": 2]]
        object["settings"] = saved
        XCTAssertEqual(try LocalRepository.decode(JSONSerialization.data(withJSONObject: object)).settings, data.settings)
    }

    func testAVolumeTargetGoesWithARenamedMuscleAndUndoPutsItBack() throws {
        var data = TrainingData()
        let curl = Exercise(name: "Curl", muscle: "Biceps"), pushdown = Exercise(name: "Pushdown", muscle: "Triceps")
        data.exercises = [curl, pushdown]
        data.settings.setMuscleVolumeTarget(MuscleTarget(low: 2000, high: 3000), for: "Biceps")
        data.settings.setMuscleVolumeTarget(MuscleTarget(low: 1500, high: 2500), for: "Triceps")
        let before = data
        // A new name takes the old one's volume target.
        let rename = try XCTUnwrap(data.renameMuscle("Biceps", to: "Biceps brachii"))
        XCTAssertEqual(data.settings.muscleVolumeTarget(for: "Biceps Brachii"), MuscleTarget(low: 2000, high: 3000))
        XCTAssertNil(data.settings.muscleVolumeTarget(for: "Biceps"))
        XCTAssertNoThrow(try data.validated())
        data.undoRename(rename)
        XCTAssertEqual(data, before)
        // A name in use keeps its own.
        let merge = try XCTUnwrap(data.renameMuscle("Biceps", to: "Triceps"))
        XCTAssertTrue(merge.merged)
        XCTAssertEqual(data.settings.muscleVolumeTarget(for: "Triceps"), MuscleTarget(low: 1500, high: 2500))
        XCTAssertNil(data.settings.muscleVolumeTarget(for: "Biceps"))
        data.undoRename(merge)
        XCTAssertEqual(data, before)
    }

    func testAnAreaTakesItsOwnTargetApartFromTheMuscleOfItsName() throws {
        var settings = Settings()
        // An area has no target until one is set, and no default to fall back to.
        XCTAssertNil(settings.areaTarget(for: "Legs"))
        settings.setAreaTarget(MuscleTarget(low: 30, high: 40), for: "Legs")
        XCTAssertEqual(settings.areaTarget(for: "Legs"), MuscleTarget(low: 30, high: 40))
        settings.setAreaTarget(.noTarget, for: "Legs")
        XCTAssertNil(settings.areaTarget(for: "Legs"))
        XCTAssertNil(settings.areaTargets)
        // The Chest area and the Chest muscle each keep their own.
        settings.setAreaTarget(MuscleTarget(low: 12, high: 16), for: "Chest")
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        settings.setMuscleTarget(MuscleTarget(low: 8, high: 10), for: "Chest")
        XCTAssertEqual(settings.areaTarget(for: "Chest"), MuscleTarget(low: 12, high: 16))
        settings.setMuscleTarget(nil, for: "Chest")
        XCTAssertNil(settings.muscleTarget(for: "Chest"))
        XCTAssertEqual(settings.areaTarget(for: "Chest"), MuscleTarget(low: 12, high: 16))
        settings.setAreaTarget(nil, for: "Chest")
        XCTAssertNil(settings.areaTargets)
        XCTAssertTrue(settings.hasOwnMuscleTarget("Chest"))
        // Only the Muscles screen's areas, Other included, take one.
        settings.setAreaTarget(MuscleTarget(low: 4, high: 8), for: "Neck")
        XCTAssertNil(settings.areaTargets)
        settings.setAreaTarget(MuscleTarget(low: 4, high: 8), for: "Other")
        XCTAssertEqual(settings.areaTarget(for: "Other"), MuscleTarget(low: 4, high: 8))
        XCTAssertTrue(settings.areaTargetsAreValid)

        // A target out of order or range, or on a name that is no area, fails validation as a muscle's does.
        var data = TrainingData.starter()
        data.settings.areaTargets = ["Back": MuscleTarget(low: 20, high: 10)]
        XCTAssertThrowsError(try data.validated())
        data.settings.areaTargets = ["Back": MuscleTarget(low: 10, high: 120)]
        XCTAssertThrowsError(try data.validated())
        data.settings.areaTargets = ["Neck": MuscleTarget(low: 4, high: 8)]
        XCTAssertThrowsError(try data.validated())
        data.settings.areaTargets = ["Arms": MuscleTarget(low: 12, high: 18)]
        XCTAssertNoThrow(try data.validated())
        // Settings saved by Builds 42 to 44 have no area targets and read with none; a saved one reads back.
        let plain = String(decoding: try LocalRepository.encode(TrainingData.starter()), as: UTF8.self)
        XCTAssertFalse(plain.contains("areaTargets"))
        XCTAssertNil(try LocalRepository.decode(Data(plain.utf8)).settings.areaTargets)
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).settings.areaTarget(for: "Arms"), MuscleTarget(low: 12, high: 18))

        // An area's name is fixed: renaming, merging, or moving a muscle in it leaves its target as set.
        var library = TrainingData()
        let curl = Exercise(name: "Curl", muscle: "Biceps"), pushdown = Exercise(name: "Pushdown", muscle: "Triceps")
        library.exercises = [curl, pushdown]
        library.settings.setAreaTarget(MuscleTarget(low: 14, high: 20), for: "Arms")
        let arms = library.settings.areaTargets
        let rename = try XCTUnwrap(library.renameMuscle("Biceps", to: "Biceps brachii"))
        let merge = try XCTUnwrap(library.renameMuscle("Triceps", to: "Biceps Brachii"))
        XCTAssertTrue(merge.merged)
        library.moveMuscle("Biceps Brachii", to: "Other")
        XCTAssertEqual(library.settings.areaTargets, arms)
        library.moveMuscle("Biceps Brachii", to: "Arms")
        library.undoRename(merge); library.undoRename(rename)
        XCTAssertEqual(library.exercise(curl.id)?.muscle, "Biceps")
        XCTAssertEqual(library.settings.areaTargets, arms)
        // A muscle given the area's own name keeps a target apart from it.
        let named = try XCTUnwrap(library.renameMuscle("Triceps", to: "Arms"))
        library.settings.setMuscleTarget(MuscleTarget(low: 6, high: 9), for: "Arms")
        XCTAssertEqual(library.settings.areaTarget(for: "Arms"), MuscleTarget(low: 14, high: 20))
        library.undoRename(named)
        XCTAssertEqual(library.settings.areaTargets, arms)
    }

    func testALoggedExerciseCountsTowardItsCurrentMuscles() {
        var data = TrainingData.starter()
        let squat = data.exercises.first { $0.name == "Squat" }!
        var item = SessionExercise(variant: Variant(exerciseID: squat.id, label: "Legs"), exercise: squat)
        item.muscle = "Legs"; item.secondaryMuscles = ["Glutes"]
        let index = data.exercises.firstIndex { $0.id == squat.id }!
        func muscles() -> (primary: String, secondary: [String]) { data.muscles(of: item, exercise: data.exercise(item.exerciseID)) }
        // A finer muscle inside the group.
        data.exercises[index].muscle = "Quadriceps"; data.exercises[index].secondaryMuscles = ["Glutes", "Hamstrings"]
        XCTAssertEqual(muscles().primary, "Quadriceps")
        XCTAssertEqual(muscles().secondary, ["Glutes", "Hamstrings"])
        // A correction to another area, and secondary muscles cleared.
        item.muscle = "Chest"; data.exercises[index].muscle = "Shoulders"; data.exercises[index].secondaryMuscles = nil
        XCTAssertEqual(muscles().primary, "Shoulders")
        XCTAssertEqual(muscles().secondary, [])
        // An exercise gone from the library keeps what the workout recorded.
        data.exercises.remove(at: index)
        XCTAssertEqual(muscles().primary, "Chest")
        XCTAssertEqual(muscles().secondary, ["Glutes"])
    }

    func testRelabelingAnExerciseMovesItsWholeHistoryToOneMuscle() throws {
        // Lat pulldown logged under Back twice, then relabeled Lats: one Lats row, no Back row left behind.
        var data = TrainingData()
        let pulldown = Exercise(name: "Lat pulldown", muscle: "Back", mode: .strength)
        data.exercises = [pulldown]; data.variants = [Variant.standard(for: pulldown, label: "Standard")]
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for day in [0, 7] {
            var item = SessionExercise(variant: data.variants[0], exercise: pulldown)
            let at = start.addingTimeInterval(Double(day) * 86_400)
            item.sets[0].weight = 100; item.sets[0].reps = 10; item.sets[0].completedAt = at
            data.sessions.append(Session(name: "Pull", startedAt: at, endedAt: at.addingTimeInterval(1800), exercises: [item]))
        }
        data.exercises[0].muscle = "Lats"
        XCTAssertNoThrow(try data.validated())
        let summary = data.muscleSummary()
        XCTAssertEqual(summary.map(\.name), ["Lats"])
        XCTAssertEqual(summary.first?.directSets, 2)
    }

    func testSaveAllToPlanSavesEveryExerciseInTheDay() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1]
        // Today: a heavier first set, a swap for the second exercise, and an exercise added at the end.
        let working = try XCTUnwrap(first.sets.first { $0.plan.kind == .working && $0.plan.load == .working })
        try data.setLoggedWeight(77, exerciseID: first.id, setID: working.id)
        let swapIn = try XCTUnwrap(data.exercises.first { $0.mode == second.mode && $0.id != second.exerciseID && !data.activeSession!.exercises.map(\.exerciseID).contains($0.id) })
        try data.substitute(sessionExerciseID: second.id, with: swapIn.id, future: false)
        let extra = try XCTUnwrap(data.exercises.first { $0.mode == .strength && !data.activeSession!.exercises.map(\.exerciseID).contains($0.id) })
        try data.addExerciseToSession(extra.id)
        let slots = data.routines.first { $0.id == day.id }!.slots.count
        try data.saveSessionPlans()
        let saved = data.routines.first { $0.id == day.id }!
        let planned = saved.slots.compactMap { data.variant($0.variantID)?.exerciseID }
        XCTAssertEqual(saved.slots.count, slots + 1)
        XCTAssertEqual(planned.last, extra.id)
        XCTAssertTrue(planned.contains(swapIn.id))
        XCTAssertFalse(planned.contains(second.exerciseID))
        XCTAssertEqual(data.variant(first.variantID)?.sets.first { $0.id == working.plan.id }?.weightOverride ?? data.variant(first.variantID)?.workingWeight, 77)
        // Every exercise in the workout now points at a slot of the day.
        XCTAssertTrue(data.activeSession!.exercises.allSatisfy { item in saved.slots.contains { $0.id == item.slotID } })
    }

    func testTheNextWorkoutStartsAtTheWeightLastLifted() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].workingWeight = 100
        data.variants[v].progression.mode = .double
        data.variants[v].sets = [SetPlan(reps: 6, repCeiling: 8), SetPlan(reps: 6, repCeiling: 8)]
        func workout(weight: Double?, reps: Int) throws {
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            if let weight { try data.setLoggedWeight(weight, exerciseID: item.id, setID: item.sets[0].id) }
            for set in data.activeSession!.exercises[0].sets {
                let s = data.activeSession!.exercises[0].sets.firstIndex { $0.id == set.id }!
                data.activeSession!.exercises[0].sets[s].reps = reps
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            try data.finish()
        }
        // Lifted 110 where 100 was planned: the next workout starts at 110.
        try workout(weight: 110, reps: 6)
        XCTAssertEqual(data.variants[v].workingWeight, 110)
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [110, 110])
        data.activeSession = nil
        // At the planned weight, progression still decides: the top of the range adds the increment.
        try workout(weight: nil, reps: 8)
        XCTAssertEqual(data.variants[v].workingWeight, 110 + data.variants[v].progression.increment, accuracy: 0.0001)
    }

    func testABackOffDoneAfterASkippedTopSetLeavesThePlansWeightsAlone() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        var top = SetPlan(reps: 5, repCeiling: nil); top.weightOverride = 100
        var backOff = SetPlan(reps: 8, repCeiling: nil); backOff.weightOverride = 80
        data.variants[v].workingWeight = 100
        data.variants[v].sets = [top, backOff, SetPlan(reps: 8, repCeiling: nil)]
        func complete(_ sets: [LoggedSet]) throws {
            for set in sets { try data.toggleSet(exerciseID: data.activeSession!.exercises[0].id, setID: set.id) }
            try data.finish()
        }
        // The top set is left unchecked and the back-offs are done as planned: 80 is not the working weight.
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 80, 80])
        try complete(Array(data.activeSession!.exercises[0].sets.dropFirst()))
        XCTAssertEqual(data.variants[v].resolvedWeights, [100, 80, 80])
        // The same with the top set taken out of today's workout.
        try data.start(routineID: day.id)
        data.activeSession!.exercises[0].sets.removeFirst()
        try complete(data.activeSession!.exercises[0].sets)
        XCTAssertEqual(data.variants[v].resolvedWeights, [100, 80, 80])
        // A set that follows the working weight still moves it when the first set was skipped.
        data.variants[v].sets = [SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil)]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[1].id)
        try complete([item.sets[1]])
        XCTAssertEqual(data.variants[v].resolvedWeights, [110, 110])
    }

    func testSetsWithTheirOwnWeightKeepTheWeightTheyWereDoneAt() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        func plan() { data.variants[v].workingWeight = 100; data.variants[v].sets = (0..<3).map { _ in var set = SetPlan(reps: 8, repCeiling: nil); set.weightOverride = 100; return set } }
        // Each set has its own 100. The first is done at 110 and the others at 100, as they were entered.
        plan()
        try data.start(routineID: day.id)
        var item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [110, 100, 100])
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.variants[v].resolvedWeights, [110, 100, 100])
        // Sets not done today follow the working weight, as they did.
        plan()
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        XCTAssertEqual(data.variants[v].resolvedWeights, [110, 110, 110])
    }

    func testEachDayKeepsItsOwnWeightsAndSetsForTheSameExercise() throws {
        var data = TrainingData.starter()
        let dayA = data.dayTemplates[0]
        let a = data.variants.firstIndex { $0.id == dayA.slots[0].variantID }!
        data.variants[a].workingWeight = 100
        data.variants[a].sets = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil)]
        // Day B does the same exercise on its own plan: lighter, for 10s, with two sets.
        let planB = data.copyPlan(data.variants[a], label: "Day B") { plan in
            plan.workingWeight = 70; plan.sets = [SetPlan(reps: 10, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil)]
        }
        var dayB = Routine(name: "Day B"); dayB.slots = [RoutineSlot(variantID: planB)]
        data.routines.append(dayB)
        // Day A is done heavier.
        try data.start(routineID: dayA.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[0].id)
        for set in data.activeSession!.exercises[0].sets {
            let s = data.activeSession!.exercises[0].sets.firstIndex { $0.id == set.id }!
            data.activeSession!.exercises[0].sets[s].reps = 5
            try data.toggleSet(exerciseID: item.id, setID: set.id)
        }
        try data.finish()
        // Day A starts at what it lifted; Day B keeps its own weight, reps, and set count.
        try data.start(routineID: dayA.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [110, 110, 110])
        data.activeSession = nil
        try data.start(routineID: dayB.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [70, 70])
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.reps), [10, 10])
        XCTAssertEqual(data.variant(planB)?.workingWeight, 70)
        // Day A's sets and targets are its own and unchanged by the carry-over.
        XCTAssertEqual(data.variants[a].sets.map(\.reps), [5, 5, 5])
        XCTAssertNotEqual(data.variants[a].id, planB)
    }

    func testRampedSetsFixedLoadsAndAddedWeightStartWhereTheyWereLifted() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        data.variants[v].workingWeight = 100
        var fixed = SetPlan(load: .fixed, reps: 10, repCeiling: nil); fixed.fixedWeight = 60
        data.variants[v].sets = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil), fixed]
        // Ramped 100, 105, 110 with the first as planned, and the fixed set done at 65.
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(105, exerciseID: item.id, setID: item.sets[1].id)
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[2].id)
        try data.setLoggedWeight(65, exerciseID: item.id, setID: item.sets[3].id)
        for set in data.activeSession!.exercises[0].sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.variants[v].resolvedWeights, [100, 105, 110, 65])
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 105, 110, 65])
        // A weight typed on the first set next time still flows down to the sets that followed it.
        XCTAssertNil(data.variants[v].sets[0].weightOverride)
        data.activeSession = nil
        // A bodyweight lift done with 10 added starts with 10 added.
        let dip = try XCTUnwrap(data.exercises.first { $0.mode == .bodyweight })
        data.activeSession = Session(name: "Dips", startedAt: Date())
        try data.addExerciseToSession(dip.id)
        let dips = data.activeSession!.exercises[0]
        try data.setLoggedWeight(10, exerciseID: dips.id, setID: dips.sets[0].id)
        for set in data.activeSession!.exercises[0].sets {
            let s = data.activeSession!.exercises[0].sets.firstIndex { $0.id == set.id }!
            data.activeSession!.exercises[0].sets[s].reps = 8
            try data.toggleSet(exerciseID: dips.id, setID: set.id)
        }
        try data.finish()
        let plan = try XCTUnwrap(data.variant(dips.variantID))
        XCTAssertEqual(plan.sets.first?.load, .fixed)
        XCTAssertEqual(plan.sets.first?.fixedWeight ?? 0, 10, accuracy: 0.0001)
    }

    func testBodyWeightRatioDividesEstimatesByTheWeighInAtEachWorkout() throws {
        var data = TrainingData.starter()
        let squat = try XCTUnwrap(data.exercises.first { $0.name == "Squat" })
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        func workout(_ day: Double, weight: Double) throws {
            let begun = start.addingTimeInterval(day * 86_400)
            data.activeSession = Session(name: "Legs", startedAt: begun)
            try data.addExerciseToSession(squat.id)
            let item = data.activeSession!.exercises[0]
            for set in item.sets {
                let index = data.activeSession!.exercises[0].sets.firstIndex { $0.id == set.id }!
                data.activeSession!.exercises[0].sets[index].plan.kind = .working
                data.activeSession!.exercises[0].sets[index].weight = weight
                data.activeSession!.exercises[0].sets[index].reps = 1
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            try data.finish(now: begun.addingTimeInterval(1800))
        }
        try workout(0, weight: 120)
        XCTAssertTrue(data.points(exerciseID: squat.id, metric: .bodyWeightRatio).isEmpty)
        try workout(10, weight: 130)
        // A weigh-in on day 5, between the first two workouts, then a lighter one on day 15.
        try data.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(5 * 86_400), kilograms: 80))
        try workout(20, weight: 140)
        try data.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(15 * 86_400), kilograms: 70))
        let ratios = data.points(exerciseID: squat.id, metric: .bodyWeightRatio).map { ($0.value * 1000).rounded() / 1000 }
        let estimates = data.points(exerciseID: squat.id, metric: .estimatedMax).map(\.value)
        XCTAssertEqual(estimates.count, 3)
        // The workout before any weigh-in uses the first; later ones use the weigh-in in effect.
        XCTAssertEqual(ratios, [estimates[0] / 80, estimates[1] / 80, estimates[2] / 70].map { ($0 * 1000).rounded() / 1000 })
    }

    func testEveryMuscleCountsInOneBroadArea() {
        let expected: [(String, String)] = [
            ("Biceps", "Arms"), ("Bicep", "Arms"), ("Triceps", "Arms"), ("tricep", "Arms"), ("Forearms", "Arms"), ("Arms", "Arms"),
            ("Quadriceps", "Legs"), ("Quads", "Legs"), ("Hamstrings", "Legs"), ("Glutes", "Legs"), ("Calves", "Legs"),
            ("Adductors", "Legs"), ("Abductors", "Legs"), ("Hip flexors", "Legs"), ("Legs", "Legs"),
            ("Chest", "Chest"), ("Upper chest", "Chest"), ("Pecs", "Chest"),
            ("Shoulders", "Shoulders"), ("Lateral delts", "Shoulders"), ("Front delts", "Shoulders"), ("Delts", "Shoulders"),
            ("Rear delts", "Back"), ("Posterior deltoid", "Back"), ("Rear shoulders", "Back"),
            ("Back", "Back"), ("Lats", "Back"), ("Latissimus dorsi", "Back"), ("Lower back", "Back"), ("Traps", "Back"),
            ("Core", "Core"), ("Abs", "Core"), ("Obliques", "Core"),
            ("Full Body", "Other"), ("Cardio", "Other"), ("Other", "Other")]
        for (muscle, area) in expected { XCTAssertEqual(MuscleGroups.area(of: muscle), area) }
        XCTAssertEqual(MuscleGroups.clean(" bicep "), "Biceps")
        XCTAssertEqual(MuscleGroups.clean("Quads"), "Quadriceps")
        XCTAssertEqual(MuscleGroups.clean("rear delts"), "Rear Delts")
        XCTAssertEqual(MuscleGroups.clean(""), "Other")
        // Back and Shoulders open into their parts as Legs and Arms do; each part counts in its area and is offered
        // when an exercise's muscles are picked.
        let parents = ["Legs": ["Quadriceps", "Hamstrings", "Glutes", "Calves", "Adductors", "Abductors"], "Arms": ["Biceps", "Triceps", "Forearms"],
                       "Back": ["Lats", "Upper Back", "Rear Delts", "Traps", "Lower Back"], "Shoulders": ["Front Delts", "Side Delts"]]
        let parts = parents.flatMap { area, parts in parts.map { (area, $0) } }
        XCTAssertEqual(parts.filter { MuscleGroups.area(of: $0.1) != $0.0 || MuscleGroups.clean($0.1) != $0.1 }.map(\.1), [])
        XCTAssertEqual(parts.filter { !ExerciseCategory.muscle.defaults.contains($0.1) }.map(\.1), [])
        // A part named in the singular or by another common name is the same muscle.
        for (typed, muscle) in [("rear delt", "Rear Delts"), ("Rear deltoid", "Rear Delts"), ("posterior delts", "Rear Delts"),
                                ("side delt", "Side Delts"), ("Lateral delts", "Side Delts"), ("front delt", "Front Delts"),
                                ("anterior deltoid", "Front Delts"), ("Lat", "Lats"), ("lats", "Lats"), ("Latissimus dorsi", "Lats"),
                                ("upper back", "Upper Back"), ("lower  back", "Lower Back"), ("trap", "Traps")] {
            XCTAssertEqual(MuscleGroups.clean(typed), muscle)
        }
        // The parts that rows, raises, and flys train take the default target; those presses, hinges, and shrugs
        // already work hard do not.
        XCTAssertEqual(["Lats", "Upper Back", "Side Delts", "Rear Delts", "Traps", "Lower Back", "Front Delts"].filter(MuscleGroups.targeted.contains),
                       ["Lats", "Upper Back", "Side Delts", "Rear Delts"])
        XCTAssertEqual(Settings().muscleTarget(for: "Rear Delts"), .standard)
        XCTAssertNil(Settings().muscleTarget(for: "Front Delts"))
    }

    func testStarterMusclesAreRefinedOnceAndOnlyWhereUntouched() {
        var data = TrainingData.starter()
        XCTAssertEqual(data.settings.muscleRevision, 2)
        XCTAssertEqual(data.exercises.first { $0.name == "Squat" }?.muscle, "Quadriceps")
        XCTAssertFalse(data.exercises.contains { $0.muscle == "Legs" || $0.muscle == "Arms" })
        // An older library: Squat still on Legs, and a lifter's own choices.
        func set(_ name: String, _ muscle: String) { let i = data.exercises.firstIndex { $0.name == name }!; data.exercises[i].muscle = muscle; data.exercises[i].secondaryMuscles = nil }
        set("Squat", "Legs"); set("Front squat", "Glutes"); data.settings.muscleRevision = nil
        let custom = Exercise(name: "Squat", muscle: "Legs")
        data.exercises.append(custom)
        data.refineStarterMuscles()
        XCTAssertEqual(data.exercises.first { $0.name == "Squat" && $0.id != custom.id }?.muscle, "Quadriceps")
        XCTAssertEqual(data.exercises.first { $0.name == "Squat" && $0.id != custom.id }?.secondaryMuscles, ["Glutes"])
        XCTAssertEqual(data.exercises.first { $0.name == "Front squat" }?.muscle, "Glutes")
        XCTAssertEqual(data.exercises.first { $0.id == custom.id }?.muscle, "Legs")
        XCTAssertEqual(data.settings.muscleRevision, 1)
        let once = data
        data.refineStarterMuscles()
        XCTAssertEqual(data, once)
    }

    func testBackAndShouldersSplitOnceWhereTheCatalogLeftThem() throws {
        // A library as Build 44 kept it: catalog lifts on the muscles that build gave them, two of them added from
        // the catalog, one by the lifter under a catalog name, one edited by hand, and one of the lifter's own.
        var data = TrainingData.starter()
        func build44(_ exercise: inout Exercise) {
            guard let earlier = ExerciseCatalog.beforeSplit[exercise.name] else { return }
            exercise.muscle = earlier.muscle; exercise.secondaryMuscles = earlier.secondary.isEmpty ? nil : earlier.secondary
        }
        data.addCatalogExercises([ExerciseCatalog.id(named: "Dumbbell reverse fly"), ExerciseCatalog.id(named: "Back extension")])
        data.exercises.append(Exercise(name: "machine row", muscle: "Back", equipment: "Machine"))
        for index in data.exercises.indices { build44(&data.exercises[index]) }
        data.exercises[data.exercises.count - 1].secondaryMuscles = ["Biceps"]
        let cableRow = try XCTUnwrap(data.exercises.firstIndex { $0.name == "Seated cable row" })
        data.exercises[cableRow].secondaryMuscles = ["Biceps", "Rear Delts"]
        let meadows = Exercise(name: "Meadows row", muscle: "Back")
        data.exercises.append(meadows)
        data.settings.muscleRevision = 1
        // Its own targets on Shoulders and Back, one saved under a spelling now read as another, and a moved muscle.
        data.settings.muscleTargets = ["shoulders": MuscleTarget(low: 8, high: 12), "back": MuscleTarget(low: 12, high: 18),
                                       "rear delt": MuscleTarget(low: 6, high: 10)]
        data.settings.muscleAreas = ["lat": "Other"]
        // A workout of a row, logged under Back.
        let barbellRow = try XCTUnwrap(data.exercises.first { $0.name == "Barbell row" })
        let plan = try XCTUnwrap(data.variants.first { $0.exerciseID == barbellRow.id })
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var logged = SessionExercise(variant: plan, exercise: barbellRow)
        logged.sets = [LoggedSet(plan: SetPlan(reps: 8, repCeiling: nil), variant: plan)]
        logged.sets[0].completedAt = start; logged.sets[0].reps = 8
        data.sessions = [Session(name: "Upper", startedAt: start, endedAt: start, exercises: [logged])]
        XCTAssertEqual(data.sessions[0].exercises[0].muscle, "Back")
        XCTAssertNoThrow(try data.validated())

        // Saved and read back as Build 44 wrote it, the library still decodes, then takes the split on load.
        var build44Library = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(build44Library, data)
        XCTAssertNil(build44Library.settings.areaTargets)
        let sessions = data.sessions
        data.refineMuscles()
        build44Library.refineMuscles()
        XCTAssertEqual(build44Library, data)
        XCTAssertEqual(data.settings.muscleRevision, 2)

        // Catalog-made lifts take the catalog's parts, by id or by name, and match a fresh library's.
        let fresh = TrainingData.starter()
        XCTAssertEqual(data.exercises.filter { exercise in
            guard exercise.id != meadows.id, exercise.name != "Seated cable row" else { return false }
            let catalog = ExerciseCatalog.exercise(named: exercise.name)
            return exercise.muscle != catalog?.muscle || exercise.secondaryMuscles != catalog?.secondaryMuscles
        }.map(\.name), [])
        XCTAssertEqual(data.exercises.filter { fresh.exercise($0.id) != nil && $0.name != "Seated cable row" },
                       fresh.exercises.filter { $0.name != "Seated cable row" })
        XCTAssertEqual(data.exercises.last { $0.name == "machine row" }?.muscle, "Upper Back")
        XCTAssertEqual(data.exercises.first { $0.name == "Dumbbell reverse fly" }?.muscle, "Rear Delts")
        XCTAssertEqual(data.exercises.first { $0.name == "Back extension" }?.muscle, "Lower Back")
        // The lifter's edits and own lifts stay.
        XCTAssertEqual(data.exercises[cableRow].muscle, "Back")
        XCTAssertEqual(data.exercises[cableRow].secondaryMuscles, ["Biceps", "Rear Delts"])
        XCTAssertEqual(data.exercise(meadows.id), meadows)
        // Logged workouts are left as they were and count toward the row's muscles now.
        XCTAssertEqual(data.sessions, sessions)
        XCTAssertEqual(data.muscleSummary().first { $0.name == "Upper Back" }?.directSets, 1)
        XCTAssertNil(data.muscleSummary().first { $0.name == "Back" })

        // Nothing names Shoulders now, so its target is the Shoulders area's. Back is still named, so it keeps its own.
        XCTAssertFalse(data.musclesInUse().contains("Shoulders"))
        XCTAssertEqual(data.settings.areaTarget(for: "Shoulders"), MuscleTarget(low: 8, high: 12))
        XCTAssertFalse(data.settings.hasOwnMuscleTarget("Shoulders"))
        XCTAssertEqual(data.settings.muscleTarget(for: "Back"), MuscleTarget(low: 12, high: 18))
        XCTAssertNil(data.settings.areaTarget(for: "Back"))
        // A target and a move saved under Rear Delt and Lat follow those muscles' one spelling.
        XCTAssertEqual(data.settings.muscleTarget(for: "Rear Delts"), MuscleTarget(low: 6, high: 10))
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Lats"), "Other")
        XCTAssertEqual(data.settings.muscleTargets.map { Set($0.keys) }, ["back", "rear delts"])
        XCTAssertNoThrow(try data.validated())

        // Once is enough: again, it changes nothing, and a hand edit back to the old muscles stays.
        let once = data
        data.refineMuscles(); data.splitBackAndShoulders()
        XCTAssertEqual(data, once)
        var handEdited = data
        let facePull = try XCTUnwrap(handEdited.exercises.firstIndex { $0.name == "Face pull" })
        handEdited.exercises[facePull].muscle = "Shoulders"; handEdited.exercises[facePull].secondaryMuscles = ["Back"]
        let edited = handEdited
        handEdited.refineMuscles()
        XCTAssertEqual(handEdited, edited)
        // Two devices that split the same library hold the same exercises, so syncing them changes nothing.
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(data); try right.capture(build44Library)
        XCTAssertEqual(try right.merge([left], into: build44Library).exercises, data.exercises)

        // A workout whose exercise is gone still names Shoulders, so a target on it stays the muscle's.
        var kept = TrainingData()
        var press = SessionExercise(variant: Variant(exerciseID: UUID(), label: "Day"), exercise: Exercise(name: "Old press", muscle: "Shoulders"))
        press.sets = logged.sets
        kept.sessions = [Session(name: "Day", startedAt: start, endedAt: start, exercises: [press])]
        kept.exercises = [Exercise(id: ExerciseCatalog.id(named: "Face pull"), name: "Face pull", muscle: "Shoulders", equipment: "Cable")]
        kept.exercises[0].secondaryMuscles = ["Back"]
        kept.settings.setMuscleTarget(MuscleTarget(low: 9, high: 9), for: "Shoulders")
        kept.splitBackAndShoulders()
        XCTAssertEqual(kept.exercises[0].muscle, "Rear Delts")
        XCTAssertEqual(kept.settings.muscleTarget(for: "Shoulders"), MuscleTarget(low: 9, high: 9))
        XCTAssertNil(kept.settings.areaTargets)

        // A library older still, its starter lifts on the muscles first shipped, goes straight to the split.
        var oldest = TrainingData.starter()
        for (index, entry) in StarterExercises.list.enumerated() { oldest.exercises[index].muscle = entry.1; oldest.exercises[index].secondaryMuscles = nil }
        oldest.settings.muscleRevision = nil
        oldest.refineMuscles()
        XCTAssertEqual(oldest.exercises, fresh.exercises)
        XCTAssertEqual(oldest.settings.muscleRevision, 2)
    }

    /// Muscle totals as they were counted before credits: snapshot muscle, else the exercise's.
    private func legacyMuscleSummary(_ data: TrainingData, since: Date, until: Date) -> [MuscleSummary] {
        var result: [String: MuscleSummary] = [:]
        func name(_ value: String) -> String { let cleaned = value.trimmingCharacters(in: .whitespacesAndNewlines); return cleaned.isEmpty ? "Other" : cleaned.localizedCapitalized }
        for session in data.sessions where session.startedAt >= since && session.startedAt < until && session.skipped != true {
            for item in session.exercises where item.mode != .cardio {
                let sets = item.sets.filter { $0.completedAt != nil && $0.plan.kind != .warmup }
                guard !sets.isEmpty else { continue }
                let primary = name(item.muscle ?? data.exercise(item.exerciseID)?.muscle ?? "Other")
                var entry = result[primary] ?? MuscleSummary(name: primary)
                entry.directSets += Double(sets.count)
                // A bodyweight lift before any weigh-in is weighed at the first one.
                let body = item.mode == .bodyweight ? data.ratioBodyWeight(session) : session.bodyWeight
                entry.volume += sets.reduce(0) { $0 + (item.load(of: $1, bodyWeight: body) ?? 0) * ($1.repCount ?? 0) }
                result[primary] = entry
                for secondary in Set((item.secondaryMuscles ?? data.exercise(item.exerciseID)?.secondaryMuscles ?? []).map(name)) where secondary != primary {
                    var other = result[secondary] ?? MuscleSummary(name: secondary)
                    other.secondarySets += Double(sets.count)
                    result[secondary] = other
                }
            }
        }
        return result.values.sorted { $0.directSets == $1.directSets ? $0.name < $1.name : $0.directSets > $1.directSets }
    }

    func testMuscleCreditsMatchTheEarlierMuscleTotals() {
        let now = Date(timeIntervalSince1970: 1_792_300_000)
        let data = TrainingData.showcase(now: now)
        let credits = data.muscleCredits()
        for days in [7.0, 28, 84, 365, 10_000] {
            let since = now.addingTimeInterval(-days * 86_400)
            let new = credits.summary(since: since, until: now), old = legacyMuscleSummary(data, since: since, until: now)
            XCTAssertEqual(new.map(\.name), old.map(\.name))
            XCTAssertEqual(new.map(\.directSets), old.map(\.directSets)); XCTAssertEqual(new.map(\.secondarySets), old.map(\.secondarySets))
            XCTAssertEqual(zip(new, old).map { abs($0.volume - $1.volume) < 0.001 }, Array(repeating: true, count: old.count))
        }
        XCTAssertTrue(credits.contains { $0.primary == "Quadriceps" }); XCTAssertFalse(credits.contains { $0.primary == "Legs" })
    }

    func testEveryMuscleWeekFigureIsTheMeanOfCompletePeriods() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!; calendar.firstWeekday = 2
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: Date(timeIntervalSince1970: 1_792_300_000))!.start
        let now = thisWeek.addingTimeInterval(3 * 86_400 + 12 * 3600)
        func week(_ offset: Int) -> Date { calendar.date(byAdding: .weekOfYear, value: offset, to: thisWeek)! }
        func credit(week offset: Int, day: Double = 1, _ muscle: String = "Chest", sets: Double, volume: Double = 0, secondary: [String] = []) -> MuscleCredit {
            MuscleCredit(date: week(offset).addingTimeInterval(day * 86_400), exerciseID: UUID(), primary: muscle, secondary: secondary, sets: sets, volume: volume)
        }
        // Chest 6, a week off, 9 with 4 of Biceps, 9, and 12 with 3 of Forearms so far this week.
        let credits = [credit(week: -4, sets: 6, volume: 600), credit(week: -2, sets: 9, volume: 900, secondary: ["Triceps"]), credit(week: -2, day: 3, "Biceps", sets: 4, volume: 80),
                       credit(week: -1, sets: 9, volume: 1100), credit(week: 0, sets: 12, volume: 1500), credit(week: 0, day: 2, "Forearms", sets: 3, volume: 30)]
        // A range that starts midweek counts that week whole, and the week in progress comes last.
        let periods = credits.periods(since: week(-4).addingTimeInterval(2 * 86_400), until: now, monthly: false, calendar: calendar)
        XCTAssertEqual(periods.map(\.start), (-4...0).map(week))
        XCTAssertEqual(periods.map(\.inProgress), [false, false, false, false, true])
        XCTAssertEqual(periods.averaged.count, 4)
        let sets = MuscleMeasure.sets(includeSecondary: false)
        // The mean of the four complete weeks, the week off as zero and this week left out.
        let average = periods.weeklyAverage(sets)
        XCTAssertEqual(average["Chest"] ?? 0, 6, accuracy: 0.001)
        XCTAssertEqual(average["Biceps"] ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(average["Forearms"] ?? 0, 0)
        // The headline is the same mean, so the list adds up to it, in sets and in volume.
        XCTAssertEqual(periods.weeklyAverage(sets, in: nil), 7, accuracy: 0.001)
        XCTAssertEqual(periods.weeklyAverage(sets, in: nil), average.values.reduce(0, +), accuracy: 0.001)
        XCTAssertEqual(periods.weeklyAverage(.volume, in: nil), (600 + 900 + 80 + 1100) / 4, accuracy: 0.001)
        XCTAssertEqual(periods.weeklyAverage(.volume)["Chest"] ?? 0, 650, accuracy: 0.001)
        // A secondary muscle takes half a set only when they are counted.
        XCTAssertEqual(periods.weeklyAverage(.sets(includeSecondary: true))["Triceps"] ?? 0, 4.5 / 4, accuracy: 0.001)
        XCTAssertEqual(average["Triceps"] ?? 0, 0)
        // A chosen week is that week alone.
        XCTAssertEqual(periods[4].weekly(sets, muscle: "Chest"), 12); XCTAssertEqual(periods[4].weekly(sets), 15)
        XCTAssertEqual(periods[1].weekly(sets), 0); XCTAssertEqual(periods[2].weekly(.volume), 980)
        // A range reaching back before the first workout starts at its week; nothing before it pulls the mean down.
        XCTAssertEqual(credits.periods(since: .distantPast, until: now, monthly: false, calendar: calendar).weeklyAverage(sets, in: nil), 7, accuracy: 0.001)
        // Before a whole week has passed, the week so far counts as one.
        let fresh = [credit(week: 0, sets: 5)].periods(since: .distantPast, until: now, monthly: false, calendar: calendar)
        XCTAssertEqual(fresh.count, 1); XCTAssertEqual(fresh.weeklyAverage(sets)["Chest"], 5)
        // Months give a week's worth too: the complete months' total over their weeks, the month in progress left out.
        let month = calendar.dateInterval(of: .month, for: now)!.start
        func monthCredit(_ offset: Int, sets: Double) -> MuscleCredit {
            MuscleCredit(date: calendar.date(byAdding: .month, value: offset, to: month)!.addingTimeInterval(86_400), exerciseID: UUID(), primary: "Back", secondary: [], sets: sets, volume: 0)
        }
        let months = [monthCredit(-2, sets: 40), monthCredit(-1, sets: 60), monthCredit(0, sets: 9)]
            .periods(since: .distantPast, until: month.addingTimeInterval(5 * 86_400), monthly: true, calendar: calendar)
        XCTAssertEqual(months.count, 3); XCTAssertEqual(months.last?.inProgress, true)
        let days = Double(months[0].days + months[1].days)
        XCTAssertEqual(months.weeklyAverage(sets)["Back"] ?? 0, 100 / (days / 7), accuracy: 0.001)
        XCTAssertEqual(months[1].weekly(sets, muscle: "Back"), 60 / (Double(months[1].days) / 7), accuracy: 0.001)

        // The period before is the same length of time before the first week charted, over its weeks with history.
        let earlier = [credit(week: -7, day: 0, "Back", sets: 4), credit(week: -5, "Back", sets: 2)] + credits
        XCTAssertEqual(earlier.weeklyBefore(week(-4), days: 28, measure: sets)?["Back"] ?? 0, 2, accuracy: 0.001)
        XCTAssertNil(earlier.weeklyBefore(week(-4), days: 28, measure: sets)?["Chest"])
        XCTAssertNil(earlier.weeklyBefore(week(-4), days: 0, measure: sets))
        // Under two weeks of history before it is no comparison.
        XCTAssertNil(([credit(week: -5, "Back", sets: 2)] + credits).weeklyBefore(week(-4), days: 28, measure: sets))
    }

    func testAMonthTheFirstWorkoutCamePartwayThroughCountsFromThatDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!; calendar.firstWeekday = 2
        func day(_ month: Int, _ day: Int, hour: Int = 10) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        func credit(_ date: Date) -> MuscleCredit {
            MuscleCredit(date: date, exerciseID: UUID(), primary: "Chest", secondary: [], sets: 5, volume: 0)
        }
        let sets = MuscleMeasure.sets(includeSecondary: false), now = day(12, 10, hour: 12)
        // Five sets on Mondays, Wednesdays, and Fridays from Friday, November 20, looked at on December 10. November
        // counts its 11 days from the first workout, not all 30, so its 25 sets are 15.9 a week, not 5.8.
        let credits = [day(11, 20), day(11, 23), day(11, 25), day(11, 27), day(11, 30), day(12, 2), day(12, 4), day(12, 7), day(12, 9)].map(credit)
        let months = credits.periods(since: .distantPast, until: now, monthly: true, calendar: calendar)
        XCTAssertEqual(months.map(\.days), [11, 9])
        XCTAssertEqual(months.weeklyAverage(sets)["Chest"] ?? 0, 25 / (11.0 / 7), accuracy: 0.001)
        // December, still running, is drawn at its rate so far.
        XCTAssertEqual(months[1].weekly(sets, muscle: "Chest"), 20 / (9.0 / 7), accuracy: 0.001)
        // A first month still running and alone is its days so far, December 2 to 10, never under a week.
        let fresh = credits.filter { $0.date >= day(12, 1) }.periods(since: .distantPast, until: now, monthly: true, calendar: calendar)
        XCTAssertEqual(fresh.map(\.days), [8])
        XCTAssertEqual(fresh.weeklyAverage(sets)["Chest"] ?? 0, 20 / (8.0 / 7), accuracy: 0.001)
        XCTAssertEqual([credit(day(12, 9))].periods(since: .distantPast, until: now, monthly: true, calendar: calendar).map(\.days), [7])
        // A range starting partway through a month trained from its start counts that month whole.
        let year = ([credit(day(10, 5))] + credits).periods(since: day(11, 25), until: now, monthly: true, calendar: calendar)
        XCTAssertEqual(year.first?.start, day(11, 1, hour: 0)); XCTAssertEqual(year.first?.days, 30)
        // Weeks are whole: a first week that began on the Friday is still a week.
        XCTAssertEqual(credits.periods(since: .distantPast, until: now, monthly: false, calendar: calendar).first?.days, 7)
    }

    func testAddMuscleOffersEveryOtherAreasMusclesAndRearDeltsStartInBack() {
        var data = TrainingData()
        let fly = Exercise(name: "Reverse fly", muscle: "Rear delt")
        var press = Exercise(name: "Overhead press", muscle: "Front Delts")
        press.secondaryMuscles = ["Triceps", " "]
        var row = Exercise(name: "Row", muscle: "Upper Back")
        row.secondaryMuscles = ["Lats", "Biceps"]
        data.exercises = [fly, press, row, Exercise(name: "Bike", muscle: "Cardio", mode: .cardio)]
        // Rear delts count with the back unless moved; Add Muscle on Back offers the rest, by the area each is in now,
        // and never a cardio lift's Cardio or a blank secondary.
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Rear Delts"), "Back")
        let outside = data.muscles(outside: "Back")
        XCTAssertEqual(outside.map(\.area), ["Shoulders", "Arms"])
        XCTAssertEqual(outside.map(\.muscles), [["Front Delts"], ["Biceps", "Triceps"]])
        XCTAssertEqual(data.muscles(outside: "Shoulders").first { $0.area == "Back" }?.muscles, ["Lats", "Upper Back", "Rear Delts"])
        // Adding one moves it: it leaves the list and counts in the area it was added to.
        data.moveMuscle("Biceps", to: "Back")
        XCTAssertEqual(data.muscles(outside: "Back").map(\.muscles), [["Front Delts"], ["Triceps"]])
        // Rear delts put back with the shoulders is a move of its own, kept with the data.
        data.moveMuscle("Rear Delts", to: "Shoulders")
        XCTAssertEqual(data.settings.muscleAreas?["rear delts"], "Shoulders")
        XCTAssertEqual(data.muscles(outside: "Back").first.map { Set($0.muscles) }, ["Front Delts", "Rear Delts"])
        // A muscle logged with an exercise no longer in the library is offered too.
        let shrug = Exercise(name: "Shrug", muscle: "Traps")
        let logged = SessionExercise(variant: Variant(exerciseID: shrug.id, label: "Shrug"), exercise: shrug)
        let date = Date(timeIntervalSince1970: 1_792_000_000)
        data.sessions = [Session(routineID: UUID(), name: "Pull", startedAt: date, endedAt: date.addingTimeInterval(60), exercises: [logged])]
        XCTAssertTrue(data.muscles(outside: "Arms").contains { $0.area == "Back" && $0.muscles.contains("Traps") })
    }

    func testImportRefusesColumnNamesTooLongToKeepWithEverySet() throws {
        // Every set keeps its row by column name: a 100,000-character name over 1,001 sets would be 100 MB of names.
        let long = String(repeating: "x", count: 100_000)
        let rows = Array(repeating: ["2026-10-18", "Curl", "10", "8", ""], count: 1_001)
        XCTAssertEqual(failure { try externalImport([["Date", "Exercise", "Weight", "Reps", long]] + rows) }, "The CSV's column names are too long for this many rows. Remove unused columns and try again.")
        // The same name over a few sets imports.
        XCTAssertEqual(try externalImport([["Date", "Exercise", "Weight", "Reps", long]] + rows.prefix(10)).content.sessions[0].exercises[0].sets.count, 10)
    }

    func testDatedLogsWithOtherAppsColumnsGoToTheColumnMapper() throws {
        func reader(_ rows: [[String]]) throws -> String {
            switch try CSVImport.read(CSVCodec.render(rows)) { case .routines: return "routines"; case .history: return "history"; case .external: return "external" }
        }
        // An exercise_order column does not make a dated log a saved day.
        XCTAssertEqual(try reader([["date", "day", "exercise", "exercise_order", "weight_kg", "reps"], ["2026-12-01", "Push", "Bench press", "1", "100", "8"]]), "external")
        XCTAssertEqual(try reader([["day", "exercise", "exercise_order"], ["Push", "Bench press", "1"]]), "routines")
        // Nor does a Format column, as a CrossFit log's AMRAP or EMOM.
        XCTAssertEqual(try reader([["Date", "Format", "Exercise", "Weight", "Reps"], ["2026-12-01", "AMRAP", "Thruster", "43", "21"]]), "external")
        // The logged-set reader has no set_type column; the mapper reads it, so a warm-up stays out of working volume.
        let warmup = [["date", "workout", "exercise", "weight_kg", "reps", "set_type"], ["2026-12-01T12:00:00Z", "Push", "Bench press", "40", "10", "warmup"]]
        XCTAssertEqual(try reader(warmup), "external")
        let session = try externalImport(warmup).content.sessions[0]
        XCTAssertEqual(session.exercises[0].sets[0].plan.kind, .warmup)
        XCTAssertEqual(session.volume(), 0)
        // Logged-set columns alone still read as before.
        XCTAssertEqual(try reader([["date", "workout", "exercise", "weight_kg", "reps", "kind"], ["2026-12-01T12:00:00Z", "Push", "Bench press", "40", "10", "warmup"]]), "history")
    }

    func testALogBuild46ReadWithTheLoggedSetReaderIsFoundAgainThroughTheMapper() throws {
        let header = ["date", "workout", "exercise", "weight_kg", "reps", "set_type"]
        let first = ["2026-01-01T10:00:00Z", "Push", "Bench press", "60", "5", "working"], later = ["2026-01-08T10:00:00Z", "Push", "Bench press", "62.5", "5", "working"]
        // Build 46 read this file with the logged-set reader; Build 47 sends it to the mapper for its set_type column.
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(HistoryCSV.decode(CSVCodec.render([header, first]))), 1)
        let lift = data.sessions[0].exercises[0].exerciseID, track = data.sessions[0].exercises[0].variantID, tracks = data.variants.count
        // Imported again, its workout is already in the library.
        let again = try externalImport([header, first])
        XCTAssertEqual(data.historyAdditions(in: again).workouts.count, 0)
        XCTAssertEqual(try data.importHistory(again), 0)
        // A longer log adds only its new workout, to the same exercise and track.
        XCTAssertEqual(try data.importHistory(externalImport([header, first, later])), 1)
        XCTAssertEqual(data.variants.count, tracks)
        XCTAssertEqual(data.sessions.map { $0.exercises[0].exerciseID }, [lift, lift])
        XCTAssertEqual(data.sessions.map { $0.exercises[0].variantID }, [track, track])
        // Another workout of that name on another day is new.
        XCTAssertEqual(try data.importHistory(externalImport([header, ["2026-01-15T10:00:00Z", "Push", "Bench press", "65", "5", "working"]])), 1)
    }

    func testRemappingAWeightOrDistanceColumnReadsTheUnitItsNameGives() throws {
        let bytes = CSVCodec.render([["date", "exercise", "weight_kg", "weight_lb", "Weight", "reps", "distance_km", "Distance"],
                                     ["2026-12-01", "Sled push", "45.359", "100", "100", "5", "1", "1"]])
        func set(_ options: ExternalCSVOptions) throws -> LoggedSet { try ExternalHistoryCSV.decode(bytes, options: options).content.sessions[0].exercises[0].sets[0] }
        var options = ExternalHistoryCSV.detect(try CSVCodec.header(bytes))
        options.map(.weight, to: "weight_lb", appUnit: .kg)
        XCTAssertEqual(options.weightUnit, .lb)
        XCTAssertEqual(try XCTUnwrap(set(options).weight), 45.359, accuracy: 0.001)
        // A column whose name gives no unit is read in the app's unit, as when the file opens.
        options.map(.weight, to: "Weight", appUnit: .kg)
        XCTAssertEqual(try set(options).weight, 100)
        // A unit chosen for such a column stays when another one is picked.
        options.weightUnit = .lb
        options.map(.weight, to: nil, appUnit: .kg); options.map(.weight, to: "Weight", appUnit: .kg)
        XCTAssertEqual(options.weightUnit, .lb)
        XCTAssertEqual(options.distanceUnit, "km")
        options.map(.distance, to: "Distance", appUnit: .kg)
        XCTAssertEqual(try set(options).meters, 1)
    }

    func testADistanceColumnsNameGivesMetersKilometersOrMilesByAnySpelling() throws {
        let bytes = CSVCodec.render([["date", "exercise", "Distance", "distance_meters", "Distance (mi)", "Distance Unit"],
                                     ["2026-12-01", "Row", "2", "2000", "1", ""], ["2026-12-01", "Run", "3", "3000", "2", "kilometres"]])
        func meters(_ options: ExternalCSVOptions) throws -> [Double?] { try ExternalHistoryCSV.decode(bytes, options: options).content.sessions[0].exercises.map { $0.sets[0].meters } }
        var options = ExternalHistoryCSV.detect(try CSVCodec.header(bytes))
        XCTAssertEqual(options.columns[.distance], "distance_meters")
        // Kilometers chosen for the column without a unit, then a column in meters picked.
        options.map(.distance, to: "Distance", appUnit: .kg); options.distanceUnit = "km"
        options.map(.distance, to: "distance_meters", appUnit: .kg)
        XCTAssertEqual(options.distanceUnit, "m")
        XCTAssertEqual(try meters(options), [2000, 3_000_000])
        options.map(.distance, to: "Distance (mi)", appUnit: .kg)
        XCTAssertEqual(options.distanceUnit, "mi")
        XCTAssertEqual(try XCTUnwrap(try meters(options)[0]), 1609.344, accuracy: 0.001)
        XCTAssertEqual(ExternalHistoryCSV.detect(["Date", "Exercise", "Distance (mi)"]).distanceUnit, "mi")
        var spelled = ExternalHistoryCSV.detect(["Date", "Exercise", "DistanceKm", "Distance in metres"])
        XCTAssertEqual(spelled.distanceUnit, "km")
        spelled.map(.distance, to: "Distance in metres", appUnit: .kg)
        XCTAssertEqual(spelled.distanceUnit, "m")
    }

    func testANestedJSONSetsOwnTypeComesBeforeItsExercisesUnderAnyName() throws {
        let json = Data("""
        {"workouts":[{"title":"Rings","start_time":"2026-12-01T09:00:00Z","exercises":[
          {"title":"Ring dip","exercise_type":"strength","sets":[{"mode":"bodyweight","weight_kg":10,"reps":5}]},
          {"title":"Ring row","mode":"bodyweight","sets":[{"weight_kg":20,"reps":8}]}]}]}
        """.utf8)
        let bytes = try ExternalHistoryJSON.csv(json)
        let bundle = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.header(bytes)))
        XCTAssertEqual(bundle.content.exercises.first { $0.name == "Ring dip" }?.mode, .bodyweight)
        // An exercise's type under another of its names is read too, in the same column as every other set's.
        XCTAssertEqual(bundle.content.exercises.first { $0.name == "Ring row" }?.mode, .bodyweight)
    }

    func testNestedJSONSetsTakeTheirExercisesTypeEquipmentAndMuscle() throws {
        let json = Data("""
        {"workouts":[{"title":"Rings","start_time":"2026-12-01T09:00:00Z","exercises":[
          {"title":"Ring reach","exercise_type":"bodyweight","equipment":"Rings","muscle":"Lats","sets":[{"weight_kg":10,"reps":5}]},
          {"title":"Ring row","equipment":"Rings","sets":[{"equipment":"Straps","weight_kg":0,"reps":8}]}]}]}
        """.utf8)
        let bytes = try ExternalHistoryJSON.csv(json)
        let bundle = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(try CSVCodec.header(bytes)))
        let reach = try XCTUnwrap(bundle.content.exercises.first { $0.name == "Ring reach" })
        XCTAssertEqual(reach.mode, .bodyweight); XCTAssertEqual(reach.equipment, "Rings"); XCTAssertEqual(reach.muscle, "Lats")
        // A set's own value stays.
        XCTAssertEqual(bundle.content.exercises.first { $0.name == "Ring row" }?.equipment, "Straps")
        // With an 80 kg weigh-in, 10 kg added over 5 reps moves 450 kg.
        var session = bundle.content.sessions[0]
        session.exercises.removeAll { $0.name != "Ring reach" }
        session.bodyWeight = 80
        XCTAssertEqual(session.volume(), 450)
    }

    func testStrongZerosInColumnsASetDoesNotUseAreNotLogged() throws {
        let header = ["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Reps", "Distance", "Seconds", "Notes", "Workout Notes", "RPE"]
        let bundle = try externalImport([header,
            ["2026-12-01 09:00:00", "Mixed", "1h", "Bench Press (Barbell)", "1", "100", "5", "0", "0", "", "", ""],
            ["2026-12-01 09:00:00", "Mixed", "1h", "Track run", "1", "0", "0", "5000", "1800", "", "", ""],
            ["2026-12-01 09:00:00", "Mixed", "1h", "Track run", "2", "0", "0", "0", "0", "", "", ""]])
        let items = bundle.content.sessions[0].exercises
        let bench = try XCTUnwrap(items.first { $0.name == "Bench Press (Barbell)" }?.sets.first)
        XCTAssertEqual(bench.weight, 100); XCTAssertEqual(bench.reps, 5)
        XCTAssertNil(bench.seconds); XCTAssertNil(bench.meters)
        XCTAssertNil(bundle.content.variants.first { $0.exerciseID == items[0].exerciseID }?.sets.first?.seconds)
        // A cardio set has no weight or reps, and a row of zeros is nothing logged.
        let run = try XCTUnwrap(items.first { $0.name == "Track run" })
        XCTAssertEqual(run.mode, .cardio); XCTAssertEqual(run.sets.count, 1)
        XCTAssertNil(run.sets[0].weight); XCTAssertNil(run.sets[0].repCount)
        XCTAssertEqual(run.sets[0].meters, 5000); XCTAssertEqual(run.sets[0].seconds, 1800)
        XCTAssertTrue(bundle.warnings.contains("1 row with no values was left out."))
    }

    func testStrongRestTimerAndNoteRowsAreNotSets() throws {
        let header = ["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Reps", "Distance", "Seconds", "Notes", "Workout Notes", "RPE"]
        func row(_ exercise: String, _ order: String, _ weight: String, _ reps: String, seconds: String = "0", notes: String = "") -> [String] {
            ["2026-12-01 09:00:00", "Legs", "1h", exercise, order, weight, reps, "0", seconds, notes, "", ""]
        }
        let bundle = try externalImport([header,
            row("Bench Press (Barbell)", "Note", "0", "0", notes: "Elbows in"),
            row("Bench Press (Barbell)", "1", "100", "5"),
            row("Bench Press (Barbell)", "Rest Timer", "0", "0", seconds: "120"),
            row("Bench Press (Barbell)", "2", "100", "5"),
            row("Squat (Barbell)", "1", "140", "3", notes: "belt"),
            row("Squat (Barbell)", "Note", "0", "0", notes: "Depth")])
        let items = bundle.content.sessions[0].exercises
        XCTAssertEqual(items.map { $0.sets.count }, [2, 1])
        XCTAssertEqual(items.flatMap(\.sets).map(\.plan.kind), [.working, .working, .working])
        // A note's text stays with its exercise, wherever its row is.
        XCTAssertEqual(items.map(\.notes), ["Elbows in", "Depth\nbelt"])
        XCTAssertFalse(bundle.warnings.contains { $0.hasPrefix("Unrecognized set types") })
    }

    func testWeightAndDurationColumnsNamedWithAUnitAreFound() throws {
        let options = ExternalHistoryCSV.detect(["Date", "Exercise", "Weight (kgs)", "Reps", "Duration (sec)"])
        XCTAssertEqual(options.columns[.weight], "Weight (kgs)"); XCTAssertEqual(options.weightUnit, .kg)
        XCTAssertEqual(options.columns[.seconds], "Duration (sec)")
        XCTAssertEqual(ExternalHistoryCSV.detect(["Date", "Exercise", "Weight (pounds)"]).weightUnit, .lb)
        let set = try externalImport([["Date", "Exercise", "Weight (lbs)", "Reps", "Duration (sec)"], ["2026-12-01", "Farmer carry", "100", "1", "40"]]).content.sessions[0].exercises[0].sets[0]
        XCTAssertEqual(try XCTUnwrap(set.weight), 45.359, accuracy: 0.001); XCTAssertEqual(set.seconds, 40)
        // A file with no weight column says so in the preview.
        XCTAssertTrue(try externalImport([["Date", "Exercise", "Reps"], ["2026-12-01", "Curl", "10"]]).warnings.contains("No column is mapped to Weight, so the sets have no weights."))
    }

    func testADurationColumnBesideASetTimeColumnIsTheWorkoutsLength() throws {
        let options = ExternalHistoryCSV.detect(["Date", "Exercise", "Weight", "Reps", "Duration (sec)", "Seconds"])
        XCTAssertEqual(options.columns[.seconds], "Seconds")
        XCTAssertEqual(options.columns[.workoutDuration], "Duration (sec)")
        let session = try externalImport([["Date", "Workout Name", "Exercise Name", "Weight", "Reps", "Duration (sec)", "Seconds"],
                                          ["2026-12-01 09:00:00", "Carry", "Farmer carry", "40", "0", "3600", "45"]]).content.sessions[0]
        XCTAssertEqual(session.exercises[0].sets[0].seconds, 45)
        XCTAssertEqual(session.endedAt?.timeIntervalSince(session.startedAt), 3600)
        // Alone, a duration column is each set's time.
        XCTAssertNil(ExternalHistoryCSV.detect(["Date", "Exercise", "Duration (sec)"]).columns[.workoutDuration])
        XCTAssertNil(ExternalHistoryCSV.detect(try CSVCodec.header(ExternalHistoryJSON.csv(Data("""
        {"workouts":[{"title":"Run","start_time":"2026-12-01T09:00:00Z","exercises":[{"title":"Run","sets":[{"duration_seconds":900}]}]}]}
        """.utf8)))).columns[.workoutDuration])
    }

    func testAWeightColumnWhoseNameGivesNoUnitStartsInTheLiftersUnit() throws {
        for unit in WeightUnit.allCases {
            // Detected, or picked by hand when none was detected.
            XCTAssertEqual(ExternalHistoryCSV.detect(["Date", "Exercise", "Weight", "Reps"], appUnit: unit).weightUnit, unit)
            var picked = ExternalHistoryCSV.detect(["Date", "Exercise", "Weight Lifted", "Reps"], appUnit: unit)
            XCTAssertNil(picked.columns[.weight])
            picked.map(.weight, to: "Weight Lifted", appUnit: unit)
            XCTAssertEqual(picked.weightUnit, unit)
            // A column named with a unit uses that unit.
            XCTAssertEqual(ExternalHistoryCSV.detect(["Date", "Exercise", "Weight (kgs)", "Reps"], appUnit: unit).weightUnit, .kg)
        }
        let bytes = CSVCodec.render([["Date", "Exercise", "Weight Lifted", "Reps"], ["2026-12-01", "Squat", "225", "5"]])
        var options = ExternalHistoryCSV.detect(try CSVCodec.header(bytes), appUnit: .lb)
        options.map(.weight, to: "Weight Lifted", appUnit: .lb)
        XCTAssertEqual(try XCTUnwrap(ExternalHistoryCSV.decode(bytes, options: options).content.sessions[0].exercises[0].sets[0].weight), WeightUnit.lb.kilograms(225), accuracy: 0.001)
    }

    func testProgramBuiltFromLoggedSetsKeepsTheirCustomSetTypes() throws {
        let csv = CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps", "set_type_name"], ["2026-12-01T09:00:00Z", "Push", "Bench", "60", "5", "Tempo"]])
        let bundle = try HistoryCSV.decode(csv)
        var data = TrainingData()
        try data.importHistory(bundle)
        try data.createProgramFromHistory(bundle, name: "Imported")
        let tempo = try XCTUnwrap(data.setType(named: "Tempo"))
        XCTAssertEqual(data.sessions[0].exercises[0].sets[0].plan.customTypeID, tempo.id)
        let day = try XCTUnwrap(data.routines.first { !$0.slots.isEmpty })
        XCTAssertEqual(data.variant(day.slots[0].variantID)?.sets.map(\.customTypeID), [tempo.id])
    }

    func testANegativeLoadOnAStrengthLiftAddsNoVolume() throws {
        // The catalog keeps Lat Pulldown a strength lift, so its -10 kg row is no assisted bodyweight set.
        let header = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]
        let bundle = try externalImport([header, ["2026-11-01 18:02:11", "Pull", "Lat Pulldown (Cable)", "1", "-10", "8"],
                                                 ["2026-11-01 18:02:11", "Pull", "Lat Pulldown (Cable)", "2", "50", "8"]])
        let session = bundle.content.sessions[0], item = session.exercises[0]
        XCTAssertEqual(item.mode, .strength)
        XCTAssertEqual(session.volume(), 400)
        XCTAssertNil(item.load(of: item.sets[0], bodyWeight: 80))
        XCTAssertEqual(bundle.content.liftSessions(exerciseID: item.exerciseID).first?.volume, 400)
    }

    func testANegativeLoadOnAStrengthLiftIsNoTopWeightButAssistanceIs() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]
        var data = try externalImport([header, ["2026-11-01 18:02:11", "Pull", "Lat Pulldown (Cable)", "1", "-10", "8"],
                                               ["2026-11-01 18:02:11", "Pull", "Band dip", "1", "-20", "8"],
                                               ["2026-11-08 18:02:11", "Pull", "Lat Pulldown (Cable)", "1", "50", "8"]]).content
        let pulldown = try XCTUnwrap(data.exercises.first { $0.name == "Lat Pulldown (Cable)" })
        let dip = try XCTUnwrap(data.exercises.first { $0.name == "Band dip" })
        XCTAssertEqual(data.points(exerciseID: pulldown.id, metric: .weight).map(\.value), [50])
        XCTAssertEqual(data.points(exerciseID: dip.id, metric: .weight).map(\.value), [-20])
        // Every metric is offered exactly when it has points.
        for id in [pulldown.id, dip.id] {
            XCTAssertEqual(data.loggedMetrics(exerciseID: id), Set(Metric.allCases.filter { !data.points(exerciseID: id, metric: $0).isEmpty }))
        }
        // With only the -10 kg workout left, the pulldown has no top weight to offer.
        let first = try XCTUnwrap(data.sessions.map(\.startedAt).min())
        data.sessions.removeAll { $0.startedAt > first }
        XCTAssertFalse(data.loggedMetrics(exerciseID: pulldown.id).contains(.weight))
        XCTAssertTrue(data.points(exerciseID: pulldown.id, metric: .weight).isEmpty)
    }

    func testWorkoutIDsFromTwoAppsThatBothCountFromOneAreDifferentWorkouts() throws {
        let header = ["date", "workout_id", "workout", "exercise", "weight", "reps"]
        let push = try externalImport([header, ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5"]])
        let legs = try externalImport([header, ["2026-02-02T10:00:00Z", "1", "Legs", "Squat", "90", "5"]])
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(push), 1)
        XCTAssertEqual(data.historyAdditions(in: legs).workouts.count, 1)
        // The same export again is still found.
        XCTAssertEqual(data.historyAdditions(in: push).workouts.count, 0)
        // As is a workout an earlier build keyed by its workout id alone.
        data.sessions[0].id = ExternalHistoryCSV.stableID("csv|session|1")
        XCTAssertEqual(data.historyAdditions(in: push).workouts.count, 0)
        // Rows of one workout id with another date still conflict.
        XCTAssertEqual(failure { try externalImport([header, ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5"], ["2026-01-02T10:00:00Z", "1", "Push", "Press", "50", "5"]]) }, "Conflicting workout times on row 3.")
    }

    func testOneFileImportedOnBuild46AndOnALaterBuildSyncsAsOneWorkout() throws {
        let header = ["date", "workout_id", "workout", "exercise", "weight", "reps"]
        let bundle = try externalImport([header, ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5"]])
        let original = TrainingData.starter()
        var phone = original, pad = original
        var phoneSync = DeviceSyncState(), padSync = DeviceSyncState()
        try phoneSync.capture(original); _ = try padSync.merge([phoneSync], into: original)
        // Before either has the other's copy, the phone imports the file on Build 46, which keyed the workout by its
        // number alone, and the pad on this build.
        XCTAssertEqual(try phone.importHistory(bundle), 1); XCTAssertEqual(try pad.importHistory(bundle), 1)
        let earlier = ExternalHistoryCSV.stableID("csv|session|1"), later = pad.sessions[0].id
        phone.sessions[0] = build46Copy(of: phone.sessions[0], id: earlier)
        XCTAssertEqual(ExternalHistoryCSV.exactDuplicateImports(in: phone.sessions + pad.sessions), [earlier])
        // Another app's workout 1, on another day, is not a copy.
        var legs = TrainingData()
        try legs.importHistory(externalImport([header, ["2026-02-02T10:00:00Z", "1", "Legs", "Squat", "90", "5"]]))
        legs.sessions[0].id = earlier
        XCTAssertEqual(ExternalHistoryCSV.exactDuplicateImports(in: legs.sessions + pad.sessions), [])
        try phoneSync.capture(phone); try padSync.capture(pad)
        pad = try padSync.merge([phoneSync], into: pad)
        XCTAssertEqual(pad.sessions.map(\.id), [later])
        // The pad records the Build 46 copy as deleted, newer than the phone's copy, so a Build 46 phone drops it too.
        let key = "session/\(earlier.uuidString)"
        XCTAssertNil(try XCTUnwrap(padSync.records[key]).payload)
        XCTAssertGreaterThan(try XCTUnwrap(padSync.records[key]).revision, try XCTUnwrap(phoneSync.records[key]).revision)
        phone = try phoneSync.merge([padSync], into: phone)
        XCTAssertEqual(phone.sessions.map(\.id), [later])
    }

    func testABuild46CopyEditedBeforeSyncIsKeptBesideTheLaterOne() throws {
        let header = ["date", "workout_id", "workout", "exercise", "weight", "reps"]
        let row = ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5"]
        let bundle = try externalImport([header, row, row])
        let original = TrainingData.starter()
        var phone = original, pad = original
        var phoneSync = DeviceSyncState(), padSync = DeviceSyncState()
        try phoneSync.capture(original); _ = try padSync.merge([phoneSync], into: original)
        try phone.importHistory(bundle); try pad.importHistory(bundle)
        let earlier = ExternalHistoryCSV.stableID("csv|session|1"), later = pad.sessions[0].id
        let copy = build46Copy(of: phone.sessions[0], id: earlier)
        XCTAssertEqual(ExternalHistoryCSV.exactDuplicateImports(in: [copy] + pad.sessions), [earlier])
        // A corrected weight, a note, a deleted set or a moved start each keeps both copies.
        var weight = copy; weight.exercises[0].sets[0].weight = 52.5
        var note = copy; note.exercises[0].notes = "Paused reps"
        var deleted = copy; deleted.exercises[0].sets.removeLast()
        var moved = copy; moved.startedAt = copy.startedAt.addingTimeInterval(-600)
        for edited in [weight, note, deleted, moved] { XCTAssertEqual(ExternalHistoryCSV.exactDuplicateImports(in: [edited] + pad.sessions), []) }
        phone.sessions[0] = weight
        try phoneSync.capture(phone); try padSync.capture(pad)
        pad = try padSync.merge([phoneSync], into: pad)
        XCTAssertEqual(Set(pad.sessions.map(\.id)), [earlier, later])
        XCTAssertEqual(pad.sessions.first { $0.id == earlier }?.exercises[0].sets[0].weight, 52.5)
    }

    /// A workout as Build 46 imported it: under `id`, its workout id alone, with ids of its own for its exercises,
    /// sets and set plans.
    private func build46Copy(of session: Session, id: UUID) -> Session {
        var copy = session
        copy.id = id
        for e in copy.exercises.indices {
            copy.exercises[e].id = UUID()
            for s in copy.exercises[e].sets.indices { copy.exercises[e].sets[s].id = UUID(); copy.exercises[e].sets[s].plan.id = UUID() }
        }
        return copy
    }

    func testAWorkoutBuild46KeyedByItsNumberAloneIsOnlyTheWorkoutOfItsDate() throws {
        let header = ["date", "workout_id", "workout", "exercise", "weight", "reps"]
        let push = try externalImport([header, ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5"]])
        let legs = try externalImport([header, ["2026-02-02T10:00:00Z", "1", "Legs", "Squat", "90", "5"]])
        // Build 46 imported one app's workout 1 under an id made from the number alone.
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(push), 1)
        let earlier = ExternalHistoryCSV.stableID("csv|session|1")
        data.sessions[0].id = earlier
        // Another app's workout 1, on another day, is counted, added, and not given the first workout's day.
        XCTAssertEqual(data.historyAdditions(in: legs).workouts.count, 1)
        XCTAssertEqual(try data.importHistory(legs), 1)
        try data.createProgramFromHistory(legs, name: "Imported")
        XCTAssertNil(data.sessions.first { $0.id == earlier }?.routineID)
        XCTAssertNotNil(data.sessions.first { $0.name == "Legs" }?.routineID)
        // The first app's export is still found when its time reads differently, as after travelling: its rows give
        // the same date.
        let s = try XCTUnwrap(data.sessions.firstIndex { $0.id == earlier })
        data.sessions[s].startedAt.addTimeInterval(3600); data.sessions[s].endedAt?.addTimeInterval(3600)
        XCTAssertEqual(data.historyAdditions(in: push).workouts.count, 0)
        try data.createProgramFromHistory(push, name: "Push")
        XCTAssertNotNil(data.sessions[s].routineID)
    }

    func testAnRPEOnlySetLoggedWithoutAnRPESurvivesItsOwnHistoryCSV() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = try XCTUnwrap(data.variants.firstIndex { $0.id == day.slots[0].variantID })
        data.variants[v].sets = [SetPlan(load: .none, reps: nil, repCeiling: nil, rpe: 7)]
        try data.start(routineID: day.id)
        let item = try XCTUnwrap(data.activeSession?.exercises.first)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish()
        let set = try XCTUnwrap(HistoryCSV.decode(HistoryCSV.export(data)).content.sessions.first?.exercises.first?.sets.first)
        XCTAssertEqual(set.plan.rpe, 7)
        XCTAssertNil(set.rpe)
        // A file from an earlier build has one RPE column, the target and the RPE logged.
        let legacy = try HistoryCSV.decode(CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps", "rpe"], ["2026-12-01T09:00:00Z", "Push", "Bench", "60", "5", "8"]]))
        let old = try XCTUnwrap(legacy.content.sessions.first?.exercises.first?.sets.first)
        XCTAssertEqual(old.plan.rpe, 8)
        XCTAssertEqual(old.rpe, 8)
    }

    func testATrackImportedFromLoggedSetsPlansItsLatestWorkoutInEitherFileOrder() throws {
        let header = ["date", "workout", "exercise", "weight_kg", "reps"]
        let earlier = ["2026-10-18T09:30:00Z", "Push", "Bench", "80", "5"], later = ["2026-10-25T09:30:00Z", "Push", "Bench", "85", "3"]
        for rows in [[earlier, later], [later, earlier]] {
            let track = try XCTUnwrap(HistoryCSV.decode(CSVCodec.render([header] + rows)).content.variants.first)
            XCTAssertEqual(track.sets.map(\.fixedWeight), [85])
            XCTAssertEqual(track.sets.map(\.reps), [3])
        }
    }

    func testAnExternalTracksWorkingWeightIsItsFirstWorkingSetNotABackOff() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]
        let rows = [["W", "60", "8"], ["1", "100", "5"], ["2", "100", "5"], ["3", "80", "10"]].map { ["2026-11-01 18:02:11", "Push", "Bench Press (Barbell)"] + $0 }
        let track = try XCTUnwrap(externalImport([header] + rows).content.variants.first)
        XCTAssertEqual(track.workingWeight, 100)
    }

    func testMacRomanLettersAndApostrophesInsideWordsReadAsMacRoman() throws {
        func read(_ bytes: [UInt8]) -> String? { CSVCodec.text(Data(bytes)) }
        let ascii = { (text: String) in Array(text.utf8) }
        // Mac Roman ñ, ó and ’ are Windows Latin 1's en dash, em dash and Õ.
        XCTAssertEqual(read(ascii("Se") + [0x96] + ascii("or")), "Se\u{F1}or")
        XCTAssertEqual(read(ascii("Extensi") + [0x97] + ascii("n")), "Extensi\u{F3}n")
        XCTAssertEqual(read(ascii("Farmer") + [0xD5] + ascii("s walk")), "Farmer\u{2019}s walk")
        // Windows Latin 1's apostrophe, and its dashes between numbers or words, stay as they were read.
        XCTAssertEqual(read(ascii("Farmer") + [0x92] + ascii("s walk")), "Farmer\u{2019}s walk")
        XCTAssertEqual(read(ascii("8") + [0x96] + ascii("12 reps, slow ") + [0x97] + ascii(" pause")), "8\u{2013}12 reps, slow \u{2014} pause")
    }

    func testImportFindsALibraryExerciseWithNoEquipmentByItsName() throws {
        let csv = CSVCodec.render([["date", "workout", "exercise", "equipment", "weight_kg", "reps"], ["2026-12-01T09:00:00Z", "Push", "Bench press", "Barbell", "60", "5"]])
        let mine = Exercise(id: UUID(), name: "Bench press", muscle: "Chest", equipment: "", mode: .strength)
        var data = TrainingData()
        data.exercises = [mine]
        XCTAssertEqual(try data.importHistory(HistoryCSV.decode(csv)), 1)
        XCTAssertEqual(data.exercises.map(\.id), [mine.id])
        XCTAssertEqual(data.sessions[0].exercises[0].exerciseID, mine.id)
        // With a Barbell one beside it, the Barbell one is still found.
        let barbell = Exercise(id: UUID(), name: "Bench press", muscle: "Chest", equipment: "Barbell", mode: .strength)
        var both = TrainingData()
        both.exercises = [mine, barbell]
        XCTAssertEqual(try both.importHistory(HistoryCSV.decode(csv)), 1)
        XCTAssertEqual(both.sessions[0].exercises[0].exerciseID, barbell.id)
    }

    func testALiftLoggedOnlyAtWeightZeroWithRepsIsBodyweight() throws {
        // Strong writes 0 in Weight for a bodyweight set; Ring Muscle-Up Hold is not in the catalog.
        let header = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]
        let rows = [["1", "0", "12"], ["2", "0", "10"]].map { ["2026-11-01 18:02:11", "Pull", "Ring Muscle-Up Hold"] + $0 }
        XCTAssertEqual(try externalImport([header] + rows).content.sessions[0].exercises[0].mode, .bodyweight)
        // One set with weight still makes it a strength lift.
        XCTAssertEqual(try externalImport([header] + rows + [["2026-11-01 18:02:11", "Pull", "Ring Muscle-Up Hold", "3", "5", "8"]]).content.sessions[0].exercises[0].mode, .strength)
    }

    func testALiftBuild46ReadAsStrengthAtWeightZeroStaysOneExerciseWhenImportedAgain() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]
        let first = ["2026-11-01 18:02:11", "Pull", "Ring Muscle-Up Hold", "0", "12"], later = ["2026-11-08 18:02:11", "Pull", "Ring Muscle-Up Hold", "0", "10"]
        var data = TrainingData()
        let old = try externalImport([header, first])
        XCTAssertEqual(try data.importHistory(old), 1)
        // As Build 46 left it: it read the lift as strength, and the link and workout have the ids that type gave.
        let strength = ExternalHistoryCSV.stableID("strong|exercise|Ring Muscle-Up Hold||strength")
        let strengthTrack = ExternalHistoryCSV.stableID("strong|variant|\(strength)|Pull|")
        let link = try XCTUnwrap(data.historyImports.firstIndex { $0.sourceVariantID == old.content.sessions[0].exercises[0].variantID })
        data.historyImports[link].sourceExerciseID = strength; data.historyImports[link].sourceVariantID = strengthTrack
        data.sessions[0].exercises[0].id = ExternalHistoryCSV.stableID("strong|item|\(data.sessions[0].id)|\(strengthTrack)|")
        let lift = data.historyImports[link].exerciseID, track = data.historyImports[link].variantID, tracks = data.variants.count
        data.exercises[try XCTUnwrap(data.exercises.firstIndex { $0.id == lift })].mode = .strength
        data.sessions[0].exercises[0].mode = .strength
        // A longer export of the same app adds its new workout to that exercise and track, read as that type.
        let again = try externalImport([header, first, later])
        XCTAssertEqual(try data.importHistory(again), 1)
        XCTAssertEqual(data.exercises.filter { $0.name == "Ring Muscle-Up Hold" }.count, 1)
        XCTAssertEqual(data.variants.count, tracks)
        XCTAssertEqual(data.sessions.map { $0.exercises[0].exerciseID }, [lift, lift])
        XCTAssertEqual(data.sessions.map { $0.exercises[0].variantID }, [track, track])
        XCTAssertEqual(data.sessions.map { $0.exercises[0].mode }, [.strength, .strength])
        // A program built from it plans that track.
        try data.createProgramFromHistory(again, name: "Imported")
        XCTAssertEqual(data.activeProgram?.dayIDs.compactMap(data.routine).flatMap(\.slots).map(\.variantID), [track])
        // Every later export keeps that type, through the link the second import made.
        XCTAssertEqual(try data.importHistory(externalImport([header, first, later, ["2026-11-15 18:02:11", "Pull", "Ring Muscle-Up Hold", "0", "8"]])), 1)
        XCTAssertEqual(data.sessions.map { $0.exercises[0].variantID }, [track, track, track])
        XCTAssertEqual(data.sessions.map { $0.exercises[0].mode }, [.strength, .strength, .strength])
    }

    func testALiftBuild46ReadAsStrengthAtWeightZeroKeepsThatTypeInALoggedSetCSV() throws {
        let header = ["date", "workout", "exercise", "weight_kg", "reps"]
        let first = ["2026-11-01T18:02:11Z", "Pull", "Ring Muscle-Up Hold", "0", "12"], later = ["2026-11-08T18:02:11Z", "Pull", "Ring Muscle-Up Hold", "0", "10"]
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(HistoryCSV.decode(CSVCodec.render([header, first]))), 1)
        // As Build 46 left it: it read the lift as strength. This reader's ids do not hold the type.
        let lift = data.sessions[0].exercises[0].exerciseID
        data.exercises[try XCTUnwrap(data.exercises.firstIndex { $0.id == lift })].mode = .strength
        data.sessions[0].exercises[0].mode = .strength
        // A longer log adds its new workout to that exercise, read as that type.
        XCTAssertEqual(try data.importHistory(HistoryCSV.decode(CSVCodec.render([header, first, later]))), 1)
        XCTAssertEqual(data.sessions.map { $0.exercises[0].exerciseID }, [lift, lift])
        XCTAssertEqual(data.sessions.map { $0.exercises[0].mode }, [.strength, .strength])
    }

    func testAnUntypedLiftStaysOneExerciseWhenALaterExportReadsItAsAnotherType() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]
        // Neither lift is in the catalog. The first reads as bodyweight until a weighted set makes it strength, the
        // second as strength until an assisted set makes it bodyweight.
        for (name, first, later) in [("Ring Muscle-Up Hold", "0", "10"), ("Banded Archer Pull", "20", "-10")] {
            let rows = [["2026-11-01 18:02:11", "Pull", name, first, "8"]]
            var data = TrainingData()
            XCTAssertEqual(try data.importHistory(externalImport([header] + rows)), 1)
            let lift = data.sessions[0].exercises[0].exerciseID, track = data.sessions[0].exercises[0].variantID
            let type = try XCTUnwrap(data.exercise(lift)?.mode)
            let longer = [header] + rows + [["2026-11-08 18:02:11", "Pull", name, later, "8"]]
            XCTAssertNotEqual(try externalImport(longer).content.exercises[0].mode, type)
            // The later export logs its new workout to the same exercise and track, as the library's type.
            XCTAssertEqual(try data.importHistory(externalImport(longer)), 1)
            XCTAssertEqual(data.exercises.filter { $0.name == name }.count, 1)
            XCTAssertEqual(data.sessions.map { $0.exercises[0].exerciseID }, [lift, lift])
            XCTAssertEqual(data.sessions.map { $0.exercises[0].variantID }, [track, track])
            XCTAssertEqual(data.sessions.map { $0.exercises[0].mode }, [type, type])
            // The same file again adds nothing.
            XCTAssertEqual(try data.importHistory(externalImport(longer)), 0)
        }
    }

    func testAFitNotesLiftBuild46ReadWithoutWeightsStaysOneExerciseOnceItsWeightsAreRead() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps"]
        let first = ["2026-11-01", "Landmine Twist", "Abs", "20", "10"], later = ["2026-11-08", "Landmine Twist", "Abs", "25", "10"]
        var data = TrainingData()
        // Build 46 did not read the Weight (kgs) column, so it read the lift as reps only.
        XCTAssertEqual(try data.importHistory(externalImport([header, first]) { $0.columns[.weight] = nil }), 1)
        let lift = data.sessions[0].exercises[0].exerciseID
        XCTAssertEqual(data.exercise(lift)?.mode, .bodyweight)
        XCTAssertEqual(try data.importHistory(externalImport([header, first, later])), 1)
        XCTAssertEqual(data.exercises.filter { $0.name == "Landmine Twist" }.count, 1)
        XCTAssertEqual(data.sessions.map { $0.exercises[0].exerciseID }, [lift, lift])
        XCTAssertEqual(data.sessions[1].exercises[0].sets[0].weight, 25)
    }

    func testABlankDurationOnSomeOfAWorkoutsRowsIsUnknownNotAConflict() throws {
        let header = ["Date", "Workout Name", "Duration", "Exercise Name", "Weight", "Reps"]
        let start = "2026-11-01 18:00:00"
        for durations in [["1h", ""], ["", "1h"]] {
            let rows = durations.map { [start, "Push", $0, "Bench Press (Barbell)", "100", "5"] }
            let session = try externalImport([header] + rows).content.sessions[0]
            XCTAssertEqual(session.endedAt?.timeIntervalSince(session.startedAt), 3600)
            XCTAssertEqual(session.exercises[0].sets.count, 2)
        }
        // Two durations that disagree still conflict.
        XCTAssertEqual(failure { try externalImport([header, [start, "Push", "1h", "Bench Press (Barbell)", "100", "5"], [start, "Push", "2h", "Bench Press (Barbell)", "100", "5"]]) }, "Conflicting workout times on row 3.")
    }

    func testABlankMuscleCellInSetformsOwnCSVsReadsAsOther() throws {
        let history = try HistoryCSV.decode(CSVCodec.render([["date", "workout", "exercise", "muscle", "weight_kg", "reps"], ["2026-12-01T09:00:00Z", "Push", "Bench", " ", "60", "5"]])).content
        XCTAssertEqual(history.exercises[0].muscle, "Other")
        XCTAssertEqual(history.sessions[0].exercises[0].muscle, "Other")
        let day = try RoutineCSV.decode(CSVCodec.render([["day", "exercise", "muscle"], ["Push", "Bench", ""]])).content
        XCTAssertEqual(day.exercises[0].muscle, "Other")
    }

    func testASetTypeNameOverFortyCharactersMakesOneTypeOnEveryImport() throws {
        let long = String(repeating: "Paused tempo ", count: 5)
        let csv = CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps", "set_type_name"],
                                   ["2026-12-01T09:00:00Z", "Push", "Bench", "60", "5", long], ["2026-12-01T09:00:00Z", "Push", "Bench", "60", "5", long]])
        let bundle = try HistoryCSV.decode(csv)
        XCTAssertEqual(bundle.content.customSetTypes.map(\.name), [String(long.prefix(40))])
        var data = TrainingData()
        try data.importHistory(bundle)
        XCTAssertNotNil(data.csvSetType(name: long, badge: "", color: "", countsAs: .working))
        XCTAssertEqual(data.customSetTypes.count, 1)
    }

    func testLoggedSetCSVWritesTimesOnTheDayTheyHappenedHere() throws {
        let zone = NSTimeZone.default
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        defer { NSTimeZone.default = zone }
        var data = TrainingData.starter()
        // 9 PM on 13 December in New York is 2 AM on the 14th in UTC.
        let start = Date(timeIntervalSince1970: 1_797_213_600)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let item = try XCTUnwrap(data.activeSession?.exercises.first)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.finish(now: start.addingTimeInterval(3600))
        let csv = HistoryCSV.export(data)
        XCTAssertEqual(try CSVCodec.parse(csv)[1][0], "2026-12-13T21:00:00.000-05:00")
        let session = try XCTUnwrap(HistoryCSV.decode(csv).content.sessions.first)
        XCTAssertEqual(session.startedAt, start)
        XCTAssertEqual(session.endedAt, start.addingTimeInterval(3600))
    }

    func testEveryImportGivesATrackTheWeightOfItsFirstWeightedWorkingSetAndABodyweightTrackNone() throws {
        let header = ["Date", "Workout", "Exercise", "Exercise Type", "Set Type", "Weight", "Reps"]
        let rows = [["Bench", "", "normal", "", "5"], ["Bench", "", "drop", "80", "8"], ["Bench", "", "normal", "100", "5"], ["Dip", "bodyweight", "normal", "10", "8"]]
        func weights(_ data: TrainingData) -> [String: Double] {
            Dictionary(uniqueKeysWithValues: data.variants.map { track in (data.exercises.first { $0.id == track.exerciseID }?.name ?? "", track.workingWeight) })
        }
        let bundle = try externalImport([header] + rows.map { ["2026-11-01", "Push"] + $0 })
        XCTAssertEqual(weights(bundle.content), ["Bench": 100, "Dip": 0])
        XCTAssertEqual(weights(try HistoryCSV.decode(HistoryCSV.export(bundle.content)).content), ["Bench": 100, "Dip": 0])
        var library = TrainingData()
        try library.importHistory(bundle); try library.createProgramFromHistory(bundle, name: "Plan")
        XCTAssertEqual(weights(library), ["Bench": 100, "Dip": 0])
    }

    func testAMovedMuscleCountsInTheAreaItWasMovedTo() {
        var data = TrainingData()
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Forearms"), "Arms")
        // Moved by any spelling of its name, it counts in its new area; the others stay where their names put them.
        data.moveMuscle("forearms", to: "Back")
        let areas = data.settings.muscleAreaMap
        XCTAssertEqual(areas.area(of: "Forearms"), "Back"); XCTAssertEqual(areas.area(of: "Biceps"), "Arms")
        XCTAssertEqual(areas.moved, [ExerciseCategory.key("Forearms"): "Back"])
        XCTAssertTrue(MuscleSelection.area("Back").contains("Forearms", in: areas))
        XCTAssertFalse(MuscleSelection.area("Arms").contains("Forearms", in: areas))
        XCTAssertEqual(MuscleSelection.muscle("Forearms").area(in: areas), "Back")
        // A muscle whose name gives no area can be given one.
        data.moveMuscle("Rotator Cuff", to: "Shoulders")
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Rotator Cuff"), "Shoulders")
        XCTAssertNoThrow(try data.validated())
        // Only the areas and Other are places; back where its name puts it, the move is gone.
        data.moveMuscle("Forearms", to: "Neck")
        XCTAssertEqual(data.settings.muscleAreaMap.area(of: "Forearms"), "Back")
        data.moveMuscle("Forearms", to: "Arms"); data.moveMuscle("Rotator Cuff", to: "Other")
        XCTAssertNil(data.settings.muscleAreas)
        // The lifts behind an area follow the move.
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        let curl = UUID(), wristCurl = UUID()
        let credits = [MuscleCredit(date: start, exerciseID: curl, primary: "Biceps", secondary: ["Forearms"], sets: 3, volume: 300),
                       MuscleCredit(date: start, exerciseID: wristCurl, primary: "Forearms", secondary: [], sets: 2, volume: 100)]
        let moved = MuscleAreas(["forearms": "Back"])
        let back = credits.lifts(in: .area("Back"), since: start, until: start.addingTimeInterval(86_400), measure: .sets(includeSecondary: true), areas: moved)
        XCTAssertEqual(back.map(\.exerciseID), [wristCurl, curl])
        XCTAssertTrue(credits.lifts(in: .area("Arms"), since: start, until: start.addingTimeInterval(86_400), measure: .sets(includeSecondary: false), areas: moved)
            .allSatisfy { $0.exerciseID == curl })
        // A backup with a move to an area that does not exist is refused.
        data.settings.muscleAreas = ["forearms": "Neck"]
        XCTAssertThrowsError(try data.validated())
    }

    func testAMuscleSelectionNarrowsToAnAreaOrOneMuscle() {
        XCTAssertNil(MuscleSelection(saved: ""))
        XCTAssertEqual(MuscleSelection(saved: "Biceps"), .muscle("Biceps"))
        XCTAssertEqual(MuscleSelection(saved: "area:Arms"), .area("Arms"))
        for selection in [MuscleSelection.muscle("Back"), .area("Back")] { XCTAssertEqual(MuscleSelection(saved: selection.saved), selection) }
        let arms = MuscleSelection.area("Arms")
        XCTAssertTrue(arms.contains("Biceps")); XCTAssertTrue(arms.contains("Triceps")); XCTAssertTrue(arms.contains("Forearms")); XCTAssertFalse(arms.contains("Chest"))
        // Back names an area and a muscle in it: the area takes Lats too, the muscle only itself.
        XCTAssertTrue(MuscleSelection.area("Back").contains("Lats")); XCTAssertFalse(MuscleSelection.muscle("Back").contains("Lats"))
        XCTAssertEqual(MuscleSelection.muscle("Hamstrings").area, "Legs"); XCTAssertEqual(arms.area, "Arms")

        let start = Date(timeIntervalSince1970: 1_792_000_000), end = start.addingTimeInterval(7 * 86_400)
        let squat = UUID(), curl = UUID(), pressdown = UUID(), bench = UUID()
        func credit(_ exercise: UUID, _ muscle: String, _ secondary: [String] = [], sets: Double, volume: Double) -> MuscleCredit {
            MuscleCredit(date: start.addingTimeInterval(86_400), exerciseID: exercise, primary: muscle, secondary: secondary, sets: sets, volume: volume)
        }
        let credits = [credit(squat, "Quadriceps", ["Glutes"], sets: 6, volume: 6000), credit(curl, "Biceps", sets: 4, volume: 400),
                       credit(pressdown, "Triceps", sets: 5, volume: 700), credit(bench, "Chest", ["Triceps", "Shoulders"], sets: 6, volume: 4000)]
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = TimeZone(identifier: "UTC")!
        let period = credits.periods(since: start, until: end, monthly: false, calendar: calendar)[0]
        let direct = MuscleMeasure.sets(includeSecondary: false), halves = MuscleMeasure.sets(includeSecondary: true)
        // An area is its muscles added up; one muscle is itself; nothing chosen is everything.
        XCTAssertEqual(period.weekly(direct, in: arms), 9); XCTAssertEqual(period.weekly(halves, in: arms), 12)
        XCTAssertEqual(period.weekly(direct, in: .muscle("Biceps")), 4)
        XCTAssertEqual(period.weekly(.volume, in: arms), 1100); XCTAssertEqual(period.weekly(.volume, in: .area("Legs")), 6000)
        XCTAssertEqual(period.weekly(direct), 21)
        XCTAssertEqual([period].weeklyAverage(halves, in: .area("Legs")), 9)

        // The lifts behind a selection add up to its figure, the most first.
        let lifts = credits.lifts(in: arms, since: start, until: end, measure: halves)
        XCTAssertEqual(lifts.map(\.exerciseID), [pressdown, curl, bench])
        XCTAssertEqual(lifts.map { $0.amount.value(halves) }, [5, 4, 3])
        XCTAssertEqual(lifts.reduce(0) { $0 + $1.amount.value(halves) }, period.weekly(halves, in: arms))
        // A squat counts for Quadriceps and, at half, for Glutes: both are Legs.
        XCTAssertEqual(credits.lifts(in: .area("Legs"), since: start, until: end, measure: halves).map { $0.amount.value(halves) }, [9])
        // Volume goes to the primary muscle only, so the bench is not among the Arms lifts by pounds, nor by direct sets.
        XCTAssertEqual(credits.lifts(in: arms, since: start, until: end, measure: .volume).map(\.exerciseID), [pressdown, curl])
        XCTAssertEqual(credits.lifts(in: arms, since: start, until: end, measure: direct).map(\.exerciseID), [pressdown, curl])
        XCTAssertEqual(credits.lifts(in: .muscle("Glutes"), since: start, until: end, measure: halves).map(\.exerciseID), [squat])
        XCTAssertTrue(credits.lifts(in: .muscle("Glutes"), since: start, until: end, measure: direct).isEmpty)
    }

    func testBodyweightVolumeBeforeTheFirstWeighInIsWeighedAtIt() throws {
        // Pull-ups of 10 reps, then 10 with 10 kg added three days later. With no weigh-in the load is unknown.
        var (data, _) = liftHistory([[(nil, 10, .working)], [(10, 10, .working)]], exercise: "Pull-up")
        XCTAssertEqual(data.muscleCredits().map(\.volume), [0, 0])
        // A weigh-in between the two is in effect for the second only; the first is weighed at it too, so the
        // week before the first weigh-in does not read as no volume.
        try data.saveBodyWeight(BodyWeightEntry(date: data.sessions[1].startedAt.addingTimeInterval(-3600), kilograms: 80))
        XCTAssertEqual(data.sessions[0].bodyWeight, 80); XCTAssertEqual(data.sessions[1].bodyWeight, 80)
        XCTAssertEqual(data.muscleCredits().map(\.volume), [800, 900])
        XCTAssertEqual(data.muscleSummary().first { $0.name == "Lats" }?.volume, 1700)
        // The lift's card, its records, and History weigh it the same way, so they agree with Muscles.
        let pullUp = data.sessions[0].exercises[0].exerciseID
        XCTAssertEqual(data.points(exerciseID: pullUp, metric: .volume).map(\.value), [800, 900])
        XCTAssertEqual(data.liftSessions(exerciseID: pullUp).map(\.volume), [800, 900])
        XCTAssertEqual(data.sessions.map { $0.volume() }, [800, 900])
        // A workout with its own weigh-in keeps it when an earlier one is logged later.
        try data.saveBodyWeight(BodyWeightEntry(date: data.sessions[0].startedAt.addingTimeInterval(-86_400), kilograms: 70))
        XCTAssertEqual(data.muscleCredits().map(\.volume), [700, 900])
        // A lift with a bar is never given body weight.
        var (bench, _) = liftHistory([[(100, 5, .working)]])
        try bench.saveBodyWeight(BodyWeightEntry(date: bench.sessions[0].startedAt.addingTimeInterval(86_400), kilograms: 80))
        XCTAssertEqual(bench.muscleCredits().map(\.volume), [500])
        // A workout finished before the earliest weigh-in is saved with it, as a refresh would give it.
        var early = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try early.saveBodyWeight(BodyWeightEntry(date: start.addingTimeInterval(86_400), kilograms: 75))
        try early.start(routineID: early.dayTemplates[0].id, now: start)
        let item = early.activeSession!.exercises[0]
        try early.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try early.finish(now: start.addingTimeInterval(600))
        XCTAssertEqual(early.sessions.last?.bodyWeight, 75)
    }

    func testWorkoutsTakeTheWeighInInEffectHoweverTheLogIsOrdered() {
        var (data, _) = liftHistory([[(nil, 10, .working)], [(nil, 10, .working)], [(nil, 10, .working)]], exercise: "Pull-up")
        let ends = data.sessions.map { $0.endedAt! }
        // A later weigh-in listed first and two on one date, as a sync or an import can leave them.
        data.bodyWeights = [BodyWeightEntry(date: ends[2].addingTimeInterval(-60), kilograms: 90),
                            BodyWeightEntry(date: ends[1].addingTimeInterval(-60), kilograms: 80),
                            BodyWeightEntry(date: ends[1].addingTimeInterval(-60), kilograms: 82)]
        data.refreshSessionBodyWeights()
        // The first of two on a date is the one used, as `bodyWeight(at:)` reads it, and a workout before any takes it.
        XCTAssertEqual(data.sessions.map(\.bodyWeight), [80, 80, 90])
        XCTAssertEqual(ends.map { data.sessionBodyWeight(at: $0) }, [80, 80, 90])
        XCTAssertEqual(ends.dropFirst().map { data.bodyWeight(at: $0) }, [80, 90])
        data.bodyWeights = []
        data.refreshSessionBodyWeights()
        XCTAssertEqual(data.sessions.map(\.bodyWeight), [nil, nil, nil])
    }

    func testMuscleTargetsTakeTheDefaultUnlessSetAndMustBeInOrder() {
        var settings = Settings()
        XCTAssertEqual(settings.muscleTarget(for: "Chest"), .standard)
        XCTAssertNil(settings.muscleTarget(for: "Core"))
        settings.muscleTargets = [ExerciseCategory.key("Core"): MuscleTarget(low: 6, high: 12), ExerciseCategory.key("Chest"): .noTarget]
        XCTAssertEqual(settings.muscleTarget(for: "Core"), MuscleTarget(low: 6, high: 12))
        XCTAssertNil(settings.muscleTarget(for: "Chest"))
        var data = TrainingData.starter()
        data.settings.muscleTargets = ["chest": MuscleTarget(low: 20, high: 10)]
        XCTAssertThrowsError(try data.validated())
    }

    func testRepRecordsDropACountThatAHigherCountMatchesAfterProgression() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        // 75 lb reached by progression (70 + 5) for 5 reps, and typed as 75 lb for 8 reps in a later workout.
        let progressed = WeightUnit.lb.kilograms(70) + WeightUnit.lb.kilograms(5), typed = WeightUnit.lb.kilograms(75)
        XCTAssertTrue(sameWeight(progressed, typed))
        let start = Date(timeIntervalSince1970: 1_000_000)
        var exerciseID = UUID()
        for (offset, (weight, reps)) in [(progressed, 5), (typed, 8)].enumerated() {
            let when = start.addingTimeInterval(Double(offset) * 86_400)
            try data.start(routineID: data.dayTemplates[0].id, now: when)
            let item = data.activeSession!.exercises[1]; exerciseID = item.exerciseID
            data.activeSession!.exercises[1].sets[0].weight = weight
            data.activeSession!.exercises[1].sets[0].reps = reps
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: when)
            try data.finish(now: when.addingTimeInterval(3600))
        }
        // "75 × 8 already says 75 for 5": only the 8-rep record shows.
        XCTAssertEqual(data.repRecords(exerciseID: exerciseID).map(\.reps), [8])
    }
}

// Core training and data fixes after the Build 25 review.
extension TrainingTests {
    /// One day holding the given plans, linked as one group when `group` is set.
    private func oneDayLibrary(_ exercises: [Exercise], _ variants: [Variant], group: String = "") -> (TrainingData, Routine) {
        var data = TrainingData()
        data.exercises = exercises; data.variants = variants
        var day = Routine(name: "Day")
        for variant in variants {
            var slot = RoutineSlot(variantID: variant.id, group: group)
            if !group.isEmpty { slot.groupRestSeconds = 90; slot.transitionSeconds = 0 }
            day.slots.append(slot)
        }
        data.routines = [day]
        return (data, day)
    }

    func testDayWithUntargetedSetsCanStartAndBeSkipped() throws {
        // A run logged by distance only: the 20:00 time and RPE 6 targets cleared in the day editor.
        let run = Exercise(name: "Run", muscle: "Cardio", mode: .cardio)
        var runPlan = Variant.standard(for: run, label: "Day")
        runPlan.sets[0].seconds = nil; runPlan.sets[0].rpe = nil
        var (data, day) = oneDayLibrary([run], [runPlan])
        XCTAssertNoThrow(try data.validated())
        try data.start(routineID: day.id)
        XCTAssertNoThrow(try data.validated())
        // A new lift whose sets were set to No count before any weight was entered.
        let press = Exercise(name: "Press", muscle: "Shoulders", equipment: "Barbell")
        var pressPlan = Variant.standard(for: press, label: "Day")
        for index in pressPlan.sets.indices { pressPlan.sets[index].reps = nil; pressPlan.sets[index].repCeiling = nil }
        (data, day) = oneDayLibrary([press], [pressPlan])
        XCTAssertNoThrow(try data.validated())
        try data.start(routineID: day.id)
        XCTAssertNoThrow(try data.validated())
        // An empty set still cannot be checked off.
        let item = data.activeSession!.exercises[0]
        XCTAssertThrowsError(try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id))
        // Skip Workout on the same day trips the same check.
        data.activeSession = nil
        let programID = try data.createProgram(name: "Block", templateIDs: [day.id])
        try data.skipNextDay(in: programID)
        XCTAssertNoThrow(try data.validated())
    }

    func testAssistedLoadSavedToPlanStaysEditable() throws {
        let pullup = Exercise(name: "Assisted pull-up", muscle: "Back", equipment: "Machine", mode: .bodyweight)
        let plan = Variant.standard(for: pullup, label: "Day")
        var (data, day) = oneDayLibrary([pullup], [plan])
        try data.start(routineID: day.id)
        var item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [-20, -20, -20])
        try data.saveSessionPlan(item.id)
        for set in data.activeSession!.exercises[0].sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
        try data.finish()
        XCTAssertNoThrow(try data.validated())
        // Next workout: less assistance on the first set.
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-15, exerciseID: item.id, setID: item.sets[0].id)
        // AppStore.perform runs validated() after every change; this is the check that rejected the edit.
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(data.activeSession!.exercises[0].workingWeight ?? 0, 0, accuracy: 0.001)
        // Later untouched sets follow, as they did in the first workout.
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [-15, -15, -15])
    }

    func testSeparateBodyweightEntriesSurviveFinishingSavingAndSharingTheDay() throws {
        let lift = Exercise(name: "Dip", mode: .bodyweight)
        for rule in [LoadRule.none, .working, .fixed] {
            let plan = Variant(exerciseID: lift.id, label: "Day", sets: (0..<3).map { _ in SetPlan(load: rule) })
            for (save, finish) in [(true, false), (false, true), (true, true)] {
                for second: Double? in [5, nil, -20] {
                    var (data, day) = oneDayLibrary([lift], [plan])
                    try data.start(routineID: day.id)
                    let item = data.activeSession!.exercises[0]
                    try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
                    try data.setLoggedWeight(second, exerciseID: item.id, setID: item.sets[1].id)
                    if save { try data.saveSessionPlans() }
                    if finish {
                        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
                        try data.finish()
                    } else { data.activeSession = nil }
                    let saved = try LocalRepository.decode(LocalRepository.encode(data))
                    let shared = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content
                    for var next in [saved, shared] {
                        try next.start(routineID: day.id)
                        let reopened = next.activeSession!.exercises[0]
                        XCTAssertEqual(reopened.sets.map(\.weight), [-20, second, second])
                        try next.setLoggedWeight(-15, exerciseID: reopened.id, setID: reopened.sets[0].id)
                        XCTAssertEqual(next.activeSession!.exercises[0].sets.map(\.weight), [-15, second, second])
                        try next.setLoggedWeight(10, exerciseID: reopened.id, setID: reopened.sets[1].id)
                        XCTAssertEqual(next.activeSession!.exercises[0].sets.map(\.weight), [-15, 10, 10])
                    }
                }
            }
        }
    }

    func testOlderAssistedPlansKeepDistinctLoadsAndEqualSetsStillFollow() throws {
        let lift = Exercise(name: "Dip", mode: .bodyweight)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [-10, 5, 5].map { SetPlan(load: .fixed, fixedWeight: $0) })
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-15, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [-15, 5, 5])
        try data.setLoggedWeight(10, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [-15, 10, 10])
    }

    func testAssistanceFlowsFromFixedToWorkingSetsWhenTheDayIsReopened() throws {
        let lift = Exercise(name: "Pull-up", mode: .bodyweight)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(load: .none), SetPlan(), SetPlan(load: .none)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
        try data.saveSessionPlans()
        var shared = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)).content
        try shared.start(routineID: day.id)
        let reopened = shared.activeSession!.exercises[0]
        XCTAssertEqual(reopened.sets.map(\.weight), [-20, -20, -20])
        try shared.setLoggedWeight(-15, exerciseID: reopened.id, setID: reopened.sets[0].id)
        XCTAssertEqual(shared.activeSession!.exercises[0].sets.map(\.weight), [-15, -15, -15])
    }

    func testBodyweightAddedLoadClearedTodayIsClearedInPlan() throws {
        let dip = Exercise(name: "Dip", muscle: "Chest", equipment: "Bodyweight", mode: .bodyweight)
        let plan = Variant.standard(for: dip, label: "Day")
        var (data, day) = oneDayLibrary([dip], [plan])
        try data.start(routineID: day.id)
        var item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(10, exerciseID: item.id, setID: item.sets[0].id)
        try data.saveSessionPlan(item.id)
        data.activeSession = nil
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        // Bodyweight only today: empty means bodyweight only.
        for set in item.sets { try data.setLoggedWeight(nil, exerciseID: item.id, setID: set.id) }
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [nil, nil, nil])
        try data.saveSessionPlan(item.id)
        data.activeSession = nil
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [nil, nil, nil])
    }

    func testImportedWarmupsAndDropsReopenAtTheirLoggedWeights() throws {
        for unit in [WeightUnit.kg, .lb] {
            for weights in [[45.0, 100, 110, 90, 65], [15.625, 30.125, 35, 27.25, 20.625],
                            [5, 1, 50, 30, 20], [50, 100, 0, 10, 5]] {
                var rows = [["date", "workout", "exercise", "weight_kg", "reps", "kind"]]
                for (kind, weight) in zip(["warmup", "working", "working", "drop", "drop"], weights) {
                    rows.append(["2026-10-18T09:30:00Z", "Upper", "Cable pull", String(weight), "8", kind])
                }
                let history = try HistoryCSV.decode(CSVCodec.render(rows))
                var data = TrainingData()
                data.settings.unit = unit
                try data.importHistory(history)
                try data.createProgramFromHistory(history, name: "Imported")
                try data.start(routineID: XCTUnwrap(data.routines.first?.id))
                let sets = try XCTUnwrap(data.activeSession?.exercises.first?.sets)
                XCTAssertEqual(sets.count, weights.count)
                for (set, weight) in zip(sets, weights) {
                    XCTAssertEqual(try XCTUnwrap(set.weight), weight, accuracy: 0.000001)
                }
                if unit == .kg, weights[2] == 110 {
                    XCTAssertEqual(sets[3].plan.load, .percent)
                    XCTAssertEqual(sets[4].plan.load, .percent)
                }
                _ = try data.validated()
            }
        }
    }

    func testProgramFromAssistedHistoryKeepsTheAssistance() throws {
        let pullup = Exercise(name: "Assisted pull-up", muscle: "Back", equipment: "Machine", mode: .bodyweight)
        let plan = Variant.standard(for: pullup, label: "Day")
        var (source, day) = oneDayLibrary([pullup], [plan])
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try source.start(routineID: day.id, now: start)
        let item = source.activeSession!.exercises[0]
        try source.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
        for set in source.activeSession!.exercises[0].sets { try source.toggleSet(exerciseID: item.id, setID: set.id, now: start.addingTimeInterval(60)) }
        try source.finish(now: start.addingTimeInterval(600))
        let bundle = try HistoryCSV.decode(HistoryCSV.export(source))
        var target = TrainingData.starter()
        try target.importHistory(bundle)
        try target.createProgramFromHistory(bundle, name: "Rebuilt")
        XCTAssertNoThrow(try target.validated())
        let rebuilt = try XCTUnwrap(target.activeProgram?.dayIDs.first.flatMap(target.routine)?.slots.first.flatMap { target.variant($0.variantID) })
        XCTAssertEqual(rebuilt.workingWeight, 0)
        try target.start(routineID: target.activeProgram!.dayIDs[0])
        XCTAssertEqual(target.activeSession!.exercises[0].sets.map(\.weight), [-20, -20, -20])
    }

    func testMyoReplacingRemainingWorkSavedToDayKeepsLoggedWork() throws {
        let raise = Exercise(name: "Lateral raise", muscle: "Shoulders", equipment: "Dumbbell")
        let plan = Variant(exerciseID: raise.id, label: "Day", workingWeight: 8, sets: (0..<3).map { _ in SetPlan(reps: 12, repCeiling: nil) })
        var (data, day) = oneDayLibrary([raise], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        // One working set done; the remaining two become a MYO cluster, today and in the day.
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: true, saveFuture: true)
        let today = data.activeSession!.exercises[0].sets.map(\.plan.kind)
        XCTAssertEqual(today, [.working, .myoActivation, .myoMini, .myoMini, .myoMini, .myoMini])
        XCTAssertEqual(data.variants[0].sets.map(\.kind), today)
    }

    func testDeloadKeepsWholePoundIncrements() throws {
        let lb = WeightUnit.lb
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        var plan = Variant(exerciseID: squat.id, label: "Day", workingWeight: lb.kilograms(150), sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.progression.mode = .linear; plan.progression.deloadAfter = 1; plan.progression.deloadPercent = 10
        var (data, day) = oneDayLibrary([squat], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        for index in item.sets.indices {
            data.activeSession!.exercises[0].sets[index].reps = 3
            try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id)
        }
        try data.finish()
        // 10% off 150 lb is 135 lb, already a multiple of the 2.5 lb increment.
        XCTAssertEqual(lb.display(data.variants[0].workingWeight), 135, accuracy: 0.01)
    }

    func testProgressionMovesATypedSetThatMatchesTheWorkingWeight() throws {
        let lb = WeightUnit.lb
        let press = Exercise(name: "Press", muscle: "Shoulders", equipment: "Barbell")
        var plan = Variant(exerciseID: press.id, label: "Day", workingWeight: lb.kilograms(135), sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.progression.mode = .linear
        var (data, day) = oneDayLibrary([press], [plan])
        func workout(retypeLastSet: Bool) throws {
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            if retypeLastSet {
                // The keypad shows 140 for the last set; the lifter types 140 and saves the day.
                let shown = (lb.display(item.sets[2].weight!) * 100).rounded() / 100
                try data.setLoggedWeight(lb.kilograms(shown), exerciseID: item.id, setID: item.sets[2].id)
                try data.saveSessionPlan(item.id)
            }
            for set in data.activeSession!.exercises[0].sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
            try data.finish()
        }
        try workout(retypeLastSet: false)
        XCTAssertEqual(lb.display(data.variants[0].workingWeight), 140, accuracy: 0.001)
        try workout(retypeLastSet: true)
        let weights = data.variants[0].resolvedWeights.map { lb.display($0 ?? 0) }
        XCTAssertEqual(weights[0], 145, accuracy: 0.01)
        XCTAssertEqual(weights[2], 145, accuracy: 0.01)
    }

    func testKilogramLifterGetsKilogramRoundingIncrementsAndBar() throws {
        var data = TrainingData.starter()
        let saved = data.variants
        data.settings.unit = .kg
        XCTAssertEqual(data.settings.barWeight, 20, accuracy: 0.01)
        // Plans already saved keep their own rounding and increments.
        XCTAssertEqual(data.variants, saved)
        let bench = Exercise(name: "Floor press", muscle: "Chest", equipment: "Barbell")
        data.exercises.append(bench)
        let dayID = data.routines[0].id
        try data.addExercises([bench.id], to: dayID)
        let v = data.variants.firstIndex { $0.exerciseID == bench.id }!
        data.variants[v].setWeight(100, for: data.variants[v].sets[0].id)
        try data.applyWarmups(WarmupPreset.standard.sets, toVariants: [data.variants[v].id])
        // 50%, 70% and 85% of 100 kg, on 2.5 kg steps.
        let warmups = data.variants[v].resolvedWeights.prefix(3).map { $0 ?? 0 }
        XCTAssertEqual(warmups[0], 50, accuracy: 0.01)
        XCTAssertEqual(warmups[1], 70, accuracy: 0.01)
        XCTAssertEqual(warmups[2], 85, accuracy: 0.01)
        XCTAssertEqual(data.variants[v].progression.increment, 2.5, accuracy: 0.001)
        // A swap to a new exercise starts in kilograms too.
        let floor = Exercise(name: "Dumbbell floor press", muscle: "Chest", equipment: "Dumbbell")
        data.exercises.append(floor)
        let slot = data.routines[0].slots.last!
        try data.swapSlotExercise(routineID: dayID, slotID: slot.id, to: floor.id)
        let swapped = try XCTUnwrap(data.routines[0].slots.last.flatMap { data.variant($0.variantID) })
        XCTAssertEqual(swapped.rounding, 2.5, accuracy: 0.001)
        // A bar someone set stays; a bar at the kilogram standard follows a switch back to pounds.
        data.settings.unit = .lb
        XCTAssertEqual(WeightUnit.lb.display(data.settings.barWeight), 45, accuracy: 0.01)
        data.settings.barWeight = WeightUnit.lb.kilograms(35)
        data.settings.unit = .kg
        XCTAssertEqual(WeightUnit.lb.display(data.settings.barWeight), 35, accuracy: 0.01)
    }

    func testTwoDropTapsStayOneChainWhenTheWorkingWeightChanges() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        var plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1, sets: [SetPlan()])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        let drop = SetTechniques.drops(workingWeight: 100, rounding: 1)
        for _ in 0..<2 {
            plan.addTechnique(.drop, plans: drop, replacing: false)
            try data.applyTechnique(to: item.id, plans: drop, isDrop: true, replaceRemaining: false, saveFuture: true)
        }
        XCTAssertEqual(plan.resolvedWeights, [100, 80, 64])
        XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [100, 80, 64])
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 80, 64])
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [110, 88, 70])
        try data.saveSessionPlan(item.id)
        XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [110, 88, 70])
        XCTAssertEqual(Set(data.variant(plan.id)!.sets.map(\.id)).count, 3)
        data.activeSession = nil
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [110, 88, 70])
    }

    func testDropAfterABackOffIsAPercentageOfTheWorkingSet() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        for backOff in [SetPlan(load: .fixed, fixedWeight: 60), SetPlan(load: .percent, percent: 60)] {
            var plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1, sets: [SetPlan(), backOff])
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
            let drop = TechniqueDefaults().plans(.drop)
            for _ in 0..<2 {
                plan.addTechnique(.drop, plans: drop, replacing: false)
                try data.applyTechnique(to: item.id, plans: drop, isDrop: true, replaceRemaining: false, saveFuture: true)
            }
            // The drops are 80% and 64% of the working set, as their labels say, not of the back-off.
            let expected: [Double?] = [100, 60, 80, 64]
            XCTAssertEqual(plan.resolvedWeights, expected)
            XCTAssertEqual(plan.sets.map { plan.weight(for: $0) }, expected)
            XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, expected)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), expected)
            try data.saveSessionPlan(item.id)
            data.activeSession = nil
            try data.start(routineID: day.id)
            let row = data.activeSession!.exercises[0]
            XCTAssertEqual(row.sets.map(\.weight), expected)
            try data.toggleSet(exerciseID: row.id, setID: row.sets[1].id)
            try data.setLoggedWeight(50, exerciseID: row.id, setID: row.sets[1].id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 50, 80, 64])
            try data.setLoggedWeight(125, exerciseID: row.id, setID: row.sets[0].id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [125, 50, 100, 80])
        }
    }

    func testPlansWithABackOffBeforeADropKeepBuild42Loads() throws {
        let lb = WeightUnit.lb
        let bench = Exercise(name: "Bench press")
        let pounds = Variant(exerciseID: bench.id, label: "Day", workingWeight: lb.kilograms(225), rounding: lb.kilograms(5),
                             sets: [SetPlan(), SetPlan(), SetPlan(load: .percent, percent: 85), SetPlan(kind: .drop, load: .percent, percent: 80)])
        func shown(_ weights: [Double?]) -> [Double] { weights.map { (lb.display($0 ?? 0) * 100).rounded() / 100 } }
        XCTAssertEqual(shown(pounds.resolvedWeights), [225, 225, 190, 180])
        XCTAssertEqual(shown(SessionExercise(variant: pounds, exercise: bench).sets.map(\.weight)), [225, 225, 190, 180])
        for backOff in [SetPlan(load: .percent, percent: 85), SetPlan(load: .fixed, fixedWeight: 80)] {
            let kilograms = Variant(exerciseID: bench.id, label: "Day", workingWeight: 100, rounding: 2.5,
                                    sets: [SetPlan(), backOff, SetPlan(kind: .drop, load: .percent, percent: 80), SetPlan(kind: .drop, load: .percent, percent: 64)])
            let loads: [Double?] = [100, backOff.load == .fixed ? 80 : 85, 80, 62.5]
            XCTAssertEqual(kilograms.resolvedWeights, loads)
            XCTAssertEqual(SessionExercise(variant: kilograms, exercise: bench).sets.map(\.weight), loads)
            var (data, day) = oneDayLibrary([bench], [kilograms])
            try data.start(routineID: day.id)
            let row = data.activeSession!.exercises[0]
            try data.setLoggedWeight(110, exerciseID: row.id, setID: row.sets[0].id)
            let raised: [Double?] = [110, backOff.load == .fixed ? 80 : 92.5, 87.5, 70]
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), raised)
            // The Drop button after a logged back-off takes 80% of the working set too.
            (data, day) = oneDayLibrary([bench], [Variant(exerciseID: bench.id, label: "Day", workingWeight: 100, rounding: 2.5, sets: [SetPlan(), backOff])])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
            try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: true)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.weight, 80)
            XCTAssertEqual(data.variants[0].resolvedWeights.last, 80)
        }
    }

    func testDropAfterReturningToWorkingWeightStartsANewChain() throws {
        let lift = Exercise(name: "Row", equipment: "Cable")
        let drop = TechniqueDefaults().plans(.drop)
        for earlier in [drop[0], SetPlan(load: .fixed, fixedWeight: 60), SetPlan(load: .percent, percent: 60)] {
            let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1,
                               sets: [SetPlan(), earlier, SetPlan()])
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let row = data.activeSession!.exercises[0]
            for set in row.sets.prefix(2) { try data.toggleSet(exerciseID: row.id, setID: set.id) }
            for _ in 0..<2 {
                try data.applyTechnique(to: row.id, plans: drop, isDrop: true, replaceRemaining: false, saveFuture: true)
            }
            let loads = data.activeSession!.exercises[0].sets.map(\.weight)
            XCTAssertEqual(Array(loads.suffix(3)), [100, 80, 64])
            XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, loads)
        }
    }

    func testCustomLighterSetsStayRelativeAfterRepeatedAddsAndRelaunch() throws {
        let lift = Exercise(name: "Row", equipment: "Cable")
        for immediate in [true, false] {
            var type = CustomSetType(name: "Back-off", badge: "B").starting(from: .working)
            type.weight = .lighter; type.percent = 20; type.noRestBefore = immediate
            var plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1,
                               sets: [SetPlan(), SetPlan(load: .fixed, fixedWeight: 60)])
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.saveSetType(type)
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
            for _ in 0..<2 {
                try data.addTypedSet(to: item.id, kind: type.countsAs, customTypeID: type.id)
                plan.addCustomSets(type, mode: .strength)
            }
            // Choosing the type on an existing set uses the same chain as quick add.
            var selected = SetPlan()
            type.assign(to: &selected, after: plan.sets[2])
            XCTAssertEqual(selected.percent, plan.sets[3].percent)
            selected.id = plan.sets[3].id
            plan.sets[3] = selected
            // 80% and 64% of the working set, after the fixed back-off as after any other set.
            let expected: [Double?] = [100, 60, 80, 64]
            XCTAssertEqual(plan.resolvedWeights, expected)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), expected)
            try data.saveSessionPlan(item.id)
            data.activeSession = nil
            data = try LocalRepository.decode(LocalRepository.encode(data))
            let dayCSV = try RoutineCSV.export(data, dayID: day.id)
            let shared = try RoutineCSV.decode(dayCSV).content
            XCTAssertEqual(shared.variant(plan.id)?.resolvedWeights, expected)
            try data.start(routineID: day.id)
            let row = data.activeSession!.exercises[0]
            XCTAssertEqual(row.sets.map(\.weight), expected)
            XCTAssertEqual(row.sets[2].plan.kind, immediate ? .drop : .working)
            try data.setLoggedWeight(40, exerciseID: row.id, setID: row.sets[2].id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 60, 40, 32])

            var ordinary = CustomSetType(name: "Percentage", badge: "P").starting(from: .working)
            ordinary.weight = .ofWorking; ordinary.percent = 80
            plan.addCustomSets(ordinary, mode: .strength)
            XCTAssertEqual(plan.resolvedWeights, [100, 60, 80, 64, 80])
            try data.addCustomSets(ordinary, to: row.id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.last!.weight, 80)
        }
    }

    func testClearingALoggedStrengthLoadCannotEraseTheFollowingSets() throws {
        for mode in [ExerciseMode.strength, .bodyweight] {
            let lift = Exercise(name: "Dip", mode: mode)
            let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, sets: [SetPlan(), SetPlan()])
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            let id = item.sets[0].id
            try data.setLoggedWeight(25, exerciseID: item.id, setID: id)
            try data.toggleSet(exerciseID: item.id, setID: id)
            let checked = data
            if mode == .strength {
                XCTAssertThrowsError(try data.setLoggedWeight(nil, exerciseID: item.id, setID: id))
                XCTAssertEqual(data, checked)
                try data.setLoggedWeight(30, exerciseID: item.id, setID: id)
                XCTAssertEqual(data.activeSession?.exercises[0].sets.map(\.weight), [30, 30])
                try data.toggleSet(exerciseID: item.id, setID: id)
            }
            try data.setLoggedWeight(nil, exerciseID: item.id, setID: id)
            XCTAssertEqual(data.activeSession?.exercises[0].sets.map(\.weight), [nil, nil])
            XCTAssertEqual(data.activeSession?.completedSets, mode == .strength ? 0 : 1)
        }
    }

    func testDropAfterALoggedSetUsesTheMoreRecentEntryEvenWhenCleared() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1, sets: [SetPlan(), SetPlan()])
        for entry in [50, nil] as [Double?] {
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
            try data.setLoggedWeight(entry, exerciseID: item.id, setID: item.sets[1].id)
            for _ in 0..<2 {
                try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
            }
            let expected: [Double?] = entry == nil ? [100, nil, nil, nil] : [100, 50, 40, 32]
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), expected)
            try data.setLoggedWeight(75, exerciseID: item.id, setID: item.sets[1].id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 75, 60, 48])
        }
    }

    func testQuickAddAndCustomBackOffRespectTheLatestWorkingWeightOrClear() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1, sets: [SetPlan(), SetPlan()])
        var lighter = CustomSetType(name: "Back-off", badge: "B").starting(from: .working)
        lighter.weight = .lighter
        lighter.percent = 10
        for entry in [50, nil] as [Double?] {
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
            try data.setLoggedWeight(entry, exerciseID: item.id, setID: item.sets[1].id)
            var backOff = data
            try backOff.saveSetType(lighter)
            try backOff.addCustomSets(lighter, to: item.id)
            XCTAssertEqual(backOff.activeSession!.exercises[0].sets.last!.weight, entry == nil ? nil : 45)
            try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.suffix(5).map(\.weight), Array(repeating: entry, count: 5))
            try data.setLoggedWeight(40, exerciseID: item.id, setID: item.sets[1].id)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 40, 40, 40, 40, 40, 40])
        }
    }

    func testQuickMyoInheritsAssistanceButADropOnBodyweightHasNoPercentageLoad() throws {
        let lift = Exercise(name: "Pull-up", mode: .bodyweight)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(load: .none)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-15, exerciseID: item.id, setID: item.sets[0].id)
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), Array(repeating: -15, count: 6))
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        XCTAssertNil(data.activeSession!.exercises[0].sets.last!.weight)
    }

    func testEditingAPercentageDoesNotRoundTheNextDropTwice() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 103, rounding: 5,
                           sets: [SetPlan(), SetPlan(kind: .drop, load: .percent, percent: 90), SetPlan(kind: .drop, load: .percent, percent: 64)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        var rule = item.sets[1].plan
        rule.percent = 80
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[1].id, plan: rule)
        // 64% of 103 rounds down to 65. Only a typed 80 would lead to 64, rounded to 60.
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [103, 80, 65])
        try data.setLoggedWeight(80, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [103, 80, 60])
        data.setAppUnit(.kg)
        let refreshed = data.activeSession!.exercises[0]
        XCTAssertEqual(refreshed.sets[1].weight, 80)
        XCTAssertEqual(refreshed.sets[2].weight, roundDown(64, to: refreshed.roundingIncrement!))
    }

    func testEnteredDropWeightLeadsOnlyTheFollowingDropsInItsChain() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        let drops = SetTechniques.drops(workingWeight: 100, rounding: 1, count: 3)
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1,
                           sets: [SetPlan()] + drops + [SetPlan(), SetPlan(load: .percent, percent: 80)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        func type(_ weight: Double?, into index: Int) throws {
            try data.setLoggedWeight(weight, exerciseID: item.id, setID: item.sets[index].id)
        }
        func loads() -> [Double?] { data.activeSession!.exercises[0].sets.map(\.weight) }
        try type(50, into: 1)
        XCTAssertEqual(loads(), [100, 50, 40, 32, 100, 80])
        try type(125, into: 0)
        XCTAssertEqual(loads(), [125, 50, 40, 32, 125, 100])
        try type(30, into: 2)
        try type(60, into: 1)
        XCTAssertEqual(loads(), [125, 60, 30, 24, 125, 100])
        try type(nil, into: 2)
        XCTAssertEqual(loads(), [125, 60, nil, nil, 125, 100])
        try type(35, into: 2)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[3].id)
        try type(40, into: 2)
        XCTAssertEqual(loads(), [125, 60, 40, 28, 125, 100])
    }

    func testSavingAnEnteredDropAndEditingThePlanKeepTheSameLaterReductions() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        var backoff = CustomSetType(name: "Back-off", badge: "B").starting(from: .working)
        backoff.weight = .lighter; backoff.percent = 20; backoff.more = 2
        for chain in [SetTechniques.drops(workingWeight: 100, rounding: 1, count: 3), backoff.plans(after: SetPlan())] {
            var plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1,
                               sets: [SetPlan()] + chain + [SetPlan(), SetPlan(load: .percent, percent: 80)])
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.saveSetType(backoff)
            try data.start(routineID: day.id)
            let row = data.activeSession!.exercises[0]
            func check(_ offset: Int, _ weight: Double, _ expected: [Double?]) throws {
                plan.setWeight(weight, for: plan.sets[offset].id)
                XCTAssertEqual(plan.resolvedWeights, expected)
                XCTAssertEqual(plan.sets.map { plan.weight(for: $0) }, expected)
                try data.setLoggedWeight(weight, exerciseID: row.id, setID: row.sets[offset].id)
                XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), expected)
                try data.saveSessionPlan(row.id)
                let saved = try XCTUnwrap(data.variant(plan.id))
                XCTAssertEqual(saved.sets.map(\.load), plan.sets.map(\.load))
                XCTAssertEqual(saved.resolvedWeights, expected)
                var reopened = try LocalRepository.decode(LocalRepository.encode(data))
                reopened.activeSession = nil
                try reopened.start(routineID: day.id)
                XCTAssertEqual(reopened.activeSession!.exercises[0].sets.map(\.weight), expected)
            }
            try check(1, 50, [100, 50, 40, 32, 100, 80])
            try check(2, 30, [100, 50, 30, 24, 100, 80])
            try check(1, 60, [100, 60, 30, 24, 100, 80])
        }
    }

    func testSavedDropChainMatchesTheWorkoutWhenThePlanChangedMeanwhile() throws {
        let lift = Exercise(name: "Curl", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, rounding: 1,
                           sets: [SetPlan()] + SetTechniques.drops(workingWeight: 100, rounding: 1, count: 2))
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        // The day editor raises the working weight while today's workout still lifts 100.
        data.variants[0].workingWeight = 120
        let row = data.activeSession!.exercises[0]
        try data.setLoggedWeight(50, exerciseID: row.id, setID: row.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 50, 40])
        try data.saveSessionPlan(row.id)
        XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [100, 50, 40])
    }

    func testSaveToPlanFixesOnlyEnteredPercentagesAndKeepsTheTrainingMax() throws {
        let lift = Exercise(name: "Row", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Max", workingWeight: 100, rounding: 1,
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 50),
                                  SetPlan(load: .percent, percent: 65), SetPlan(load: .percent, percent: 75),
                                  SetPlan(load: .none)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let row = data.activeSession!.exercises[0]
        try data.setLoggedWeight(27.5, exerciseID: row.id, setID: row.sets[0].id)
        try data.toggleSet(exerciseID: row.id, setID: row.sets[1].id)
        try data.setLoggedWeight(70, exerciseID: row.id, setID: row.sets[2].id)
        try data.setLoggedWeight(60, exerciseID: row.id, setID: row.sets[3].id)
        try data.saveSessionPlans()
        var saved = data.variant(plan.id)!
        XCTAssertEqual(saved.workingWeight, 100)
        XCTAssertEqual(saved.sets.map(\.load), [.fixed, .percent, .fixed, .fixed])
        XCTAssertEqual(saved.resolvedWeights, [27.5, 65, 70, 60])
        saved.workingWeight = 120
        XCTAssertEqual(saved.resolvedWeights, [27.5, 78, 70, 60])
    }

    func testCalculatedZeroStaysBlankAfterAWeightEdit() throws {
        let lift = Exercise(name: "Cable raise", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, rounding: 2.5,
                           sets: [SetPlan(), SetPlan(load: .percent, percent: 10)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertNil(item.sets[1].weight)
        try data.setLoggedWeight(15, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertTrue(item.needsWeight(data.activeSession!.exercises[0].sets[1]))
        try data.setLoggedWeight(0, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertFalse(item.needsWeight(data.activeSession!.exercises[0].sets[1]))
    }

    func testConvertingTheSetAfterADropDropsFromThatDrop() throws {
        let lb = WeightUnit.lb
        let curl = Exercise(name: "Curl", muscle: "Biceps", equipment: "Dumbbell")
        let plan = Variant(exerciseID: curl.id, label: "Day", workingWeight: lb.kilograms(100), sets: (0..<4).map { _ in SetPlan(reps: 10, repCeiling: nil) })
        var (data, day) = oneDayLibrary([curl], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[1].id, to: .drop)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[2].id, to: .drop)
        var live = data.activeSession!.exercises[0].sets.map { lb.display($0.weight ?? 0) }
        XCTAssertEqual(live[1], 80, accuracy: 0.01)
        // 80% of the 80 lb drop is 64 lb, rounded down to 62.5 lb; the Drop button's two-drop chain gives the same.
        XCTAssertEqual(live[2], 62.5, accuracy: 0.01)
        // A weight typed for a drop is what the next drop comes off: 80% of 70 lb is 56, rounded down to 55.
        try data.setLoggedWeight(lb.kilograms(70), exerciseID: item.id, setID: item.sets[2].id)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[3].id, to: .drop)
        live = data.activeSession!.exercises[0].sets.map { lb.display($0.weight ?? 0) }
        XCTAssertEqual(live[3], 55, accuracy: 0.01)
        // The day editor's conversion.
        var saved = plan
        saved.convertSet(saved.sets[1].id, to: .drop, defaults: TechniqueDefaults())
        saved.convertSet(saved.sets[2].id, to: .drop, defaults: TechniqueDefaults())
        XCTAssertEqual(lb.display(saved.resolvedWeights[2] ?? 0), 62.5, accuracy: 0.01)
    }

    func testReapplyingDropAfterAnEditedDropKeepsLoggedAndManuallyEnteredWeights() throws {
        let lift = Exercise(name: "Cable lateral raise", equipment: "Cable")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 50, rounding: 2.5, sets: [
            SetPlan(), SetPlan(kind: .drop, load: .percent, percent: 80),
            SetPlan(kind: .drop, load: .percent, percent: 80),
            SetPlan(kind: .drop, load: .percent, percent: 64)
        ])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(57.125, exerciseID: item.id, setID: item.sets[1].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[2].id)
        let logged = data.activeSession!.exercises[0].sets[2].weight
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[2].id, to: .drop)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].weight, logged)
        try data.setLoggedWeight(35, exerciseID: item.id, setID: item.sets[2].id)
        try data.setLoggedWeight(29, exerciseID: item.id, setID: item.sets[3].id)
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[3].id, to: .drop)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[3].weight, 29)
    }

    func testTechniqueConversionPreservesAnEnteredOrClearedPercentageLoad() throws {
        let lift = Exercise(name: "Squat")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 80, sets: [
            SetPlan(kind: .warmup, load: .percent, percent: 75), SetPlan()
        ])
        for weight in [59.125, 0, nil] as [Double?] {
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0], id = item.sets[0].id
            try data.setLoggedWeight(weight, exerciseID: item.id, setID: id)
            try data.convertSessionSet(exerciseID: item.id, setID: id, to: .myo)
            let converted = data.activeSession!.exercises[0].sets
            XCTAssertEqual(converted[0].plan.kind, .myoActivation)
            XCTAssertEqual(converted[0].weight, weight)
            XCTAssertEqual(converted[0].weightIsEdited, true)
            XCTAssertEqual(converted[1].plan.kind, .myoMini)
            XCTAssertEqual(converted[1].weight, weight)
            XCTAssertEqual(converted[1].weightIsEdited, false)
            // Converting a warm-up should not overwrite the original working sets.
            XCTAssertEqual(converted.last?.weight, 80)
            try data.convertSessionSet(exerciseID: item.id, setID: id, to: .drop)
            let drop = data.activeSession!.exercises[0].sets[0]
            XCTAssertEqual(drop.weight, weight)
            XCTAssertEqual(drop.weightIsEdited, true)
        }
    }

    func testWorkingSetAddedAfterAFailureSetIsNotAmrap() throws {
        let row = Exercise(name: "Row", muscle: "Back", equipment: "Barbell")
        let plan = Variant(exerciseID: row.id, label: "Day", workingWeight: 60, sets: (0..<3).map { _ in SetPlan(reps: 8, repCeiling: nil) })
        var (data, day) = oneDayLibrary([row], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        var failure = item.sets[2].plan; failure.changeType(to: .failure)
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[2].id, plan: failure)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].plan.repTarget, "8+")
        try data.addTypedSet(to: item.id, kind: .working)
        let added = data.activeSession!.exercises[0].sets.last!
        XCTAssertEqual(added.plan.kind, .working)
        XCTAssertFalse(added.plan.amrap)
        XCTAssertEqual(added.plan.repTarget, "8")
        XCTAssertEqual(added.reps, 8)
        // Another Failure set after it aims past the target again.
        try data.addTypedSet(to: item.id, kind: .failure)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last!.plan.repTarget, "8+")
    }

    func testSupersetMissKeepsDropAndMyoRest() throws {
        let curl = Exercise(name: "Curl", muscle: "Biceps", equipment: "Dumbbell")
        let pushdown = Exercise(name: "Pushdown", muscle: "Triceps", equipment: "Cable")
        let curlPlan = Variant(exerciseID: curl.id, label: "Day", workingWeight: 15, sets: SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 2, rest: 20))
        let pushPlan = Variant(exerciseID: pushdown.id, label: "Day", workingWeight: 20, sets: [SetPlan(reps: 10, repCeiling: nil)])
        let now = Date(timeIntervalSince1970: 1_000_000)
        // Alone, an activation that falls short of 15 still rests 20 seconds before its mini-sets.
        var (data, day) = oneDayLibrary([curl, pushdown], [curlPlan, pushPlan])
        data.settings.failRest = 180
        try data.start(routineID: day.id)
        var item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].reps = 12
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(20))
        // In a superset it should be the same.
        (data, day) = oneDayLibrary([curl, pushdown], [curlPlan, pushPlan], group: "g")
        data.settings.failRest = 180
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].reps = 12
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(20))
        // A working set short of its target, with a drop right after it, goes straight to the drop.
        var dropPlan = Variant(exerciseID: curl.id, label: "Day", workingWeight: 15, sets: [SetPlan(reps: 10, repCeiling: nil)])
        dropPlan.addTechnique(.drop, plans: TechniqueDefaults().plans(.drop), replacing: false)
        (data, day) = oneDayLibrary([curl, pushdown], [dropPlan, pushPlan], group: "g")
        data.settings.failRest = 180
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[0].reps = 7
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertNil(data.restDeadline)
        // A miss on the last set before moving to the other exercise still gets the longer rest.
        data.activeSession!.exercises[0].sets[1].reps = 5
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now)
        let push = data.activeSession!.exercises[1]
        data.activeSession!.exercises[1].sets[0].reps = 6
        try data.toggleSet(exerciseID: push.id, setID: push.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(180))
    }

    func testCorrectingLoggedMiniRepsRestoresTheActualRowsAndUsesTheOriginalCheckTime() throws {
        let lift = Exercise(name: "Lateral raise"), partner = Exercise(name: "Press")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 10, restSeconds: 90,
                           sets: SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 3, rest: 20))
        let second = Variant(exerciseID: partner.id, label: "Day", workingWeight: 50)
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        for transition: Int? in [nil, 0, 10] {
            var (data, day) = oneDayLibrary([lift, partner], [plan, second], group: transition == nil ? "" : "pair")
            for i in data.routines[0].slots.indices { data.routines[0].slots[i].transitionSeconds = transition }
            try data.start(routineID: day.id, now: now.addingTimeInterval(-100))
            let item = data.activeSession!.exercises[0], id = item.sets[1].id
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now.addingTimeInterval(-40))
            try data.setLoggedWeight(8.125, exerciseID: item.id, setID: item.sets[2].id)
            try data.setLoggedReps(4, exerciseID: item.id, setID: item.sets[2].id, now: now)
            data.skipSessionSet(exerciseID: item.id, setID: item.sets[3].id)
            let original = Array(data.activeSession!.exercises[0].sets.suffix(2))
            try data.toggleSet(exerciseID: item.id, setID: id, now: now)
            XCTAssertEqual(data.restDeadline, now.addingTimeInterval(20))
            try data.setLoggedReps(2, exerciseID: item.id, setID: id, now: now.addingTimeInterval(3))
            XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 2)
            XCTAssertEqual(data.restDeadline, transition == 0 ? nil : now.addingTimeInterval(Double(transition ?? 90)))
            data = try LocalRepository.decode(LocalRepository.encode(data))
            try data.setLoggedReps(3, exerciseID: item.id, setID: id, now: now.addingTimeInterval(4))
            try data.setLoggedReps(5, exerciseID: item.id, setID: id, now: now.addingTimeInterval(5))
            let corrected = data.activeSession!.exercises[0]
            XCTAssertEqual(Array(corrected.sets.dropFirst(2)), original)
            XCTAssertNil(corrected.removedMiniSets)
            XCTAssertNil(corrected.endedClusters)
            XCTAssertEqual(corrected.sets[1].completedAt, now)
            XCTAssertEqual(data.activeSession!.completedSets, 2)
            XCTAssertEqual(data.restDeadline, now.addingTimeInterval(20))
        }
    }

    func testAWeightCorrectedWhileMiniSetsAreHiddenFollowsTheirEntryBoundaries() throws {
        for mode in [ExerciseMode.strength, .bodyweight] {
            let lift = Exercise(name: "Dip", mode: mode)
            var plans = SetTechniques.myo(miniReps: 5, miniSets: 4, rest: 20)
            if mode == .bodyweight { for i in plans.indices { plans[i].load = .none } }
            let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: mode == .strength ? 50 : 0, sets: plans)
            let corrected = mode == .strength ? 45.0 : -15.0
            for undo in [false, true] {
                var (data, day) = oneDayLibrary([lift], [plan])
                try data.start(routineID: day.id)
                let item = data.activeSession!.exercises[0], first = item.sets[1].id
                try data.setLoggedWeight(5, exerciseID: item.id, setID: item.sets[3].id)
                try data.setLoggedReps(2, exerciseID: item.id, setID: first)
                try data.toggleSet(exerciseID: item.id, setID: first)
                try data.setLoggedWeight(corrected, exerciseID: item.id, setID: first)
                XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 2)
                data = try LocalRepository.decode(LocalRepository.encode(data))
                try data.saveSessionPlans()
                XCTAssertEqual(Array(data.variants[0].resolvedWeights.dropFirst()), [corrected, corrected, 5, 5])
                if undo { try data.toggleSet(exerciseID: item.id, setID: first) }
                else { try data.setLoggedReps(5, exerciseID: item.id, setID: first) }
                let restored = data.activeSession!.exercises[0].sets
                XCTAssertEqual(restored.map(\.id), item.sets.map(\.id))
                XCTAssertEqual(restored.dropFirst().map(\.weight), [corrected, corrected, 5, 5])
            }
        }
    }

    func testARepCorrectionDoesNotStartANewRestOrOverwriteAnotherSetsRest() throws {
        let lift = Exercise(name: "Curl")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 10, restSeconds: 60,
                           sets: [SetPlan(reps: 8, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil)])
        var (data, day) = oneDayLibrary([lift], [plan])
        let now = Date(timeIntervalSince1970: 1_792_000_000)
        data.settings.failRest = 120
        try data.start(routineID: day.id, now: now)
        let item = data.activeSession!.exercises[0], id = item.sets[0].id
        try data.toggleSet(exerciseID: item.id, setID: id, now: now)
        try data.setLoggedReps(5, exerciseID: item.id, setID: id, now: now.addingTimeInterval(10))
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(120))
        for end: Date? in [now.addingTimeInterval(135), nil, now.addingTimeInterval(60)] {
            data.restDeadline = end
            try data.setLoggedReps(8, exerciseID: item.id, setID: id, now: now.addingTimeInterval(65))
            try data.setLoggedReps(5, exerciseID: item.id, setID: id, now: now.addingTimeInterval(66))
            XCTAssertEqual(data.restDeadline, end)
        }
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now.addingTimeInterval(75))
        try data.setLoggedReps(8, exerciseID: item.id, setID: id, now: now.addingTimeInterval(80))
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(135))
    }

    func testUncheckingAMissAfterRelaunchRestoresTheActualMiniSetsAndEntries() throws {
        let lift = Exercise(name: "Lateral raise")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 10,
                           sets: SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 3, rest: 20))
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        let id = item.sets[1].id
        data.activeSession!.exercises[0].sets[1].plan.restSeconds = 17
        data.activeSession!.exercises[0].sets[1].enterReps(2)
        data.activeSession!.exercises[0].sets[1].rpe = 10
        try data.setLoggedWeight(8.125, exerciseID: item.id, setID: item.sets[2].id)
        data.activeSession!.exercises[0].sets[2].enterReps(4)
        data.activeSession!.exercises[0].sets[3].plan.reps = 3
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[3].id)
        let original = data.activeSession!.exercises[0].sets
        try data.toggleSet(exerciseID: item.id, setID: id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 2)
        data = try LocalRepository.decode(LocalRepository.encode(data))
        try data.saveSessionPlans()
        XCTAssertEqual(data.variants[0].sets.map(\.id), original.map(\.plan.id))
        XCTAssertEqual(data.variants[0].sets.map(\.reps), [15, 5, 5, 3])
        XCTAssertEqual(data.variants[0].sets[2].weightOverride, 8.125)
        try data.toggleSet(exerciseID: item.id, setID: id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets, original)
        XCTAssertNil(data.activeSession!.exercises[0].removedMiniSets)
        XCTAssertNil(data.activeSession!.exercises[0].endedClusters)
    }

    func testMiniSetRestoreValidatesHiddenRowsAndSupportsOlderWorkouts() throws {
        let lift = Exercise(name: "Lateral raise")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 10, sets: SetTechniques.myo(miniSets: 3))
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0], id = item.sets[1].id
        data.activeSession!.exercises[0].sets[1].enterReps(1)
        data.activeSession!.exercises[0].sets[1].rpe = 9.5
        try data.toggleSet(exerciseID: item.id, setID: id)
        var invalid = data
        invalid.activeSession!.exercises[0].endedClusters?[id.uuidString]?.following[0].id = id
        XCTAssertThrowsError(try invalid.validated())
        invalid = data
        invalid.activeSession!.exercises[0].endedClusters?[id.uuidString]?.following[0].reps = -1
        XCTAssertThrowsError(try invalid.validated())
        invalid = data
        invalid.activeSession!.exercises[0].removedMiniSets = nil
        XCTAssertThrowsError(try invalid.validated())
        var finished = data
        try finished.finish()
        XCTAssertNil(finished.sessions.last?.exercises[0].endedClusters)
        // An earlier build only knew how many mini-sets the miss took out.
        data.activeSession!.exercises[0].endedClusters = nil
        data = try LocalRepository.decode(LocalRepository.encode(data))
        try data.toggleSet(exerciseID: item.id, setID: id)
        let restored = data.activeSession!.exercises[0].sets
        XCTAssertEqual(restored.count, 4)
        XCTAssertEqual(restored[2].reps, 5)
        XCTAssertNil(restored[2].rpe)
        XCTAssertNoThrow(try data.validated())
    }

    func testUncheckingAMissedMiniSetRestoresThePlannedCluster() throws {
        let raise = Exercise(name: "Lateral raise", muscle: "Shoulders", equipment: "Dumbbell")
        // The day plans three mini-sets; the app-wide MYO setup says four.
        let plan = Variant(exerciseID: raise.id, label: "Day", workingWeight: 8, sets: SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 3, rest: 20))
        var (data, day) = oneDayLibrary([raise], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        let mini = item.sets[2]
        func minis() -> Int { data.activeSession!.exercises[0].sets.filter { $0.plan.kind == .myoMini }.count }
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        data.activeSession!.exercises[0].sets[2].reps = 3
        try data.toggleSet(exerciseID: item.id, setID: mini.id)
        XCTAssertEqual(minis(), 2)
        // Unchecking the mistyped mini-set brings back the one mini-set it removed, not two.
        try data.toggleSet(exerciseID: item.id, setID: mini.id)
        XCTAssertEqual(minis(), 3)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.restSeconds), [20, 20, 20, nil])
        // A miss on the last planned mini-set removes nothing, so unchecking it adds nothing.
        data.activeSession!.exercises[0].sets[2].reps = 5
        try data.toggleSet(exerciseID: item.id, setID: mini.id)
        let last = data.activeSession!.exercises[0].sets[3]
        data.activeSession!.exercises[0].sets[3].reps = 2
        try data.toggleSet(exerciseID: item.id, setID: last.id)
        try data.toggleSet(exerciseID: item.id, setID: last.id)
        XCTAssertEqual(minis(), 3)
        // Finished history keeps no record of it.
        try data.toggleSet(exerciseID: item.id, setID: last.id)
        try data.finish()
        XCTAssertNil(data.sessions[0].exercises[0].removedMiniSets)
    }

    func testSamePlanTwiceInAWorkoutProgressesTheSameWhicheverComesFirst() throws {
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        var plan = Variant(exerciseID: squat.id, label: "Day", workingWeight: 100, sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.progression.mode = .linear; plan.progression.deloadAfter = 1; plan.progression.increment = 2.5; plan.rounding = 2.5
        func result(addedFirst: Bool) throws -> Double {
            var (data, day) = oneDayLibrary([squat], [plan])
            data.settings.autoOrder = false
            try data.start(routineID: day.id)
            // The same exercise added again: the same plan, with a set short of its target.
            try data.addExerciseToSession(squat.id)
            if addedFirst { data.activeSession!.exercises.swapAt(0, 1) }
            for e in data.activeSession!.exercises.indices {
                let item = data.activeSession!.exercises[e]
                for (s, set) in item.sets.enumerated() {
                    if item.slotID == nil, s == 2 { data.activeSession!.exercises[e].sets[s].reps = 3 }
                    try data.toggleSet(exerciseID: item.id, setID: set.id)
                }
            }
            try data.finish()
            return data.variants[0].workingWeight
        }
        XCTAssertEqual(try result(addedFirst: false), try result(addedFirst: true), accuracy: 0.001)
    }

    func testSyncNeverWritesARevisionItCannotRead() throws {
        var state = DeviceSyncState()
        state.clock = Int64.max - 3
        var library = TrainingData.starter()
        try state.capture(library)
        let before = try DeviceSyncState.decode(state.encoded())
        library.exercises[0].name += " II"
        XCTAssertThrowsError(try state.capture(library))
        XCTAssertEqual(state, before)
        state.clock = Int64.max - 1
        XCTAssertThrowsError(try state.encoded())
    }

    func testAReplicaFromANewerBuildOrPastTheLimitsIsNotDamaged() throws {
        var state = DeviceSyncState()
        try state.capture(.starter())
        let bytes = try state.encoded()
        XCTAssertEqual(try DeviceSyncState.decodeUnlessDamaged(bytes), state)
        XCTAssertNil(try DeviceSyncState.decodeUnlessDamaged(Data("damaged".utf8)))
        XCTAssertNil(try DeviceSyncState.decodeUnlessDamaged(Data(String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: #""clock":1"#, with: #""clock":-1"#).utf8)))
        var newer = state
        newer.version = 2
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        XCTAssertThrowsError(try DeviceSyncState.decodeUnlessDamaged(encoder.encode(newer)))
        XCTAssertThrowsError(try DeviceSyncState.decodeUnlessDamaged(bytes, limit: bytes.count - 1))
    }

    func testSyncKeepsRecordKindsFromANewerAppVersion() throws {
        let original = TrainingData.starter()
        var newer = DeviceSyncState(), older = DeviceSyncState()
        try newer.capture(original)
        // A record of a kind this build does not read, written by a newer build.
        let key = "futurekind/\(UUID().uuidString)"
        newer.clock += 1
        newer.records[key] = SyncRecord(revision: SyncRevision(counter: newer.clock, device: newer.deviceID), payload: Data("{}".utf8))
        let local = try older.merge([newer], into: TrainingData())
        XCTAssertNotNil(older.records[key]?.payload)
        // The older device's next sync captures first, with no edit in between.
        try older.capture(local)
        XCTAssertNotNil(older.records[key]?.payload)
        // The newer device merges the older one's replica and must still have its record.
        _ = try newer.merge([older], into: original)
        XCTAssertNotNil(newer.records[key]?.payload)
    }

    func testSyncKeepsFieldsANewerAppVersionWroteInRecordsItReads() throws {
        let original = TrainingData.starter()
        var newer = DeviceSyncState(), older = DeviceSyncState()
        try newer.capture(original)
        var local = try older.merge([newer], into: original)
        try older.capture(local)
        // A newer build edits a day and writes it with a field this build does not know.
        let dayID = original.routines[0].id, key = "routine/\(dayID.uuidString)"
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(newer.records[key]?.payload)) as? [String: Any])
        fields["notes"] = "from a newer build"; fields["futureField"] = 1
        let payload = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys])
        newer.clock += 1
        newer.records[key] = SyncRecord(revision: SyncRevision(counter: newer.clock, device: newer.deviceID), payload: payload)
        local = try older.merge([newer], into: local)
        XCTAssertEqual(local.routine(dayID)?.notes, "from a newer build")
        // The older device's next capture, with no edit, leaves the record as the newer build wrote it.
        let clock = older.clock
        try older.capture(local)
        XCTAssertEqual(older.clock, clock)
        XCTAssertEqual(older.records[key]?.payload, payload)
        // So does the first capture after a relaunch, with nothing remembered.
        var relaunched = try DeviceSyncState.decode(older.encoded())
        try relaunched.capture(local)
        XCTAssertEqual(relaunched.clock, clock)
        XCTAssertEqual(relaunched.records[key]?.payload, payload)
        // An edit here still goes out.
        local.routines[local.routines.firstIndex { $0.id == dayID }!].notes = "edited here"
        try relaunched.capture(local)
        XCTAssertEqual(relaunched.clock, clock + 1)
    }

    func testSyncMakesTheNextProgramInThisDevicesOrderCurrentWhenAnotherDeviceDeletesTheCurrentOne() throws {
        var data = TrainingData.starter()
        // The oldest program has the lowest id, so it comes first in record order.
        let current = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!, next = UUID(uuidString: "EEEEEEEE-0000-0000-0000-000000000001")!
        let oldest = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        data.programs = [TrainingProgram(id: current, name: "Current"), TrainingProgram(id: next, name: "Next"), TrainingProgram(id: oldest, name: "Oldest")]
        data.activeProgramID = current
        var here = DeviceSyncState(), there = DeviceSyncState()
        try here.capture(data)
        var other = try there.merge([here], into: data)
        other.removeProgram(current)
        try there.capture(other)
        let merged = try here.merge([there], into: data)
        XCTAssertNil(merged.program(current))
        XCTAssertEqual(merged.activeProgramID, next)
        // The same as deleting it on this device.
        var deletedHere = data
        deletedHere.removeProgram(current)
        XCTAssertEqual(deletedHere.activeProgramID, merged.activeProgramID)
    }

    func testSyncResumesFromThisDevicesOwnCopyWhenItsReplicaStartsOver() throws {
        let deviceID = UUID()
        var data = TrainingData.starter(), device = DeviceSyncState(deviceID: deviceID), other = DeviceSyncState()
        let dayID = data.routines[0].id, key = "routine/\(dayID.uuidString)"
        // Several syncs: the other device holds this one's latest note on the day.
        for note in ["old 1", "old 2", "old 3"] {
            data.routines[0].notes = note
            try device.capture(data)
            let received = try other.merge([device], into: data)
            try other.capture(received)
        }
        let published = device
        // This device's replica file is lost, and the lifter edits the day before the next sync.
        var fresh = DeviceSyncState(deviceID: deviceID)
        data.routines[0].notes = "new after reset"
        // The pass reads the folder: this device's own copy and the other device's replica.
        fresh.resume(from: [published, other])
        XCTAssertEqual(fresh.deviceID, deviceID)
        try fresh.capture(data)
        let merged = try fresh.merge([published, other], into: data)
        XCTAssertEqual(merged.routine(dayID)?.notes, "new after reset")
        // Only the edit has a new revision; the rest keep the ones already published.
        XCTAssertEqual(fresh.records[key]?.revision, SyncRevision(counter: published.clock + 1, device: deviceID))
        XCTAssertEqual(fresh.records.filter { $0.value.revision.counter > published.clock }.count, 1)
        let exerciseKey = "exercise/\(data.exercises[0].id.uuidString)"
        XCTAssertEqual(fresh.records[exerciseKey]?.revision, published.records[exerciseKey]?.revision)
        // The other device takes the edit.
        XCTAssertEqual(try other.merge([fresh], into: data).routine(dayID)?.notes, "new after reset")
    }

    func testAReplicaThatStartsOverKeepsTheWorkoutsInThisDevicesCopyThatTheLibraryLacks() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000), deviceID = UUID()
        var data = TrainingData.starter(unit: .kg), backup = data
        let workout = try finishSession(&data, day: 0, at: start, minutes: 30)
        var phone = DeviceSyncState(deviceID: deviceID)
        data = try phone.synchronize(data, with: [])
        let published = try DeviceSyncState.decode(phone.encoded())
        // With sync off, a backup from before the workout is restored and edited, and the replica file is lost. The
        // replica starts over from this device's copy in the folder, whose workout the lifter never confirmed deleting.
        backup.routines[0].notes = "Restored"
        var fresh = DeviceSyncState(deviceID: deviceID)
        let merged = try fresh.synchronize(backup, with: [published])
        XCTAssertEqual(merged.sessions.map(\.id), [workout])
        XCTAssertEqual(merged.routines[0].notes, "Restored")
        XCTAssertEqual(fresh.sessionIDs, [workout])
        var other = DeviceSyncState()
        XCTAssertEqual(try other.merge([fresh], into: .starter(unit: .kg)).sessions.map(\.id), [workout])
        // A replica this device held records the deletion, which the lifter confirmed when it was counted.
        var held = phone
        XCTAssertEqual(held.sessionIDs.subtracting(backup.sessions.map(\.id)), [workout])
        XCTAssertTrue(try held.synchronize(backup, with: [published]).sessions.isEmpty)
    }

    func testSyncMovesToANewIdentityWhenAnotherInstallWritesAheadUnderItsOwn() throws {
        // A phone and a copy restored from its backup share one identity. The old phone syncs a change past the backup.
        let deviceID = UUID(), data = TrainingData.starter(), program = try XCTUnwrap(data.activeProgram)
        var phone = DeviceSyncState(deviceID: deviceID)
        try phone.capture(data)
        var restored = try DeviceSyncState.decode(phone.encoded())
        var phoneData = data, restoredData = data
        phoneData.programs[0].notes = "old phone"
        try phone.capture(phoneData)
        // The restored copy changes the same record before it reads the folder.
        restoredData.programs[0].notes = "restored copy"
        restored.resume(from: [phone])
        XCTAssertNotEqual(restored.deviceID, deviceID)
        try restored.capture(restoredData)
        let merged = try restored.merge([phone], into: restoredData)
        XCTAssertEqual(merged.program(program.id)?.notes, "restored copy")
        // The old phone reads the restored copy's replica as another device's, and both end up the same.
        let phoneMerged = try phone.merge([restored], into: phoneData)
        XCTAssertEqual(phoneMerged.programs, merged.programs)
        // This device's own copy, not ahead of its replica, changes nothing.
        var same = phone
        same.resume(from: [phone])
        XCTAssertEqual(same, phone)
    }

    /// A phone ahead of a tablet, and a workout the tablet edits after taking it from the phone. Each pass's replica
    /// is read back from its file.
    private struct StoppedMerge {
        let workout: UUID, key: String
        var phone = DeviceSyncState(), tablet = DeviceSyncState()
        var phoneData = TrainingData.starter(unit: .kg), tabletData = TrainingData.starter(unit: .kg)
        init(start: Date, finish: (inout TrainingData, Date) throws -> UUID) throws {
            workout = try finish(&phoneData, start); key = "session/\(workout.uuidString)"
            phoneData = try phone.synchronize(phoneData, with: [])
            tabletData = try tablet.synchronize(tabletData, with: [phone])
            for note in ["a", "b", "c"] {
                phoneData.routines[0].notes = note
                phoneData = try phone.synchronize(phoneData, with: [])
            }
        }
        mutating func editOnTablet(_ notes: String) throws {
            tabletData.sessions[tabletData.sessions.firstIndex { $0.id == workout }!].notes = notes
            try tablet.capture(tabletData)
            tablet = try DeviceSyncState.decode(tablet.encoded())
        }
        /// The phone's pass merging the tablet's replica: its staged replica, and the library it saves.
        func mergeOnPhone() throws -> (staged: DeviceSyncState, library: TrainingData) {
            var staged = phone
            let library = try staged.synchronize(phoneData, with: [tablet])
            return (try DeviceSyncState.decode(staged.encoded()), library)
        }
    }

    func testAMergeSavedWithoutItsReplicaKeepsTheOtherDevicesRevision() throws {
        var setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        let workout = setup.workout, key = setup.key
        try setup.editOnTablet("first")
        let tabletFirst = setup.tablet.records[key]
        // The phone saves the merged library and stops before writing its replica. Its staged replica stays.
        var (staged, library) = try setup.mergeOnPhone()
        XCTAssertEqual(library.sessions.first { $0.id == workout }?.notes, "first")
        try setup.editOnTablet("second")
        let dayID = library.routines[1].id
        library.routines[1].notes = "edited here"
        // After the relaunch, the phone's first pass reads the folder, which already holds the tablet's second edit,
        // or can't read it and captures alone. Either way the merged record keeps the tablet's first revision, and
        // the phone's own edit gets a new one.
        var read = try DeviceSyncState.decode(setup.phone.encoded()), alone = read
        let readLibrary = try read.synchronize(library, with: [setup.tablet], adopting: staged)
        try alone.capture(library, adopting: staged)
        XCTAssertEqual(alone.records[key], tabletFirst)
        for replica in [read, alone] {
            XCTAssertEqual(replica.records["routine/\(dayID.uuidString)"]?.revision, SyncRevision(counter: setup.phone.clock + 1, device: setup.phone.deviceID))
        }
        // The tablet's second edit wins on both devices, by either path.
        for (replica, synced) in [(read, readLibrary), (alone, library)] {
            var phone = replica, tablet = setup.tablet
            let tabletData = try tablet.synchronize(setup.tabletData, with: [phone])
            let phoneData = try phone.synchronize(synced, with: [tablet])
            for data in [tabletData, phoneData] {
                XCTAssertEqual(data.sessions.first { $0.id == workout }?.notes, "second")
                XCTAssertEqual(data.routine(dayID)?.notes, "edited here")
            }
            XCTAssertEqual(phone.records, tablet.records)
        }
        // A deletion merged the same way keeps the tablet's revision too.
        setup.tabletData.sessions.removeAll { $0.id == workout }
        try setup.tablet.capture(setup.tabletData)
        (staged, library) = try setup.mergeOnPhone()
        var relaunched = try DeviceSyncState.decode(setup.phone.encoded())
        try relaunched.capture(library, adopting: staged)
        XCTAssertEqual(relaunched.records[key], setup.tablet.records[key])
    }

    func testAnEditAfterAMergeSavedWithoutItsReplicaComesAfterTheMergedRevisions() throws {
        var setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        let workout = setup.workout, key = setup.key
        // The tablet runs ahead of the phone's clock, and its newest edit is the workout.
        for note in ["t1", "t2", "t3", "t4", "t5", "first"] { try setup.editOnTablet(note) }
        XCTAssertGreaterThan(setup.tablet.clock, setup.phone.clock)
        var (staged, library) = try setup.mergeOnPhone()
        // A capture with nothing to stamp, as when the library save never landed, keeps the stopped merge's clock too.
        var unchanged = try DeviceSyncState.decode(setup.phone.encoded())
        try unchanged.capture(setup.phoneData, adopting: staged)
        XCTAssertEqual(unchanged.records, setup.phone.records)
        XCTAssertEqual(unchanged.clock, staged.clock)
        // After the relaunch, before any pass, the lifter corrects the merged workout on the phone.
        library.sessions[library.sessions.firstIndex { $0.id == workout }!].notes = "phone"
        var relaunched = try DeviceSyncState.decode(setup.phone.encoded())
        try relaunched.capture(library, adopting: staged)
        XCTAssertGreaterThan(try XCTUnwrap(relaunched.records[key]).revision, try XCTUnwrap(setup.tablet.records[key]).revision)
        var tablet = setup.tablet
        let tabletData = try tablet.synchronize(setup.tabletData, with: [relaunched])
        XCTAssertEqual(tabletData.sessions.first { $0.id == workout }?.notes, "phone")
        XCTAssertEqual(try relaunched.synchronize(library, with: [tablet]).sessions.first { $0.id == workout }?.notes, "phone")
    }

    func testAStagedMergeDescribesOnlyTheLibraryItWasSavedFor() throws {
        var setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        let workout = setup.workout
        let before = try XCTUnwrap(setup.phoneData.sessions.first { $0.id == workout }?.notes)
        try setup.editOnTablet("first")
        var (staged, library) = try setup.mergeOnPhone()
        XCTAssertTrue(staged.describes(library))
        // A library saved before the merge is not the one it describes.
        XCTAssertFalse(staged.describes(setup.phoneData))
        // Taken as the replica of the merged library, an edit back to the value before the merge is an edit.
        var replica = staged
        library.sessions[library.sessions.firstIndex { $0.id == workout }!].notes = before
        XCTAssertFalse(replica.describes(library))
        try replica.capture(library)
        var tablet = setup.tablet
        XCTAssertEqual(try tablet.synchronize(setup.tabletData, with: [replica]).sessions.first { $0.id == workout }?.notes, before)
    }

    func testAReplicaTakesTheIdentityAStagedMergeMovedTo() throws {
        let setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        var (staged, library) = try setup.mergeOnPhone()
        // Another install wrote under the phone's identity, so the pass moved it to a new one before it stopped.
        staged.deviceID = UUID()
        library.exercises[0].name = "Renamed"
        var replica = try DeviceSyncState.decode(setup.phone.encoded())
        replica.adopt(staged, heldBy: library)
        XCTAssertEqual(replica.deviceID, staged.deviceID)
    }

    func testAnEditAfterAStagedFirstMergeIsAnEditNotASeed() throws {
        // The tablet renames a starter exercise; a fresh phone's first merge takes it in and stops before its replica.
        var tablet = DeviceSyncState(), tabletData = TrainingData.starter(unit: .kg)
        tabletData = try tablet.synchronize(tabletData, with: [])
        let starterName = tabletData.exercises[0].name
        tabletData.exercises[0].name = "Tablet name"
        try tablet.capture(tabletData)
        var staged = DeviceSyncState()
        var library = try staged.synchronize(TrainingData.starter(unit: .kg), with: [tablet])
        XCTAssertEqual(library.exercises.first { $0.id == tabletData.exercises[0].id }?.name, "Tablet name")
        // After the relaunch the lifter renames it back. That edit wins over the tablet's.
        let index = try XCTUnwrap(library.exercises.firstIndex { $0.id == tabletData.exercises[0].id })
        library.exercises[index].name = starterName
        var phone = DeviceSyncState()
        try phone.capture(library, adopting: staged)
        let key = "exercise/\(tabletData.exercises[0].id.uuidString)"
        XCTAssertGreaterThan(try XCTUnwrap(phone.records[key]).revision, try XCTUnwrap(tablet.records[key]).revision)
        XCTAssertEqual(try phone.synchronize(library, with: [tablet]).exercises[index].name, starterName)
    }

    func testAReplicaTakesInTheStagedRecordsALibraryHoldsAndNothingElse() throws {
        var setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        let workout = setup.workout, key = setup.key
        try setup.editOnTablet("first")
        var (staged, library) = try setup.mergeOnPhone()
        // A library saved before the merge takes in nothing but the clock.
        var before = try DeviceSyncState.decode(setup.phone.encoded())
        before.adopt(staged, heldBy: setup.phoneData)
        XCTAssertEqual(before.records, setup.phone.records)
        XCTAssertEqual(before.clock, staged.clock)
        // One saved with the merge and another edit takes in the merged workout, and leaves the edit to be captured.
        library.exercises[0].name = "Renamed"
        XCTAssertFalse(staged.describes(library))
        var held = try DeviceSyncState.decode(setup.phone.encoded())
        held.adopt(staged, heldBy: library)
        XCTAssertEqual(held.records[key], staged.records[key])
        let exerciseKey = "exercise/\(library.exercises[0].id.uuidString)"
        XCTAssertEqual(held.records[exerciseKey], setup.phone.records[exerciseKey])
        XCTAssertEqual(held.clock, staged.clock)
        // The edit then comes after the merge, and the merged workout stays the tablet's.
        try held.capture(library)
        XCTAssertGreaterThan(try XCTUnwrap(held.records[exerciseKey]).revision.counter, staged.clock)
        XCTAssertEqual(held.records[key], staged.records[key])
        _ = workout
    }

    func testAMergeStoppedBeforeTheLibraryWasSavedPublishesNothingOfItsOwn() throws {
        var setup = try StoppedMerge(start: Date(timeIntervalSince1970: 1_800_000_000)) { try finishSession(&$0, day: 0, at: $1, minutes: 30) }
        let workout = setup.workout
        try setup.editOnTablet("first")
        // The phone stages the merge and stops before the library is saved.
        let staged = try setup.mergeOnPhone().staged
        var relaunched = try DeviceSyncState.decode(setup.phone.encoded())
        try relaunched.capture(setup.phoneData, adopting: staged)
        XCTAssertEqual(relaunched.records, setup.phone.records)
        // The stopped merge's clock still counts, so a later edit comes after every revision it took in.
        XCTAssertEqual(relaunched.clock, staged.clock)
        // The tablet keeps its edit, and the phone's next merge takes it.
        var tablet = setup.tablet
        XCTAssertEqual(try tablet.synchronize(setup.tabletData, with: [relaunched]).sessions.first { $0.id == workout }?.notes, "first")
        XCTAssertEqual(try relaunched.synchronize(setup.phoneData, with: [tablet], adopting: staged).sessions.first { $0.id == workout }?.notes, "first")
        // The same holds for a deletion the stopped merge staged.
        setup.tabletData.sessions.removeAll { $0.id == workout }
        try setup.tablet.capture(setup.tabletData)
        let deletion = try setup.mergeOnPhone().staged
        var again = try DeviceSyncState.decode(setup.phone.encoded())
        try again.capture(setup.phoneData, adopting: deletion)
        XCTAssertEqual(again.records, setup.phone.records)
    }

    func testSyncSurvivesADayDeletedWhileAnotherDeviceTrains() throws {
        let original = TrainingData.starter()
        // Fixed device ids so the training device's program edit wins the revision tie.
        let tablet = DeviceSyncState(deviceID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let phone = DeviceSyncState(deviceID: UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000001")!)
        var tabletState = tablet, phoneState = phone
        try tabletState.capture(original)
        var phoneData = try phoneState.merge([tabletState], into: original)
        var tabletData = original
        let program = try XCTUnwrap(original.activeProgram)
        // Phone: the program's next workout, which advances the program.
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try phoneData.start(routineID: program.dayIDs[0], now: start)
        let item = phoneData.activeSession!.exercises[1]
        try phoneData.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(300))
        try phoneData.finish(now: start.addingTimeInterval(3600))
        // Tablet, before it sees that: deletes the program's third day.
        tabletData.removeDay(program.dayIDs[2])
        try tabletState.capture(tabletData); try phoneState.capture(phoneData)
        // Each device merges the other's replica. Neither should be stuck.
        let phoneMerged = try phoneState.merge([tabletState], into: phoneData)
        let tabletMerged = try tabletState.merge([phoneState], into: tabletData)
        XCTAssertEqual(phoneMerged.sessions.count, 1); XCTAssertEqual(tabletMerged.sessions.count, 1)
        XCTAssertNil(phoneMerged.routine(program.dayIDs[2]))
        // The program keeps its other days and moves on to the second, as the workout did.
        XCTAssertEqual(phoneMerged.program(program.id)?.dayIDs, Array(program.dayIDs.prefix(2)))
        XCTAssertEqual(phoneMerged.program(program.id)?.nextDayID, program.dayIDs[1])
        XCTAssertEqual(phoneMerged.programs, tabletMerged.programs)
    }

    func testSyncSurvivesTheSameCustomSetTypeCreatedOnTwoDevices() throws {
        let original = TrainingData.starter()
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(original); _ = try right.merge([left], into: original)
        var a = original, b = original
        try a.saveSetType(CustomSetType(name: "Paused", badge: "P"))
        try b.saveSetType(CustomSetType(name: "Paused", badge: "P"))
        // Each device uses its own copy in a saved day and a quick-add button.
        a.variants[0].sets[0].customTypeID = a.customSetTypes[0].id
        b.variants[1].sets[0].customTypeID = b.customSetTypes[0].id
        b.settings.quickAdd = ["drop", "type:\(b.customSetTypes[0].id.uuidString)"]
        try left.capture(a); try right.capture(b)
        let merged = try right.merge([left], into: b)
        XCTAssertEqual(merged.customSetTypes.filter { $0.name == "Paused" }.count, 1)
        let kept = merged.customSetTypes[0].id
        XCTAssertEqual(merged.variants.first { $0.id == a.variants[0].id }?.sets[0].customTypeID, kept)
        XCTAssertEqual(merged.variants.first { $0.id == b.variants[1].id }?.sets[0].customTypeID, kept)
        XCTAssertEqual(merged.settings.quickAdd, ["drop", "type:\(kept.uuidString)"])
        // The other device ends up with the same one.
        var aState = left
        try aState.capture(a)
        var bState = right
        try bState.capture(merged)
        let other = try aState.merge([bState], into: a)
        XCTAssertEqual(other.customSetTypes, merged.customSetTypes)
    }

    func testSyncSurvivesTheSameSwapMadeOnTwoDevices() throws {
        let original = TrainingData.starter()
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(original); _ = try right.merge([left], into: original)
        var a = original, b = original
        let day = original.dayTemplates[0], slot = day.slots[0]
        let dumbbell = try XCTUnwrap(original.exercises.first { $0.name == "Incline dumbbell press" })
        // Both devices swap the same exercise in the same day before they sync.
        try a.swapSlotExercise(routineID: day.id, slotID: slot.id, to: dumbbell.id)
        try b.swapSlotExercise(routineID: day.id, slotID: slot.id, to: dumbbell.id)
        try left.capture(a); try right.capture(b)
        let merged = try right.merge([left], into: b)
        XCTAssertNoThrow(try merged.validated())
        let planID = merged.routine(day.id)?.slots[0].variantID
        XCTAssertEqual(planID.flatMap(merged.variant)?.exerciseID, dumbbell.id)
    }

    func testSaveKeepsOnlyAValidFileAsPrevious() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("data.json"))
        var data = TrainingData.starter()
        func previousNotes() throws -> String { try LocalRepository.decode(Data(contentsOf: repo.backupURL)).routines[0].notes }
        try repo.save(data)
        data.routines[0].notes = "second"
        try repo.save(data)
        XCTAssertEqual(try previousNotes(), "")
        // A damaged file written by something else is not kept, even right after this process saved.
        try Data("broken".utf8).write(to: repo.url)
        data.routines[0].notes = "third"
        try repo.save(data)
        XCTAssertEqual(try previousNotes(), "")
        // A copy of the repository that loaded the file knows it is valid.
        let reader = LocalRepository(url: repo.url)
        _ = try reader.load()
        data.routines[0].notes = "fourth"
        try reader.save(data)
        XCTAssertEqual(try previousNotes(), "third")
    }

    func testSyncReadsAnotherDevicesChangeToARecordThisDeviceCaptured() throws {
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        var a = TrainingData.starter()
        try a.start(routineID: a.dayTemplates[0].id, now: start)
        let item = a.activeSession!.exercises[1]
        try a.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try a.finish(now: start.addingTimeInterval(600))
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(a)
        var b = try right.merge([left], into: TrainingData())
        try right.capture(b)
        let dayID = a.dayTemplates[0].id, sessionID = a.sessions[0].id
        // The other device edits records this one captured and has not changed since.
        b.routines[b.routines.firstIndex { $0.id == dayID }!].notes = "from the other device"
        b.sessions[0].notes = "felt strong"
        try right.capture(b)
        let fromFile = try DeviceSyncState.decode(left.encoded())
        a = try left.merge([right], into: a)
        XCTAssertEqual(a.routine(dayID)?.notes, "from the other device")
        XCTAssertEqual(a.sessions.first { $0.id == sessionID }?.notes, "felt strong")
        // The same merge from a replica read back from its file, with nothing remembered, gives the same library.
        var reread = fromFile
        XCTAssertEqual(try reread.merge([right], into: TrainingData.starter()).sessions, a.sessions)
        // This device's next edit to that record goes out, not the value it had before the merge.
        a.routines[a.routines.firstIndex { $0.id == dayID }!].notes = "edited here"
        try left.capture(a)
        b = try right.merge([left], into: b)
        XCTAssertEqual(b.routine(dayID)?.notes, "edited here")
        XCTAssertEqual(left.records, right.records)
    }

    func testHealthSplitsAWatchWorkoutAcrossALiftAndALaterShorterRun() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        let lift = try finishSession(&data, day: 0, at: start, minutes: 60, exercises: [1])
        let run = try finishSession(&data, day: 1, at: start.addingTimeInterval(62 * 60), minutes: 25, exercises: [2])
        // One watch workout left running through both: 5 kcal a minute while lifting, 12 while running.
        let segments = (0..<87).map { minute in
            HealthSegment(start: start.addingTimeInterval(Double(minute) * 60), end: start.addingTimeInterval(Double(minute + 1) * 60), kcal: minute < 61 ? 5 : 12)
        }
        let total = segments.reduce(0) { $0 + $1.kcal }
        let watch = HealthWorkout(start: start, end: start.addingTimeInterval(87 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: total, averageHeartRate: 130, energySegments: segments)
        var other = data
        _ = data.reconcileHealth([watch], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(data.sessions.first { $0.id == lift }?.health?.activeKcal ?? 0, 61 * 5, accuracy: 0.001)
        XCTAssertEqual(data.sessions.first { $0.id == run }?.health?.activeKcal ?? 0, 26 * 12, accuracy: 0.001)
        // A watch workout that ends a few minutes after the lift, before the run starts, stays with the lift.
        let short = HealthWorkout(start: start, end: start.addingTimeInterval(61 * 60), sourceName: "Apple Watch", activityName: "Strength training", activeKcal: 300)
        _ = other.reconcileHealth([short], now: start.addingTimeInterval(3 * 3600))
        XCTAssertEqual(other.sessions.first { $0.id == lift }?.health?.activeKcal ?? 0, 300, accuracy: 0.001)
        XCTAssertNil(other.sessions.first { $0.id == run }?.health?.activeKcal)
    }

    func testTwoFreshInstallsDoNotDuplicateTheStarterLibraryWhenSynced() throws {
        let phone = TrainingData.starter(), tablet = TrainingData.starter()
        XCTAssertEqual(phone, tablet)
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(phone); try right.capture(tablet)
        let merged = try right.merge([left], into: tablet)
        XCTAssertEqual(merged.exercises.count, phone.exercises.count)
        XCTAssertEqual(merged.programs.count, 1)
        XCTAssertEqual(merged.routines.count, phone.routines.count)
        XCTAssertEqual(merged.variants.count, phone.variants.count)
    }

    func testHistoryCSVKeepsAMRAPAndFailureTargets() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        var item = data.activeSession!.exercises[1]
        item.sets[0].plan.amrap = true; item.sets[0].plan.reps = 5; item.sets[0].plan.repCeiling = nil; item.sets[0].reps = 9
        item.sets[1].plan.changeType(to: .failure); item.sets[1].reps = 11
        data.activeSession!.exercises[1] = item
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: start.addingTimeInterval(120))
        try data.finish(now: start.addingTimeInterval(1800))
        let before = data.sessions[0].exercises.first { $0.id == item.id }!.sets.filter { $0.completedAt != nil }
        XCTAssertEqual(before.compactMap(\.plan.repTarget), ["5+", "8+"])
        let after = try HistoryCSV.decode(HistoryCSV.export(data)).content.sessions[0].exercises.first { $0.id == item.id }!.sets
        XCTAssertEqual(after.compactMap(\.plan.repTarget), ["5+", "8+"])
        // A file from an earlier build, without the column, reads as plain targets.
        var table = try CSVCodec.parse(HistoryCSV.export(data))
        let column = try XCTUnwrap(table[0].firstIndex(of: "target_amrap"))
        table = table.map { row in var copy = row; copy.remove(at: column); return copy }
        let legacy = try HistoryCSV.decode(CSVCodec.render(table)).content.sessions[0].exercises.first { $0.id == item.id }!.sets
        XCTAssertEqual(legacy.compactMap(\.plan.repTarget), ["5", "8-10"])
    }

    func testCSVExportAndImportsKeepPartReps() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let item = data.activeSession!.exercises[1]
        try data.setLoggedReps(8.5, exerciseID: item.id, setID: item.sets[0].id)
        try data.setLoggedReps(10, exerciseID: item.id, setID: item.sets[1].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: start.addingTimeInterval(120))
        try data.finish(now: start.addingTimeInterval(1800))
        let bytes = HistoryCSV.export(data), table = try CSVCodec.parse(bytes)
        let column = try XCTUnwrap(table[0].firstIndex(of: "reps"))
        XCTAssertEqual(table.dropFirst().map { $0[column] }, ["8.5", "10"])
        let sets = try HistoryCSV.decode(bytes).content.sessions[0].exercises.first { $0.id == item.id }!.sets
        XCTAssertEqual(sets.map(\.repCount), [8.5, 10])
        XCTAssertEqual(sets.map(\.plan.repTarget), item.sets.prefix(2).map(\.plan.repTarget))
        // Another app's file keeps a part rep; a range's minimum stays whole.
        let hevy = try externalImport([["title", "start_time", "exercise_title", "weight_kg", "reps"],
            ["Upper", "2026-10-18T10:00:00Z", "Bench Press (Barbell)", "60", "8.5"],
            ["Upper", "2026-10-18T10:00:00Z", "Bench Press (Barbell)", "60", "8"]])
        XCTAssertEqual(hevy.content.sessions[0].exercises[0].sets.map(\.repCount), [8.5, 8])
        XCTAssertTrue(failure { try externalImport([["title", "start_time", "exercise_title", "weight_kg", "rep_min", "rep_max"],
            ["Upper", "2026-10-18T10:00:00Z", "Bench Press (Barbell)", "60", "8.5", "10"]]) }.hasPrefix("Reps must be whole numbers"))
    }

    func testDayCSVKeepsAnExerciseThatHasNoSets() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[1].variantID }!
        data.variants[v].sets = []
        let bundle = try RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id))
        XCTAssertEqual(bundle.content.routines.first?.slots.count, day.slots.count)
        XCTAssertEqual(bundle.content.routines.first?.slots.map { bundle.content.variant($0.variantID)?.sets.count }, [5, 0, 3])
        // A day whose only exercise has no sets exports and imports too.
        data.routines[data.routines.firstIndex { $0.id == day.id }!].slots = [day.slots[1]]
        var target = TrainingData.starter()
        let imported = try target.importRoutines(RoutineCSV.decode(RoutineCSV.export(data, dayID: day.id)))
        XCTAssertTrue(imported.isEmpty)
        XCTAssertEqual(target.dayTemplates.last?.slots.count, 1)
    }

    func testStrongReimportInAnotherTimeZoneSkipsKnownWorkouts() throws {
        let saved = NSTimeZone.default
        defer { NSTimeZone.default = saved }
        let bytes = CSVCodec.render([
            ["Date", "Workout Name", "Duration", "Exercise Name", "Set Order", "Weight", "Reps", "Distance", "Seconds", "Notes", "Workout Notes", "RPE"],
            ["2026-10-18 09:30:00", "Upper", "1h", "Bench press", "1", "135", "5", "", "", "", "", ""]])
        var options = ExternalHistoryCSV.detect(try CSVCodec.parse(bytes)[0]); options.weightUnit = .lb
        NSTimeZone.default = TimeZone(identifier: "America/New_York")!
        var local = TrainingData()
        XCTAssertEqual(try local.importHistory(ExternalHistoryCSV.decode(bytes, options: options)), 1)
        // The same file, imported again after travelling.
        NSTimeZone.default = TimeZone(identifier: "Europe/Berlin")!
        XCTAssertEqual(try local.importHistory(ExternalHistoryCSV.decode(bytes, options: options)), 0)
        // A workout an earlier build imported, under the id it gave, is still recognised in the same time zone.
        NSTimeZone.default = TimeZone(identifier: "America/New_York")!
        let bundle = try ExternalHistoryCSV.decode(bytes, options: options)
        let earlier = try XCTUnwrap(bundle.previousSessionIDs[bundle.content.sessions[0].id]?.first)
        var older = TrainingData()
        XCTAssertEqual(try older.importHistory(bundle), 1)
        older.sessions[0].id = earlier
        XCTAssertEqual(try older.importHistory(ExternalHistoryCSV.decode(bytes, options: options)), 0)
    }

    func testHealthRemovesItsOwnCopyWhenSyncDeletesTheSession() throws {
        var (data, id, start) = try healthLibrary()
        data.settings.health = HealthSettings(read: true, write: true, writeSince: start.addingTimeInterval(-86_400))
        let copy = HealthWorkout(start: start, end: start.addingTimeInterval(70 * 60), sourceName: "Setform", isOwn: true, sessionID: id, activityName: "Strength training")
        data.recordSavedHealthWorkout(copy.id, for: id)
        XCTAssertEqual(data.reconcileHealth([copy], now: start.addingTimeInterval(3 * 3600)).deletions, [])
        // Another device deleted the workout; the merge removes it here without going through deleteSession.
        var here = DeviceSyncState(), there = DeviceSyncState()
        try here.capture(data)
        var other = try there.merge([here], into: TrainingData())
        other.sessions.removeAll { $0.id == id }
        try there.capture(other)
        data = try here.merge([there], into: data)
        XCTAssertNil(data.sessions.first { $0.id == id })
        XCTAssertEqual(data.reconcileHealth([copy], now: start.addingTimeInterval(4 * 3600)).deletions, [copy.id])
        // It stays queued until Apple Health has deleted it, and never reaches the shared folder.
        XCTAssertEqual(data.reconcileHealth([], now: start.addingTimeInterval(5 * 3600)).deletions, [copy.id])
        XCTAssertNil(data.withoutHealthData.healthCopiesToDelete)
        data.forgetDeletedHealthCopies([copy.id])
        XCTAssertNil(data.healthCopiesToDelete)
        XCTAssertEqual(data.reconcileHealth([], now: start.addingTimeInterval(5 * 3600)).deletions, [])
        // A copy this app saved on another device, for a workout this device never had, is left alone:
        // its workout may simply not have synced here yet.
        let elsewhere = HealthWorkout(start: start.addingTimeInterval(86_400), end: start.addingTimeInterval(90_000), sourceName: "Setform", isOwn: true, sessionID: UUID(), activityName: "Strength training")
        XCTAssertEqual(data.reconcileHealth([elsewhere], now: start.addingTimeInterval(2 * 86_400)).deletions, [])
    }

    func testMonthComparisonOnItsLastDayStillUsesEqualElapsedDays() {
        let calendar = comparisonCalendar()
        for (month, day) in [(3, 30), (3, 31), (10, 31)] {
            let now = comparisonDate(2026, month, day, calendar)
            let ranges = ComparisonPeriod.month.ranges(month: now, now: now, calendar: calendar)
            let current = calendar.dateComponents([.day], from: ranges.current.start, to: ranges.current.end).day
            let previous = calendar.dateComponents([.day], from: ranges.previous.start, to: ranges.previous.end).day
            XCTAssertEqual(current, previous)
        }
        // A month that has ended compares whole months.
        let april = comparisonDate(2026, 4, 2, calendar)
        let march = ComparisonPeriod.month.ranges(month: comparisonDate(2026, 3, 15, calendar), now: april, calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.day], from: march.previous.start, to: march.previous.end).day, 28)
    }

    func testLibraryTooLargeToLoadIsNeverSaved() throws {
        // The real limit is 100 MB, about 10,000 long workouts; a small one stands in for it here.
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_000_000)
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let item = data.activeSession!.exercises[1]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try data.finish(now: start.addingTimeInterval(600))
        let size = try LocalRepository.encode(data).count
        // Whatever encode writes under a limit, decode reads under the same limit.
        XCTAssertNoThrow(try LocalRepository.decode(LocalRepository.encode(data, limit: size), limit: size))
        // One more workout goes over it, and is refused when saving rather than when loading.
        var session = data.sessions[0]; session.id = UUID()
        session.changeStart(to: start.addingTimeInterval(86_400))
        for e in session.exercises.indices { session.exercises[e].id = UUID() }
        data.sessions.append(session)
        XCTAssertThrowsError(try LocalRepository.encode(data, limit: size))
        // Sync replicas keep to their reader's limit too.
        var state = DeviceSyncState()
        try state.capture(data)
        let replica = try state.encoded().count
        XCTAssertNoThrow(try DeviceSyncState.decode(state.encoded(limit: replica), limit: replica))
        XCTAssertThrowsError(try state.encoded(limit: replica - 1))
    }

    func testSupersetWarmupShortOfItsRepsKeepsWarmupRest() throws {
        let curl = Exercise(name: "Curl", muscle: "Biceps", equipment: "Dumbbell")
        let pushdown = Exercise(name: "Pushdown", muscle: "Triceps", equipment: "Cable")
        let curlPlan = Variant(exerciseID: curl.id, label: "Day", workingWeight: 15, sets: [SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil)])
        let pushPlan = Variant(exerciseID: pushdown.id, label: "Day", workingWeight: 20, sets: [SetPlan(reps: 10, repCeiling: nil)])
        let now = Date(timeIntervalSince1970: 1_000_000)
        for group in ["", "g"] {
            var (data, day) = oneDayLibrary([curl, pushdown], [curlPlan, pushPlan], group: group)
            data.settings.failRest = 180
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            data.activeSession!.exercises[0].sets[0].reps = 3
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
            XCTAssertEqual(data.restDeadline, now.addingTimeInterval(60))
        }
    }

    func testPlatesMakeTheHeaviestLoadableWeightWithTheHeaviestPlatesFirst() {
        let lb = WeightUnit.lb
        let pounds = PlateSet(bar: lb.kilograms(45), plates: [45, 35, 25, 10, 5, 2.5], unit: .lb)
        // 60% of 165 is 99: pound plates go in 5 lb steps, so a warm-up rounds down to 95.
        XCTAssertEqual(lb.display(pounds.loadable(atMost: lb.kilograms(99))), 95, accuracy: 0.0001)
        XCTAssertEqual(lb.display(pounds.loadable(atMost: lb.kilograms(135))), 135, accuracy: 0.0001)
        // Under the bar is the bar.
        XCTAssertEqual(lb.display(pounds.loadable(atMost: lb.kilograms(30))), 45, accuracy: 0.0001)
        // 165 loads as 45 + 10 + 5 a side, as a lifter loads it, not 35 + 25.
        XCTAssertEqual(pounds.loading(lb.kilograms(165)), PlateSet.Loading(plates: [45, 10, 5], short: 0))
        XCTAssertEqual(pounds.loading(lb.kilograms(45)), PlateSet.Loading(plates: [], short: 0))
        // A weight the plates cannot make reads as the one under it and what is left out.
        let odd = pounds.loading(lb.kilograms(97.5))
        XCTAssertEqual(odd?.plates, [25]); XCTAssertEqual(odd?.short ?? 0, 2.5, accuracy: 0.0001); XCTAssertEqual(odd?.exact, false)
        XCTAssertNil(pounds.loading(lb.kilograms(40)))
        // Sizes the greedy choice gets wrong: 40 a side from 25s and 20s is two 20s.
        let gym = PlateSet(bar: 20, plates: [25, 20], unit: .kg)
        XCTAssertEqual(gym.loading(100), PlateSet.Loading(plates: [20, 20], short: 0))
        XCTAssertEqual(gym.loadable(atMost: 75), 70, accuracy: 0.0001)
        // Kilogram plates down to 1.25 make 2.5 kg steps on a 20 kg bar.
        let kilos = PlateSet(bar: 20, plates: [25, 20, 15, 10, 5, 2.5, 1.25], unit: .kg)
        XCTAssertEqual(kilos.loadable(atMost: 61.9), 60, accuracy: 0.0001)
        XCTAssertEqual(kilos.loading(102.5)?.plates, [25, 15, 1.25])
    }

    func testFractionalPlateSizesDoNotHideExactCombinationsAtHigherWeights() {
        let lb = WeightUnit.lb
        // Four 45s leave a gap. Eight 25s still fit, even with odd fractional plates enabled.
        let gym = PlateSet(bar: lb.kilograms(45), plates: [45, 25, 7.001], unit: lb)
        XCTAssertEqual(gym.loading(lb.kilograms(445))?.plates, Array(repeating: 25.0, count: 8))
        XCTAssertEqual(lb.display(gym.loadable(atMost: lb.kilograms(445))), 445, accuracy: 0.000001)
        // Both the calculator and the keypad display thousandths.
        XCTAssertEqual(gym.loading(lb.kilograms(135.001))?.exact, false)
    }

    func testExtremePlateCountsDoNotBuildUnboundedPreviewsOrBreakRounding() {
        let tiny = PlateSet(bar: 20, plates: [0.001], unit: .kg)
        XCTAssertEqual(tiny.loadable(atMost: 20), 20)
        XCTAssertEqual(tiny.loading(20.002)?.plates, [0.001])
        XCTAssertNil(tiny.loading(100_000))
        XCTAssertNil(tiny.loading(99_999_999_999_999))
        XCTAssertNil(tiny.loading(.greatestFiniteMagnitude))
        let light = PlateSet(bar: 20, plates: [0.125], unit: .kg)
        XCTAssertNil(light.loading(101.23))
        XCTAssertEqual(light.roundedPercentage(101.23), 101)
        XCTAssertEqual(light.roundedPercentage(19), 19)
        XCTAssertEqual(light.loading(20.25)?.plates, [0.125])
    }

    func testPlateLoadMatchesExhaustiveCombinationsIncludingHeaviestPlatePreference() {
        // Work in eighths. Enumerate every way of making up to 10 per side, independently
        // of the solver, choosing by weight first and then by the heaviest plates.
        for sizes in [[25, 20, 7], [40, 25, 16], [30, 19, 17], [45, 35, 25, 10, 5], [12, 7, 3]] {
            var best: [Int: [Int]] = [:]
            func visit(_ load: Int, _ chosen: [Int], starting: Int) {
                if best[load] == nil || best[load]!.lexicographicallyPrecedes(chosen) { best[load] = chosen }
                for i in sizes.indices.dropFirst(starting) where load + sizes[i] <= 80 {
                    visit(load + sizes[i], chosen + [sizes[i]], starting: i)
                }
            }
            visit(0, [], starting: 0)
            for unit in WeightUnit.allCases {
                let gym = PlateSet(bar: unit.kilograms(20), plates: sizes.map { Double($0) / 8 }, unit: unit)
                for side in 0...80 {
                    let target = unit.kilograms(20 + Double(side) / 4)
                    let made = (0...side).last { best[$0] != nil }!
                    XCTAssertEqual(gym.loading(target)?.plates, best[made]?.map { Double($0) / 8 })
                    XCTAssertEqual(unit.display(gym.loadable(atMost: target)), 20 + Double(made) / 4, accuracy: 0.000001)
                }
            }
        }
    }

    func testAPercentageUnderTheBarKeepsItsWeight() throws {
        var data = TrainingData.starter()
        let bench = data.exercises.first { $0.name == "Bench press" }!
        let lb = WeightUnit.lb
        // A light working weight on an EZ bar or a Smith machine, under the 45 lb bar in Settings.
        let plan = Variant(exerciseID: bench.id, label: "Day", workingWeight: lb.kilograms(40), rounding: lb.kilograms(2.5),
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil), SetPlan(reps: 8, repCeiling: nil),
                                  SetPlan(kind: .drop, load: .percent, percent: 80, reps: 10, repCeiling: nil)])
        let shown = plan.resolvedWeights(plates: data.plateSet(for: bench.id)).map { $0.map(lb.display) }
        // 20 and 30 lb, not the bar's 45, which is heavier than the 40 lb working set.
        XCTAssertEqual(shown[0] ?? 0, 20, accuracy: 0.0001); XCTAssertEqual(shown[1] ?? 0, 40, accuracy: 0.0001); XCTAssertEqual(shown[2] ?? 0, 30, accuracy: 0.0001)
        // At 70 lb the 80% drop is over the bar and still rounds to the plates: 56 lb loads as 55.
        var heavier = plan; heavier.workingWeight = lb.kilograms(70)
        let drop = heavier.resolvedWeights(plates: data.plateSet(for: bench.id))[2].map(lb.display) ?? 0
        XCTAssertEqual(drop, 55, accuracy: 0.0001)
        data.variants.append(plan)
        var day = Routine(name: "Light bench"); day.slots = [RoutineSlot(variantID: plan.id)]
        data.routines.append(day)
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map { lb.display($0.weight ?? 0).rounded() }, [20, 40, 30])
    }

    func testALiftsBarFromAnEarlierBuildIsKeptAndItsPlatesUseTheSettingsBar() throws {
        var data = TrainingData.starter()
        let lb = WeightUnit.lb
        // A 25 lb EZ bar, as builds 40 to 46 saved it.
        var curl = Exercise(name: "EZ-bar curl", muscle: "Biceps", equipment: "Barbell")
        curl.bar = lb.kilograms(25)
        data.exercises.append(curl)
        XCTAssertEqual(lb.display(data.plateSet(for: curl.id)!.bar), 45, accuracy: 0.0001)
        let plan = Variant(exerciseID: curl.id, label: "Day", workingWeight: lb.kilograms(75), rounding: lb.kilograms(2.5),
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 8, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil)])
        data.variants.append(plan)
        var day = Routine(name: "Arms"); day.slots = [RoutineSlot(variantID: plan.id)]
        data.routines.append(day)
        try data.start(routineID: day.id)
        // On the 45 lb bar in Settings, 37.5 lb is under the bar and keeps its weight.
        XCTAssertEqual(lb.display(data.activeSession!.exercises[0].sets[0].weight ?? 0), 37.5, accuracy: 0.0001)
        XCTAssertNoThrow(try data.validated())
        // The lift's bar is saved and read back as it was.
        let reopened = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(lb.display(reopened.exercise(curl.id)?.bar ?? 0), 25, accuracy: 0.0001)
    }

    func testBarbellPercentagesRoundToThePlatesAndOtherLiftsDoNot() throws {
        var data = TrainingData.starter()
        let bench = data.exercises.first { $0.name == "Bench press" }!
        let lateral = data.exercises.first { $0.name == "Cable lateral raise" }!
        XCTAssertNotNil(data.plateSet(for: bench.id)); XCTAssertNil(data.plateSet(for: lateral.id))
        XCTAssertTrue(TrainingData.usesBar("Smith Machine")); XCTAssertFalse(TrainingData.usesBar("Machine"))
        let lb = WeightUnit.lb
        let plan = Variant(exerciseID: bench.id, label: "Day", workingWeight: lb.kilograms(165), rounding: lb.kilograms(2.5),
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 60, reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil),
                                  SetPlan(kind: .drop, load: .percent, percent: 80, reps: 10, repCeiling: nil)])
        // The day shows what the workout will: 99 and 132 lb become 95 and 130.
        let shown = plan.resolvedWeights(plates: data.plateSet(for: bench.id)).map { $0.map(lb.display) }
        XCTAssertEqual(shown[0] ?? 0, 95, accuracy: 0.0001); XCTAssertEqual(shown[1] ?? 0, 165, accuracy: 0.0001); XCTAssertEqual(shown[2] ?? 0, 130, accuracy: 0.0001)
        XCTAssertEqual(plan.resolvedWeights.first.flatMap { $0 }.map(lb.display) ?? 0, 97.5, accuracy: 0.0001)
        let plates = data.plateSet(for: bench.id)
        XCTAssertEqual(plan.sets.map { plan.weight(for: $0, plates: plates) }, plan.resolvedWeights(plates: plates))
        var draft = plan.sets[0]
        draft.percent = 75
        XCTAssertEqual(lb.display(plan.weight(for: draft, plates: plates) ?? 0), 120, accuracy: 0.0001)
        var ramp = plan
        ramp.sets += [SetPlan(), SetPlan(), SetPlan()]
        ramp.setWeight(lb.kilograms(155), for: ramp.sets[3].id)
        ramp.setWeight(lb.kilograms(145), for: ramp.sets[5].id)
        XCTAssertEqual(lb.display(ramp.inheritedWeight(for: ramp.sets[5])), 155, accuracy: 0.0001)
        XCTAssertEqual(ramp.sets.map { ramp.weight(for: $0, plates: plates) }, ramp.resolvedWeights(plates: plates))
        data.variants.append(plan)
        var day = Routine(name: "Bench"); day.slots = [RoutineSlot(variantID: plan.id)]
        data.routines.append(day)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(lb.display(item.sets[0].weight ?? 0), 95, accuracy: 0.0001)
        // A new working weight carries the warm-up and the drop with it, still on the plates.
        try data.setLoggedWeight(lb.kilograms(185), exerciseID: item.id, setID: item.sets[1].id)
        let after = data.activeSession!.exercises[0].sets.map { lb.display($0.weight ?? 0) }
        XCTAssertEqual(after[0], 110, accuracy: 0.0001); XCTAssertEqual(after[2], 145, accuracy: 0.0001)
        // An unset working weight stays unknown rather than becoming the empty bar.
        let unset = Variant(exerciseID: bench.id, label: "New", sets: [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil), SetPlan()])
        XCTAssertEqual(unset.resolvedWeights(plates: data.plateSet(for: bench.id)).first ?? nil, 0)
        // No plate sizes, no plate rounding.
        data.settings.platesLB = []
        XCTAssertNil(data.plateSet(for: bench.id))
    }

    func testPlateChangesRefreshOnlyUntouchedPercentagesAndKeepWarmupsConsistent() throws {
        let lb = WeightUnit.lb
        let bench = Exercise(name: "Bench press", muscle: "Chest", equipment: "Barbell")
        let plan = Variant(exerciseID: bench.id, label: "Day", workingWeight: lb.kilograms(195), sets: [
            SetPlan(kind: .warmup, load: .percent, percent: 100, reps: 3, repCeiling: nil),
            SetPlan(load: .percent, percent: 50),
            SetPlan(load: .percent, percent: 50),
            SetPlan(load: .percent, percent: 50)
        ])
        var (data, day) = oneDayLibrary([bench], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        func weights() -> [Double] {
            data.activeSession!.exercises[0].sets.map { (lb.display($0.weight ?? 0) * 100).rounded() / 100 }
        }
        XCTAssertEqual(weights(), [95, 95, 95, 95])
        try data.setLoggedWeight(lb.kilograms(92), exerciseID: item.id, setID: item.sets[2].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[3].id)
        var before = data
        data.settings.platesLB.append(1.25)
        data.refreshBars(since: before)
        XCTAssertEqual(weights(), [97.5, 97.5, 92, 95])
        before = data
        data.settings.barWeight = lb.kilograms(46)
        data.refreshBars(since: before)
        // 96 rounds down to the 2.5 lb increment first, then to 93.5 on the new bar.
        XCTAssertEqual(weights(), [93.5, 96, 92, 95])
        before = data
        data.settings.platesLB = []
        data.refreshBars(since: before)
        XCTAssertEqual(weights(), [97.5, 97.5, 92, 95])
    }

    func testWarmupUsesTheLoadableFirstSetWhenItIsAPercentage() throws {
        let lb = WeightUnit.lb
        let bench = Exercise(name: "Bench press", muscle: "Chest", equipment: "Barbell")
        let plan = Variant(exerciseID: bench.id, label: "Day", workingWeight: lb.kilograms(195), sets: [
            SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 3, repCeiling: nil),
            SetPlan(load: .percent, percent: 50)
        ])
        var (data, day) = oneDayLibrary([bench], [plan])
        data.settings.platesLB = [25, 10]
        // 97.5 rounds to 95 on these plates. A warm-up below the bar keeps its calculated load.
        var light = plan
        light.sets[0].percent = 44
        XCTAssertEqual(lb.display(light.resolvedWeights(plates: data.plateSet(for: bench.id))[0] ?? 0), 40, accuracy: 0.0001)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(lb.display(item.sets[0].weight ?? 0), 45, accuracy: 0.0001)
    }

    func testCheckingABlankWeightOnAWeightedLiftNeedsAWeightFirst() {
        let lift = Exercise(name: "Machine press", equipment: "Machine")
        let push = Exercise(name: "Push-up", equipment: "Bodyweight", mode: .bodyweight)
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(), SetPlan(load: .none)])
        var item = SessionExercise(variant: plan, exercise: lift)
        XCTAssertNil(item.sets[0].weight)
        XCTAssertTrue(item.needsWeight(item.sets[0]))
        // A set planned with no weight, an entered zero, and a logged set ask for nothing.
        XCTAssertFalse(item.needsWeight(item.sets[1]))
        item.sets[0].weight = 0
        XCTAssertFalse(item.needsWeight(item.sets[0]))
        item.sets[0].weight = nil; item.sets[0].completedAt = Date()
        XCTAssertFalse(item.needsWeight(item.sets[0]))
        // An empty bodyweight entry is bodyweight only.
        let bodyweight = SessionExercise(variant: Variant(exerciseID: push.id, label: "Day", sets: [SetPlan(load: .none)]), exercise: push)
        XCTAssertFalse(bodyweight.needsWeight(bodyweight.sets[0]))
    }

    func testAddingWorkToAnEmptyOrWarmupOnlyExerciseUsesItsMode() throws {
        let press = Exercise(name: "Press")
        let push = Exercise(name: "Push-up", mode: .bodyweight)
        let ride = Exercise(name: "Ride", mode: .cardio)
        let lifts = [press, push, ride]
        let plans = lifts.map { Variant(exerciseID: $0.id, label: "Day", sets: []) }
        var (data, day) = oneDayLibrary(lifts, plans)
        try data.start(routineID: day.id)
        let items = data.activeSession!.exercises
        try data.addSessionSet(to: items[0].id, warmup: true)
        for item in items { try data.addSessionSet(to: item.id) }
        let added = data.activeSession!.exercises
        XCTAssertEqual(added[0].sets.map(\.plan.kind), [.warmup, .working])
        XCTAssertTrue(added[0].sets.allSatisfy { added[0].needsWeight($0) })
        XCTAssertEqual(added[1].sets[0].plan.load, .none)
        XCTAssertNil(added[1].sets[0].weight)
        XCTAssertEqual(added[2].sets[0].plan.load, .none)
        XCTAssertNil(added[2].sets[0].plan.reps)
        XCTAssertNotNil(added[2].sets[0].seconds)
        XCTAssertNoThrow(try data.validated())
    }

    func testClearingTheWorkingLoadKeepsUntouchedPercentagesBlankUntilReentry() throws {
        let bench = Exercise(name: "Bench press", equipment: "Barbell")
        let pounds = WeightUnit.lb
        let plan = Variant(exerciseID: bench.id, label: "Day", workingWeight: pounds.kilograms(200), sets: [
            SetPlan(kind: .warmup, load: .percent, percent: 50),
            SetPlan(kind: .warmup, load: .percent, percent: 75),
            SetPlan(), SetPlan(), SetPlan(load: .percent, percent: 80)
        ])
        var (data, day) = oneDayLibrary([bench], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        func loads() -> [Double?] {
            data.activeSession!.exercises[0].sets.map { $0.weight.map { pounds.display($0).rounded() } }
        }
        try data.setLoggedWeight(pounds.kilograms(135), exerciseID: item.id, setID: item.sets[1].id)
        try data.setLoggedWeight(nil, exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertEqual(loads(), [nil, 135, nil, nil, nil])
        let before = data
        data.settings.platesLB.append(1.25)
        data.refreshBars(since: before)
        XCTAssertEqual(loads(), [nil, 135, nil, nil, nil])
        var backoff = item.sets[4].plan
        backoff.percent = 75
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[4].id, plan: backoff)
        XCTAssertEqual(loads(), [nil, 135, nil, nil, nil])
        try data.setLoggedWeight(pounds.kilograms(220), exerciseID: item.id, setID: item.sets[2].id)
        XCTAssertEqual(loads(), [110, 135, 220, 220, 165])
    }

    func testAnUnsetWeightStaysUnsetWhenEditingOrApplyingWarmups() throws {
        let lift = Exercise(name: "Press")
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan()])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.applyWarmups(WarmupPreset.standard.sets, toSessionExercises: [item.id])
        var warmup = data.activeSession!.exercises[0].sets[0]
        warmup.plan.percent = 60
        try data.replaceSetPlan(exerciseID: item.id, setID: warmup.id, plan: warmup.plan)
        let changed = data.activeSession!.exercises[0]
        XCTAssertTrue(changed.sets.allSatisfy { changed.needsWeight($0) })
        // Entering a real zero remains distinct from a formula with an unknown input.
        try data.setLoggedWeight(0, exerciseID: item.id, setID: warmup.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[0].weight, 0)
        XCTAssertNoThrow(try data.validated())
    }

    func testAddingASetDoesNotCopyAnEarlierEffortRatingOrOwnWeightFlag() throws {
        let lift = Exercise(name: "Press")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 50, sets: [SetPlan(rpe: 8)])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(55, exerciseID: item.id, setID: item.sets[0].id)
        data.activeSession!.exercises[0].sets[0].rpe = 9
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.addTypedSet(to: item.id, kind: .working)
        data.activeSession!.exercises[0].sets[1].rpe = 7
        try data.addSessionSet(to: item.id)
        try data.setLoggedWeight(60, exerciseID: item.id, setID: item.sets[0].id)
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.map(\.rpe), [9, 7, nil])
        XCTAssertEqual(sets.map(\.plan.rpe), [8, 8, 8])
        XCTAssertEqual(sets.map(\.weight), [60, 60, 60])
        XCTAssertEqual(sets.map(\.weightIsEdited), [true, false, false])
    }

    func testWeightTypedIntoALoggedSetFillsThePendingSetsAfterIt() throws {
        let lift = Exercise(name: "Machine overhead press", equipment: "Machine")
        let plan = Variant(exerciseID: lift.id, label: "Day", sets: [SetPlan(), SetPlan(), SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.sets.map(\.weight), [nil, nil, nil, nil])
        try data.setLoggedWeight(30, exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.setLoggedWeight(35, exerciseID: item.id, setID: item.sets[2].id)
        // Set 1 was logged at 30 and is corrected to 40: set 2 follows; set 3 has its own entry and set 4 follows that.
        try data.setLoggedWeight(40, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [40, 40, 35, 35])
        // A logged set in between keeps its weight and starts its own chain.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        try data.setLoggedWeight(45, exerciseID: item.id, setID: item.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [45, 40, 35, 35])
    }

    func testDropAddedDuringARestKeepsTheRest() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        try data.start(routineID: data.routines[0].id)
        let e = data.activeSession!.exercises.count - 1
        let item = data.activeSession!.exercises[e]
        let now = Date(timeIntervalSince1970: 2_000_000)
        for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id, now: now) }
        let rest = try XCTUnwrap(data.restDeadline)
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
        XCTAssertEqual(data.restDeadline, rest)
    }

    func testAddSetAfterADropRepeatsTheSetItCameOff() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        data.settings.unit = .kg // Kilogram plates make these bench loads exactly.
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let last = item.sets.count - 1
        try data.setLoggedWeight(100, exerciseID: item.id, setID: item.sets[last].id)
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.plan.kind, .drop)
        let added = try data.addSessionSet(to: item.id)
        let set = try XCTUnwrap(data.activeSession!.exercises[0].sets.first { $0.id == added })
        let source = data.activeSession!.exercises[0].sets[last]
        XCTAssertEqual(set.plan.kind, .working); XCTAssertEqual(set.plan.load, .working)
        XCTAssertEqual(set.weight, 100); XCTAssertEqual(set.plan.repTarget, source.plan.repTarget)
        XCTAssertNil(set.plan.restSeconds); XCTAssertNil(set.completedAt)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.id, added)
        // A MYO mini-set still continues its cluster.
        try data.applyTechnique(to: item.id, plans: TechniqueDefaults().plans(.myo), isDrop: false, replaceRemaining: false, saveFuture: false)
        let mini = try data.addSessionSet(to: item.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.first { $0.id == mini }?.plan.kind, .myoMini)
        XCTAssertNoThrow(try data.validated())
    }

    func testSwappedExerciseArrivesOpenAndAloneOpen() throws {
        var data = TrainingData.starter()
        data.settings.autoOrder = false
        try data.start(routineID: data.routines[0].id)
        let exercises = data.activeSession!.exercises
        XCTAssertEqual(exercises.map { $0.collapsed == true }, [false] + Array(repeating: true, count: exercises.count - 1))
        let other = data.exercises.first { $0.name == "Seated dumbbell press" }!
        // Swapping a closed card opens the exercise swapped in and closes the open one.
        try data.substitute(sessionExerciseID: exercises[1].id, with: other.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.exerciseID), [other.id])
        // With sets already logged, those stay open on their own card above it; the rest close.
        let first = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id)
        let dumbbell = data.exercises.first { $0.name == "Incline dumbbell press" }!
        try data.substitute(sessionExerciseID: first.id, with: dumbbell.id, future: false)
        let open = data.activeSession!.exercises.filter { $0.collapsed != true }
        XCTAssertEqual(open.map(\.exerciseID), [first.exerciseID, dumbbell.id])
        XCTAssertEqual(open.first?.id, first.id)
        // Swapped again after a set there, the sets done on both stay open above the next one.
        let second = data.activeSession!.exercises[1]
        try data.setLoggedWeight(20, exerciseID: second.id, setID: second.sets[0].id)
        try data.toggleSet(exerciseID: second.id, setID: second.sets[0].id)
        let shoulders = data.exercises.first { $0.name == "Overhead press" }!
        try data.substitute(sessionExerciseID: second.id, with: shoulders.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.exerciseID), [first.exerciseID, dumbbell.id, shoulders.id])
    }

    func testRunningWorkoutRecordsMatchTheSavedWorkoutsRecords() throws {
        var data = TrainingData.starter()
        let day = data.routines[0].id, start = Date(timeIntervalSince1970: 1_792_300_000)
        let lb = WeightUnit.lb
        func log(_ week: Int, _ sets: [(Double, Int)]) throws {
            let now = start.addingTimeInterval(Double(week) * 604_800)
            try data.start(routineID: day, now: now)
            let item = data.activeSession!.exercises[0]
            let work = item.sets.indices.filter { item.sets[$0].plan.kind != .warmup }
            for (index, set) in zip(work, sets) {
                data.activeSession!.exercises[0].sets[index].weight = lb.kilograms(set.0)
                data.activeSession!.exercises[0].sets[index].reps = set.1
                try data.toggleSet(exerciseID: item.id, setID: item.sets[index].id, now: now.addingTimeInterval(Double(index) * 60))
            }
        }
        try log(0, [(100, 6), (100, 5), (90, 8)])
        try data.finish(now: start.addingTimeInterval(1800))
        // Heavier: a weight record. The same weight for more reps than before at it: a reps record.
        try log(1, [(105, 3), (90, 9), (100, 5)])
        let session = data.activeSession!
        let running = data.records(inRunning: session) { data.liftSessions(exerciseID: $0, mode: $1) }
        XCTAssertEqual(running.map(\.kind), [.weight, .reps])
        XCTAssertEqual(running.map(\.setID), [session.exercises[0].sets[2].id, session.exercises[0].sets[3].id])
        try data.finish(now: start.addingTimeInterval(606_000))
        XCTAssertEqual(data.records(in: data.sessions.last!), running)
        // The first workout of a lift has nothing to beat.
        try data.start(routineID: data.routines[1].id, now: start.addingTimeInterval(1_300_000))
        let squat = data.activeSession!.exercises[0]
        data.activeSession!.exercises[0].sets[2].weight = lb.kilograms(200); data.activeSession!.exercises[0].sets[2].reps = 5
        try data.toggleSet(exerciseID: squat.id, setID: squat.sets[2].id)
        XCTAssertTrue(data.records(inRunning: data.activeSession!) { data.liftSessions(exerciseID: $0, mode: $1) }.isEmpty)
    }

    func testRunningBodyweightRecordsUseTheFirstWeighInBeforeAny() throws {
        let pullUp = Exercise(name: "Pull-up", muscle: "Back", equipment: "Bodyweight", mode: .bodyweight)
        var (data, day) = oneDayLibrary([pullUp], [Variant(exerciseID: pullUp.id, label: "Day", sets: [SetPlan(reps: 8, repCeiling: nil)])])
        let start = Date(timeIntervalSince1970: 1_800_000_000), now = start.addingTimeInterval(7 * 86_400)
        func log(at date: Date, reps: Int) throws {
            try data.start(routineID: day.id, now: date)
            let item = data.activeSession!.exercises[0]
            data.activeSession!.exercises[0].sets[0].reps = reps
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: date.addingTimeInterval(60))
        }
        try log(at: start, reps: 8)
        try data.finish(now: start.addingTimeInterval(600))
        // The only weigh-in is dated after both workouts, so the saved one is weighed at it.
        try data.saveBodyWeight(BodyWeightEntry(date: now.addingTimeInterval(86_400), kilograms: 80))
        XCTAssertEqual(data.sessions[0].bodyWeight, 80)
        // More reps at body weight beat the estimated 1RM while lifting, as they will once the workout is saved.
        try log(at: now.addingTimeInterval(-600), reps: 10)
        let running = data.records(inRunning: data.activeSession!, now: now) { data.liftSessions(exerciseID: $0, mode: $1) }
        XCTAssertEqual(running.map(\.kind), [.estimatedMax])
        try data.finish(now: now)
        XCTAssertEqual(data.records(in: data.sessions.last!), running)
    }

    func testSetBeforeADropHasNoRestUnlessItHasItsOwn() throws {
        let lift = Exercise(name: "Curl", equipment: "Dumbbell")
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, restSeconds: 90,
                           sets: [SetPlan(reps: 10, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil)] + SetTechniques.drops(workingWeight: 20, rounding: 1))
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertFalse(item.dropFollows(item.sets[0])); XCTAssertTrue(item.dropFollows(item.sets[1]))
        let now = Date(timeIntervalSince1970: 3_000_000)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(90))
        // The planned drop follows the second set straight away.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now)
        XCTAssertNil(data.restDeadline)
        // A rest given to that set is kept.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now)
        data.activeSession!.exercises[0].sets[1].plan.restSeconds = 15
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(15))
        XCTAssertFalse(data.activeSession!.exercises[0].dropFollows(data.activeSession!.exercises[0].sets[1]))
    }

    func testASkippedDropOrMyoChainLeavesTheExercisesRestBeforeIt() throws {
        let lift = Exercise(name: "Curl", equipment: "Dumbbell")
        let now = Date(timeIntervalSince1970: 3_000_000)
        // The set a Drop quick-add or a conversion comes off has no rest; with its drop skipped it rests as usual.
        let quickAdded = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, restSeconds: 90,
                                 sets: [SetPlan(reps: 10, repCeiling: nil, restSeconds: 0)] + SetTechniques.drops(workingWeight: 20, rounding: 1) + [SetPlan(reps: 10, repCeiling: nil)])
        var (data, day) = oneDayLibrary([lift], [quickAdded])
        try data.start(routineID: day.id)
        var item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.setRest(after: item.sets[0]), 0)
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        item = data.activeSession!.exercises[0]
        XCTAssertNil(item.setRest(after: item.sets[0]))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(90))

        // A planned chain of two drops still follows straight on while one of them is left.
        let planned = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, restSeconds: 90,
                              sets: [SetPlan(reps: 10, repCeiling: nil)] + SetTechniques.drops(workingWeight: 20, rounding: 1, count: 2) + [SetPlan(reps: 10, repCeiling: nil)])
        (data, day) = oneDayLibrary([lift], [planned])
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertTrue(data.activeSession!.exercises[0].dropFollows(item.sets[0]))
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[2].id)
        item = data.activeSession!.exercises[0]
        XCTAssertFalse(item.dropFollows(item.sets[0])); XCTAssertNil(item.setRest(after: item.sets[0]))
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(90))

        // MYO: the cluster's rest follows the activation while a mini-set is left, the exercise's once all are skipped.
        let cluster = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, restSeconds: 90, sets: SetTechniques.myo(miniSets: 3, rest: 20) + [SetPlan(reps: 10, repCeiling: nil)])
        (data, day) = oneDayLibrary([lift], [cluster])
        try data.start(routineID: day.id)
        item = data.activeSession!.exercises[0]
        for mini in item.sets.filter({ $0.plan.kind == .myoMini }).dropFirst() { data.skipSessionSet(exerciseID: item.id, setID: mini.id) }
        XCTAssertEqual(data.activeSession!.exercises[0].rest(after: item.sets[0], settings: data.settings), 20)
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(90))
        XCTAssertNil(data.activeSession!.exercises[0].setRest(after: data.activeSession!.exercises[0].sets[0]))
    }

    func testMyoOnTheSetAfterAClusterRestsTheMiniSetBeforeIt() throws {
        let lift = Exercise(name: "Curl", equipment: "Dumbbell")
        var defaults = TechniqueDefaults(); defaults.myoRest = 15
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 20, restSeconds: 90,
                           sets: SetTechniques.myo(miniSets: 2, rest: 20) + [SetPlan(reps: 10, repCeiling: nil), SetPlan(reps: 10, repCeiling: nil)])
        var (data, day) = oneDayLibrary([lift], [plan])
        data.settings.techniques = defaults
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        // The first working set continues the cluster: the mini-set before it gets the cluster's rest, and the
        // new last mini-set takes the exercise's rest after it.
        try data.convertSessionSet(exerciseID: item.id, setID: item.sets[3].id, to: .myo)
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.map(\.plan.kind), [.myoActivation, .myoMini, .myoMini, .myoMini, .working])
        XCTAssertEqual(sets[2].plan.restSeconds, 20); XCTAssertNil(sets[3].plan.restSeconds)
        // The same in a saved day.
        var saved = plan
        saved.convertSet(saved.sets[3].id, to: .myo, defaults: defaults)
        XCTAssertEqual(saved.sets.map(\.kind), [.myoActivation, .myoMini, .myoMini, .myoMini, .working])
        XCTAssertEqual(saved.sets[2].restSeconds, 20); XCTAssertNil(saved.sets[3].restSeconds)
        // A set converted inside a cluster keeps the MYO rest, as a mini-set with another after it.
        let pair = SetTechniques.myo(miniSets: 1, rest: 20)
        var inside = Variant(exerciseID: lift.id, label: "Day", sets: [pair[0], SetPlan(reps: 10, repCeiling: nil), pair[1]])
        inside.convertSet(inside.sets[1].id, to: .myo, defaults: defaults)
        XCTAssertEqual(inside.sets.map(\.kind), [.myoActivation, .myoMini, .myoMini])
        XCTAssertEqual(inside.sets.map(\.restSeconds), [20, 15, nil])
    }

    func testEveryLiftReadsInTheAppUnitAndALiftsOwnUnitIsCleared() throws {
        let kg = WeightUnit.kg, lb = WeightUnit.lb
        // Steps carry between units: each unit's standard becomes the other's, and other steps come back unchanged.
        XCTAssertEqual(lb.step(lb.defaultRounding, standard: \.defaultRounding, to: .kg), 2.5)
        XCTAssertEqual(kg.step(2.5, standard: \.defaultIncrement, to: .lb), lb.defaultIncrement, accuracy: 0.000001)
        // Every step lifters use in either unit, and a step typed by hand, comes back after a switch there and back.
        let lists: [(WeightUnit, WeightUnit, [Double])] = [(lb, kg, [0.5, 1, 1.25, 2, 2.5, 5, 10, 20, 25, 50, 3.3]), (kg, lb, [0.25, 0.5, 1, 1.25, 2, 2.5, 4, 5, 10, 20, 25, 1.7])]
        for (unit, other, values) in lists {
            for value in values {
                for standard in [\WeightUnit.defaultRounding, \WeightUnit.defaultIncrement] {
                    let there = unit.step(unit.kilograms(value), standard: standard, to: other)
                    XCTAssertEqual(unit.display(other.step(there, standard: standard, to: unit)), value, accuracy: 0.000001)
                }
            }
        }
        // A common step becomes its partner; any other keeps its weight.
        XCTAssertEqual(lb.step(lb.kilograms(5), standard: \.defaultRounding, to: .kg), 2)
        XCTAssertEqual(lb.step(lb.kilograms(2.5), standard: \.defaultIncrement, to: .kg), 1.25)
        XCTAssertEqual(lb.display(kg.step(25, standard: \.defaultIncrement, to: .lb)), 50, accuracy: 0.000001)
        XCTAssertEqual(kg.step(4, standard: \.defaultIncrement, to: .lb), 4)
        XCTAssertEqual(kg.step(2, standard: \.defaultIncrement, to: .lb), 2)
        XCTAssertEqual(lb.step(lb.kilograms(25), standard: \.defaultRounding, to: .kg), lb.kilograms(25), accuracy: 0.000001)
        // A pound library from build 28 with a machine press switched to kilograms: its plan steps in kilograms.
        var press = Exercise(name: "Machine shoulder press", equipment: "Machine"); press.unit = .kg
        var plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 40, rounding: 2.5,
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 60, reps: 5, repCeiling: nil), SetPlan(), SetPlan(kind: .drop, load: .percent, percent: 70, reps: 10, repCeiling: nil)])
        plan.progression.increment = 2.5
        var (data, day) = oneDayLibrary([press], [plan])
        XCTAssertEqual(data.unit(for: press.id), .lb)
        try data.start(routineID: day.id)
        data.activeSession!.exercises[0].roundingIncrement = 2.5
        data.clearExerciseUnits()
        XCTAssertNil(data.exercise(press.id)?.unit)
        XCTAssertEqual(data.variants[0].rounding, lb.defaultRounding, accuracy: 0.000001)
        XCTAssertEqual(data.variants[0].progression.increment, lb.defaultIncrement, accuracy: 0.000001)
        XCTAssertEqual(data.activeSession!.exercises[0].roundingIncrement ?? 0, lb.defaultRounding, accuracy: 0.000001)
        // The warm-up is worked out again in pounds: 60% of 40 kg is 52.9 lb, rounded down by 2.5 lb. Logged-style
        // weights stay as stored.
        XCTAssertEqual(lb.display(data.activeSession!.exercises[0].sets[0].weight ?? 0), 52.5, accuracy: 0.0001)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[1].weight, 40)
        // Clearing again changes nothing, and a new plan starts from the app's steps whatever the lift says.
        let variants = data.variants
        data.clearExerciseUnits()
        XCTAssertEqual(data.variants, variants)
        var fresh = Exercise(name: "Fresh kettlebell", equipment: "Kettlebell"); fresh.unit = .kg
        XCTAssertEqual(data.newVariant(for: fresh, label: "Day", done: DonePlans(data.sessions)).rounding, lb.defaultRounding)
    }

    func testSavesAndFilesWithALiftsOwnUnitStillLoad() throws {
        // Saves from before the field and from builds 27 and 28 with it both decode.
        let old = try JSONDecoder().decode(Exercise.self, from: Data(#"{"id":"6B1C0D4E-35A3-4E49-9B76-2B2B1E7E2C10","name":"Swing","muscle":"Glutes","equipment":"Kettlebell","mode":"strength"}"#.utf8))
        XCTAssertNil(old.unit)
        let own = try JSONDecoder().decode(Exercise.self, from: Data(#"{"id":"6B1C0D4E-35A3-4E49-9B76-2B2B1E7E2C10","name":"Swing","muscle":"Glutes","equipment":"Kettlebell","mode":"strength","unit":"kg"}"#.utf8))
        XCTAssertEqual(own.unit, .kg)
        // A day CSV naming a lift's unit imports without giving the lift a unit of its own; an unknown unit is refused.
        var data = TrainingData.starter()
        let program = data.activeProgram!
        let rowID = data.variant(data.routine(program.dayIDs[0])!.slots[1].variantID)!.exerciseID
        data.exercises[data.exercises.firstIndex { $0.id == rowID }!].unit = .kg
        let csv = try RoutineCSV.export(data, programID: program.id)
        let text = String(decoding: csv, as: UTF8.self)
        XCTAssertTrue(text.contains(",\"kg\""))
        let bundle = try RoutineCSV.decode(csv)
        XCTAssertTrue(bundle.content.exercises.allSatisfy { $0.unit == nil })
        var other = TrainingData()
        try other.importRoutines(bundle)
        XCTAssertTrue(other.exercises.allSatisfy { $0.unit == nil })
        XCTAssertThrowsError(try RoutineCSV.decode(Data(text.replacingOccurrences(of: ",\"kg\"", with: ",\"stone\"").utf8)))
        // A history CSV the same way, with its weights as logged.
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        try data.start(routineID: program.dayIDs[0], now: start)
        let item = data.activeSession!.exercises.first { $0.exerciseID == rowID }!
        try data.setLoggedWeight(24, exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
        try data.finish(now: start.addingTimeInterval(600))
        let history = try HistoryCSV.decode(HistoryCSV.export(data))
        XCTAssertNil(history.content.exercise(rowID)?.unit)
        XCTAssertEqual(history.content.sessions[0].exercises.first { $0.exerciseID == rowID }?.sets[0].weight, 24)
        var fresh = TrainingData()
        XCTAssertEqual(try fresh.importHistory(history), 1)
        XCTAssertTrue(fresh.exercises.allSatisfy { $0.unit == nil })
        XCTAssertEqual(fresh.variants.first { fresh.exercise($0.exerciseID)?.name == data.exercise(rowID)!.name }?.rounding, WeightUnit.lb.defaultRounding)
    }

    func testCardioBarsOfEachExerciseStartOnTheSamePeriod() throws {
        // Run from the first week, Row first done three weeks later.
        var data = TrainingData()
        let run = Exercise(name: "Run", mode: .cardio), row = Exercise(name: "Row", mode: .cardio)
        data.exercises = [run, row]
        data.variants = [run, row].map { Variant.standard(for: $0, label: "Cardio") }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        func log(_ index: Int, day: Int, meters: Double) {
            var item = SessionExercise(variant: data.variants[index], exercise: data.exercises[index])
            let at = start.addingTimeInterval(Double(day) * 86_400)
            item.sets[0].meters = meters; item.sets[0].completedAt = at
            data.sessions.append(Session(name: "Cardio", startedAt: at, endedAt: at.addingTimeInterval(1800), exercises: [item]))
        }
        log(0, day: 0, meters: 5000); log(0, day: 7, meters: 6000); log(1, day: 21, meters: 2000); log(0, day: 28, meters: 7000)
        XCTAssertNoThrow(try data.validated())
        let until = start.addingTimeInterval(29 * 86_400)
        for (since, monthly) in [(Date.distantPast, false), (start.addingTimeInterval(-60 * 86_400), false), (Date.distantPast, true)] {
            func buckets(_ id: UUID?) -> [VolumeBucket] { data.cardioBuckets(since: since, until: until, exerciseID: id, distance: true, monthly: monthly) }
            let all = buckets(nil), runs = buckets(run.id), rows = buckets(row.id)
            // Progress stacks one exercise's bars on another's, period by period, so each starts where all cardio does.
            XCTAssertEqual(runs.map(\.start), all.map(\.start))
            XCTAssertEqual(rows.map(\.start), all.map(\.start))
            XCTAssertEqual(zip(runs, rows).map { $0.volume + $1.volume }, all.map(\.volume))
            XCTAssertEqual(all.first?.start, Calendar.current.dateInterval(of: monthly ? .month : .weekOfYear, for: start)?.start)
            XCTAssertEqual(rows.reduce(0) { $0 + $1.volume }, 2000)
        }
    }

    func testCardioAverageAMonthCountsAFirstMonthFromTheFirstRun() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        func day(_ month: Int, _ day: Int, hour: Int = 10) -> Date { calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))! }
        let run = Exercise(name: "Run", mode: .cardio)
        func history(_ runs: [(Date, Double)]) -> TrainingData {
            var data = TrainingData()
            data.exercises = [run]; data.variants = [Variant.standard(for: run, label: "Cardio")]
            for (date, meters) in runs {
                var item = SessionExercise(variant: data.variants[0], exercise: run)
                item.sets[0].meters = meters; item.sets[0].completedAt = date
                data.sessions.append(Session(name: "Run", startedAt: date, endedAt: date.addingTimeInterval(1800), exercises: [item]))
            }
            return data
        }
        let data = history([(day(10, 20), 12_000), (day(11, 10), 40_000), (day(12, 3), 5000)])
        // October from the 20th is 12 of its 31 days, so its 12 km do not read as a month's worth. December, in
        // progress, has the 9 days up to the 10th.
        let months = data.cardioBuckets(since: .distantPast, until: day(12, 10), distance: true, monthly: true, calendar: calendar)
        XCTAssertEqual(months.count, 3)
        XCTAssertEqual(months[0].share, 12.0 / 31, accuracy: 0.0001); XCTAssertEqual(months[1].share, 1); XCTAssertEqual(months[2].share, 9.0 / 31, accuracy: 0.0001)
        XCTAssertEqual(months.averagePerPeriod(months.map(\.volume)), 52_000 / (1 + 12.0 / 31), accuracy: 0.01)
        // Weeks are whole from the first.
        XCTAssertTrue(data.cardioBuckets(since: .distantPast, until: day(12, 10), distance: true, monthly: false, calendar: calendar).allSatisfy { $0.share == 1 })
        // A first month still in progress counts its days so far, so the figure does not jump when it ends: a first
        // run on Nov 20 and 10 km by the 30th are about 30 km a month that evening and 27.3 the next morning.
        let runner = history([(day(11, 20), 4000), (day(11, 30), 6000)])
        func average(at now: Date) -> Double {
            let months = runner.cardioBuckets(since: .distantPast, until: now, distance: true, monthly: true, calendar: calendar)
            return months.averagePerPeriod(months.map(\.volume))
        }
        XCTAssertEqual(average(at: day(11, 30, hour: 20)), 10_000 / (10.0 / 30), accuracy: 0.01)
        XCTAssertEqual(average(at: day(12, 1, hour: 8)), 10_000 / (11.0 / 30), accuracy: 0.01)
        // A lone week in progress is its own figure, as a week is never counted under a whole one.
        let lone = runner.cardioBuckets(since: .distantPast, until: day(11, 21), distance: true, monthly: false, calendar: calendar)
        XCTAssertEqual(lone.count, 1)
        XCTAssertEqual(lone.averagePerPeriod(lone.map(\.volume)), 4000)
    }

    func testCardioPaceLeavesOutIntervalsWithoutADistance() throws {
        // 5 km in 25:00 and a 10:00 cool-down with no distance: the pace is 5:00 a km, not 7:00.
        var data = TrainingData()
        let run = Exercise(name: "Run", mode: .cardio)
        data.exercises = [run]; data.variants = [Variant.standard(for: run, label: "Cardio")]
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        var item = SessionExercise(variant: data.variants[0], exercise: run)
        item.sets.append(item.sets[0]); item.sets[1].id = UUID()
        item.sets[0].seconds = 1500; item.sets[0].meters = 5000; item.sets[0].completedAt = at
        item.sets[1].seconds = 600; item.sets[1].completedAt = at.addingTimeInterval(1500)
        data.sessions = [Session(name: "Run", startedAt: at, endedAt: at.addingTimeInterval(2100), exercises: [item])]
        XCTAssertNoThrow(try data.validated())
        let effort = try XCTUnwrap(data.cardioEfforts(exerciseID: run.id).first)
        XCTAssertEqual(effort.seconds, 2100); XCTAssertEqual(effort.meters, 5000)
        XCTAssertEqual(try XCTUnwrap(effort.pace), 300, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(effort.pace), data.points(exerciseID: run.id, metric: .pace).last!.value, accuracy: 0.001)
        // Time alone has no pace.
        data.sessions[0].exercises[0].sets[0].meters = nil
        XCTAssertNil(data.cardioEfforts(exerciseID: run.id).first?.pace)
    }

    func testSyncKeepsThisDevicesOrderOfProgramsAndSavedDays() throws {
        // Programs and saved days are listed in the order the lifter put them in.
        var a = TrainingData.starter()
        for name in ["Strength", "Hypertrophy", "Deload", "Travel"] { try a.createProgram(name: name) }
        a.programs.reverse()
        try a.reorderTemplates(a.dayTemplates.map(\.id).reversed())
        a.warmupPresets = ["Heavy", "Light", "Quick", "Long"].map { WarmupPreset(name: $0, sets: WarmupPreset.standard.sets.map { plan in var copy = plan; copy.id = UUID(); return copy }) }
        for name in ["Back-off", "Pause", "Tempo", "Cluster"] { try a.saveSetType(CustomSetType(name: name, badge: String(name.prefix(1)))) }
        var left = DeviceSyncState()
        try left.capture(a)
        // A sync with nothing new from other devices changes nothing here.
        XCTAssertEqual(try left.merge([], into: a), a)
        // Another device adds a program and a saved day; here they follow the ones already listed.
        var b = TrainingData(), right = DeviceSyncState()
        b = try right.merge([left], into: b)
        let added = try b.createProgram(name: "From the other phone")
        b.routines.append(Routine(name: "Other phone's day"))
        try right.capture(b)
        let merged = try left.merge([right], into: a)
        XCTAssertEqual(merged.programs.map(\.id), a.programs.map(\.id) + [added])
        XCTAssertEqual(merged.dayTemplates.dropLast().map(\.id), a.dayTemplates.map(\.id))
        XCTAssertEqual(merged.dayTemplates.last?.name, "Other phone's day")
        XCTAssertEqual(merged.exercises.map(\.id), a.exercises.map(\.id))
        XCTAssertEqual(merged.variants.map(\.id), a.variants.map(\.id))
        XCTAssertEqual(merged.warmupPresets.map(\.id), a.warmupPresets.map(\.id))
        XCTAssertEqual(merged.customSetTypes.map(\.id), a.customSetTypes.map(\.id))
        // A day deleted on the other device goes, and the rest keep their places.
        let removed = a.dayTemplates[1].id
        b.removeDay(removed); try right.capture(b)
        let after = try left.merge([right], into: merged)
        XCTAssertEqual(after.dayTemplates.map(\.id), merged.dayTemplates.map(\.id).filter { $0 != removed })
        XCTAssertEqual(left.records, right.records)
    }

    func testSaveToPlanDoesNotRepeatAPlannedExerciseTakenOutAndAddedAgain() throws {
        var data = TrainingData.starter()
        let dayID = data.activeProgram!.dayIDs[0]
        try data.start(routineID: dayID)
        let planned = data.routine(dayID)!.slots
        let first = data.activeSession!.exercises[0]
        // The day's first exercise is removed, then added again from the picker; it comes back on the day's plan.
        data.removeSessionExercise(first.id)
        try data.addExerciseToSession(first.exerciseID)
        let again = data.activeSession!.exercises.last!
        XCTAssertEqual(again.variantID, first.variantID)
        try data.setLoggedWeight(70, exerciseID: again.id, setID: again.sets.first { $0.plan.kind != .warmup }!.id)
        try data.saveSessionPlan(again.id)
        // The day still has it once, in its place, with today's weight.
        let day = data.routine(dayID)!
        XCTAssertEqual(day.slots.map(\.id), planned.map(\.id))
        XCTAssertEqual(day.slots.map(\.variantID), planned.map(\.variantID))
        XCTAssertEqual(data.variant(first.variantID)?.workingWeight, 70)
        // It is the planned exercise again, so History lists it as neither added nor left out.
        XCTAssertEqual(data.activeSession!.exercises.last!.slotID, planned[0].id)
        XCTAssertTrue(data.activeSession!.planChanges.added.isEmpty)
        XCTAssertTrue(data.activeSession!.planChanges.removed.isEmpty)
        // Done a second time in the workout while the first is still there, it is a second exercise in the day.
        try data.addExerciseToSession(first.exerciseID)
        let second = data.activeSession!.exercises.last!
        try data.saveSessionPlan(second.id)
        XCTAssertEqual(data.routine(dayID)!.slots.count, planned.count + 1)
        XCTAssertNoThrow(try data.validated())
    }

    func testUndoPutsADeletedSetBackWhereItWas() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        XCTAssertTrue(item.sets.count >= 3)
        let before = data.activeSession!
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        let after = data.activeSession!
        XCTAssertEqual(after.exercises[0].sets.count, item.sets.count - 1)
        // Nothing touched since: the workout goes back exactly.
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession, before)

        // A weight typed on another exercise in the meantime stays, and the set still returns to its place.
        data.activeSession = after
        let other = data.activeSession!.exercises[1]
        let typed = other.sets.first { $0.plan.kind != .warmup }!
        try data.setLoggedWeight(77, exerciseID: other.id, setID: typed.id)
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession!.exercises[0].sets, item.sets)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.first { $0.id == typed.id }?.weight, 77)
        // Taking back a change to a workout that has ended does nothing.
        data.activeSession = nil
        data.undoSessionChange(from: before, to: after)
        XCTAssertNil(data.activeSession)
    }

    func testUndoKeepsSetsAddedSinceAndRestoresARemovedExerciseAndALink() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1]
        // A deleted first set returns to the top although a set was added below since.
        var before = data.activeSession!
        data.removeSessionSet(exerciseID: first.id, setID: first.sets[0].id)
        var after = data.activeSession!
        let added = try data.addSessionSet(to: first.id)
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.id), first.sets.map(\.id) + [added])

        // A removed exercise returns to its place, and History no longer lists it as left out.
        before = data.activeSession!
        data.removeSessionExercise(second.id)
        after = data.activeSession!
        XCTAssertEqual(after.removedExercises, [second.name])
        try data.setLoggedWeight(50, exerciseID: first.id, setID: added)
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), before.exercises.map(\.id))
        XCTAssertNil(data.activeSession!.removedExercises)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.weight, 50)

        // Linking to the exercise above makes a superset with the standard rests; undo unlinks both.
        before = data.activeSession!
        try data.linkSessionExerciseToAbove(second.id)
        after = data.activeSession!
        XCTAssertEqual(after.linkTitle(for: first.id), "Superset")
        XCTAssertEqual(after.exercises[1].groupRestSeconds, TrainingData.quickLinkRest)
        XCTAssertEqual(after.exercises[1].transitionSeconds, 0)
        data.activeSession!.exercises[1].notes = "wide grip"
        data.undoSessionChange(from: before, to: after)
        XCTAssertNil(data.activeSession!.linkTitle(for: first.id))
        XCTAssertNil(data.activeSession!.exercises[1].group)
        XCTAssertNil(data.activeSession!.exercises[1].groupRestSeconds)
        XCTAssertEqual(data.activeSession!.exercises[1].notes, "wide grip")
        XCTAssertNoThrow(try data.validated())
    }

    func testLinkToAboveJoinsItsGroupAndUnlinkLeavesNoLoneMember() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let ids = data.activeSession!.exercises.map(\.id)
        XCTAssertTrue(ids.count >= 3)
        // The first exercise has nothing above it.
        XCTAssertThrowsError(try data.linkSessionExerciseToAbove(ids[0]))
        try data.linkSessionExercises([ids[0], ids[1]], rest: 120, transition: 10)
        // The third joins the superset above it and takes its rests: a circuit.
        try data.linkSessionExerciseToAbove(ids[2])
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[2]), "Circuit")
        XCTAssertEqual(data.activeSession!.exercises[2].groupRestSeconds, 120)
        XCTAssertEqual(data.activeSession!.exercises[2].transitionSeconds, 10)
        // One member leaves; the other two stay a superset.
        data.unlinkSessionExercise(ids[2])
        XCTAssertNil(data.activeSession!.exercises[2].group)
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[0]), "Superset")
        // With one of two gone, neither is left carrying a group.
        data.unlinkSessionExercise(ids[1])
        XCTAssertNil(data.activeSession!.exercises[0].group)
        XCTAssertNil(data.activeSession!.exercises[0].groupRestSeconds)
        XCTAssertNil(data.activeSession!.exercises[1].group)
    }

    func testChangingACircuitUnlinksTheExercisesLeftOut() throws {
        var data = TrainingData.starter()
        let day = data.routines[0]
        try data.addExercises([try XCTUnwrap(data.exercises.first { $0.name == "Squat" }).id], to: day.id)
        try data.start(routineID: day.id)
        let ids = data.activeSession!.exercises.map(\.id)
        XCTAssertEqual(ids.count, 4)
        // A circuit of four keeps its first two: the other two are unlinked, not left a superset of their own.
        try data.linkSessionExercises(Set(ids), rest: 90, transition: 10)
        let old = try XCTUnwrap(data.activeSession!.exercises[0].group)
        try data.linkSessionExercises([ids[0], ids[1]], rest: 60, replacing: old)
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[0]), "Superset")
        for item in data.activeSession!.exercises.suffix(2) {
            XCTAssertNil(item.group); XCTAssertNil(item.groupRestSeconds); XCTAssertNil(item.transitionSeconds)
            XCTAssertNil(data.activeSession!.linkTitle(for: item.id))
        }
        // One taken from another group into a new link leaves that group's others linked, and one left alone unlinked.
        try data.linkSessionExercises([ids[2], ids[3]], rest: 90)
        try data.linkSessionExercises([ids[1], ids[2]], rest: 75)
        XCTAssertNil(data.activeSession!.exercises[0].group)
        XCTAssertNil(data.activeSession!.exercises[3].group)
        XCTAssertNil(data.activeSession!.exercises[3].groupRestSeconds)
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[1]), "Superset")
        XCTAssertNoThrow(try data.validated())

        // Saved to the day, the ones left out are unlinked there too, so later workouts do not pair them.
        try data.linkSessionExercises(Set(ids), rest: 90, saveFuture: true)
        let circuit = try XCTUnwrap(data.activeSession!.exercises[0].group)
        try data.linkSessionExercises([ids[0], ids[1]], rest: 60, saveFuture: true, replacing: circuit)
        let slots = data.routine(day.id)!.slots
        XCTAssertEqual(slots[0].group, slots[1].group)
        XCTAssertFalse(slots[0].group.isEmpty)
        XCTAssertEqual(slots[2].group, ""); XCTAssertNil(slots[2].groupRestSeconds)
        XCTAssertEqual(slots[3].group, ""); XCTAssertNil(slots[3].groupRestSeconds)
    }

    func testChangingACircuitInADayUnlinksTheSlotsLeftOut() throws {
        var data = TrainingData.starter()
        let day = data.routines[0]
        try data.addExercises([try XCTUnwrap(data.exercises.first { $0.name == "Squat" }).id], to: day.id)
        let ids = data.routine(day.id)!.slots.map(\.id)
        try data.linkRoutineExercises(routineID: day.id, slots: Set(ids), rest: 90, transition: 10)
        let old = data.routine(day.id)!.slots[0].group
        try data.linkRoutineExercises(routineID: day.id, slots: [ids[0], ids[1]], rest: 60, replacing: old)
        let slots = data.routine(day.id)!.slots
        XCTAssertEqual(slots[0].group, slots[1].group)
        XCTAssertEqual(slots[0].groupRestSeconds, 60)
        for slot in slots.suffix(2) { XCTAssertEqual(slot.group, ""); XCTAssertNil(slot.groupRestSeconds); XCTAssertNil(slot.transitionSeconds) }
        // The next workout from the day has the one superset.
        try data.start(routineID: day.id)
        let items = data.activeSession!.exercises
        XCTAssertEqual(data.activeSession!.linkTitle(for: items[0].id), "Superset")
        XCTAssertNil(data.activeSession!.linkTitle(for: items[2].id))
        XCTAssertNil(data.activeSession!.linkTitle(for: items[3].id))
    }

    func testStress_linked_moveOutOfSupersetLeavesNoOrphanGroup() throws {
        var data = TrainingData.starter()
        let day = data.routines[0]
        try data.addExercises([try XCTUnwrap(data.exercises.first { $0.name == "Squat" }).id], to: day.id)
        try data.start(routineID: day.id)
        let ids = data.activeSession!.exercises.map(\.id)
        try data.linkSessionExercises([ids[0], ids[1]], rest: 60)
        try data.linkSessionExercises([ids[2], ids[3]], rest: 90, transition: 15)
        // The third joins the superset above it; the fourth, left on its own, keeps no group or rests.
        try data.linkSessionExerciseToAbove(ids[2])
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[2]), "Circuit")
        let d = data.activeSession!.exercises[3]
        XCTAssertNil(d.group); XCTAssertNil(d.groupRestSeconds); XCTAssertNil(d.transitionSeconds)
        // Linked to an unlinked exercise above, the second leaves its superset; its partner left alone is unlinked.
        data.unlinkSessionGroup(data.activeSession!.exercises[0].group!)
        try data.linkSessionExercises([ids[1], ids[2]], rest: 60)
        try data.linkSessionExerciseToAbove(ids[1])
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[0]), "Superset")
        XCTAssertNil(data.activeSession!.exercises[2].group)
        XCTAssertNil(data.activeSession!.exercises[2].groupRestSeconds)
        XCTAssertNoThrow(try data.validated())
    }

    /// Bench and Row in a superset, Bench swapped for Incline with a set done: the done Bench card and Incline are
    /// one place of the superset.
    private func supersetWithSwappedBench() throws -> (data: TrainingData, bench: UUID, incline: UUID, row: UUID, raise: UUID) {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let ids = data.activeSession!.exercises.map(\.id)
        try data.linkSessionExercises([ids[0], ids[1]], rest: 90)
        try data.toggleSet(exerciseID: ids[0], setID: data.activeSession!.exercises[0].sets[0].id)
        let incline = try XCTUnwrap(data.exercises.first { $0.name == "Incline dumbbell press" })
        let card = try XCTUnwrap(data.substitute(sessionExerciseID: ids[0], with: incline.id, future: false))
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [ids[0], card, ids[1], ids[2]])
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[1]), "Superset")
        return (data, ids[0], card, ids[1], ids[2])
    }

    func testUnlinkingASwappedExerciseUnlinksItsPlaceAndThePartnerLeftAlone() throws {
        var (data, _, incline, row, _) = try supersetWithSwappedBench()
        data.unlinkSessionExercise(incline)
        for item in data.activeSession!.exercises {
            XCTAssertNil(item.group); XCTAssertNil(item.groupRestSeconds); XCTAssertNil(item.transitionSeconds)
        }
        XCTAssertNil(data.activeSession!.linkTitle(for: row))
        // Row, no longer linked, takes no round rest.
        let set = data.activeSession!.exercises[2].sets[0]
        try data.toggleSet(exerciseID: row, setID: set.id)
        XCTAssertNil(data.linkedStep(after: row, setID: set.id))
        XCTAssertNoThrow(try data.validated())
    }

    func testUnlinkingTheDoneCardOfASwappedExerciseTakesItsWholePlaceOut() throws {
        var (data, bench, incline, row, raise) = try supersetWithSwappedBench()
        try data.linkSessionExerciseToAbove(raise)
        XCTAssertEqual(data.activeSession!.linkTitle(for: raise), "Circuit")
        // Each card names the other places once, by the exercise each was last swapped to.
        XCTAssertEqual(data.activeSession!.linkPartners(of: row).map(\.id), [incline, raise])
        XCTAssertEqual(data.activeSession!.linkPartners(of: bench).map(\.id), [row, raise])
        XCTAssertEqual(data.activeSession!.linkPartners(of: incline).map(\.id), [row, raise])
        data.unlinkSessionExercise(bench)
        XCTAssertNil(data.activeSession!.exercises[1].group)
        XCTAssertNil(data.activeSession!.linkTitle(for: incline))
        XCTAssertEqual(data.activeSession!.linkTitle(for: row), "Superset")
        XCTAssertEqual(data.activeSession!.linkTitle(for: raise), "Superset")
    }

    func testLinkingASwappedExerciseElsewhereUnlinksThePartnerLeftAlone() throws {
        var (data, bench, incline, row, raise) = try supersetWithSwappedBench()
        try data.linkSessionExercises([incline, raise], rest: 60)
        XCTAssertNil(data.activeSession!.exercises[2].group)
        XCTAssertNil(data.activeSession!.linkTitle(for: row))
        // The done Bench card goes with its place.
        let group = try XCTUnwrap(data.activeSession!.exercises[1].group)
        XCTAssertEqual(data.activeSession!.exercises[0].group, group)
        XCTAssertEqual(data.activeSession!.linkTitle(for: bench), "Superset")
        // Two cards of one place are one exercise: not enough to link.
        data.unlinkSessionGroup(group)
        XCTAssertThrowsError(try data.linkSessionExercises([bench, incline], rest: 60))
    }

    func testLinkToAbovePassesOverTheDoneCardOfTheSameExercise() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let ids = data.activeSession!.exercises.map(\.id)
        try data.toggleSet(exerciseID: ids[0], setID: data.activeSession!.exercises[0].sets[0].id)
        try data.toggleSet(exerciseID: ids[1], setID: data.activeSession!.exercises[1].sets[0].id)
        let other = try XCTUnwrap(data.exercises.first { $0.name == "Romanian deadlift" })
        let card = try XCTUnwrap(data.substitute(sessionExerciseID: ids[1], with: other.id, future: false))
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [ids[0], ids[1], card, ids[2]])
        XCTAssertEqual(data.activeSession!.exerciseAbove(card)?.id, ids[0])
        try data.linkSessionExerciseToAbove(card)
        XCTAssertEqual(data.activeSession!.linkTitle(for: card), "Superset")
        XCTAssertEqual(data.activeSession!.linkTitle(for: ids[0]), "Superset")
        // Bench, swapped, has only its own done card above.
        data.unlinkSessionExercise(card)
        let incline = try XCTUnwrap(data.exercises.first { $0.name == "Incline dumbbell press" })
        let swapped = try XCTUnwrap(data.substitute(sessionExerciseID: ids[0], with: incline.id, future: false))
        XCTAssertNil(data.activeSession!.exerciseAbove(swapped))
        XCTAssertThrowsError(try data.linkSessionExerciseToAbove(swapped))
    }

    func testAShorterPartnersLastSetLoggedFromTheLockScreenLeavesOnlyItsPartnerOpen() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let row = data.activeSession!.exercises[1], raise = data.activeSession!.exercises[2]
        try data.linkSessionExercises([row.id, raise.id], rest: 90)
        // The raise has a set fewer than the row.
        data.removeSessionSet(exerciseID: raise.id, setID: raise.sets[2].id)
        for (a, b) in zip(row.sets.prefix(2), raise.sets.prefix(2)) {
            try data.toggleSet(exerciseID: row.id, setID: a.id)
            try data.toggleSet(exerciseID: raise.id, setID: b.id)
        }
        // The flow has closed the raise and moved on to the row's last set; closing the raise again opens nothing else.
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.id), [row.id])
        XCTAssertNil(data.collapseCompletedExercise(raise.id))
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.id), [row.id])
    }

    func testUndoFillKeepsLaterWeightRepsAndRestEditsOnTheSameRow() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let before = try XCTUnwrap(data.activeSession)
        let item = before.exercises[0]
        let index = try XCTUnwrap(item.sets.firstIndex { $0.plan.kind == .working })
        let first = item.sets[index]
        var previous = first
        previous.weight = 60
        previous.reps = 9
        previous.rpe = 8
        try data.fillSessionSet(exerciseID: item.id, setID: first.id, from: previous)
        let after = try XCTUnwrap(data.activeSession)
        try data.setLoggedWeight(72, exerciseID: item.id, setID: first.id)
        data.activeSession!.exercises[0].sets[index].reps = 11
        data.activeSession!.exercises[0].sets[index].plan.restSeconds = 75
        data.undoSessionChange(from: before, to: after)

        let restored = try XCTUnwrap(data.activeSession?.exercises.first)
        XCTAssertEqual(restored.workingWeight, 72)
        XCTAssertEqual(restored.sets[index].weight, 72)
        XCTAssertEqual(restored.sets[index].weightIsEdited, true)
        XCTAssertEqual(restored.sets[index].reps, 11)
        XCTAssertEqual(restored.sets[index].plan.restSeconds, 75)
        XCTAssertEqual(restored.sets[index].rpe, first.rpe)
        XCTAssertEqual(restored.sets[index + 1].weight, 72)
        XCTAssertNoThrow(try data.validated())
    }

    func testUndoFillAllLetsUntouchedSetsFollowANewerWeightAgain() throws {
        let press = Exercise(name: "Press", muscle: "Shoulders")
        let plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 50, rounding: 1,
                           sets: [SetPlan(kind: .warmup, load: .percent), SetPlan(), SetPlan(),
                                  SetPlan(kind: .drop, load: .percent, percent: 80), SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let before = try XCTUnwrap(data.activeSession), item = before.exercises[0]
        var previous: [UUID: LoggedSet] = [:]
        for set in item.sets {
            var copy = set
            copy.weight = 60
            previous[set.id] = copy
        }
        try data.fillSessionSets(exerciseID: item.id, from: previous)
        let after = try XCTUnwrap(data.activeSession)
        try data.setLoggedWeight(70, exerciseID: item.id, setID: item.sets[1].id)
        try data.setLoggedWeight(65, exerciseID: item.id, setID: item.sets[4].id)
        data.undoSessionChange(from: before, to: after)
        let restored = try XCTUnwrap(data.activeSession?.exercises.first)
        XCTAssertEqual(restored.sets.map(\.weight), [35, 70, 70, 56, 65, 65])
        XCTAssertEqual(restored.sets.map(\.weightIsEdited), [false, true, false, false, true, false])
        XCTAssertEqual(restored.workingWeight, 70)
        XCTAssertNoThrow(try data.validated())
    }

    func testFillFromPreviousSkipsLoggedSetsAndUndoRestoresThem() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let work = item.sets.filter { $0.plan.kind != .warmup }
        XCTAssertTrue(work.count >= 3)
        var last = work[0]; last.weight = 60; last.reps = 9; last.rpe = 8; last.completedAt = Date()
        // A logged set keeps what was logged.
        try data.setLoggedWeight(40, exerciseID: item.id, setID: work[0].id)
        try data.toggleSet(exerciseID: item.id, setID: work[0].id)
        let logged = data.activeSession!.exercises[0].sets.first { $0.id == work[0].id }!
        try data.fillSessionSet(exerciseID: item.id, setID: work[0].id, from: last)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.first { $0.id == work[0].id }, logged)

        // Every set still to do with a set from last time is filled; the rest are left alone.
        let before = data.activeSession!
        let filled = try data.fillSessionSets(exerciseID: item.id, from: [work[0].id: last, work[1].id: last, work[2].id: last])
        XCTAssertEqual(filled, 2)
        let sets = data.activeSession!.exercises[0].sets
        XCTAssertEqual(sets.first { $0.id == work[0].id }, logged)
        for id in [work[1].id, work[2].id] {
            let set = sets.first { $0.id == id }!
            XCTAssertEqual(set.weight, 60); XCTAssertEqual(set.reps, 9); XCTAssertEqual(set.rpe, 8)
            XCTAssertNil(set.completedAt)
        }
        // Undo puts the sets back as they were, the logged one untouched.
        let after = data.activeSession!
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession, before)
    }

    func testDuplicateSetCopiesThePlanBelowWithoutWhatWasLogged() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let work = item.sets.filter { $0.plan.kind != .warmup }
        let index = item.sets.firstIndex { $0.id == work[0].id }!
        try data.setLoggedWeight(55, exerciseID: item.id, setID: work[0].id)
        data.activeSession!.exercises[0].sets[index].reps = 6
        data.activeSession!.exercises[0].sets[index].rpe = 9
        try data.toggleSet(exerciseID: item.id, setID: work[0].id)
        let before = data.activeSession!
        let copyID = try data.duplicateSessionSet(exerciseID: item.id, setID: work[0].id)
        let sets = data.activeSession!.exercises[0].sets
        // The copy sits right below, still to do, at the set's weight and with its plan, not its logged reps or RPE.
        XCTAssertEqual(sets.count, item.sets.count + 1)
        let copy = sets[index + 1], source = sets[index]
        XCTAssertEqual(copy.id, copyID)
        XCTAssertNotEqual(copy.plan.id, source.plan.id)
        XCTAssertNil(copy.completedAt); XCTAssertNil(copy.rpe)
        XCTAssertEqual(copy.weight, 55)
        XCTAssertEqual(copy.reps, source.plan.initialReps)
        XCTAssertEqual(copy.plan.kind, source.plan.kind)
        XCTAssertEqual(copy.plan.repTarget, source.plan.repTarget)
        XCTAssertNotNil(source.completedAt); XCTAssertEqual(source.reps, 6)
        XCTAssertNoThrow(try data.validated())
        // Undo takes the copy away and leaves the logged set.
        let after = data.activeSession!
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession, before)

        // The set before a drop has no rest; its copy takes that place and the set rests as usual.
        try data.applyTechnique(to: item.id, plans: data.techniqueDefaults(for: item.exerciseID).plans(.drop), isDrop: true, replaceRemaining: false, saveFuture: false)
        var chain = data.activeSession!.exercises[0].sets
        let lead = chain.lastIndex { $0.plan.kind != .drop }!
        XCTAssertEqual(chain[lead].plan.restSeconds, 0)
        try data.duplicateSessionSet(exerciseID: item.id, setID: chain[lead].id)
        chain = data.activeSession!.exercises[0].sets
        XCTAssertNil(chain[lead].plan.restSeconds)
        XCTAssertEqual(chain[lead + 1].plan.restSeconds, 0)
        XCTAssertEqual(chain[lead + 2].plan.kind, .drop)
    }

    func testMovingASetInAWorkoutKeepsWarmupsAndWorkApart() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try data.addSessionSet(to: item.id, warmup: true)
        let sets = data.activeSession!.exercises[0].sets
        let warmups = sets.filter { $0.plan.kind == .warmup }.map(\.id), work = sets.filter { $0.plan.kind != .warmup }.map(\.id)
        XCTAssertTrue(warmups.count >= 2 && work.count >= 3)
        let order = { data.activeSession!.exercises[0].sets.map(\.id) }
        // A working set dropped after the last one goes there.
        data.moveSessionSet(exerciseID: item.id, setID: work[0], relativeTo: work[2], after: true)
        XCTAssertEqual(order(), warmups + [work[1], work[2], work[0]] + work.dropFirst(3))
        // Dropped on a warm-up, it stays where it is.
        data.moveSessionSet(exerciseID: item.id, setID: work[0], relativeTo: warmups[0], after: false)
        XCTAssertEqual(order(), warmups + [work[1], work[2], work[0]] + work.dropFirst(3))
        // Move Up and Move Down step within the group and stop at its ends.
        data.moveSessionSet(exerciseID: item.id, setID: work[0], offset: -1)
        XCTAssertEqual(order(), warmups + [work[1], work[0], work[2]] + work.dropFirst(3))
        data.moveSessionSet(exerciseID: item.id, setID: warmups[1], offset: -1)
        XCTAssertEqual(Array(order().prefix(2)), [warmups[1], warmups[0]])
        data.moveSessionSet(exerciseID: item.id, setID: warmups[1], offset: -1)
        XCTAssertEqual(Array(order().prefix(2)), [warmups[1], warmups[0]])
        data.moveSessionSet(exerciseID: item.id, setID: work[1], offset: -1)
        XCTAssertEqual(order()[warmups.count], work[1])
    }

    func testMovingASetInADayKeepsWarmupsAndWorkApart() throws {
        let lift = Exercise(name: "Squat")
        let warmups = [SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil), SetPlan(kind: .warmup, load: .percent, reps: 3, repCeiling: nil)]
        let work = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil)]
        var day = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100, sets: warmups + work)
        func order() -> [UUID] { day.sets.map(\.id) }
        // Dropped on a working set, or moved down from the last warm-up, a warm-up stays where it is.
        day.moveSet(warmups[0].id, relativeTo: work[1].id, after: true)
        XCTAssertEqual(order(), (warmups + work).map(\.id))
        day.moveSet(warmups[1].id, by: 1)
        XCTAssertEqual(order(), (warmups + work).map(\.id))
        // Within its group it moves as before.
        day.moveSet(warmups[0].id, by: 1)
        XCTAssertEqual(order(), [warmups[1], warmups[0], work[0], work[1]].map(\.id))
        day.moveSet(work[1].id, relativeTo: work[0].id, after: false)
        XCTAssertEqual(order(), [warmups[1], warmups[0], work[1], work[0]].map(\.id))
        // A day saved with a warm-up among its work starts with the warm-ups first, as the workout shows them.
        day.sets = [work[0], warmups[0], work[1]]
        var (data, routine) = oneDayLibrary([lift], [day])
        try data.start(routineID: routine.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.id), [warmups[0], work[0], work[1]].map(\.id))
        XCTAssertEqual(data.activeSession?.nextSet?.set.plan.id, warmups[0].id)
    }

    func testASkippedSetLeavesTheCountAndIsNeverTheNextSet() throws {
        var data = TrainingData.starter()
        let now = Date(timeIntervalSince1970: 1000)
        try data.start(routineID: data.routines[0].id, now: now)
        // Bench press: two warm-ups, then three working sets.
        let bench = data.activeSession!.exercises[0]
        let total = data.activeSession!.totalSets
        XCTAssertEqual(bench.sets.map(\.plan.kind), [.warmup, .warmup, .working, .working, .working])
        // Logging a warm-up starts its rest. Skipping the next set starts none and leaves that rest running.
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[0].id, now: now)
        let rest = try XCTUnwrap(data.restDeadline)
        let before = data.activeSession!
        data.skipSessionSet(exerciseID: bench.id, setID: bench.sets[3].id)
        let after = data.activeSession!
        XCTAssertEqual(data.restDeadline, rest)
        var skipped = try XCTUnwrap(data.activeSession!.exercises[0].sets.first { $0.id == bench.sets[3].id })
        XCTAssertTrue(skipped.isSkipped); XCTAssertFalse(skipped.isPending); XCTAssertNil(skipped.completedAt)
        XCTAssertEqual(skipped.weight, bench.sets[3].weight)
        // It leaves the total: one done of one fewer.
        XCTAssertEqual(data.activeSession!.completedSets, 1); XCTAssertEqual(data.activeSession!.totalSets, total - 1)
        // The Lock Screen cannot log it, and it needs no weight.
        XCTAssertNil(data.activeSession!.pendingSet(exerciseID: bench.id, setID: bench.sets[3].id))
        skipped.weight = nil
        XCTAssertFalse(bench.needsWeight(skipped))
        // Next is the second warm-up, then the first working set as 1 of 2, then the third as 2 of 2.
        XCTAssertEqual(data.activeSession?.nextSet?.set.id, bench.sets[1].id)
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[1].id, now: now)
        var next = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(next.set.id, bench.sets[2].id); XCTAssertEqual(next.number, 1); XCTAssertEqual(next.count, 2)
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[2].id, now: now)
        next = try XCTUnwrap(data.activeSession?.nextSet)
        XCTAssertEqual(next.set.id, bench.sets[4].id); XCTAssertEqual(next.number, 2); XCTAssertEqual(next.count, 2)
        // A logged set is not skipped, and filling from Previous passes over the skipped one.
        data.skipSessionSet(exerciseID: bench.id, setID: bench.sets[2].id)
        XCTAssertNotNil(data.activeSession!.exercises[0].sets[2].completedAt)
        XCTAssertFalse(data.activeSession!.exercises[0].sets[2].isSkipped)
        var last = bench.sets[3]; last.weight = 60; last.reps = 9; last.completedAt = now
        XCTAssertEqual(try data.fillSessionSets(exerciseID: bench.id, from: [bench.sets[3].id: last, bench.sets[4].id: last]), 1)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[3].weight, bench.sets[3].weight)
        // A copy of a skipped set is one still to do, and so is a set added after a skipped last set.
        let copy = try data.duplicateSessionSet(exerciseID: bench.id, setID: bench.sets[3].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.first { $0.id == copy }?.isPending, true)
        data.removeSessionSet(exerciseID: bench.id, setID: copy)
        data.skipSessionSet(exerciseID: bench.id, setID: bench.sets[4].id)
        let added = try data.addSessionSet(to: bench.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.id, added)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.isPending, true)
        data.removeSessionSet(exerciseID: bench.id, setID: added)
        data.restoreSessionSet(exerciseID: bench.id, setID: bench.sets[4].id)
        // Restoring puts it back in the count and in line.
        data.restoreSessionSet(exerciseID: bench.id, setID: bench.sets[3].id)
        XCTAssertEqual(data.activeSession!.totalSets, total)
        XCTAssertEqual(data.activeSession?.nextSet?.set.id, bench.sets[3].id)
        XCTAssertNil(data.activeSession!.exercises[0].sets[3].skipped)
        // Checking a skipped set logs it and clears the flag.
        data.skipSessionSet(exerciseID: bench.id, setID: bench.sets[3].id)
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[3].id, now: now)
        XCTAssertNotNil(data.activeSession!.exercises[0].sets[3].completedAt); XCTAssertNil(data.activeSession!.exercises[0].sets[3].skipped)
        XCTAssertNoThrow(try data.validated())
        // Undo of the skip alone, with nothing touched since, puts the workout back exactly.
        data.activeSession = after
        data.undoSessionChange(from: before, to: after)
        XCTAssertEqual(data.activeSession, before)
    }

    func testAnExerciseWithEverySetDoneOrSkippedIsFinishedAndSkippingOneKeepsWhatWasLogged() throws {
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id)
        // A fourth exercise, added closed, with nothing logged.
        try data.addExerciseToSession(try XCTUnwrap(data.exercises.first { $0.name == "Squat" }).id)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1], third = data.activeSession!.exercises[2]
        // Every set but the last is logged; skipping the last finishes the exercise, which closes and opens the next.
        for set in first.sets.dropLast() { try data.toggleSet(exerciseID: first.id, setID: set.id) }
        XCTAssertFalse(data.activeSession!.exercises[0].isSettled)
        XCTAssertNil(data.collapseCompletedExercise(first.id))
        data.skipSessionSet(exerciseID: first.id, setID: first.sets.last!.id)
        XCTAssertTrue(data.activeSession!.exercises[0].isSettled); XCTAssertFalse(data.activeSession!.exercises[0].isSkipped)
        XCTAssertEqual(data.collapseCompletedExercise(first.id), second.id)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, true); XCTAssertEqual(data.activeSession!.exercises[1].collapsed, false)
        // Skipping the open exercise keeps its logged set, skips the rest, closes it, and opens the next with a set left.
        try data.toggleSet(exerciseID: second.id, setID: second.sets[0].id)
        let before = data.activeSession!
        data.skipSessionExercise(second.id)
        let after = data.activeSession!
        let item = after.exercises.first { $0.id == second.id }!
        XCTAssertNotNil(item.sets[0].completedAt)
        XCTAssertTrue(item.sets.dropFirst().allSatisfy(\.isSkipped))
        XCTAssertTrue(item.isSettled); XCTAssertFalse(item.isSkipped); XCTAssertEqual(item.collapsed, true)
        XCTAssertEqual(after.exercises.first { $0.id == third.id }?.collapsed, false)
        XCTAssertEqual(after.nextSet?.exercise.id, third.id)
        // Skipping a closed exercise with nothing logged leaves the open one alone, and the exercise reads as skipped.
        let closed = try XCTUnwrap(after.exercises.last { $0.collapsed == true && $0.sets.allSatisfy(\.isPending) })
        data.skipSessionExercise(closed.id)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == closed.id }?.isSkipped, true)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == third.id }?.collapsed, false)
        // Restoring makes its sets ones to do again.
        data.restoreSessionExercise(closed.id)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == closed.id }?.sets.allSatisfy(\.isPending), true)
        // Undo of the skip puts the sets back and reopens the card it closed, keeping a weight typed elsewhere since.
        let other = data.activeSession!.exercises.first { $0.id == third.id }!
        try data.setLoggedWeight(77, exerciseID: third.id, setID: other.sets.last!.id)
        data.undoSessionChange(from: before, to: after)
        let back = data.activeSession!.exercises.first { $0.id == second.id }!
        XCTAssertEqual(back.sets, before.exercises.first { $0.id == second.id }!.sets)
        XCTAssertEqual(back.collapsed, false)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == third.id }?.collapsed, true)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == third.id }?.sets.last?.weight, 77)
        XCTAssertNoThrow(try data.validated())
    }

    func testSupersetFlowPassesOverASkippedExercise() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        try data.linkRoutineExercises(routineID: day.id, slots: Set(day.slots.prefix(2).map(\.id)), rest: 75, transition: 5)
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0], second = data.activeSession!.exercises[1], now = Date(timeIntervalSince1970: 1000)
        // The partner is skipped whole. Logging a set stays on this exercise and takes the round's rest.
        data.skipSessionExercise(second.id)
        let working = try XCTUnwrap(first.sets.first { $0.plan.kind != .warmup })
        try data.toggleSet(exerciseID: first.id, setID: working.id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[0].collapsed, false)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, true)
        XCTAssertEqual(data.restDeadline, now.addingTimeInterval(75))
        XCTAssertEqual(data.activeSession?.nextSet?.exercise.id, first.id)
        // A skipped warm-up on the partner holds nothing up either.
        data.restoreSessionExercise(second.id)
        for set in second.sets where set.plan.kind == .warmup { data.skipSessionSet(exerciseID: second.id, setID: set.id) }
        let next = try XCTUnwrap(data.activeSession!.exercises[0].sets.first { $0.isPending && $0.plan.kind != .warmup })
        try data.toggleSet(exerciseID: first.id, setID: next.id, now: now)
        XCTAssertEqual(data.activeSession!.exercises[1].collapsed, false)
        XCTAssertEqual(data.activeSession?.nextSet?.set.plan.kind == .warmup, false)
    }

    func testFinishStoresUncheckedSetsAsSkippedAndTotalsLeaveThemOut() throws {
        var data = TrainingData.starter()
        let start = Date(timeIntervalSince1970: 1_792_300_000)
        try data.start(routineID: data.routines[0].id, now: start)
        let bench = data.activeSession!.exercises[0]
        // One working set done at 100 kg for 5; one skipped by hand with a weight and reps in it; the rest left unchecked.
        try data.setLoggedWeight(100, exerciseID: bench.id, setID: bench.sets[2].id)
        data.activeSession!.exercises[0].sets[2].reps = 5
        try data.toggleSet(exerciseID: bench.id, setID: bench.sets[2].id, now: start)
        data.activeSession!.exercises[0].sets[3].weight = 300; data.activeSession!.exercises[0].sets[3].reps = 20
        data.skipSessionSet(exerciseID: bench.id, setID: bench.sets[3].id)
        try data.finish(now: start.addingTimeInterval(1800))
        let saved = try XCTUnwrap(data.sessions.last)
        let sets = saved.exercises.flatMap(\.sets)
        XCTAssertEqual(sets.filter { $0.completedAt != nil }.count, 1)
        XCTAssertTrue(sets.filter { $0.completedAt == nil }.allSatisfy { $0.skipped == true })
        XCTAssertNil(sets.first { $0.completedAt != nil }?.skipped)
        // Sets, volume, the lift's history, records, estimated max, and the CSV count only what was done.
        XCTAssertEqual(saved.completedSets, 1); XCTAssertEqual(saved.totalSets, 1)
        XCTAssertEqual(saved.volume(), 500, accuracy: 0.001)
        let lift = try XCTUnwrap(data.liftSessions(exerciseID: bench.exerciseID).last)
        XCTAssertEqual(lift.setCount, 1); XCTAssertEqual(lift.volume, 500, accuracy: 0.001)
        XCTAssertEqual(data.points(exerciseID: bench.exerciseID, metric: .weight).last?.value, 100)
        XCTAssertEqual(data.points(exerciseID: bench.exerciseID, metric: .estimatedMax).last?.value ?? 0, 100 * (1 + 5.0 / 30), accuracy: 0.001)
        XCTAssertEqual(try HistoryCSV.decode(HistoryCSV.export(data)).content.sessions.flatMap(\.exercises).flatMap(\.sets).count, 1)
        // The flag survives a backup, and a set from before the flag decodes as one that is not skipped.
        let decoded = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(decoded.sessions, data.sessions)
        let done = try XCTUnwrap(sets.first { $0.completedAt != nil })
        let json = try JSONEncoder().encode(done)
        XCTAssertFalse(String(decoding: json, as: UTF8.self).contains("skipped"))
        XCTAssertFalse(try JSONDecoder().decode(LoggedSet.self, from: json).isSkipped)
        // Device sync carries it to another device.
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(data)
        let merged = try right.merge([left], into: TrainingData.starter())
        XCTAssertEqual(merged.sessions.first { $0.id == saved.id }?.exercises.map(\.sets), saved.exercises.map(\.sets))
        // A skipped set from last time is no Previous: the next workout's lift history has one set for that day.
        try data.start(routineID: data.routines[0].id, now: start.addingTimeInterval(604_800))
        XCTAssertTrue(data.activeSession!.exercises.flatMap(\.sets).allSatisfy(\.isPending))
    }

    func testProgressionHoldsWhenAWorkingSetIsSkippedAndSkippedWarmupsChangeNothing() throws {
        var data = TrainingData.starter()
        let id = data.routines[0].slots[0].variantID
        let i = data.variants.firstIndex { $0.id == id }!
        data.variants[i].progression.mode = .linear; data.variants[i].progression.deloadAfter = 1
        let weight = data.variants[i].workingWeight
        XCTAssertGreaterThan(weight, 0)
        func enter(_ count: Int, _ setID: UUID) {
            let s = data.activeSession!.exercises[0].sets.firstIndex { $0.id == setID }!
            data.activeSession!.exercises[0].sets[s].reps = count
        }
        // Every working set done at its target but one, which is skipped: no raise, and no failure counted.
        try data.start(routineID: data.routines[0].id)
        var item = data.activeSession!.exercises[0]
        var work = item.sets.filter { $0.plan.kind != .warmup }
        data.skipSessionSet(exerciseID: item.id, setID: work[0].id)
        for set in work.dropFirst() {
            enter(set.plan.repCeiling ?? set.plan.reps ?? 8, set.id)
            try data.toggleSet(exerciseID: item.id, setID: set.id)
        }
        try data.finish()
        XCTAssertEqual(data.variants[i].workingWeight, weight); XCTAssertEqual(data.variants[i].progression.failures, 0)
        // Skipped warm-ups with every working set done at its target: the weight goes up.
        try data.start(routineID: data.routines[0].id)
        item = data.activeSession!.exercises[0]
        work = item.sets.filter { $0.plan.kind != .warmup }
        for set in item.sets where set.plan.kind == .warmup { data.skipSessionSet(exerciseID: item.id, setID: set.id) }
        for set in work {
            enter(set.plan.repCeiling ?? set.plan.reps ?? 8, set.id)
            try data.toggleSet(exerciseID: item.id, setID: set.id)
        }
        try data.finish()
        XCTAssertEqual(data.variants[i].workingWeight, weight + data.variants[i].progression.increment, accuracy: 0.001)
    }

    func testWeightsCarriedOverLeaveASkippedSetAsPlanned() throws {
        var data = TrainingData.starter()
        let day = data.dayTemplates[0]
        let v = data.variants.firstIndex { $0.id == day.slots[0].variantID }!
        var backOff = SetPlan(reps: 8, repCeiling: nil); backOff.weightOverride = 80
        data.variants[v].workingWeight = 100
        data.variants[v].sets = [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil), backOff]
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.sets.map(\.weight), [100, 100, 80])
        // The first two sets are done at 110. The back-off has 90 typed into it and is then skipped.
        try data.setLoggedWeight(110, exerciseID: item.id, setID: item.sets[0].id)
        try data.setLoggedWeight(90, exerciseID: item.id, setID: item.sets[2].id)
        data.skipSessionSet(exerciseID: item.id, setID: item.sets[2].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        try data.finish()
        // The sets done carry their weight; the skipped one keeps what the plan had.
        XCTAssertEqual(data.variants[v].resolvedWeights, [110, 110, 80])
    }

    func testTheDayNoteStaysWithTheDayAndTheWorkoutNoteStartsEmpty() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let program = data.programs.last!
        let day = data.routines.firstIndex { $0.id == program.dayIDs[0] }!
        data.routines[day].notes = "Deload week"
        // A workout saved while the day note was still copied keeps the text it has.
        var old = Session(routineID: data.routines[day].id, name: data.routines[day].name, startedAt: Date(timeIntervalSince1970: 1000), endedAt: Date(timeIntervalSince1970: 2000))
        old.notes = "Deload week"
        data.sessions.append(old)
        try data.start(routineID: data.routines[day].id)
        XCTAssertEqual(data.activeSession?.notes, "")
        XCTAssertEqual(data.routines[day].notes, "Deload week")
        XCTAssertEqual(data.sessions.first { $0.id == old.id }?.notes, "Deload week")
        // A skipped day has no workout note either.
        data.activeSession = nil
        try data.skipNextDay(in: program.id)
        XCTAssertEqual(data.sessions.last?.skipped, true); XCTAssertEqual(data.sessions.last?.notes, "")
    }

    func testLastTimesNoteComesFromThePlansLastWorkoutOnly() throws {
        var data = TrainingData.starter()
        let upper = data.routines[0].id, start = Date(timeIntervalSince1970: 1_792_300_000)
        let plan = data.routines[0].slots[0].variantID, other = data.routines[0].slots[1].variantID
        func workout(week: Int, note: String, on exercise: Int = 0) throws {
            let now = start.addingTimeInterval(Double(week) * 604_800)
            try data.start(routineID: upper, now: now)
            data.activeSession!.exercises[exercise].notes = note
            let item = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
            try data.finish(now: now.addingTimeInterval(1800))
        }
        XCTAssertTrue(data.lastExerciseNotes.isEmpty)
        try workout(week: 0, note: "  Wide grip, felt strong \n")
        XCTAssertEqual(data.lastExerciseNotes, [plan: "Wide grip, felt strong"])
        // A note on another exercise of the day belongs to that exercise's plan, written though nothing of it was done.
        try workout(week: 1, note: "Straps", on: 1)
        XCTAssertEqual(data.lastExerciseNotes, [other: "Straps"])
        // Last time had no note for the first exercise, so it has none, although an earlier workout did.
        XCTAssertNil(data.lastExerciseNotes[plan])
        // The same exercise on another day has its own plan and its own notes.
        let squatDay = data.routines[1].id
        try data.start(routineID: squatDay, now: start.addingTimeInterval(3 * 604_800))
        try data.addExerciseToSession(data.variant(plan)!.exerciseID)
        let added = data.activeSession!.exercises.last!
        XCTAssertNotEqual(added.variantID, plan)
        data.activeSession!.exercises[data.activeSession!.exercises.count - 1].notes = "Close grip here"
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id, now: start.addingTimeInterval(3 * 604_800))
        try data.finish(now: start.addingTimeInterval(3 * 604_800 + 1800))
        XCTAssertEqual(data.lastExerciseNotes[added.variantID], "Close grip here")
        XCTAssertNil(data.lastExerciseNotes[plan])
        // A skipped day is not a workout: it leaves last time's note as it was.
        try workout(week: 4, note: "Elbows in")
        var skipped = data.sessions.last!
        skipped.id = UUID(); skipped.skipped = true; skipped.startedAt = start.addingTimeInterval(5 * 604_800); skipped.endedAt = skipped.startedAt
        skipped.exercises[0].notes = ""
        data.sessions.append(skipped)
        XCTAssertEqual(data.lastExerciseNotes[plan], "Elbows in")
    }

    func testPinningANoteAddsALineUnderThePinnedNoteAndNeverReplacesIt() throws {
        var data = TrainingData.starter()
        let v = data.variants.firstIndex { $0.id == data.routines[0].slots[0].variantID }!
        let second = data.routines[0].slots[1].variantID
        data.variants[v].notes = "Pause the first rep."
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0], next = data.activeSession!.exercises[1]
        XCTAssertEqual(item.recurringNotes, "Pause the first rep.")
        // Today's note goes under the pinned one, shows on the card at once, and leaves today's note empty.
        data.activeSession!.exercises[0].notes = " Seat 4 "
        data.pinSessionNote(item.id)
        XCTAssertEqual(data.variants[v].notes, "Pause the first rep.\nSeat 4")
        XCTAssertEqual(data.activeSession!.exercises[0].recurringNotes, "Pause the first rep.\nSeat 4")
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "")
        // Pinning the same text again adds nothing, and an empty note pins nothing.
        data.pinNote("Seat 4", variantID: item.variantID)
        data.pinSessionNote(item.id)
        XCTAssertEqual(data.variants[v].notes, "Pause the first rep.\nSeat 4")
        // A plan with no pinned note takes the text as it is. Each day's plan keeps its own.
        data.pinNote("Straps on the last set", variantID: second)
        XCTAssertEqual(data.variant(second)?.notes, "Straps on the last set")
        XCTAssertEqual(data.activeSession!.exercises[1].recurringNotes, "Straps on the last set")
        XCTAssertEqual(data.variants[v].notes, "Pause the first rep.\nSeat 4")
        // Editing the pinned line replaces it, on the plan and on the card.
        data.setPinnedNote("Pause every rep.", variantID: item.variantID)
        XCTAssertEqual(data.variants[v].notes, "Pause every rep."); XCTAssertEqual(data.activeSession!.exercises[0].recurringNotes, "Pause every rep.")
        // Last time's note copied into today's goes under what is already written, once.
        data.addSessionNote("Wide grip", exerciseID: next.id)
        XCTAssertEqual(data.activeSession!.exercises[1].notes, "Wide grip")
        data.activeSession!.exercises[1].notes = "Felt heavy"
        data.addSessionNote("Wide grip", exerciseID: next.id)
        data.addSessionNote("Wide grip", exerciseID: next.id)
        XCTAssertEqual(data.activeSession!.exercises[1].notes, "Felt heavy\nWide grip")
        // Undo of the copy puts today's note back.
        let before = data.activeSession!
        data.addSessionNote("Thumbless", exerciseID: next.id)
        data.undoSessionChange(from: before, to: data.activeSession!)
        XCTAssertEqual(data.activeSession, before)
        XCTAssertNoThrow(try data.validated())
    }

    func testAnExercisesSetupIsKeptForEveryDayAndTravelsWithBackupsAndSync() throws {
        var data = TrainingData.starter()
        let id = data.exercises[0].id
        // An exercise saved before setup existed has no such field and decodes without one.
        let plain = try JSONEncoder().encode(data.exercises[0])
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("setup"))
        XCTAssertNil(try JSONDecoder().decode(Exercise.self, from: plain).setup)
        data.setExerciseSetup("  Seat 4, pin 7, thumbless grip \n", exerciseID: id)
        XCTAssertEqual(data.exercise(id)?.setup, "Seat 4, pin 7, thumbless grip")
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).exercise(id)?.setup, "Seat 4, pin 7, thumbless grip")
        // Another device takes it through sync, and a later clearing reaches it too.
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(data)
        var other = try right.merge([left], into: TrainingData.starter())
        XCTAssertEqual(other.exercise(id)?.setup, "Seat 4, pin 7, thumbless grip")
        data.setExerciseSetup("   ", exerciseID: id)
        XCTAssertNil(data.exercise(id)?.setup)
        try left.capture(data)
        other = try right.merge([left], into: other)
        XCTAssertNil(other.exercise(id)?.setup)
    }

    func testALiftsGoalIsKeptInKilogramsAndTravelsWithBackupsAndSync() throws {
        var data = TrainingData.starter()
        let id = data.exercises[0].id
        // A library saved before goals existed has neither field, and one without a goal writes none, so Build 43
        // reads it as before.
        let plain = String(decoding: try LocalRepository.encode(data), as: UTF8.self)
        XCTAssertFalse(plain.contains("\"goal\"")); XCTAssertFalse(plain.contains("bodyWeightGoal"))
        let older = try LocalRepository.decode(Data(plain.utf8))
        XCTAssertTrue(older.exercises.allSatisfy { $0.goal == nil }); XCTAssertNil(older.settings.bodyWeightGoal)
        // 315 lb typed is kept in kilograms and reads back as 315 lb, or in kilograms once the unit changes.
        let goal = LiftGoal(metric: .estimatedMax, shown: 315, unit: .lb)
        XCTAssertEqual(goal.value, 142.882, accuracy: 0.001)
        XCTAssertEqual(goal.shown(in: .lb), 315, accuracy: 0.000001)
        XCTAssertEqual(goal.shown(in: .kg), 142.882, accuracy: 0.001)
        // Reps and the body weight ratio are not loads and keep their value in either unit.
        XCTAssertEqual(LiftGoal(metric: .topReps, shown: 15, unit: .lb).shown(in: .kg), 15)
        XCTAssertEqual(LiftGoal(metric: .bodyWeightRatio, shown: 1.5, unit: .lb).value, 1.5)
        try data.setGoal(goal, exerciseID: id)
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)).exercise(id)?.goal, goal)
        XCTAssertThrowsError(try data.setGoal(LiftGoal(metric: .weight, value: .infinity), exerciseID: id))
        XCTAssertEqual(data.exercise(id)?.goal, goal)
        // A goal on a measure from a newer build reads, is kept as written, and names no measure here.
        let newer = try JSONDecoder().decode(LiftGoal.self, from: Data(#"{"measure":"power","value":400}"#.utf8))
        XCTAssertNil(newer.metric)
        XCTAssertEqual(try JSONDecoder().decode(LiftGoal.self, from: JSONEncoder().encode(newer)), newer)
        // Another device takes it through sync, and a later change and its removal reach it too.
        var left = DeviceSyncState(), right = DeviceSyncState()
        try left.capture(data)
        var other = try right.merge([left], into: TrainingData.starter())
        XCTAssertEqual(other.exercise(id)?.goal, goal)
        try data.setGoal(LiftGoal(metric: .weight, shown: 140, unit: .kg), exerciseID: id)
        try left.capture(data)
        other = try right.merge([left], into: other)
        XCTAssertEqual(other.exercise(id)?.goal, LiftGoal(metric: .weight, value: 140))
        try data.setGoal(nil, exerciseID: id)
        try left.capture(data)
        other = try right.merge([left], into: other)
        XCTAssertNil(other.exercise(id)?.goal)
    }

    func testAGoalIsReachedAtOrPastItAndAtOrBelowItWhereLowerIsBetter() {
        XCTAssertEqual(GoalProgress(goal: 315, best: 295, lowerIsBetter: false), .remaining(20))
        XCTAssertEqual(GoalProgress(goal: 315, best: 315, lowerIsBetter: false), .reached)
        XCTAssertEqual(GoalProgress(goal: 315, best: 320, lowerIsBetter: false), .reached)
        // A pace of 5:00 a kilometer is reached at 5:00 or faster.
        XCTAssertEqual(GoalProgress(goal: 300, best: 312, lowerIsBetter: Metric.pace.lowerIsBetter), .remaining(12))
        XCTAssertEqual(GoalProgress(goal: 300, best: 300, lowerIsBetter: true), .reached)
        XCTAssertEqual(GoalProgress(goal: 300, best: 290, lowerIsBetter: true), .reached)
        // Assistance is a negative load: 30 lb of help is 20 lb from a goal of 10, and 5 is past it.
        XCTAssertEqual(GoalProgress(goal: -10, best: -30, lowerIsBetter: false), .remaining(20))
        XCTAssertEqual(GoalProgress(goal: -10, best: -5, lowerIsBetter: false), .reached)
        // A goal typed in pounds meets a best read back from kilograms exactly.
        let goal = LiftGoal(metric: .weight, shown: 315, unit: .lb)
        XCTAssertEqual(GoalProgress(goal: goal.shown(in: .lb), best: WeightUnit.lb.display(WeightUnit.lb.kilograms(315)), lowerIsBetter: false), .reached)
        XCTAssertEqual(GoalProgress(goal: goal.shown(in: .kg), best: 142.88, lowerIsBetter: false), .remaining(goal.shown(in: .kg) - 142.88))
    }

    func testAWorkoutFinishedWhilePausedLoadsAgainAtAnyFractionOfASecond() throws {
        // A pause is stored as start and duration, so its end is recomputed on load; a workout finished while
        // paused closes the pause at the finish itself, and the file must still load whatever the fraction.
        for step in 0..<400 {
            var data = TrainingData.starter()
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(step) * 61.123457 + Double(step % 7) * 0.000_311)
            try data.start(routineID: data.dayTemplates[0].id, now: start)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            try data.toggleSet(exerciseID: item.id, setID: try XCTUnwrap(item.sets.first).id, now: start.addingTimeInterval(60.4))
            data.setWorkoutPaused(true, now: start.addingTimeInterval(120.789_123))
            try data.finish(now: start.addingTimeInterval(300.456_789 + Double(step) * 0.000_001_7))
            XCTAssertNoThrow(try LocalRepository.decode(LocalRepository.encode(data)))
        }
    }

    /// A library a newer build wrote, valid JSON this build refuses.
    private func newerLibrary(_ note: String) throws -> Data {
        var data = TrainingData.starter(); data.schemaVersion = 2; data.routines[0].notes = note
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(data)
    }
    /// The contents of the copies `LocalRepository.load` kept of a refused file named `name`.
    private func keptCopies(of name: String, in dir: URL) throws -> [Data] {
        try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(name + ".unreadable-") }.map { try Data(contentsOf: $0) }
    }

    func testARefusedSaveIsKeptAfterThePreviousSaveIsRecovered() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("data.json"))
        var data = TrainingData.starter()
        try repo.save(data)
        data.routines[0].notes = "second"
        try repo.save(data)
        let refused = try newerLibrary("finished on the newer build")
        try refused.write(to: repo.url)
        // Two launches recover the previous save; the refused file is kept once.
        XCTAssertTrue(try XCTUnwrap(repo.load()).recoveredBackup)
        let launch = LocalRepository(url: repo.url)
        XCTAssertTrue(try XCTUnwrap(launch.load()).recoveredBackup)
        // The next edits write over it and roll `.previous` on; the copy stays.
        data.routines[0].notes = "third"
        try launch.save(data)
        data.routines[0].notes = "fourth"
        try launch.save(data)
        XCTAssertEqual(try keptCopies(of: "data.json", in: dir), [refused])
        XCTAssertEqual(try XCTUnwrap(launch.load()).data.routines[0].notes, "fourth")
    }

    func testFilesABlockedLaunchRefusedAreKeptThroughRestoresAndEdits() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("data.json"))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let primary = try newerLibrary("primary"), previous = try newerLibrary("previous")
        try primary.write(to: repo.url)
        try previous.write(to: repo.backupURL)
        XCTAssertThrowsError(try repo.load())
        XCTAssertThrowsError(try repo.load())
        // A restore, an edit, and a second restore each save over the library and roll `.previous` on.
        var restored = TrainingData.starter()
        try repo.save(restored)
        restored.routines[0].notes = "edited"
        try repo.save(restored)
        try repo.save(TrainingData.starter())
        XCTAssertEqual(try keptCopies(of: "data.json", in: dir), [primary])
        XCTAssertEqual(try keptCopies(of: "data.json.previous", in: dir), [previous])
    }

    func testALibraryThePhoneKeepsLockedWaitsForTheUnlockInsteadOfRecovering() throws {
        let files = FileManager.default
        let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        var data = TrainingData.starter()
        try repo.save(data)
        data.routines[0].notes = "latest"
        try repo.save(data)
        // Before the first unlock after a restart the library can't be opened, as a file without read permission can't.
        try files.setAttributes([.posixPermissions: 0], ofItemAtPath: repo.url.path)
        let launch = LocalRepository(url: repo.url)
        do { _ = try launch.load(); XCTAssertTrue(false) } catch { XCTAssertTrue(error is LocalRepository.Locked) }
        // Nothing is kept aside, and the older `.previous` is not taken in its place.
        XCTAssertEqual(try keptCopies(of: "training.json", in: dir), [])
        XCTAssertEqual(try keptCopies(of: "training.json.previous", in: dir), [])
        try files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: repo.url.path)
        let unlocked = try XCTUnwrap(launch.load())
        XCTAssertFalse(unlocked.recoveredBackup)
        XCTAssertEqual(unlocked.data.routines[0].notes, "latest")
    }

    func testRestoreBackupReadsEachKindOfFileWithItsOwnDecoder() throws {
        func reason(_ body: () throws -> TrainingData) -> String? {
            do { _ = try body(); return nil } catch { return error.localizedDescription }
        }
        // A library backup this build refuses gives its own reason, not the sync replica decoder's.
        let newer = try newerLibrary("")
        XCTAssertEqual(reason { try LocalRepository.restoring(newer, onto: .starter()) }, "This backup uses an unsupported version.")
        // A damaged replica gives the replica's reason.
        var damaged = DeviceSyncState(); damaged.version = 2
        XCTAssertThrowsError(try damaged.encoded())
        let replica = try JSONEncoder().encode(damaged)
        XCTAssertEqual(reason { try LocalRepository.restoring(replica, onto: .starter()) }, "Unsupported or invalid sync file.")
        // A library backup restores as it was saved, whatever this device holds.
        var data = TrainingData.starter(); data.settings.unit = .kg
        let backup = try LocalRepository.encode(data)
        XCTAssertEqual(try LocalRepository.restoring(backup, onto: TrainingData()), try LocalRepository.decode(backup))
    }

    func testRestoringAReplicaKeepsThisDevicesSettingsAndHealthLinks() throws {
        var (here, id, start) = try healthLibrary()
        // The other device has the first workout, and a note on a day.
        var there = here
        let day = there.routines[0].id
        there.routines[0].notes = "From the iPad"
        // This device has a second workout too, and saved both to Apple Health.
        try here.start(routineID: here.dayTemplates[0].id, now: start.addingTimeInterval(86_400))
        let item = here.activeSession!.exercises[0]
        try here.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(86_520))
        try here.finish(now: start.addingTimeInterval(90_000))
        here.recordSavedHealthWorkout(UUID(), for: id)
        here.recordSavedHealthWorkout(UUID(), for: here.sessions.last!.id)
        here.settings.unit = .kg
        here.settings.health = HealthSettings(read: true, write: true, writeSince: start)
        var device = DeviceSyncState()
        try device.capture(there)
        let replica = try device.encoded()
        let restored = try LocalRepository.restoring(replica, onto: here)
        // The library is the replica's; this device's units, Health switches and Health links stay.
        XCTAssertEqual(restored.sessions.map(\.id), [id])
        XCTAssertEqual(restored.routine(day)?.notes, "From the iPad")
        XCTAssertEqual(restored.settings, here.settings)
        XCTAssertEqual(restored.sessions[0].health, here.sessions.first { $0.id == id }?.health)
        // The workout the replica lacks is replaced, so its Apple Health copy is not deleted.
        XCTAssertNil(restored.healthCopiesToDelete)
        XCTAssertNoThrow(try restored.validated())
        // A workout running here does not carry over into the restored library.
        var running = here
        try running.start(routineID: running.dayTemplates[0].id, now: start.addingTimeInterval(200_000))
        XCTAssertNil(try LocalRepository.restoring(replica, onto: running).activeSession)
    }

    func testARestoreCountsTheWorkoutsTheNextSyncDeletesFromOtherDevices() throws {
        var (library, _, start) = try healthLibrary()
        func train(_ days: Double) throws {
            try library.start(routineID: library.dayTemplates[0].id, now: start.addingTimeInterval(days * 86_400))
            let item = library.activeSession!.exercises[0]
            try library.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(days * 86_400 + 120))
            try library.finish(now: start.addingTimeInterval(days * 86_400 + 4_200))
        }
        try train(1); try train(2)
        let synced = library.sessions.map(\.id)
        XCTAssertEqual(synced.count, 3)
        var state = DeviceSyncState()
        try state.capture(library)
        // A workout logged since that sync never reached the other devices, so they cannot lose it.
        try train(3)
        // An older backup holds the first workout. On a blocked launch the library here is empty, and the workouts
        // the other devices lose are the ones this device last synced.
        var backup = library; backup.sessions = [library.sessions[0]]
        XCTAssertEqual(state.sessionIDs.subtracting(backup.sessions.map(\.id)), Set(synced.dropFirst()))
        // The next sync records exactly those deletions.
        try state.capture(backup)
        XCTAssertEqual(Set(state.records.filter { $0.value.payload == nil }.keys), Set(synced.dropFirst().map { "session/\($0.uuidString)" }))
        XCTAssertEqual(state.sessionIDs, [synced[0]])
    }

    func testAssistanceOnABodyweightLiftsFirstWorkingSetLeavesTheWorkingWeightAlone() throws {
        let pullup = Exercise(name: "Assisted pull-up", muscle: "Back", equipment: "Machine", mode: .bodyweight)
        // Working chosen in Weight Settings, so the sets follow an entered load.
        let plan = Variant(exerciseID: pullup.id, label: "Day", sets: [SetPlan(), SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([pullup], [plan])
        // Entered in the day editor.
        var edited = plan
        edited.setWeight(-20, for: plan.sets[0].id)
        XCTAssertEqual(edited.sets[0].weightOverride, -20)
        XCTAssertEqual(edited.workingWeight, 0)
        // Logged in a workout and saved to the day, then the rest changed in the day editor, which saves the plan
        // through AppStore.saveVariant: the working weight follows the first set unless it is assistance.
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
        try data.saveSessionPlan(item.id)
        var saved = try XCTUnwrap(data.variant(plan.id))
        XCTAssertEqual(saved.sets[0].weightOverride, -20)
        saved.restSeconds = 120
        saved.followFirstWorkingSet()
        XCTAssertEqual(saved.workingWeight, 0)
        data.variants[0] = saved
        XCTAssertNoThrow(try data.validated())
        // Added weight still becomes the working weight.
        saved.sets[0].weightOverride = 10
        saved.followFirstWorkingSet()
        XCTAssertEqual(saved.workingWeight, 10)
    }

    func testSaveToPlanTakesTheWorkingWeightOnlyFromAWorkingSet() throws {
        let lb = WeightUnit.lb
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        // Percentages of a 300 lb training max, and a fixed 225 lb set ahead of working sets at 155.
        let max = Variant(exerciseID: squat.id, label: "Max", workingWeight: lb.kilograms(300), sets: [65.0, 75, 85].map { SetPlan(load: .percent, percent: $0, reps: 5, repCeiling: nil) })
        var fixed = Variant(exerciseID: squat.id, label: "Fixed", workingWeight: lb.kilograms(155), sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        fixed.sets[0].load = .fixed; fixed.sets[0].fixedWeight = lb.kilograms(225)
        var (data, day) = oneDayLibrary([squat], [max, fixed])
        for _ in 0..<2 {
            try data.start(routineID: day.id)
            try data.saveSessionPlans()
            data.activeSession = nil
        }
        XCTAssertEqual(lb.display(data.variant(max.id)!.workingWeight), 300, accuracy: 0.001)
        XCTAssertEqual(lb.display(data.variant(fixed.id)!.workingWeight), 155, accuracy: 0.001)
        try data.start(routineID: day.id)
        let shown = data.activeSession!.exercises.map { $0.sets.map { (lb.display($0.weight ?? 0) * 100).rounded() / 100 } }
        XCTAssertEqual(shown, [[195, 225, 255], [225, 155, 155]])
    }

    func testPercentagesOfATrainingMaxAreWorkedOutAgainFromIt() throws {
        let lb = WeightUnit.lb, kg = WeightUnit.kg
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        // A warm-up at half the first set, then 65, 75 and 85% of a 255 lb training max: 80, 165, 190 and 215 on the plates.
        let plan = Variant(exerciseID: squat.id, label: "Day", workingWeight: lb.kilograms(255),
                           sets: [SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil)] + [65.0, 75, 85].map { SetPlan(load: .percent, percent: $0, reps: 5, repCeiling: nil) })
        var (data, day) = oneDayLibrary([squat], [plan])
        func shown(_ unit: WeightUnit) -> [Double] { data.activeSession!.exercises[0].sets.map { (unit.display($0.weight ?? 0) * 100).rounded() / 100 } }
        try data.start(routineID: day.id)
        XCTAssertEqual(shown(lb), [80, 165, 190, 215])
        // A 55 lb bar: each set is still its percentage of the training max.
        let before = data
        data.settings.barWeight = lb.kilograms(55)
        data.refreshBars(since: before)
        XCTAssertEqual(Array(shown(lb).dropFirst()), [165, 190, 215])
        // A percentage changed on the keypad is of the training max too: 80% of 255 is 202.5, 200 on the plates.
        let item = data.activeSession!.exercises[0]
        var edited = item.sets[2].plan; edited.percent = 80
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[2].id, plan: edited)
        XCTAssertEqual(shown(lb)[2], 200)
        // Switching to kilograms works them out with kilogram rounding and plates, warm-up from the new first set.
        data.activeSession = nil
        data.settings.barWeight = lb.defaultBar
        try data.start(routineID: day.id)
        data.setAppUnit(.kg)
        XCTAssertEqual(shown(kg), [37.5, 75, 85, 97.5])
    }

    func testTheSameLiftAddedAgainLeavesThePlanAtTheDaysWeights() throws {
        let lb = WeightUnit.lb
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        var plan = Variant(exerciseID: squat.id, label: "Day", workingWeight: lb.kilograms(225), sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.progression.mode = .linear
        var (data, day) = oneDayLibrary([squat], [plan])
        data.settings.autoOrder = false
        try data.start(routineID: day.id)
        // The squat as planned, then squat again as a light finisher: 3 × 12 at 135.
        try data.addExerciseToSession(squat.id)
        let finisher = data.activeSession!.exercises[1]
        XCTAssertEqual(finisher.variantID, plan.id)
        try data.setLoggedWeight(lb.kilograms(135), exerciseID: finisher.id, setID: finisher.sets[0].id)
        for e in 0..<2 {
            let item = data.activeSession!.exercises[e]
            for (s, set) in item.sets.enumerated() {
                if e == 1 { data.activeSession!.exercises[e].sets[s].reps = 12 }
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
        }
        try data.finish()
        XCTAssertEqual(data.variants[0].resolvedWeights.map { lb.display($0 ?? 0) }.map { ($0 * 100).rounded() / 100 }, [225, 225, 225])
    }

    func testBackOffsAndASetHeldAtItsOwnWeightLeaveProgressionOn() throws {
        let press = Exercise(name: "Leg press", muscle: "Legs", equipment: "Machine")
        let row = Exercise(name: "Row", muscle: "Back", equipment: "Machine")
        let curl = Exercise(name: "Curl", muscle: "Arms", equipment: "Machine")
        let raise = Exercise(name: "Calf raise", muscle: "Legs", equipment: "Machine")
        func plan(_ exercise: Exercise, _ sets: [SetPlan]) -> Variant {
            var plan = Variant(exerciseID: exercise.id, label: "Day", workingWeight: 100, rounding: 2.5, sets: sets)
            plan.progression.mode = .linear; plan.progression.increment = 2.5; plan.progression.deloadAfter = 2; plan.progression.deloadPercent = 10
            return plan
        }
        func work(_ count: Int) -> [SetPlan] { (0..<count).map { _ in SetPlan(reps: 5, repCeiling: nil) } }
        // 100/100/90 with the last set held at its own weight; 3 × 100 and an 80% back-off; 3 × 100 and a fixed 60;
        // and 65/75/85% of a training max, which has no working set to judge.
        var held = work(3); held[2].weightOverride = 90
        var fixed = work(4); fixed[3].load = .fixed; fixed[3].fixedWeight = 60
        let plans = [plan(press, held), plan(row, work(3) + [SetPlan(load: .percent, percent: 80, reps: 5, repCeiling: nil)]),
                     plan(curl, fixed), plan(raise, [65.0, 75, 85].map { SetPlan(load: .percent, percent: $0, reps: 5, repCeiling: nil) })]
        var (data, day) = oneDayLibrary([press, row, curl, raise], plans)
        // Sets at the working weight take `work` reps, the others `other`.
        func workout(work: Int, other: Int) throws {
            try data.start(routineID: day.id)
            for e in data.activeSession!.exercises.indices {
                let item = data.activeSession!.exercises[e]
                for (s, set) in item.sets.enumerated() {
                    data.activeSession!.exercises[e].sets[s].reps = set.plan.load == .working ? work : other
                    try data.toggleSet(exerciseID: item.id, setID: set.id)
                }
            }
            try data.finish()
        }
        func weights(_ index: Int) -> [Double] { data.variants[index].resolvedWeights.map { $0 ?? 0 } }
        // Every set at the working weight done, and a back-off short of its count: each adds the increment, the set
        // held at 90 moves with it, and the percentage follows it, 80% of 102.5 rounded down to 80.
        try workout(work: 5, other: 3)
        XCTAssertEqual(weights(0), [102.5, 102.5, 92.5]); XCTAssertEqual(weights(1), [102.5, 102.5, 102.5, 80]); XCTAssertEqual(weights(2), [102.5, 102.5, 102.5, 60])
        XCTAssertEqual(data.variants[3].workingWeight, 100)
        // A miss counts, and a second one deloads.
        try workout(work: 2, other: 5)
        XCTAssertEqual(data.variants[0...2].map(\.progression.failures), [1, 1, 1])
        XCTAssertEqual(data.variants[0...2].map(\.workingWeight), [102.5, 102.5, 102.5])
        try workout(work: 2, other: 5)
        XCTAssertEqual(weights(0), [90, 90, 80]); XCTAssertEqual(weights(1), [90, 90, 90, 70]); XCTAssertEqual(weights(2), [90, 90, 90, 60])
        XCTAssertEqual(data.variants.map(\.progression.failures), [0, 0, 0, 0])
        XCTAssertEqual(data.variants[3].workingWeight, 100)
    }

    func testADeloadRoundsToThePlatesAndNeverTakesTheLoadAway() throws {
        let lb = WeightUnit.lb
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        let raise = Exercise(name: "Lateral raise", muscle: "Shoulders", equipment: "Dumbbell")
        // 10% off 225 lb is 202.5, which the plates make as 200; 10% off a 5 lb dumbbell on 5 lb steps would be nothing.
        var plans = [Variant(exerciseID: squat.id, label: "Day", workingWeight: lb.kilograms(225), sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) }),
                     Variant(exerciseID: raise.id, label: "Day", workingWeight: lb.kilograms(5), rounding: lb.kilograms(5), sets: (0..<3).map { _ in SetPlan(reps: 12, repCeiling: nil) })]
        for index in plans.indices { plans[index].progression.mode = .linear; plans[index].progression.deloadAfter = 1; plans[index].progression.deloadPercent = 10 }
        var (data, day) = oneDayLibrary([squat, raise], plans)
        try data.start(routineID: day.id)
        for e in data.activeSession!.exercises.indices {
            let item = data.activeSession!.exercises[e]
            for (s, set) in item.sets.enumerated() {
                data.activeSession!.exercises[e].sets[s].reps = 2
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
        }
        try data.finish()
        XCTAssertEqual(lb.display(data.variants[0].workingWeight), 200, accuracy: 0.001)
        XCTAssertEqual(lb.display(data.variants[1].workingWeight), 5, accuracy: 0.001)
        XCTAssertEqual(data.variants[1].progression.failures, 0)
        try data.start(routineID: day.id)
        XCTAssertTrue(data.activeSession!.exercises[1].sets.allSatisfy { $0.weight.map { sameWeight($0, lb.kilograms(5)) } ?? false })
    }

    func testAnOldStrengthProgressionCannotBlockFinishingAnAssistedLift() throws {
        let lift = Exercise(name: "Dip", mode: .bodyweight)
        for rule in [ProgressionMode.linear, .double] {
            var plan = Variant(exerciseID: lift.id, label: "Day")
            plan.progression.mode = rule
            plan.setWeight(-20, for: plan.sets[0].id, mode: .bodyweight)
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            for (i, set) in item.sets.enumerated() {
                data.activeSession!.exercises[0].sets[i].enterReps(13)
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            let before = data
            try data.finish()
            try data.validateEdit(from: before)
            XCTAssertEqual(data.variants[0].workingWeight, 0)
            XCTAssertEqual(data.variants[0].resolvedWeights, [-20, -20, -20])
            XCTAssertEqual(data.sessions[0].completedSets, 3)
        }
    }

    func testSwitchingToStrengthNeverLogsAssistanceAsAWeight() throws {
        for rule in [LoadRule.none, .working, .fixed] {
            for change in ["after", "during", "save"] {
                var lift = Exercise(name: "Pull-up", mode: .bodyweight)
                let plan = Variant(exerciseID: lift.id, label: "Day", sets: (0..<3).map { _ in SetPlan(load: rule) })
                var (data, day) = oneDayLibrary([lift], [plan])
                try data.start(routineID: day.id)
                let item = data.activeSession!.exercises[0]
                try data.setLoggedWeight(-20, exerciseID: item.id, setID: item.sets[0].id)
                for set in item.sets { try data.toggleSet(exerciseID: item.id, setID: set.id) }
                lift.mode = .strength
                if change != "after" { data.updateExercise(lift) }
                if change == "save" { try data.saveSessionPlans() }
                try data.finish()
                if change == "after" { data.updateExercise(lift) }
                XCTAssertEqual(data.sessions[0].exercises[0].mode, .bodyweight)
                XCTAssertEqual(data.sessions[0].exercises[0].sets.map(\.weight), [-20, -20, -20])
                try data.start(routineID: day.id)
                let next = data.activeSession!.exercises[0]
                XCTAssertTrue(next.sets.allSatisfy(next.needsWeight))
                try data.setLoggedWeight(45, exerciseID: next.id, setID: next.sets[0].id)
                XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [45, 45, 45])
                XCTAssertNoThrow(try data.validated())
            }
        }
    }

    func testPreviousNeverTakesWeightsOrCountsFromAnotherExerciseType() throws {
        var lift = Exercise(name: "Pull-up", mode: .strength)
        let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 100)
        var (data, day) = oneDayLibrary([lift], [plan])
        try data.start(routineID: day.id)
        let first = data.activeSession!.exercises[0]
        try data.setLoggedReps(8, exerciseID: first.id, setID: first.sets[0].id)
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id)
        try data.finish()
        lift.mode = .bodyweight
        data.updateExercise(lift)
        try data.start(routineID: day.id)
        let assisted = data.activeSession!.exercises[0]
        let previous = PreviousSets(sessions: data.sessions)
        XCTAssertNil(previous.set(matching: assisted.sets[0], in: assisted))
        try data.setLoggedWeight(-15, exerciseID: assisted.id, setID: assisted.sets[0].id)
        try data.setLoggedReps(12, exerciseID: assisted.id, setID: assisted.sets[0].id)
        try data.toggleSet(exerciseID: assisted.id, setID: assisted.sets[0].id)
        try data.finish()
        let lookup = PreviousSets(sessions: data.sessions)
        let strength = try XCTUnwrap(lookup.set(matching: first.sets[0], in: first))
        XCTAssertEqual(strength.weight, 100)
        XCTAssertEqual(strength.reps, 8)
        let added = try XCTUnwrap(lookup.set(matching: assisted.sets[0], in: assisted))
        XCTAssertEqual(added.weight, -15)
        XCTAssertEqual(added.reps, 12)
        lift.mode = .cardio
        let run = SessionExercise(variant: plan, exercise: lift)
        XCTAssertNil(lookup.set(matching: run.sets[0], in: run))
    }

    func testStartingAnOlderStrengthPlanDropsOnlyNegativeAssistance() {
        let lift = Exercise(name: "Pull-up", mode: .strength)
        var plan = Variant(exerciseID: lift.id, label: "Day", sets: [
            SetPlan(load: .fixed, fixedWeight: -10), SetPlan(), SetPlan(load: .fixed, fixedWeight: 25)
        ])
        plan.sets[1].weightOverride = -5
        let item = SessionExercise(variant: plan, exercise: lift)
        XCTAssertEqual(item.sets.map(\.weight), [nil, nil, 25])
        XCTAssertEqual(item.sets.filter(item.needsWeight).count, 2)
    }

    func testChangingAnExercisesTypeGivesItsPlansThatTypesLoads() throws {
        let lb = WeightUnit.lb
        for toBodyweight in [true, false] {
            let pullUp = Exercise(name: "Pull-up", muscle: "Back", equipment: "Bodyweight", mode: toBodyweight ? .strength : .bodyweight)
            let sets = [SetPlan(kind: .warmup, load: toBodyweight ? .percent : .none, reps: 5, repCeiling: nil)] + (0..<3).map { _ in SetPlan(load: toBodyweight ? .working : .none, reps: 8, repCeiling: nil) }
            var (data, day) = oneDayLibrary([pullUp], [Variant(exerciseID: pullUp.id, label: "Day", sets: sets)])
            var changed = pullUp; changed.mode = toBodyweight ? .bodyweight : .strength
            data.updateExercise(changed)
            XCTAssertEqual(data.exercises[0].mode, changed.mode)
            XCTAssertEqual(data.variants[0].sets.map(\.load), toBodyweight ? [.none, .none, .none, .none] : [.percent, .working, .working, .working])
            // +25 as a bodyweight lift, or 100 as a strength lift: the next workout starts there.
            let entered = lb.kilograms(toBodyweight ? 25 : 100)
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            if !toBodyweight { XCTAssertTrue(item.needsWeight(item.sets[1])) }
            for set in item.sets.dropFirst() {
                try data.setLoggedWeight(entered, exerciseID: item.id, setID: set.id)
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            try data.finish()
            try data.start(routineID: day.id)
            XCTAssertTrue(data.activeSession!.exercises[0].sets.dropFirst().allSatisfy { $0.weight.map { sameWeight($0, entered) } ?? false })
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testPlatesSmallerThanAHundredthOfTheUnitAddUpExactly() {
        let lb = WeightUnit.lb
        let fractional = PlateSet(bar: lb.kilograms(45), plates: [45, 2.5, 0.625], unit: .lb).loading(lb.kilograms(136.25))
        XCTAssertEqual(fractional?.plates, [45, 0.625]); XCTAssertEqual(fractional?.exact, true)
        let kilo = PlateSet(bar: 20, plates: [20, 0.125], unit: .kg)
        XCTAssertEqual(kilo.loading(20.5)?.plates, [0.125, 0.125]); XCTAssertEqual(kilo.loadable(atMost: 20.5), 20.5, accuracy: 0.0001)
    }

    func testSaveToPlanAfterAMissedMiniSetKeepsThePlannedCluster() throws {
        let raise = Exercise(name: "Lateral raise", muscle: "Shoulders", equipment: "Dumbbell")
        let plan = Variant(exerciseID: raise.id, label: "Day", workingWeight: 8, sets: SetTechniques.myo(activationReps: 15, miniReps: 5, miniSets: 4, rest: 20))
        var (data, day) = oneDayLibrary([raise], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        // The first mini-set misses, which ends today's cluster.
        data.activeSession!.exercises[0].sets[1].reps = 3
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 2)
        try data.saveSessionPlans()
        let saved = data.variants[0].sets
        XCTAssertEqual(saved.map(\.kind), [.myoActivation, .myoMini, .myoMini, .myoMini, .myoMini])
        XCTAssertEqual(saved.map(\.restSeconds), plan.sets.map(\.restSeconds))
        XCTAssertEqual(Set(saved.map(\.id)).count, 5)
        // Today's workout still reads as the miss left it.
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, 2)
        XCTAssertNoThrow(try data.validated())
    }

    func testFinishingLogsTheTimeAnExerciseTimerHolds() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for paused in [false, true] {
            let run = Exercise(name: "Run", mode: .cardio), bench = Exercise(name: "Bench press", muscle: "Chest", equipment: "Barbell")
            var (data, day) = oneDayLibrary([bench, run], [Variant(exerciseID: bench.id, label: "Day", workingWeight: 60), Variant.standard(for: run, label: "Day")])
            try data.start(routineID: day.id, now: start)
            let lift = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: lift.id, setID: lift.sets[0].id, now: start.addingTimeInterval(60))
            // The run is timed from 100 s in and the workout finished at 2000 s without Log time.
            data.activeSession!.exercises[1].timerStartedAt = start.addingTimeInterval(100)
            if paused { data.setWorkoutPaused(true, now: start.addingTimeInterval(1000)) }
            try data.finish(now: start.addingTimeInterval(2000))
            let saved = data.sessions[0].exercises[1]
            XCTAssertEqual(saved.sets[0].seconds ?? 0, paused ? 900 : 1900, accuracy: 0.001)
            XCTAssertNotNil(saved.sets[0].completedAt); XCTAssertNil(saved.sets[0].skipped)
            XCTAssertNil(saved.timerStartedAt); XCTAssertEqual(saved.timerElapsed, 0)
            XCTAssertNoThrow(try LocalRepository.decode(LocalRepository.encode(data)))
        }
        // A run of two: the timer starts with the run, the first is checked by hand at 20:00 with the timer still
        // running, and Finish comes four hours later. The timer timed the logged run, so the second stays skipped.
        let run = Exercise(name: "Run", mode: .cardio)
        var plan = Variant.standard(for: run, label: "Day")
        var second = plan.sets[0]; second.id = UUID(); plan.sets.append(second)
        var (data, day) = oneDayLibrary([run], [plan])
        try data.start(routineID: day.id, now: start)
        data.activeSession!.exercises[0].timerStartedAt = start
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(1200))
        try data.finish(now: start.addingTimeInterval(1200 + 4 * 3600))
        let saved = data.sessions[0].exercises[0]
        XCTAssertNotNil(saved.sets[0].completedAt)
        XCTAssertNil(saved.sets[1].completedAt); XCTAssertEqual(saved.sets[1].skipped, true)
        XCTAssertEqual(saved.sets[1].seconds ?? 0, 1200, accuracy: 0.001)
        XCTAssertNil(saved.timerStartedAt); XCTAssertEqual(saved.timerElapsed, 0)
    }

    func testPausingATimerDoesNotCountAManuallyCheckedIntervalTwice() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Exercise(name: "Run", mode: .cardio)
        let plan = Variant(exerciseID: run.id, label: "Intervals", sets: [.standard(for: .cardio), .standard(for: .cardio)])
        for checkWhilePaused in [false, true] {
            var (data, day) = oneDayLibrary([run], [plan])
            try data.start(routineID: day.id, now: start)
            data.activeSession!.exercises[0].timerStartedAt = start
            let item = data.activeSession!.exercises[0]
            if checkWhilePaused { data.setWorkoutPaused(true, now: start.addingTimeInterval(59)) }
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60))
            if !checkWhilePaused { data.setWorkoutPaused(true, now: start.addingTimeInterval(61)) }
            data = try LocalRepository.decode(LocalRepository.encode(data))
            // Both a held time and the same timer started again belong to the first interval.
            if checkWhilePaused { data.activeSession!.exercises[0].timerStartedAt = start.addingTimeInterval(70) }
            try data.finish(now: start.addingTimeInterval(100))
            XCTAssertEqual(data.sessions[0].completedSets, 1)
            XCTAssertEqual(data.sessions[0].exercises[0].sets[1].skipped, true)
        }
    }

    func testFinishingCanSaveTheOnlyTimedIntervalWithoutAnExtraCheck() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Exercise(name: "Run", mode: .cardio)
        var (data, day) = oneDayLibrary([run], [Variant.standard(for: run, label: "Run")])
        try data.start(routineID: day.id, now: start)
        XCTAssertThrowsError(try data.finish(now: start.addingTimeInterval(1)))
        data.activeSession!.exercises[0].timerStartedAt = start.addingTimeInterval(10)
        let end = start.addingTimeInterval(130)
        let preview = data.activeSession!.includingTimedSets(at: end)
        XCTAssertEqual(preview.completedSets, 1)
        XCTAssertEqual(data.activeSession!.completedSets, 0)
        XCTAssertTrue(data.activeSession!.exercises[0].hasTimer)
        try data.finish(now: end)
        XCTAssertEqual(data.sessions[0].completedSets, 1)
        XCTAssertEqual(data.sessions[0].exercises[0].sets[0].seconds, 120)
    }

    func testLogTimeConsumesTheTimerOnceAndANewTimerCanLogTheNextInterval() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Exercise(name: "Run", mode: .cardio)
        let plan = Variant(exerciseID: run.id, label: "Intervals", sets: [.standard(for: .cardio), .standard(for: .cardio)])
        var item = SessionExercise(variant: plan, exercise: run)
        item.timerStartedAt = start
        item.pauseTimer(at: start.addingTimeInterval(20))
        item.timerStartedAt = start.addingTimeInterval(40)
        let first = item.takeTimer(at: start.addingTimeInterval(60))
        XCTAssertEqual(first, item.sets[0].id)
        XCTAssertEqual(item.sets[0].seconds, 40)
        item.sets[0].completedAt = start.addingTimeInterval(60)
        XCTAssertNil(item.takeTimer(at: start.addingTimeInterval(61)))
        XCTAssertFalse(item.hasTimer)
        item.timerStartedAt = start.addingTimeInterval(90)
        item.pauseTimer(at: start.addingTimeInterval(120))
        XCTAssertEqual(item.timedSet(at: start.addingTimeInterval(150))?.id, item.sets[1].id)
        XCTAssertEqual(item.timedSet(at: start.addingTimeInterval(150))?.seconds, 30)
    }

    func testFinishKeepsTheTimeButDoesNotCompleteAWeightedHoldWithoutItsLoad() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let hold = Exercise(name: "Farmer hold")
        var (data, day) = oneDayLibrary([hold], [Variant(exerciseID: hold.id, label: "Holds", workingWeight: 50)])
        try data.start(routineID: day.id, now: start)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(30))
        try data.setLoggedWeight(nil, exerciseID: item.id, setID: item.sets[1].id)
        data.activeSession!.exercises[0].timerStartedAt = start.addingTimeInterval(60)
        let missing = try XCTUnwrap(data.activeSession!.exercises[0].timedSet(at: start.addingTimeInterval(110)))
        XCTAssertTrue(item.needsWeight(missing))
        var supplied = data
        try supplied.setLoggedWeight(55, exerciseID: item.id, setID: missing.id)
        try supplied.finish(now: start.addingTimeInterval(110))
        XCTAssertEqual(supplied.sessions[0].completedSets, 2)
        XCTAssertEqual(supplied.sessions[0].exercises[0].sets[1].seconds, 50)
        try data.finish(now: start.addingTimeInterval(110))
        XCTAssertEqual(data.sessions[0].completedSets, 1)
        let held = data.sessions[0].exercises[0].sets[1]
        XCTAssertEqual(held.seconds, 50)
        XCTAssertTrue(held.isSkipped)
        XCTAssertNil(held.weight)
    }

    func testTopWeightLeavesOutMissesAndSetsWithoutACount() throws {
        var data = TrainingData.starter()
        let bench = data.exercises.first { $0.name == "Bench press" }!
        let variant = Variant(exerciseID: bench.id, label: "Test")
        data.variants.append(variant)
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        var item = SessionExercise(variant: variant, exercise: bench)
        // 102.5 × 5, a missed 120 logged at 0 reps, and a 110 checked without a count.
        item.sets = [(102.5, 5), (120, 0), (110, nil)].map { weight, reps in
            var set = LoggedSet(plan: SetPlan(reps: 5, repCeiling: nil), variant: variant)
            set.weight = weight; set.reps = reps; set.completedAt = at
            return set
        }
        data.sessions = [Session(name: "Push", startedAt: at, endedAt: at.addingTimeInterval(3600), exercises: [item])]
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(data.points(exerciseID: bench.id, metric: .weight).map(\.value), [102.5])
        XCTAssertEqual(TrainingData.liftBests(data.liftSessions(exerciseID: bench.id), mode: .strength).weight?.value, 102.5)
        // A workout whose only sets have no count has no top weight.
        data.sessions[0].exercises[0].sets.removeFirst()
        XCTAssertTrue(data.points(exerciseID: bench.id, metric: .weight).isEmpty)
        // A carry logged by time has no count either, and charts its load: two farmer's walks at 70 lb × 40 s.
        let walk = Exercise(name: "Farmer's walk", muscle: "Forearms", equipment: "Dumbbell")
        data.exercises.append(walk)
        let carry = Variant(exerciseID: walk.id, label: "Test", sets: (0..<2).map { _ in SetPlan(reps: nil, repCeiling: nil, seconds: 40) })
        data.variants.append(carry)
        var walked = SessionExercise(variant: carry, exercise: walk)
        for s in walked.sets.indices { walked.sets[s].weight = WeightUnit.lb.kilograms(70); walked.sets[s].seconds = 40; walked.sets[s].reps = nil; walked.sets[s].completedAt = at }
        data.sessions.append(Session(name: "Carry", startedAt: at.addingTimeInterval(86_400), endedAt: at.addingTimeInterval(90_000), exercises: [walked]))
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(data.points(exerciseID: walk.id, metric: .weight).map { WeightUnit.lb.display($0.value) }.map { ($0 * 100).rounded() / 100 }, [70])
    }

    func testANewDaysPlanStartsWithoutAnotherDaysPinnedNote() throws {
        var data = TrainingData.starter()
        let bench = data.exercises.first { $0.name == "Bench press" }!
        let source = data.variants.lastIndex { $0.exerciseID == bench.id }!
        data.variants[source].notes = "Pause at the bottom"
        let other = data.routines.first { day in !day.slots.contains { data.variant($0.variantID)?.exerciseID == bench.id } }!
        try data.addExercises([bench.id], to: other.id)
        let added = data.variant(data.routine(other.id)!.slots.last!.variantID)!
        XCTAssertEqual(added.exerciseID, bench.id)
        XCTAssertEqual(added.notes, "")
        XCTAssertEqual(data.variants[source].notes, "Pause at the bottom")
    }

    func testCardioTimeAndDistanceOfZeroAreNoPoint() throws {
        var data = TrainingData()
        let run = Exercise(name: "Run", mode: .cardio)
        data.exercises = [run]; data.variants = [Variant.standard(for: run, label: "Cardio")]
        let at = Date(timeIntervalSince1970: 1_800_000_000)
        data.sessions = [(1500.0, 5000.0), (0, 0), (nil, nil), (1200, 0)].enumerated().map { index, values in
            var item = SessionExercise(variant: data.variants[0], exercise: run)
            item.sets[0].seconds = values.0; item.sets[0].meters = values.1; item.sets[0].rpe = 6
            let date = at.addingTimeInterval(Double(index) * 86_400)
            item.sets[0].completedAt = date
            return Session(name: "Run", startedAt: date, endedAt: date.addingTimeInterval(1800), exercises: [item])
        }
        XCTAssertNoThrow(try data.validated())
        XCTAssertEqual(data.points(exerciseID: run.id, metric: .duration).map(\.value), [25, 20])
        XCTAssertEqual(data.points(exerciseID: run.id, metric: .distance).map(\.value), [5])
        XCTAssertEqual(data.cardioEfforts(exerciseID: run.id).count, 2)
    }

    func testAFixedBackOffKeepsTheWeightItWasDoneAtWhenThePlanProgressesOrDeloads() throws {
        let lb = WeightUnit.lb
        let squat = Exercise(name: "Squat", muscle: "Legs", equipment: "Barbell")
        // 3 × 5 at 225 lb and a back-off fixed at 185, on Linear +5 with a deload after one miss.
        var plan = Variant(exerciseID: squat.id, label: "Day", workingWeight: lb.kilograms(225), sets: (0..<4).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.sets[3].load = .fixed; plan.sets[3].fixedWeight = lb.kilograms(185)
        plan.progression.mode = .linear; plan.progression.deloadAfter = 1
        var (data, day) = oneDayLibrary([squat], [plan])
        func workout(work: Int, backOff: Double) throws {
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            try data.setLoggedWeight(lb.kilograms(backOff), exerciseID: item.id, setID: item.sets[3].id)
            for (s, set) in item.sets.enumerated() {
                data.activeSession!.exercises[0].sets[s].reps = s < 3 ? work : 5
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            try data.finish()
        }
        func weights() -> [Double] { data.variants[0].resolvedWeights.map { (lb.display($0 ?? 0) * 100).rounded() / 100 } }
        // Every rep, with the back-off done at 195: the plan adds 5 and the back-off stays at 195.
        try workout(work: 5, backOff: 195)
        XCTAssertEqual(weights(), [230, 230, 230, 195])
        // A miss deloads to 205 on the plates, with the back-off done at 175.
        try workout(work: 2, backOff: 175)
        XCTAssertEqual(weights(), [205, 205, 205, 175])
        try data.start(routineID: day.id)
        XCTAssertEqual(lb.display(data.activeSession!.exercises[0].sets[3].weight ?? 0), 175, accuracy: 0.001)
    }

    func testProgressionAndDeloadMoveARampWithoutFlatteningIt() throws {
        let press = Exercise(name: "Leg press", muscle: "Legs", equipment: "Machine")
        // A ramp of 100, 105 and 110 on Linear +2.5, with a deload of 10% after one miss.
        var sets = (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) }
        sets[1].weightOverride = 105; sets[2].weightOverride = 110
        var plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 100, rounding: 2.5, sets: sets)
        plan.progression.mode = .linear; plan.progression.increment = 2.5; plan.progression.deloadAfter = 1; plan.progression.deloadPercent = 10
        var (data, day) = oneDayLibrary([press], [plan])
        func workout(reps: Int) throws {
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            for (s, set) in item.sets.enumerated() {
                data.activeSession!.exercises[0].sets[s].reps = reps
                try data.toggleSet(exerciseID: item.id, setID: set.id)
            }
            try data.finish()
        }
        func weights() -> [Double] { data.variants[0].resolvedWeights.map { $0 ?? 0 } }
        // Each clean day moves every set up by the increment.
        try workout(reps: 5)
        XCTAssertEqual(weights(), [102.5, 107.5, 112.5])
        try workout(reps: 5)
        XCTAssertEqual(weights(), [105, 110, 115])
        // A miss deloads 105 to 92.5, 10% off rounded down, and every set comes down as far.
        try workout(reps: 2)
        XCTAssertEqual(weights(), [92.5, 97.5, 102.5])
        XCTAssertNoThrow(try data.validated())
    }

    func testAKilogramStarterHasWeightsAKilogramGymLoads() throws {
        let data = TrainingData.starter(unit: .kg)
        XCTAssertEqual(data.settings.unit, .kg); XCTAssertEqual(data.settings.barWeight, 20)
        let lifts = data.variants.filter { data.exercise($0.exerciseID)?.mode == .strength }
        XCTAssertFalse(lifts.isEmpty)
        for plan in lifts {
            XCTAssertEqual(plan.workingWeight.truncatingRemainder(dividingBy: 2.5), 0)
            XCTAssertEqual(plan.rounding, 2.5); XCTAssertEqual(plan.progression.increment, 2.5)
        }
        XCTAssertEqual(data.variants.first { data.exercise($0.exerciseID)?.name == "Bench press" }?.workingWeight, 40)
        XCTAssertNoThrow(try data.validated())
        // Pounds stay the default, and both share the starter's ids, so two new devices still sync onto one library.
        let pounds = TrainingData.starter()
        XCTAssertEqual(pounds.settings.unit, .lb)
        XCTAssertEqual(WeightUnit.lb.display(pounds.variants.first { pounds.exercise($0.exerciseID)?.name == "Bench press" }?.workingWeight ?? 0), 95, accuracy: 0.000001)
        XCTAssertEqual(data.variants.map(\.id), pounds.variants.map(\.id)); XCTAssertEqual(data.routines.map(\.id), pounds.routines.map(\.id))
    }

    func testStartFromDropKeepsASteepDropSetupSaveable() {
        var steep = TechniqueDefaults(); steep.dropPercent = 97
        XCTAssertTrue(steep.isValid)
        let type = CustomSetType(name: "Strip", badge: "S").starting(from: .drop, setup: steep)
        XCTAssertTrue(type.isValid); XCTAssertEqual(type.percent, 95)
    }

    func testCSVSetTypesGetABadgeAndNeverTakeABuiltInName() throws {
        var data = TrainingData.starter()
        let paused = try XCTUnwrap(data.csvSetType(name: "Paused", badge: "   ", color: "", countsAs: .working))
        XCTAssertEqual(data.setType(paused)?.badge, "P")
        let tempo = try XCTUnwrap(data.csvSetType(name: "Tempo", badge: " ab", color: "", countsAs: .working))
        XCTAssertEqual(data.setType(tempo)?.badge, "AB")
        XCTAssertNoThrow(try data.validated())
        // A built-in name is that built-in kind, whatever kind the row gives.
        for name in ["Failure", "drop set", " Warm-up ", "MYO mini-set"] { XCTAssertNil(data.csvSetType(name: name, badge: "", color: "", countsAs: .working)) }
        XCTAssertEqual(data.customSetTypes.map(\.name), ["Paused", "Tempo"])
    }

    func testKeypadSignAndDeleteLeaveNoFalseEdits() {
        // Deleting the digits of a negative value leaves the field empty, not a lone sign.
        var assisted = NumericEntry(value: -5, maximum: 100, integer: false, signed: true)
        assisted.backspace(); XCTAssertEqual(assisted.text, ""); XCTAssertTrue(assisted.isValid); XCTAssertNil(assisted.value)
        var signOnly = NumericEntry(value: nil, maximum: 100, integer: false, signed: true)
        signOnly.toggleSign(); signOnly.backspace(); XCTAssertEqual(signOnly.text, ""); XCTAssertTrue(signOnly.isValid)
        // The sign key twice gives back what was there: an empty field stays empty, and a 0 stays 0.
        var empty = NumericEntry(value: nil, maximum: 100, integer: false, signed: true)
        empty.toggleSign(); XCTAssertEqual(empty.text, "-0"); empty.toggleSign(); XCTAssertEqual(empty.text, "")
        XCTAssertFalse(empty.changed)
        var inherited = NumericEntry(value: -12.5, maximum: 100, integer: false, signed: true)
        inherited.toggleSign()
        XCTAssertTrue(inherited.changed)
        inherited.toggleSign()
        XCTAssertEqual(inherited.value, -12.5)
        XCTAssertFalse(inherited.changed)
        var zero = NumericEntry(value: 0, maximum: 100, integer: false, signed: true)
        zero.toggleSign(); zero.toggleSign(); XCTAssertEqual(zero.text, "0"); XCTAssertEqual(zero.value, 0)
        var typed = NumericEntry(value: nil, maximum: 100, integer: false, signed: true)
        typed.insert("0"); typed.toggleSign(); typed.toggleSign(); XCTAssertEqual(typed.value, 0)
        XCTAssertTrue(typed.changed)
        // Deleting or clearing in an empty field is no edit, so closing the keypad saves and confirms nothing.
        var reps = NumericEntry(value: nil, maximum: 10000, integer: true)
        reps.backspace(); XCTAssertFalse(reps.changed)
        reps.clear(); XCTAssertFalse(reps.changed)
        reps.insert("8"); reps.backspace(); XCTAssertTrue(reps.changed); XCTAssertEqual(reps.text, "")
    }

    func testAShowcaseMadeBeforeSevenHasTodaysWeighInAndNoneAfterNow() {
        let now = Calendar(identifier: .gregorian).startOfDay(for: Date(timeIntervalSince1970: 1_792_300_000)).addingTimeInterval(3 * 3600)
        let data = TrainingData.showcase(now: now)
        XCTAssertTrue(data.bodyWeights.allSatisfy { $0.date <= now })
        // Progress > Body opens today's weigh-in from the weight, at any hour.
        XCTAssertTrue(data.bodyWeights.contains { Calendar(identifier: .gregorian).isDate($0.date, inSameDayAs: now) })
    }

    func testASupersetSetWhoseRestGaveWayToASkippedDropTakesTheLongerRestAfterAMiss() throws {
        let curl = Exercise(name: "Curl", muscle: "Biceps", equipment: "Dumbbell")
        let pushdown = Exercise(name: "Pushdown", muscle: "Triceps", equipment: "Cable")
        // The set a Drop quick-add comes off has no rest of its own; with its drop skipped, a miss rests as any other.
        let curlPlan = Variant(exerciseID: curl.id, label: "Day", workingWeight: 15,
                               sets: [SetPlan(reps: 10, repCeiling: nil, restSeconds: 0)] + SetTechniques.drops(workingWeight: 15, rounding: 1) + [SetPlan(reps: 10, repCeiling: nil)])
        let pushPlan = Variant(exerciseID: pushdown.id, label: "Day", workingWeight: 20, sets: [SetPlan(reps: 10, repCeiling: nil)])
        let now = Date(timeIntervalSince1970: 1_000_000)
        for group in ["", "g"] {
            var (data, day) = oneDayLibrary([curl, pushdown], [curlPlan, pushPlan], group: group)
            data.settings.failRest = 180
            try data.start(routineID: day.id)
            let item = data.activeSession!.exercises[0]
            data.skipSessionSet(exerciseID: item.id, setID: item.sets[1].id)
            data.activeSession!.exercises[0].sets[0].reps = 7
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: now)
            XCTAssertEqual(data.restDeadline, now.addingTimeInterval(180))
        }
    }

    func testImportSendsDatedLogsToTheColumnMapperAndKeepsOwnFiles() throws {
        func reader(_ bytes: Data) throws -> String {
            switch try CSVImport.read(bytes) { case .routines: return "routines"; case .history: return "history"; case .external: return "external" }
        }
        // A spreadsheet log with a Day column is history, not a saved day.
        XCTAssertEqual(try reader(CSVCodec.render([["Date", "Day", "Exercise", "Weight", "Reps"], ["2026-10-01", "Push", "Bench press", "80", "5"]])), "external")
        XCTAssertEqual(try reader(CSVCodec.render([["When", "Day", "Move", "Load", "Count"], ["2026-10-01", "Push", "Bench press", "80", "5"]])), "external")
        // Date columns with other common names.
        for date in ["Start", "Workout Date", "Date (UTC)", "Datetime"] {
            XCTAssertEqual(try reader(CSVCodec.render([[date, "Day", "Exercise", "Weight", "Reps"], ["2026-10-01", "Push", "Bench press", "80", "5"]])), "external")
        }
        // Logged-set columns with dates the logged-set reader cannot read go to the mapper, which imports them.
        let generic = CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps"], ["2026-10-01", "Push", "Bench press", "80", "5"], ["2026-10-01", "Push", "Bench press", "80", "4"]])
        XCTAssertEqual(try reader(generic), "external")
        var fresh = TrainingData()
        XCTAssertEqual(try fresh.importHistory(ExternalHistoryCSV.decode(generic, options: ExternalHistoryCSV.detect(CSVCodec.header(generic)))), 1)
        // Another app's own workout ids are the mapper's Workout ID column.
        XCTAssertEqual(try reader(CSVCodec.render([["date", "workout", "exercise", "weight_kg", "reps", "session_id"], ["2026-10-01", "Push", "Bench press", "80", "5", "17"]])), "external")
        // Strong's Set Order column does not make a day file.
        XCTAssertEqual(try reader(CSVCodec.render([["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"], ["2026-10-18 09:30:00", "Upper", "Bench press", "1", "135", "5"]])), "external")
        // This app's own files and a hand-made day read as before.
        let (data, _, _) = try healthLibrary()
        XCTAssertEqual(try reader(RoutineCSV.export(data, dayID: data.dayTemplates[0].id)), "routines")
        XCTAssertEqual(try reader(Data("day,exercise,reps_min\nUpper,Press,5".utf8)), "routines")
        let own = HistoryCSV.export(data)
        XCTAssertEqual(try reader(own), "history")
        // A logged-set CSV from this app with a broken date says so, rather than reaching the mapper as new workouts.
        var table = try CSVCodec.parse(own)
        table[1][try XCTUnwrap(table[0].firstIndex(of: "date"))] = "2026-10-01"
        XCTAssertThrowsError(try CSVImport.read(CSVCodec.render(table)))
    }

    func testCSVReadsLongHistoriesAndExcelLatinText() throws {
        // A long Strong export, past the 50,000 rows an earlier limit allowed.
        let rows = (0..<60_000).map { n in ["2026-10-\(n % 28 + 10) 09:30:00", "Upper", "Bench press", String(n % 5 + 1), "135", "5"] }
        let long = CSVCodec.render([["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]] + rows)
        XCTAssertEqual(try CSVCodec.parse(long).count, 60_001)
        // Past the limit, the message gives it.
        let tooLong = Data(("Exercise\n" + String(repeating: "Squat\n", count: CSVCodec.rowLimit + 1)).utf8)
        XCTAssertThrowsError(try CSVCodec.parse(Data(tooLong.dropLast())))
        let widest = Array(repeating: "set", count: 128).joined(separator: ",")
        XCTAssertEqual(try CSVCodec.header(Data(widest.utf8)).count, 128)
        for ending in ["", "\n"] {
            XCTAssertThrowsError(try CSVCodec.header(Data((widest + "," + ending).utf8)))
        }
        do { _ = try CSVCodec.parse(tooLong); XCTAssertTrue(false) }
        catch { XCTAssertTrue(error.localizedDescription.contains(CSVCodec.rowLimit.formatted())) }
        // Excel's plain CSV save is Windows Latin 1: a smart apostrophe is byte 0x92.
        var latin = try XCTUnwrap("day,exercise,exercise_notes\r\nUpper,D\u{E9}velopp\u{E9},didn".data(using: .windowsCP1252))
        latin.append(0x92); latin.append(contentsOf: "t lock out".utf8)
        let day = try RoutineCSV.decode(latin).content
        XCTAssertEqual(day.exercises[0].name, "D\u{E9}velopp\u{E9}")
        XCTAssertEqual(day.variants[0].notes, "didn\u{2019}t lock out")
        // UTF-16 with a byte order mark.
        let wide = try XCTUnwrap("day,exercise\nUpper,D\u{E9}velopp\u{E9} couch\u{E9}".data(using: .utf16))
        XCTAssertEqual(try RoutineCSV.decode(wide).content.exercises[0].name, "D\u{E9}velopp\u{E9} couch\u{E9}")
        XCTAssertEqual(try CSVCodec.header(wide), ["day", "exercise"])
    }

    func testCSVReadsExcelForMacTextAndExportsWithAByteOrderMark() throws {
        // Excel for Mac's plain CSV save is Mac Roman, where é is byte 0x8E and a smart apostrophe 0xD5.
        let mac = try XCTUnwrap("day,exercise,exercise_notes\rUpper,D\u{E9}velopp\u{E9} couch\u{E9},didn\u{2019}t lock out".data(using: .macOSRoman))
        let day = try RoutineCSV.decode(mac).content
        XCTAssertEqual(day.exercises[0].name, "D\u{E9}velopp\u{E9} couch\u{E9}")
        XCTAssertEqual(day.variants[0].notes, "didn\u{2019}t lock out")
        // Exports start with the UTF-8 byte order mark, so Excel opens them as UTF-8, and still read back.
        var (data, id, _) = try healthLibrary()
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].name = "D\u{E9}velopp\u{E9} day"
        let history = HistoryCSV.export(data), routine = try RoutineCSV.export(data, dayID: data.dayTemplates[0].id)
        XCTAssertEqual(Array(history.prefix(3)), [0xEF, 0xBB, 0xBF]); XCTAssertEqual(Array(routine.prefix(3)), [0xEF, 0xBB, 0xBF])
        XCTAssertEqual(try CSVCodec.header(history), HistoryCSV.headers); XCTAssertEqual(try CSVCodec.header(routine), RoutineCSV.headers)
        XCTAssertEqual(try HistoryCSV.decode(history).content.sessions.first { $0.id == id }?.name, "D\u{E9}velopp\u{E9} day")
        XCTAssertEqual(try RoutineCSV.decode(routine).content.routines.map(\.id), [data.dayTemplates[0].id])
    }

    func testTheLongestImportStillFitsInTheSyncCopy() throws {
        // A Hevy export with every row as long as the 25 MB file limit allows at the row limit, in workouts of 20
        // sets. Each set keeps its row, and the sync copy holds records as base64 inside JSON.
        let header = ["title", "start_time", "end_time", "description", "exercise_title", "superset_id", "exercise_notes", "set_index", "set_type", "weight_kg", "reps", "distance_km", "duration_seconds", "rpe"]
        let exercises = ["Bench Press (Barbell)", "Squat (Barbell)", "Deadlift (Barbell)", "Overhead Press (Barbell)"]
        let format = ISO8601DateFormatter()
        func row(_ n: Int, padding: Int) -> [String] {
            let start = Date(timeIntervalSince1970: 1_600_000_000 + Double(n / 20) * 86_400)
            let note = String(repeating: "x", count: padding / 2)
            return ["Upper body", format.string(from: start), format.string(from: start.addingTimeInterval(3_600)), note, exercises[n / 5 % 4], "", String(repeating: "y", count: padding - padding / 2), String(n % 5), "normal", "100", "5", "", "", "8"]
        }
        let base = CSVCodec.render([row(0, padding: 0)]).count + 2, target = 25_000_000 / CSVCodec.rowLimit
        func replica(rows: Int) throws -> Int {
            let bytes = CSVCodec.render([header] + (0..<rows).map { row($0, padding: target - base) })
            var data = TrainingData.starter()
            try data.importHistory(ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(CSVCodec.header(bytes))))
            var sync = DeviceSyncState(); try sync.capture(data)
            return try sync.encoded(limit: .max).count
        }
        let small = try replica(rows: 500), large = try replica(rows: 1_000)
        let full = Double(large) + Double(large - small) / 500 * Double(CSVCodec.rowLimit - 1_000)
        XCTAssertLessThan(full, Double(LocalRepository.sizeLimit))
    }

    func testCSVLeavesNegativeLoadsAsNumbersAndStillDefusesFormulas() throws {
        let parsed = try CSVCodec.parse(CSVCodec.render([["weight_kg", "sum", "formula", "spaced"], ["-20.0", "-2+3", "=1", " -5"]]))
        XCTAssertEqual(parsed[1], ["-20.0", "'-2+3", "'=1", "' -5"])
        // Files exported before still read their loads.
        XCTAssertEqual(CSVCodec.unprotect("'-20.0"), "-20.0")
        var (data, id, _) = try healthLibrary()
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        data.sessions[index].exercises[0].sets[0].weight = -20
        let csv = String(decoding: HistoryCSV.export(data), as: UTF8.self)
        XCTAssertTrue(csv.contains("\"-20.0\""))
        XCTAssertEqual(try HistoryCSV.decode(Data(csv.utf8)).content.sessions.first { $0.id == id }?.exercises[0].sets[0].weight, -20)
    }

    func testImportCountsOnlyTheWorkoutsItWillAdd() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"]
        let first = ["2026-10-18 09:30:00", "Upper", "Bench press", "1", "135", "5"], second = ["2026-10-20 09:30:00", "Upper", "Bench press", "1", "140", "5"]
        let earlier = CSVCodec.render([header, first]), later = CSVCodec.render([header, first, second])
        let options = ExternalHistoryCSV.detect(try CSVCodec.header(earlier))
        // An earlier build imported the first workout under the id it gave.
        var data = TrainingData()
        let old = try ExternalHistoryCSV.decode(earlier, options: options)
        XCTAssertEqual(try data.importHistory(old), 1)
        data.sessions[0].id = try XCTUnwrap(old.previousSessionIDs[data.sessions[0].id]?.first)
        let bundle = try ExternalHistoryCSV.decode(later, options: options)
        let new = data.historyAdditions(in: bundle).workouts
        XCTAssertEqual(new.map(\.startedAt), [bundle.content.sessions.map(\.startedAt).max()!])
        XCTAssertEqual(try data.importHistory(bundle), new.count)
        XCTAssertEqual(data.historyAdditions(in: bundle).workouts.count, 0)
    }

    func testALaterExportOfADayAddsTheSetsLoggedLaterThatDay() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps"]
        let morning = [["2026-12-01", "Squat", "Legs", "100", "5"], ["2026-12-01", "Squat", "Legs", "100", "5"], ["2026-12-01", "Ring Muscle-Up Hold", "Back", "0", "6"]]
        // The evening adds a squat set, a weighted set that reads the uncatalogued lift as strength, and a new lift.
        let evening = [["2026-12-01", "Squat", "Legs", "100", "4"], ["2026-12-01", "Ring Muscle-Up Hold", "Back", "10", "5"], ["2026-12-01", "Landmine Twist", "Abs", "20", "10"]]
        var data = TrainingData()
        let first = try externalImport([header] + morning)
        XCTAssertEqual(try data.importHistory(first), 1)
        // A program built from it places the workout on a day, which the later sets still join.
        try data.createProgramFromHistory(first, name: "Imported")
        let imported = data, lifts = data.sessions[0].exercises.map(\.exerciseID), exercises = data.exercises.count
        let later = try externalImport([header] + morning + evening)
        let additions = data.historyAdditions(in: later)
        XCTAssertEqual([additions.workouts.count, additions.daySets, additions.daysLeftOut], [0, 3, 0])
        XCTAssertEqual(try data.importHistory(later), 0)
        XCTAssertEqual(data.sessions.count, 1)
        let day = data.sessions[0]
        XCTAssertEqual(day.exercises.map { $0.sets.compactMap(\.repCount) }, [[5, 5, 4], [6, 5], [10]])
        XCTAssertEqual(Array(day.exercises.map(\.exerciseID).prefix(2)), lifts)
        XCTAssertEqual(day.exercises[1].mode, .bodyweight)
        XCTAssertEqual(day.routineID, imported.sessions[0].routineID)
        // Only the lift new to the day reads as added to it.
        XCTAssertEqual(day.planChanges.added, [day.exercises[2].name])
        XCTAssertEqual(data.exercises.count, exercises + 1)
        // The same file again adds nothing.
        XCTAssertTrue(data.historyAdditions(in: later).isEmpty)
        XCTAssertEqual(try data.importHistory(later), 0)
        XCTAssertEqual(data.sessions, [day])
        // A workout edited since its import keeps its sets, and the preview says the later ones are left out.
        var edited = imported
        edited.sessions[0].exercises[0].sets[0].repCount = 6
        let leftOut = edited.historyAdditions(in: later)
        XCTAssertEqual([leftOut.workouts.count, leftOut.daySets, leftOut.daysLeftOut], [0, 0, 1])
        XCTAssertTrue(leftOut.isEmpty)
        XCTAssertEqual(try edited.importHistory(later), 0)
        XCTAssertEqual(edited.sessions[0].exercises.map { $0.sets.compactMap(\.repCount) }, [[6, 5], [6]])
    }

    func testADayMissingAnIdenticalSetDeletedSinceItsImportDiffersFromALaterExport() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps"]
        let morning = Array(repeating: ["2026-12-01", "Squat", "Legs", "100", "5"], count: 3)
        // The same day again, and a later export with a set logged that evening and a workout the next day.
        let exports = [morning, morning + [["2026-12-01", "Squat", "Legs", "100", "4"], ["2026-12-02", "Squat", "Legs", "105", "5"]]]
        for deleted in [0, 1] {
            var data = TrainingData()
            XCTAssertEqual(try data.importHistory(externalImport([header] + morning)), 1)
            let squat = data.sessions[0].exercises[0]
            data.sessions[0].removeSets([squat.sets[deleted].id], from: squat.id)
            let kept = data.sessions[0]
            for rows in exports {
                let later = try externalImport([header] + rows)
                let additions = data.historyAdditions(in: later)
                XCTAssertEqual([additions.daySets, additions.daysLeftOut], [0, 1])
                var imported = data
                XCTAssertEqual(try imported.importHistory(later), additions.workouts.count)
                XCTAssertEqual(imported.sessions.first { $0.id == kept.id }, kept)
                XCTAssertEqual(imported.sessions.count, 1 + additions.workouts.count)
            }
        }
    }

    func testAnExerciseTakenOutOfAnImportedDayBeforeAnotherIsNotBroughtBack() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps"]
        let day = [["2026-12-01", "Squat", "Legs", "100", "5"], ["2026-12-01", "Bench Press", "Chest", "80", "5"], ["2026-12-01", "Barbell Row", "Back", "60", "8"]]
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([header] + day)), 1)
        data.sessions[0].removeExercise(data.sessions[0].exercises[1].id)
        let kept = data.sessions[0]
        // The same file again, and a later export with a set logged that evening: the bench press was taken out.
        for rows in [day, day + [["2026-12-01", "Barbell Row", "Back", "60", "7"]]] {
            let later = try externalImport([header] + rows)
            let additions = data.historyAdditions(in: later)
            XCTAssertEqual([additions.daySets, additions.daysLeftOut], [0, 1])
            var imported = data
            XCTAssertEqual(try imported.importHistory(later), 0)
            XCTAssertEqual(imported.sessions, [kept])
        }
        // An exercise logged after the day's others is still added.
        var morning = TrainingData()
        XCTAssertEqual(try morning.importHistory(externalImport([header] + day.prefix(2))), 1)
        let later = try externalImport([header] + day)
        XCTAssertEqual([morning.historyAdditions(in: later).daySets, morning.historyAdditions(in: later).daysLeftOut], [1, 0])
        XCTAssertEqual(try morning.importHistory(later), 0)
        XCTAssertEqual(morning.sessions[0].exercises.map(\.name), ["Squat", "Bench Press", "Barbell Row"])
    }

    func testADayWhoseAdditionsWouldRepeatAnExerciseIDDiffers() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps"], row = ["2026-12-01", "Squat", "Legs", "100", "5"]
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([header, row])), 1)
        let day = data.sessions[0], squat = day.exercises[0]
        let bundle = try externalImport([header, row, row])
        var file = bundle.content.sessions[0]
        let fileTrack = file.exercises[0].variantID
        let track = { (id: UUID) in id == fileTrack ? squat.variantID : nil }
        func continues() -> Bool { if case .continues = day.continuation(in: file, track: track, notes: bundle.notes(of:afterSets:)) { return true } else { return false } }
        XCTAssertTrue(continues())
        // An exercise new to the day, under the id the day's squat has.
        var extra = file.exercises[0]; extra.variantID = UUID()
        file.exercises.append(extra)
        XCTAssertFalse(continues())
    }

    func testALaterCommentOnADayJoinsItsNotesButAnEditedNoteDiffers() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps", "Comment"]
        let morning = [["2026-12-01", "Bench Press", "Chest", "80", "5", "Paused"], ["2026-12-01", "Bench Press", "Chest", "80", "5", ""]]
        let later = try externalImport([header] + morning + [["2026-12-01", "Bench Press", "Chest", "80", "4", "Shoulder twinge"]])
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([header] + morning)), 1)
        XCTAssertEqual(data.sessions[0].exercises[0].notes, "Paused")
        let imported = data
        let additions = data.historyAdditions(in: later)
        XCTAssertEqual([additions.daySets, additions.daysLeftOut], [1, 0])
        XCTAssertEqual(try data.importHistory(later), 0)
        XCTAssertEqual(data.sessions[0].exercises[0].notes, "Paused\nShoulder twinge")
        XCTAssertEqual(data.sessions[0].exercises[0].sets.compactMap(\.repCount), [5, 5, 4])
        XCTAssertTrue(data.historyAdditions(in: later).isEmpty)
        // Notes the lifter edited since the import differ from the file's, even ones that start its notes.
        for notes in ["Paused, felt slow", "Pau", ""] {
            var edited = imported
            edited.sessions[0].exercises[0].notes = notes
            let leftOut = edited.historyAdditions(in: later)
            XCTAssertEqual([leftOut.daySets, leftOut.daysLeftOut], [0, 1])
        }
        // The day's first comment, on a set logged later, becomes notes that were empty.
        let plain = [["2026-12-01", "Bench Press", "Chest", "80", "5", ""]]
        let commented = try externalImport([header] + plain + [["2026-12-01", "Bench Press", "Chest", "80", "4", "Shoulder twinge"]])
        XCTAssertEqual(commented.content.sessions[0].exercises[0].notes, "Shoulder twinge")
        var quiet = TrainingData()
        XCTAssertEqual(try quiet.importHistory(externalImport([header] + plain)), 1)
        XCTAssertEqual(quiet.sessions[0].exercises[0].notes, "")
        let first = quiet.historyAdditions(in: commented)
        XCTAssertEqual([first.daySets, first.daysLeftOut], [1, 0])
        XCTAssertEqual(try quiet.importHistory(commented), 0)
        XCTAssertEqual(quiet.sessions[0].exercises[0].notes, "Shoulder twinge")
        XCTAssertEqual(quiet.sessions[0].exercises[0].sets.compactMap(\.repCount), [5, 4])
    }

    func testALaterExportDoesNotBringBackANoteLineDeletedFromAnImportedDay() throws {
        let header = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps", "Comment"]
        let day = [["2026-12-01", "Bench Press", "Chest", "80", "5", "A"], ["2026-12-01", "Bench Press", "Chest", "80", "5", ""],
                   ["2026-12-01", "Bench Press", "Chest", "80", "4", "B"]]
        let later = try externalImport([header] + day + [["2026-12-01", "Bench Press", "Chest", "80", "3", ""]])
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([header] + day)), 1)
        XCTAssertEqual(data.sessions[0].exercises[0].notes, "A\nB")
        // "B" deleted, or every line deleted from notes an earlier import began with a blank line.
        for notes in ["A", ""] {
            var edited = data
            edited.sessions[0].exercises[0].notes = notes
            let additions = edited.historyAdditions(in: later)
            XCTAssertEqual([additions.daySets, additions.daysLeftOut], [0, 1])
            XCTAssertEqual(try edited.importHistory(later), 0)
            XCTAssertEqual(edited.sessions[0].exercises[0].notes, notes)
            XCTAssertEqual(edited.sessions[0].exercises[0].sets.count, 3)
        }
        let plain = [["2026-12-01", "Bench Press", "Chest", "80", "5", ""], ["2026-12-01", "Bench Press", "Chest", "80", "4", "B"]]
        var cleared = TrainingData()
        XCTAssertEqual(try cleared.importHistory(externalImport([header] + plain)), 1)
        cleared.sessions[0].exercises[0].notes = ""
        let clearedLater = try externalImport([header] + plain + [["2026-12-01", "Bench Press", "Chest", "80", "3", ""]])
        XCTAssertEqual(cleared.historyAdditions(in: clearedLater).daysLeftOut, 1)
        XCTAssertEqual(try cleared.importHistory(clearedLater), 0)
        XCTAssertEqual(cleared.sessions[0].exercises[0].notes, "")
    }

    func testNotesAnEarlierImportStartedWithABlankLineStillMatchTheFile() throws {
        let header = ["date", "workout_id", "workout", "exercise", "weight", "reps", "notes"]
        let rows = [["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "5", ""], ["2026-01-01T10:00:00Z", "1", "Push", "Press", "50", "4", "Grind"]]
        let bundle = try externalImport([header] + rows)
        XCTAssertEqual(bundle.content.sessions[0].exercises[0].notes, "Grind")
        // Build 46 and earlier copies of this build joined a first comment on a later set after a blank line.
        var phone = TrainingData(), pad = TrainingData()
        try phone.importHistory(bundle); try pad.importHistory(bundle)
        let earlier = ExternalHistoryCSV.stableID("csv|session|1")
        var copy = build46Copy(of: phone.sessions[0], id: earlier)
        copy.exercises[0].notes = "\nGrind"
        XCTAssertEqual(ExternalHistoryCSV.exactDuplicateImports(in: [copy] + pad.sessions), [earlier])
        // A day's workout stored that way still takes the sets a later export adds.
        let dayHeader = ["Date", "Exercise", "Category", "Weight (kgs)", "Reps", "Comment"]
        let day = [["2026-12-01", "Bench Press", "Chest", "80", "5", ""], ["2026-12-01", "Bench Press", "Chest", "80", "4", "Grind"]]
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([dayHeader] + day)), 1)
        data.sessions[0].exercises[0].notes = "\nGrind"
        let later = try externalImport([dayHeader] + day + [["2026-12-01", "Bench Press", "Chest", "80", "3", "Elbow"]])
        let additions = data.historyAdditions(in: later)
        XCTAssertEqual([additions.daySets, additions.daysLeftOut], [1, 0])
        XCTAssertEqual(try data.importHistory(later), 0)
        XCTAssertEqual(data.sessions[0].exercises[0].notes, "Grind\nElbow")
        XCTAssertEqual(data.sessions[0].exercises[0].sets.compactMap(\.repCount), [5, 4, 3])
    }

    func testAWorkoutWithATimeIsNotGivenBackASetDeletedSinceItsImport() throws {
        let header = ["Date", "Workout Name", "Exercise Name", "Weight", "Reps"]
        let rows = [["2026-12-01 09:00:00", "Legs", "Squat", "100", "5"], ["2026-12-01 09:00:00", "Legs", "Squat", "100", "4"]]
        var data = TrainingData()
        XCTAssertEqual(try data.importHistory(externalImport([header] + rows)), 1)
        data.sessions[0].exercises[0].sets.removeLast()
        let again = try externalImport([header] + rows)
        XCTAssertTrue(data.historyAdditions(in: again).isEmpty)
        XCTAssertEqual(data.historyAdditions(in: again).daysLeftOut, 0)
        XCTAssertEqual(try data.importHistory(again), 0)
        XCTAssertEqual(data.sessions[0].exercises[0].sets.count, 1)
    }

    func testTwoDevicesImportingOneFileMakeOneExerciseAndTrack() throws {
        let bytes = CSVCodec.render([
            ["Date", "Workout Name", "Exercise Name", "Set Order", "Weight", "Reps"],
            ["2026-10-18 09:30:00", "Upper", "Atlas stone carry", "1", "135", "5"],
            ["2026-10-18 09:30:00", "Upper", "Bench press", "1", "135", "5"]])
        let bundle = try ExternalHistoryCSV.decode(bytes, options: ExternalHistoryCSV.detect(CSVCodec.header(bytes)))
        let original = TrainingData.starter()
        var phone = original, pad = original
        var phoneSync = DeviceSyncState(), padSync = DeviceSyncState()
        try phoneSync.capture(original); _ = try padSync.merge([phoneSync], into: original)
        // Both import the file before either has the other's copy.
        XCTAssertEqual(try phone.importHistory(bundle), 1); XCTAssertEqual(try pad.importHistory(bundle), 1)
        XCTAssertEqual(phone.exercises.map(\.id), pad.exercises.map(\.id))
        XCTAssertEqual(phone.variants.map(\.id), pad.variants.map(\.id))
        try phoneSync.capture(phone); try padSync.capture(pad)
        phone = try phoneSync.merge([padSync], into: phone); pad = try padSync.merge([phoneSync], into: pad)
        for data in [phone, pad] {
            XCTAssertEqual(data.exercises.filter { $0.name == "Atlas stone carry" }.count, 1)
            XCTAssertEqual(data.exercises.count, original.exercises.count + 1)
            XCTAssertEqual(data.variants.count, original.variants.count + 2)
            XCTAssertEqual(data.sessions.count, 1)
        }
        // Importing it again on one device adds nothing.
        XCTAssertEqual(try phone.importHistory(bundle), 0)
    }

    func testCSVKeepsAMuscleNamedWithABarAsOneMuscle() throws {
        XCTAssertEqual(ExerciseCategory.resolve("Rotator|Cuff", choices: ExerciseCategory.muscle.defaults), "Rotator/Cuff")
        var (data, id, _) = try healthLibrary()
        let index = try XCTUnwrap(data.sessions.firstIndex { $0.id == id })
        // Named in an earlier build, or brought in by a backup.
        data.sessions[index].exercises[0].secondaryMuscles = ["Rotator|Cuff", "Biceps"]
        let exerciseID = data.sessions[index].exercises[0].exerciseID
        data.exercises[try XCTUnwrap(data.exercises.firstIndex { $0.id == exerciseID })].secondaryMuscles = ["Rotator|Cuff", "Biceps"]
        let history = try HistoryCSV.decode(HistoryCSV.export(data)).content
        XCTAssertEqual(history.sessions.first { $0.id == id }?.exercises[0].secondaryMuscles, ["Rotator/Cuff", "Biceps"])
        let day = try RoutineCSV.decode(RoutineCSV.export(data, dayID: data.dayTemplates[0].id)).content
        XCTAssertEqual(day.exercise(exerciseID)?.secondaryMuscles, ["Rotator/Cuff", "Biceps"])
    }

    func testCSVReadsBlankChoicesAsTheirDefaults() throws {
        let day = try RoutineCSV.decode(Data("day,exercise,mode,progression,record_type,set_type,load_rule\nUpper,Press,,,,,\n".utf8)).content
        XCTAssertEqual(day.exercises[0].mode, .strength)
        XCTAssertEqual(day.variants[0].progression.mode, .manual)
        XCTAssertEqual(day.variants[0].sets.map(\.kind), [.working]); XCTAssertEqual(day.variants[0].sets.map(\.load), [.working])
        let history = try HistoryCSV.decode(Data("date,workout,exercise,weight_kg,reps,kind\n2026-10-01T09:00:00Z,Push,Press,50,5,\n".utf8)).content
        XCTAssertEqual(history.sessions[0].exercises[0].sets[0].plan.kind, .working)
    }

    func testRoutineCSVTrimsNamesSoAReimportFindsTheSameLift() throws {
        var data = TrainingData()
        try data.importRoutines(RoutineCSV.decode(Data("day,exercise,equipment\nLegs,Stress squat,Barbell\nPush,Incline bench press,Barbell".utf8)))
        let count = data.exercises.count
        // A hand edit leaves spaces at the ends of the names.
        let edited = try RoutineCSV.decode(Data("program,day,exercise,variant,equipment,muscle\n Block , Legs ,Stress squat , Heavy ,Barbell , Quads \n Block ,Push,Incline bench press,,Barbell ,Chest\n".utf8))
        XCTAssertEqual(edited.content.exercises.map(\.equipment), ["Barbell", "Barbell"])
        XCTAssertEqual(edited.content.exercises.map(\.muscle), ["Quads", "Chest"])
        try data.importRoutines(edited)
        XCTAssertEqual(data.exercises.count, count)
        XCTAssertEqual(data.exercises.filter { $0.name == "Incline bench press" }.count, 1)
        XCTAssertEqual(data.programs.map(\.name), ["Block"])
        XCTAssertEqual(data.programs[0].dayIDs.compactMap(data.routine).map(\.name), ["Legs", "Push"])
        XCTAssertTrue(data.variants.contains { $0.label == "Heavy" })
        // A blank variant cell reads as a missing column does.
        XCTAssertTrue(data.variants.contains { $0.label == "Block \u{B7} Push" })
        // A lift an earlier build imported with the spaces still in its name and equipment is the same lift.
        var earlier = TrainingData()
        earlier.exercises.append(Exercise(name: "Stress squat ", equipment: " Barbell "))
        try earlier.importRoutines(RoutineCSV.decode(Data("day,exercise,equipment\nLegs,Stress squat,Barbell".utf8)))
        XCTAssertEqual(earlier.exercises.count, 1)
    }

    func testCategoriesIgnoreInvisibleCharacters() throws {
        let equipment = ExerciseCategory.equipment.defaults
        XCTAssertEqual(ExerciseCategory.resolve("Bar\u{200B}bell", choices: equipment), "Barbell")
        XCTAssertEqual(ExerciseCategory.resolve("\u{FEFF}Smith\u{2060} Machine\u{200D}", choices: equipment), "Smith Machine")
        let pasted = Exercise(name: "Pasted", muscle: "Chest", equipment: "Bar\u{200B}bell")
        XCTAssertEqual(ExerciseCategory.equipment.choices(in: [pasted]).filter { ExerciseCategory.key($0) == "barbell" }, ["Barbell"])
    }

    func testLoggedSetCSVReadsEveryDateAsTheFormatterDoes() throws {
        // Dates are read with a faster parser; they must be the very values the formatter gives, or a pause that
        // ends with the workout would end past it.
        let format = ISO8601DateFormatter(); format.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var data = TrainingData.starter()
        for n in 0..<40 {
            let start = Date(timeIntervalSinceReferenceDate: 800_000_000 + Double(n) * 86_400.123_457 + Double(n % 7) * 0.000_311)
            try data.start(routineID: data.dayTemplates[n % 2].id, now: start)
            let item = try XCTUnwrap(data.activeSession?.exercises.first)
            try data.toggleSet(exerciseID: item.id, setID: try XCTUnwrap(item.sets.first).id, now: start.addingTimeInterval(60.4 + Double(n) * 0.0137))
            data.setWorkoutPaused(true, now: start.addingTimeInterval(120.789_123))
            try data.finish(now: start.addingTimeInterval(300.456_789 + Double(n) * 0.000_001_7))
        }
        let imported = try HistoryCSV.decode(HistoryCSV.export(data)).content
        XCTAssertNoThrow(try imported.validated())
        for session in data.sessions {
            let restored = try XCTUnwrap(imported.sessions.first { $0.id == session.id })
            XCTAssertEqual(restored.startedAt, format.date(from: format.string(from: session.startedAt)))
            XCTAssertEqual(restored.endedAt, session.endedAt.flatMap { format.date(from: format.string(from: $0)) })
            XCTAssertEqual(restored.pauses?.last?.end, restored.endedAt)
            let completed = session.exercises.flatMap(\.sets).compactMap(\.completedAt).map { format.date(from: format.string(from: $0)) }
            XCTAssertEqual(restored.exercises.flatMap(\.sets).compactMap(\.completedAt), completed.compactMap { $0 })
        }
    }

    func testRecoveredLibraryCannotDeleteSyncedWorkoutsEvenAfterRelaunch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter()
        try data.start(routineID: data.dayTemplates[0].id, now: start)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[2].id, now: start + 60)
        try repo.save(data)
        try data.finish(now: start + 120)
        try repo.save(data)
        var phone = DeviceSyncState(), tablet = DeviceSyncState()
        try phone.capture(data)
        let original = try tablet.merge([phone], into: TrainingData())
        try Data("broken".utf8).write(to: repo.url)
        var fallback = try XCTUnwrap(repo.load()).data
        XCTAssertThrowsError(try phone.synchronize(fallback, with: [tablet]))
        fallback.activeSession = nil
        fallback.restDeadline = nil
        try fallback.logBodyWeight(175, at: start + 3600)
        try repo.save(fallback)
        let reopened = try XCTUnwrap(LocalRepository(url: repo.url).load()).data
        XCTAssertThrowsError(try phone.capture(reopened))
        let recovered = try phone.synchronize(reopened, with: [tablet])
        XCTAssertNil(recovered.needsSyncRecovery)
        // The first weigh-in also applies to older workouts on both devices.
        var expected = original
        try expected.saveBodyWeight(XCTUnwrap(reopened.bodyWeights.first))
        XCTAssertEqual(recovered.sessions, expected.sessions)
        XCTAssertEqual(recovered.bodyWeights, expected.bodyWeights)
        let other = try tablet.merge([phone], into: original)
        XCTAssertEqual(other.sessions, expected.sessions)
        // Once reconciled, an intentional deletion travels as usual.
        var edited = recovered
        edited.deleteSession(edited.sessions[0].id)
        try phone.capture(edited)
        XCTAssertTrue(try tablet.merge([phone], into: other).sessions.isEmpty)
    }

    func testMissingPrimaryRecoversRemoteOnlyWorkoutsAndKeepsDeletions() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        var data = TrainingData.starter()
        let first = try finishSession(&data, day: 0, at: Date(timeIntervalSince1970: 1_800_000_000), minutes: 30)
        try repo.save(data)
        var remote = DeviceSyncState()
        try remote.capture(data)
        data.deleteSession(first)
        let second = try finishSession(&data, day: 1, at: Date(timeIntervalSince1970: 1_800_086_400), minutes: 30)
        try remote.capture(data)
        try repo.save(data)
        try FileManager.default.removeItem(at: repo.url)
        let fallback = try XCTUnwrap(repo.load()).data
        var fresh = DeviceSyncState()
        let merged = try fresh.synchronize(fallback, with: [remote])
        XCTAssertEqual(merged.sessions.map(\.id), [second])
        XCTAssertEqual(fresh.sessionIDs, [second])
    }

    func testFirstSyncStarterNeverWinsOverTrainedPlanOrRotation() throws {
        let low = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let high = UUID(uuidString: "FFFFFFFF-0000-0000-0000-000000000002")!
        for (phoneID, tabletID) in [(low, high), (high, low)] {
            var data = TrainingData.starter(unit: .kg)
            let day = try XCTUnwrap(data.activeProgram?.nextDayID)
            try data.start(routineID: day)
            let bench = data.activeSession!.exercises[0]
            try data.setLoggedWeight(85, exerciseID: bench.id, setID: bench.sets[2].id)
            try data.toggleSet(exerciseID: bench.id, setID: bench.sets[2].id)
            try data.finish()
            var phone = DeviceSyncState(deviceID: phoneID), tablet = DeviceSyncState(deviceID: tabletID)
            try phone.capture(data)
            let remote = try DeviceSyncState.decode(phone.encoded())
            var fresh = TrainingData.starter(unit: .kg)
            try fresh.logBodyWeight(80)
            let received = try tablet.synchronize(fresh, with: [remote])
            let back = try phone.synchronize(data, with: [DeviceSyncState.decode(tablet.encoded())])
            for result in [received, back] {
                XCTAssertEqual(result.variant(bench.variantID)?.workingWeight, 85)
                XCTAssertEqual(result.activeProgram?.nextDayID, data.activeProgram?.nextDayID)
                XCTAssertEqual(result.bodyWeights.count, 1)
                XCTAssertEqual(result.sessions.count, 1)
            }
            // A deliberate edit back to a default is still an edit.
            var reset = received
            let index = try XCTUnwrap(reset.variants.firstIndex { $0.id == bench.variantID })
            reset.variants[index] = try XCTUnwrap(fresh.variant(bench.variantID))
            try tablet.capture(reset)
            XCTAssertEqual(try phone.merge([tablet], into: back).variant(bench.variantID)?.workingWeight, 40)
        }
    }

    /// Trains the program's next day: every working set of every strength lift at `weight`, then Finish.
    private func trainNextDay(_ data: inout TrainingData, at start: Date, weight: Double) throws -> UUID {
        try data.start(routineID: XCTUnwrap(data.activeProgram?.nextDayID), now: start)
        for item in try XCTUnwrap(data.activeSession).exercises where item.mode == .strength {
            for set in item.sets where set.plan.kind != .warmup {
                try data.setLoggedWeight(weight, exerciseID: item.id, setID: set.id)
                try data.toggleSet(exerciseID: item.id, setID: set.id, now: start + 60)
            }
        }
        try data.finish(now: start + 900)
        return try XCTUnwrap(data.sessions.last?.id)
    }

    func testEditsMadeAfterARecoveryOutliveTheReconcilingPull() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // The phone and the iPad both sync, and the phone has four workouts, so its plans and rotation are trained.
        var data = TrainingData.starter(unit: .kg)
        let old = try trainNextDay(&data, at: start, weight: 50)
        for n in 1..<4 { _ = try trainNextDay(&data, at: start + Double(n) * 86_400, weight: 50) }
        var phone = DeviceSyncState(), ipad = DeviceSyncState()
        data = try phone.synchronize(data, with: [])
        var tablet = try ipad.synchronize(.starter(unit: .kg), with: [DeviceSyncState.decode(phone.encoded())])
        data = try phone.synchronize(data, with: [DeviceSyncState.decode(ipad.encoded())])
        try repo.save(data)
        let folder = [try DeviceSyncState.decode(phone.encoded()), try DeviceSyncState.decode(ipad.encoded())]
        // A workout is under way when the library file becomes unreadable, so the relaunch loads the previous save.
        let today = start + 4 * 86_400
        try data.start(routineID: XCTUnwrap(data.activeProgram?.nextDayID), now: today)
        try repo.save(data)
        try repo.save(data)
        try Data("broken".utf8).write(to: repo.url)
        var local = try XCTUnwrap(repo.load()).data
        XCTAssertEqual(local.needsSyncRecovery, true)
        XCTAssertNotNil(local.activeSession)
        // Before the first pull: 80 kg on every working set, Finish, and an old workout deleted.
        let item = try XCTUnwrap(local.activeSession?.exercises.first { $0.mode == .strength })
        let planBefore = try XCTUnwrap(local.variant(item.variantID)?.workingWeight)
        let dayBefore = try XCTUnwrap(local.activeProgram?.nextDayIndex)
        for set in item.sets where set.plan.kind != .warmup {
            try local.setLoggedWeight(80, exerciseID: item.id, setID: set.id)
            try local.toggleSet(exerciseID: item.id, setID: set.id, now: today + 60)
        }
        try local.finish(now: today + 900)
        let finished = try XCTUnwrap(local.sessions.last?.id)
        local.deleteSession(old)
        let plan = try XCTUnwrap(local.variant(item.variantID)?.workingWeight)
        let nextDay = try XCTUnwrap(local.activeProgram?.nextDayIndex)
        XCTAssertNotEqual(plan, planBefore)
        XCTAssertNotEqual(nextDay, dayBefore)
        XCTAssertEqual(local.needsSyncRecovery, true)
        XCTAssertThrowsError(try phone.capture(local))
        // The first pull keeps all of it, and the iPad takes it from the phone's replica.
        let merged = try phone.synchronize(local, with: folder)
        XCTAssertNil(merged.needsSyncRecovery)
        XCTAssertNil(merged.syncRecoveryBaseline)
        tablet = try ipad.synchronize(tablet, with: [DeviceSyncState.decode(phone.encoded())])
        for library in [merged, tablet] {
            XCTAssertEqual(library.variant(item.variantID)?.workingWeight, plan)
            XCTAssertEqual(library.activeProgram?.nextDayIndex, nextDay)
            XCTAssertEqual(Set(library.sessions.map(\.id)), Set(local.sessions.map(\.id)))
            XCTAssertTrue(library.sessions.contains { $0.id == finished })
            XCTAssertFalse(library.sessions.contains { $0.id == old })
        }
    }

    func testARecoveredLibraryTakesBackWhatItsOlderCopyLacksAndKeepsWhatChangedSince() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter(unit: .kg)
        var phone = DeviceSyncState()
        let firstDay = try XCTUnwrap(data.activeProgram?.nextDayID)
        let first = try trainNextDay(&data, at: start, weight: 50)
        try phone.capture(data)
        try repo.save(data)
        // The next workout and a plan edit on its day are saved and synced; then that save becomes unreadable.
        let secondDay = try XCTUnwrap(data.activeProgram?.nextDayID)
        let second = try trainNextDay(&data, at: start + 86_400, weight: 60)
        let synced = try XCTUnwrap(data.routine(secondDay)?.slots.first?.variantID)
        let syncedIndex = try XCTUnwrap(data.variants.firstIndex { $0.id == synced })
        data.variants[syncedIndex].workingWeight = 95
        try phone.capture(data)
        try repo.save(data)
        let folder = [try DeviceSyncState.decode(phone.encoded())]
        try Data("broken".utf8).write(to: repo.url)
        var local = try XCTUnwrap(repo.load()).data
        XCTAssertEqual(local.sessions.map(\.id), [first])
        // A plan of the first day is edited and saved twice. The newer file becomes unreadable too, and the
        // relaunch loads the save that was already waiting: its edit still counts as one.
        let edited = try XCTUnwrap(data.routine(firstDay)?.slots.first?.variantID)
        let editedIndex = try XCTUnwrap(local.variants.firstIndex { $0.id == edited })
        local.variants[editedIndex].workingWeight = 120
        try repo.save(local)
        try repo.save(local)
        try Data("broken again".utf8).write(to: repo.url)
        let reopened = try XCTUnwrap(LocalRepository(url: repo.url).load()).data
        XCTAssertEqual(reopened.needsSyncRecovery, true)
        XCTAssertNotNil(reopened.syncRecoveryBaseline)
        XCTAssertEqual(reopened.syncRecoveryBaseline, local.syncRecoveryBaseline)
        XCTAssertEqual(reopened.variant(edited)?.workingWeight, 120)
        let merged = try phone.synchronize(reopened, with: folder)
        XCTAssertEqual(merged.sessions.map(\.id), [first, second])
        XCTAssertEqual(merged.variant(edited)?.workingWeight, 120)
        // What the older copy held of the second day and the program comes from the synced copy.
        XCTAssertEqual(merged.variant(synced)?.workingWeight, 95)
        XCTAssertEqual(merged.activeProgram?.nextDayIndex, data.activeProgram?.nextDayIndex)
    }

    func testAStarterLibraryOpenedForAMissingOneTakesBackTheSyncedLibraryAndKeepsWhatWasLoggedSince() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter(unit: .kg)
        var phone = DeviceSyncState()
        let first = try finishSession(&data, day: 0, at: start, minutes: 30)
        let plan = data.dayTemplates[0].slots[0].variantID
        let index = try XCTUnwrap(data.variants.firstIndex { $0.id == plan })
        data.variants[index].workingWeight = 100
        try phone.capture(data)
        let folder = [try DeviceSyncState.decode(phone.encoded())]
        // Both library files are gone. With device sync on, the app opens the starter library marked for recovery.
        var fresh = TrainingData.starter(unit: .kg)
        fresh.markForSyncRecovery()
        let logged = try finishSession(&fresh, day: 1, at: start + 86_400, minutes: 30)
        XCTAssertThrowsError(try phone.capture(fresh))
        let merged = try phone.synchronize(fresh, with: folder)
        XCTAssertEqual(merged.sessions.map(\.id), [first, logged])
        XCTAssertEqual(merged.variant(plan)?.workingWeight, 100)
        XCTAssertEqual(phone.sessionIDs, [first, logged])
    }

    func testARecoveryWithDeviceSyncOffLeavesNothingWaitingWhenSyncIsTurnedOn() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter(unit: .kg)
        _ = try trainNextDay(&data, at: start, weight: 50)
        try repo.save(data)
        try repo.save(data)
        try Data("broken".utf8).write(to: repo.url)
        // Device sync is off when the relaunch recovers the previous save, so nothing waits for a pull.
        var phone = try XCTUnwrap(repo.load(deviceSync: false)).data
        XCTAssertNil(phone.needsSyncRecovery)
        XCTAssertNil(phone.syncRecoveryBaseline)
        // Months of training, saved and reopened.
        for n in 1..<8 { _ = try trainNextDay(&phone, at: start + Double(n) * 86_400, weight: 90) }
        try repo.save(phone)
        phone = try XCTUnwrap(LocalRepository(url: repo.url).load(deviceSync: false)).data
        XCTAssertNil(phone.needsSyncRecovery)
        // A new iPad publishes its starter library first; then the phone turns device sync on.
        var ipad = DeviceSyncState()
        _ = try ipad.synchronize(.starter(unit: .kg), with: [])
        let folder = [try DeviceSyncState.decode(ipad.encoded())]
        var state = DeviceSyncState()
        let merged = try state.synchronize(phone, with: folder)
        XCTAssertTrue(phone.variants.allSatisfy { merged.variant($0.id) == $0 })
        XCTAssertTrue(phone.routines.allSatisfy { merged.routine($0.id) == $0 })
        XCTAssertEqual(merged.activeProgram?.nextDayIndex, phone.activeProgram?.nextDayIndex)
        XCTAssertEqual(merged.sessions.map(\.id), phone.sessions.map(\.id))
        // A library an earlier build left waiting, with no baseline, takes one when it loads with device sync on and
        // stops waiting when it loads with device sync off, which tells the app to save it so.
        var waiting = phone
        waiting.needsSyncRecovery = true
        try repo.save(waiting)
        let resumed = try XCTUnwrap(LocalRepository(url: repo.url).load())
        XCTAssertNotNil(resumed.data.syncRecoveryBaseline)
        XCTAssertFalse(resumed.endedSyncRecovery)
        let ended = try XCTUnwrap(LocalRepository(url: repo.url).load(deviceSync: false))
        XCTAssertEqual(ended.data, phone)
        XCTAssertTrue(ended.endedSyncRecovery)
        try repo.save(ended.data)
        XCTAssertNil(try XCTUnwrap(LocalRepository(url: repo.url).load()).data.needsSyncRecovery)
        // Still waiting, its trained plans and rotation win over another device's untouched starter copies too.
        waiting.markForSyncRecovery()
        var other = DeviceSyncState()
        let reconciled = try other.synchronize(waiting, with: folder)
        XCTAssertTrue(phone.variants.allSatisfy { reconciled.variant($0.id) == $0 })
        XCTAssertEqual(reconciled.activeProgram?.nextDayIndex, phone.activeProgram?.nextDayIndex)
        // Turning device sync off ends the wait, leaving the library as it was.
        waiting.clearSyncRecovery()
        XCTAssertEqual(waiting, phone)
    }

    func testAFailedPullLeavesAWaitingLibrarysSyncCopyAsItWasAndItsBackupCurrent() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var data = TrainingData.starter(unit: .kg)
        var phone = DeviceSyncState()
        let first = try finishSession(&data, day: 0, at: start, minutes: 30)
        data = try phone.synchronize(data, with: [])
        try repo.save(data)
        try repo.save(data)
        try Data("broken".utf8).write(to: repo.url)
        var local = try XCTUnwrap(repo.load()).data
        let second = try finishSession(&local, day: 1, at: start + 86_400, minutes: 30)
        // A copy from a newer build that this one refuses stops every pull.
        var newer = DeviceSyncState()
        try newer.capture(.starter(unit: .kg))
        newer.version = 2
        let published = try phone.encoded()
        XCTAssertThrowsError(try phone.synchronize(local, with: [DeviceSyncState.decode(published), newer]))
        // This device's replica stays as published and is not captured from the waiting library, while the backup
        // holds the new workout.
        XCTAssertEqual(try phone.encoded(), published)
        XCTAssertThrowsError(try phone.capture(local))
        let backup = try LocalRepository.restoring(LocalRepository.encode(local.withoutHealthData), onto: local)
        XCTAssertEqual(backup.sessions.map(\.id), [first, second])
        // Restoring a replica onto the waiting library ends the wait.
        XCTAssertNil(try LocalRepository.restoring(published, onto: local).needsSyncRecovery)
        // Once the folder reads, the pull keeps the workout.
        let merged = try phone.synchronize(local, with: [DeviceSyncState.decode(published)])
        XCTAssertEqual(merged.sessions.map(\.id), [first, second])
        XCTAssertEqual(phone.sessionIDs, [first, second])
    }

    func testPreviousUsesTheDaysOwnPlanAndFallsBackToTheExercise() throws {
        let bench = Exercise(name: "Bench press")
        let low = Variant(exerciseID: bench.id, label: "Heavy", workingWeight: 100, sets: [SetPlan(reps: 5, repCeiling: nil)])
        let high = Variant(exerciseID: bench.id, label: "Volume", workingWeight: 70, sets: [SetPlan(reps: 10, repCeiling: 12)])
        var (data, heavy) = oneDayLibrary([bench], [low])
        let volume = Routine(name: "Volume", slots: [RoutineSlot(variantID: high.id)])
        data.variants.append(high)
        data.routines.append(volume)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func log(_ day: Routine, count: Int, time: Date) throws {
            try data.start(routineID: day.id, now: time)
            let item = data.activeSession!.exercises[0]
            data.activeSession!.exercises[0].sets[0].reps = count
            try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: time + 60)
            try data.finish(now: time + 120)
        }
        try log(heavy, count: 5, time: now)
        // Volume has no history of its own yet, so it shows the last time the lift was done anywhere.
        let lookup = PreviousSets(sessions: data.sessions)
        let item = SessionExercise(variant: high, exercise: bench, slotID: volume.slots[0].id)
        let prior = lookup.set(matching: item.sets[0], in: item)
        XCTAssertEqual(prior?.weight, 100)
        XCTAssertEqual(prior?.reps, 5)
        XCTAssertEqual(item.sets[0].filledReps(previous: prior), 5)
        let free = SessionExercise(variant: high, exercise: bench)
        XCTAssertEqual(lookup.set(matching: free.sets[0], in: free)?.reps, 5)
        // Once Volume is logged, its own history wins over a later Heavy day.
        try log(volume, count: 11, time: now + 86400)
        try log(heavy, count: 5, time: now + 172800)
        let latest = PreviousSets(sessions: data.sessions).set(matching: item.sets[0], in: item)
        XCTAssertEqual(latest?.weight, 70)
        XCTAssertEqual(item.sets[0].filledReps(previous: latest), 11)
    }

    func testPreviousAndFillWorkForASwapAnAddedExerciseAndACopiedDayInAPlannedWorkout() throws {
        let press = Exercise(name: "Overhead press")
        let dumbbell = Exercise(name: "Seated dumbbell press", equipment: "Dumbbell")
        let pressPlan = Variant(exerciseID: press.id, label: "Push", workingWeight: 40, sets: (0..<2).map { _ in SetPlan(reps: 8, repCeiling: 12) })
        let dumbbellPlan = Variant(exerciseID: dumbbell.id, label: "Shoulders", workingWeight: 25, sets: (0..<2).map { _ in SetPlan(reps: 8, repCeiling: 12) })
        var (data, push) = oneDayLibrary([press, dumbbell], [pressPlan])
        data.variants.append(dumbbellPlan)
        let shoulders = Routine(name: "Shoulders", slots: [RoutineSlot(variantID: dumbbellPlan.id)])
        data.routines.append(shoulders)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try data.start(routineID: shoulders.id, now: now)
        let logged = data.activeSession!.exercises[0]
        for set in logged.sets {
            try data.setLoggedReps(10, exerciseID: logged.id, setID: set.id)
            try data.toggleSet(exerciseID: logged.id, setID: set.id, now: now + 60)
        }
        try data.finish(now: now + 600)
        // Each route gives the day a plan with no history of its own.
        func checkFallback(_ item: SessionExercise) throws {
            XCTAssertNotEqual(item.variantID, dumbbellPlan.id)
            XCTAssertNotNil(data.activeSession?.routineID)
            let lookup = PreviousSets(sessions: data.sessions)
            let previous = Dictionary(uniqueKeysWithValues: item.sets.compactMap { set in lookup.set(matching: set, in: item).map { (set.id, $0) } })
            XCTAssertEqual(previous.count, 2)
            XCTAssertEqual(item.sets.map { $0.filledReps(previous: previous[$0.id]) }, [10, 10])
            try data.fillSessionSets(exerciseID: item.id, from: previous)
            let filled = try XCTUnwrap(data.activeSession?.exercises.first { $0.id == item.id })
            XCTAssertEqual(filled.sets.map(\.weight), [25, 25])
            XCTAssertEqual(filled.sets.map(\.reps), [10, 10])
            data.activeSession = nil
        }
        try data.start(routineID: push.id, now: now + 86400)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: dumbbell.id, future: false)
        try checkFallback(XCTUnwrap(data.activeSession?.exercises.first { $0.exerciseID == dumbbell.id }))
        try data.start(routineID: push.id, now: now + 86400)
        try data.addExerciseToSession(dumbbell.id)
        try checkFallback(XCTUnwrap(data.activeSession?.exercises.last))
        let copy = try data.saveDayAsTemplate(shoulders.id, name: "Shoulders B")
        try data.start(routineID: copy, now: now + 86400)
        try checkFallback(XCTUnwrap(data.activeSession?.exercises.first))
    }

    func testFutureSwapRemembersTheWeightsLiftedWithoutSaveToPlan() throws {
        var data = TrainingData.starter(unit: .kg)
        let day = data.dayTemplates[0]
        let target = try XCTUnwrap(data.exercises.first { $0.name == "Seated cable row" })
        try data.start(routineID: day.id)
        let original = data.activeSession!.exercises[1]
        try data.substitute(sessionExerciseID: original.id, with: target.id, future: true)
        let row = data.activeSession!.exercises[1]
        for (set, weight) in zip(row.sets, [50.0, 55, 45]) {
            try data.setLoggedWeight(weight, exerciseID: row.id, setID: set.id)
            try data.toggleSet(exerciseID: row.id, setID: set.id)
        }
        try data.finish()
        data = try LocalRepository.decode(LocalRepository.encode(data))
        try data.start(routineID: day.id)
        XCTAssertEqual(data.activeSession!.exercises[1].sets.compactMap(\.weight), [50, 55, 45])
        XCTAssertEqual(data.variant(original.variantID)?.workingWeight, 30)
    }

    func testSaveAllGivesRepeatedLiftsSeparatePrescriptionsInEitherOrder() throws {
        for addedFirst in [false, true] {
            let lift = Exercise(name: "Row")
            let plan = Variant(exerciseID: lift.id, label: "Day", workingWeight: 50)
            var (data, day) = oneDayLibrary([lift], [plan])
            try data.start(routineID: day.id)
            try data.addExerciseToSession(lift.id)
            let extra = data.activeSession!.exercises[1]
            try data.setLoggedWeight(35, exerciseID: extra.id, setID: extra.sets[0].id)
            if addedFirst { data.activeSession!.exercises.swapAt(0, 1) }
            try data.saveSessionPlans()
            try data.saveSessionPlans()
            data = try LocalRepository.decode(LocalRepository.encode(data))
            XCTAssertEqual(data.variants.count, 2)
            XCTAssertEqual(data.variant(plan.id)?.workingWeight, 50)
            let slots = try XCTUnwrap(data.routine(day.id)).slots
            XCTAssertEqual(slots.compactMap { data.variant($0.variantID)?.workingWeight }, addedFirst ? [35, 50] : [50, 35])
            XCTAssertEqual(data.activeSession!.exercises.map(\.variantID), slots.map(\.variantID))
        }
    }

    func testSaveToPlanAfterSwappingAwayAndBackKeepsTheDaysPlan() throws {
        for saveAll in [false, true] {
            let bench = Exercise(name: "Bench press")
            let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
            let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
            var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
            let back = data.activeSession!.exercises[0]
            XCTAssertEqual(back.id, planned.id)
            XCTAssertEqual(back.variantID, plan.id)
            try data.setLoggedWeight(105, exerciseID: back.id, setID: back.sets[1].id)
            if saveAll { try data.saveSessionPlans() } else { try data.saveSessionPlan(back.id) }
            XCTAssertEqual(data.routine(day.id)?.slots.map(\.variantID), [plan.id])
            XCTAssertEqual(data.variants.filter { $0.exerciseID == bench.id }.map(\.id), [plan.id])
            XCTAssertEqual(data.activeSession!.exercises.map(\.variantID), [plan.id])
            // The set done before the swap stays in the plan, ahead of the two done after it.
            XCTAssertEqual(data.variant(plan.id)?.sets.count, 3)
            XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [100, 105, 105])
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testRapidWeightAndRepCorrectionsSurviveFlushAndReplacement() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let repository = LocalRepository(url: directory.appendingPathComponent("training.json"))
        let queue = SaveQueue(repository)
        let press = Exercise(name: "Press")
        let plan = Variant(exerciseID: press.id, label: "Day", sets: [SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([press], [plan])
        let replacement = data
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        for index in 1...100 {
            try data.setLoggedWeight(Double(index) + 0.125, exerciseID: item.id, setID: item.sets[0].id)
            queue.schedule(data) { _ in }
            data.activeSession!.exercises[0].sets[0].reps = index % 17
            queue.schedule(data) { _ in }
            if index.isMultiple(of: 25) {
                // The app flushes as it leaves the foreground, even with an edit still pending.
                try queue.flush()
                let saved = try XCTUnwrap(repository.load()?.data.activeSession?.exercises.first)
                XCTAssertEqual(saved.sets.map(\.weight), [Double(index) + 0.125, Double(index) + 0.125])
                XCTAssertEqual(saved.sets.first?.reps, index % 17)
            }
        }
        // A restore must win over every outstanding edit, even if the queue is still draining.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        queue.schedule(data) { _ in }
        try queue.write(replacement)
        try queue.flush()
        XCTAssertEqual(try repository.load()?.data, replacement)
    }

    func testFlushRetriesTheLatestFailedEditWithoutReplacingARestore() throws {
        let files = FileManager.default
        let directory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: directory) }
        let repository = LocalRepository(url: directory.appendingPathComponent("training.json"))
        let queue = SaveQueue(repository)
        let original = TrainingData.starter()
        var data = original
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        try Data().write(to: directory)
        for load in [45.0, 55.625] {
            try data.setLoggedWeight(load, exerciseID: item.id, setID: item.sets[0].id)
            queue.schedule(data) { _ in }
            XCTAssertThrowsError(try queue.flush())
        }
        try files.removeItem(at: directory)
        try queue.flush()
        XCTAssertEqual(try repository.load()?.data.activeSession?.exercises[0].sets[0].weight, 55.625)

        try files.removeItem(at: directory)
        try Data().write(to: directory)
        queue.schedule(data) { _ in }
        XCTAssertThrowsError(try queue.flush())
        try files.removeItem(at: directory)
        try queue.write(original)
        try queue.flush()
        XCTAssertEqual(try repository.load()?.data, original)
    }

    func testSaveQueueReportsFailedWritesAndClearsTheErrorAfterSuccess() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let repo = LocalRepository(url: dir.appendingPathComponent("training.json"))
        let queue = SaveQueue(repo)
        let data = TrainingData.starter()
        // A regular file in the parent's place makes both writes fail.
        try Data().write(to: dir)
        queue.schedule(data) { _ in }
        XCTAssertThrowsError(try queue.flush())
        XCTAssertThrowsError(try queue.write(data))
        try FileManager.default.removeItem(at: dir)
        queue.schedule(data) { _ in }
        XCTAssertNoThrow(try queue.flush())
        XCTAssertEqual(try repo.load()?.data, data)
    }

    /// A day's sets and volume as a workout started now would plan them, then the same day done as planned: the Muscles
    /// screen counts the same sets and volume.
    func testPlannedDayMatchesWhatTheMusclesScreenCountsOnceItIsDone() throws {
        var data = TrainingData()
        data.settings.unit = .kg
        var bench = Exercise(name: "Bench press", muscle: "Chest", equipment: "Barbell"); bench.secondaryMuscles = ["Triceps", "Front Delts"]
        var pullUp = Exercise(name: "Pull-up", muscle: "Lats", mode: .bodyweight); pullUp.secondaryMuscles = ["Biceps"]
        let curl = Exercise(name: "Curl", muscle: "Biceps")
        let run = Exercise(name: "Run", muscle: "Cardio", mode: .cardio)
        data.exercises = [bench, pullUp, curl, run]
        let benchPlan = Variant(exerciseID: bench.id, label: "Day", workingWeight: 100, rounding: 2.5, sets: [
            SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil),
            SetPlan(reps: 8, repCeiling: 12), SetPlan(reps: 6, repCeiling: nil),
            SetPlan(kind: .drop, load: .percent, percent: 80, reps: 10, repCeiling: nil)])
        let pullPlan = Variant(exerciseID: pullUp.id, label: "Day", sets: [
            SetPlan(load: .none, reps: 6, repCeiling: 10), SetPlan(load: .none, reps: nil, repCeiling: nil, amrap: true)])
        // No working weight yet: its sets count, its volume is unknown.
        let curlPlan = Variant(exerciseID: curl.id, label: "Day", workingWeight: 0, sets: [SetPlan(), SetPlan()])
        let runPlan = Variant(exerciseID: run.id, label: "Day", sets: [SetPlan(load: .none, reps: nil, repCeiling: nil, seconds: 1200)])
        data.variants = [benchPlan, pullPlan, curlPlan, runPlan]
        let day = Routine(name: "Day", slots: data.variants.map { RoutineSlot(variantID: $0.id) })
        data.routines = [day]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        data.bodyWeights = [BodyWeightEntry(date: now.addingTimeInterval(-86_400), kilograms: 80)]

        let work = try XCTUnwrap(data.plannedWork(day: day.id, now: now))
        let chestVolume: Double = 800 + 600 + 800
        XCTAssertEqual(work.muscles["Chest"], MuscleAmount(direct: 3, secondary: 0, volume: chestVolume))
        XCTAssertEqual(work.muscles["Triceps"], MuscleAmount(direct: 0, secondary: 3, volume: 0))
        XCTAssertEqual(work.muscles["Lats"], MuscleAmount(direct: 2, secondary: 0, volume: 480))
        XCTAssertEqual(work.muscles["Biceps"], MuscleAmount(direct: 2, secondary: 2, volume: 0))
        XCTAssertNil(work.muscles["Cardio"])
        XCTAssertEqual(work.sets(includeSecondary: false), 7)
        XCTAssertEqual(work.sets(includeSecondary: true), 7 + 1.5 + 1.5 + 1)
        // The warm-up adds nothing, a range counts at its low end, the drop is 80% of the working set, pull-ups are at
        // the body weight, and the AMRAP set with no goal and the curls with no weight add nothing.
        XCTAssertEqual(work.volume, chestVolume + 480)
        data.settings.clusterSets = .half
        XCTAssertEqual(data.plannedWork(day: day.id, now: now)?.muscles["Chest"]?.direct, 2.5)
        data.settings.clusterSets = .cluster
        XCTAssertEqual(data.plannedWork(day: day.id, now: now)?.muscles["Chest"]?.direct, 2)
        data.settings.clusterSets = nil

        // Done as planned, each set at the weight it starts with and the count it aims for.
        try data.start(routineID: day.id, now: now)
        var session = try XCTUnwrap(data.activeSession)
        for e in session.exercises.indices {
            for s in session.exercises[e].sets.indices {
                session.exercises[e].sets[s].completedAt = now.addingTimeInterval(Double(60 * (e * 10 + s)))
                if session.exercises[e].sets[s].reps == nil { session.exercises[e].sets[s].reps = session.exercises[e].sets[s].plan.reps }
            }
        }
        data.activeSession = session
        XCTAssertEqual(data.plannedWork(session: session, now: now), work)
        try data.finish(now: now.addingTimeInterval(3600))
        let credits = data.muscleCredits()
        let summary = Dictionary(uniqueKeysWithValues: credits.summary(since: .distantPast, until: .distantFuture).map { ($0.name, $0) })
        for (name, amount) in work.muscles {
            XCTAssertEqual(summary[name]?.directSets ?? 0, amount.direct)
            XCTAssertEqual(summary[name]?.secondarySets ?? 0, amount.secondary)
            XCTAssertEqual(summary[name]?.volume ?? 0, amount.volume, accuracy: 0.0001)
        }
        XCTAssertEqual(credits.reduce(0) { $0 + $1.volume }, work.volume ?? 0, accuracy: 0.0001)
    }

    /// In a workout, sets done count as logged and skipped ones drop out; a day with no set to weigh has no volume.
    func testPlannedWorkoutCountsDoneSetsAsLoggedAndLeavesSkippedOnesOut() throws {
        var data = TrainingData()
        data.settings.unit = .kg
        let row = Exercise(name: "Row", muscle: "Upper Back")
        data.exercises = [row]
        let plan = Variant(exerciseID: row.id, label: "Day", workingWeight: 60, rounding: 2.5, sets: [SetPlan(reps: 10, repCeiling: 12), SetPlan(reps: 10, repCeiling: 12), SetPlan(reps: 10, repCeiling: 12)])
        data.variants = [plan]
        let day = Routine(name: "Day", slots: [RoutineSlot(variantID: plan.id)])
        data.routines = [day]
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        try data.start(routineID: day.id, now: now)
        var session = try XCTUnwrap(data.activeSession)
        session.exercises[0].sets[0].weight = 65; session.exercises[0].sets[0].reps = 12; session.exercises[0].sets[0].completedAt = now
        session.exercises[0].sets[1].skipped = true
        let work = data.plannedWork(session: session, now: now)
        XCTAssertEqual(work.muscles["Upper Back"]?.direct, 2)
        XCTAssertEqual(work.volume, 780 + 600)

        // Unweighed, with no body weight logged: sets but no volume.
        data.variants[0].workingWeight = 0
        let unweighed = try XCTUnwrap(data.plannedWork(day: day.id, now: now))
        XCTAssertEqual(unweighed.sets(includeSecondary: false), 3)
        XCTAssertNil(unweighed.volume)
        XCTAssertNil(data.plannedWork(day: UUID(), now: now))
    }

    func testSaveToPlanAfterSwappingAwayAndBackKeepsEverySetInOrder() throws {
        for saveAll in [false, true] {
            let bench = Exercise(name: "Bench press")
            let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
            var plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
            plan.sets[1].weightOverride = 110
            var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
            // Back on the bench, the sets still to do are the plan's second and third, the second at its own weight.
            let back = data.activeSession!.exercises[0]
            XCTAssertEqual(back.sets.map(\.plan.id), plan.sets.map(\.id))
            XCTAssertEqual(back.sets.map(\.weight), [100, 110, 110])
            if saveAll { try data.saveSessionPlans() } else { try data.saveSessionPlan(back.id) }
            let saved = try XCTUnwrap(data.variant(plan.id))
            XCTAssertEqual(saved.sets.map(\.id), plan.sets.map(\.id))
            XCTAssertEqual(saved.sets.map(\.reps), [5, 6, 7])
            XCTAssertEqual(saved.resolvedWeights, [100, 110, 110])
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testSwappingAwayAndBackWorksADropOutFromTheSetBeforeIt() throws {
        let bench = Exercise(name: "Bench press")
        let machine = Exercise(name: "Machine press", equipment: "Machine")
        var held = SetPlan(); held.weightOverride = 125
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, rounding: 2.5,
                           sets: [SetPlan(), held, SetPlan(kind: .drop, load: .percent, percent: 80)])
        var (data, day) = oneDayLibrary([bench, machine], [plan])
        try data.start(routineID: day.id)
        let started = data.activeSession!.exercises[0]
        XCTAssertEqual(started.sets.map(\.weight), [100, 125, 100])
        try data.substitute(sessionExerciseID: started.id, with: machine.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: bench.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 125, 100])
    }

    func testSwappingBackAfterLoggingASetOutOfOrderGivesEachSetOfThePlanOnce() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[1].id)
        try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        // The second set was done before the swap, so the bench is back for the first and the third, around it.
        let back = data.activeSession!.exercises[0]
        XCTAssertEqual(data.activeSession!.exercises.count, 1)
        XCTAssertEqual(back.sets.map(\.plan.id), plan.sets.map(\.id))
        XCTAssertEqual(back.sets.map { $0.completedAt != nil }, [false, true, false])
        try data.saveSessionPlan(back.id)
        XCTAssertEqual(data.variant(plan.id)?.sets.map(\.id), plan.sets.map(\.id))
        XCTAssertNoThrow(try data.validated())
    }

    func testAnExerciseSwappedAwayAndBackAfterASetDoneOutOfOrderIsSavedAndWorkedInThePlansOrder() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        var top = SetPlan(reps: 3); top.weightOverride = 120
        let drop = SetPlan(kind: .drop, load: .percent, percent: 80)
        var second = drop; second.id = UUID()
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, rounding: 2.5, sets: [SetPlan(reps: 8), drop, top, second])
        for onSubstitute in [false, true] {
            var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            // The top set is logged first, then the bench is swapped away and back.
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[2].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            if onSubstitute {
                // The first set is done on dumbbells.
                let substitute = data.activeSession!.exercises[1]
                try data.setLoggedWeight(40, exerciseID: substitute.id, setID: substitute.sets[0].id)
                try data.toggleSet(exerciseID: substitute.id, setID: substitute.sets[0].id)
            }
            try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
            let back = data.activeSession!.exercises[0]
            XCTAssertEqual(back.id, planned.id)
            // Each drop follows the set before it in the plan: the first is 80% of 100, not of the top set done
            // before the swap, and the second 80% of that top set.
            XCTAssertEqual(back.sets.map(\.weight), onSubstitute ? [80, 120, 95] : [100, 80, 120, 95])
            try data.saveSessionPlan(back.id)
            let saved = try XCTUnwrap(data.variant(plan.id))
            XCTAssertEqual(saved.sets.map(\.id), plan.sets.map(\.id))
            XCTAssertEqual(saved.sets.map(\.reps), [8, 8, 3, 8])
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testSaveToPlanAfterSwappingAwayAndBackKeepsTheSetDoneOnTheSubstitute() throws {
        for saveAll in [false, true] {
            let bench = Exercise(name: "Bench press")
            let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
            let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
            var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            let substitute = data.activeSession!.exercises[1]
            try data.setLoggedWeight(30, exerciseID: substitute.id, setID: substitute.sets[0].id)
            try data.toggleSet(exerciseID: substitute.id, setID: substitute.sets[0].id)
            try data.substitute(sessionExerciseID: substitute.id, with: bench.id, future: false)
            XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.id), [plan.sets[0].id, plan.sets[2].id])
            if saveAll { try data.saveSessionPlans() } else { try data.saveSessionPlan(planned.id) }
            // The second set, done on dumbbells, stays in the bench plan as it was.
            let saved = try XCTUnwrap(data.variant(plan.id))
            XCTAssertEqual(saved.sets.map(\.id), plan.sets.map(\.id))
            XCTAssertEqual(saved.sets.map(\.reps), [5, 6, 7])
            // The dumbbell plan keeps the first and third sets, which the bench stood in for.
            if saveAll { XCTAssertEqual(data.variant(substitute.variantID)?.sets.count, 3) }
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testAnExerciseSwappedBackWorksADropFromTheSetsDoneBeforeTheSwap() throws {
        let bench = Exercise(name: "Bench press")
        let machine = Exercise(name: "Machine press", equipment: "Machine")
        var held = SetPlan(); held.weightOverride = 125
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, rounding: 2.5,
                           sets: [SetPlan(), held, SetPlan(kind: .drop, load: .percent, percent: 80)])
        var (data, day) = oneDayLibrary([bench, machine], [plan])
        try data.start(routineID: day.id)
        let started = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: started.id, setID: started.sets[0].id)
        try data.toggleSet(exerciseID: started.id, setID: started.sets[1].id)
        try data.substitute(sessionExerciseID: started.id, with: machine.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        // 80% of the 125 done before the swap, not of the working weight.
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [started.id])
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 125, 100])
        // A correction to that set reaches the drop.
        try data.setLoggedWeight(130, exerciseID: started.id, setID: started.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 130, 102.5])
    }

    func testFinishCarriesEveryWeightDoneOnAnExerciseSwappedAwayAndBack() throws {
        let bench = Exercise(name: "Bench press")
        let machine = Exercise(name: "Machine press", equipment: "Machine")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, rounding: 2.5)
        var (data, day) = oneDayLibrary([bench, machine], [plan])
        try data.start(routineID: day.id)
        let started = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: started.id, setID: started.sets[0].id)
        try data.substitute(sessionExerciseID: started.id, with: machine.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        let back = data.activeSession!.exercises[0]
        try data.setLoggedWeight(105, exerciseID: back.id, setID: back.sets[1].id)
        for set in back.sets.dropFirst() { try data.toggleSet(exerciseID: back.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [100, 105, 105])
    }

    func testASwapBackRejoinsTheCardTheExerciseLeft() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let row = Exercise(name: "Row")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
        let rowPlan = Variant(exerciseID: row.id, label: "Pull", workingWeight: 60)
        for onSubstitute in [false, true] {
            var (data, day) = oneDayLibrary([bench, dumbbell, row], [plan, rowPlan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            let substitute = data.activeSession!.exercises[1]
            if onSubstitute {
                try data.setLoggedWeight(30, exerciseID: substitute.id, setID: substitute.sets[0].id)
                try data.toggleSet(exerciseID: substitute.id, setID: substitute.sets[0].id)
            }
            try data.substitute(sessionExerciseID: substitute.id, with: bench.id, future: false)
            // The bench is one card again, the one it left, open with the plan's sets still to do. The set done on
            // dumbbells stays on its own card, below it, as the cards stood.
            let exercises = data.activeSession!.exercises
            XCTAssertEqual(exercises.map(\.exerciseID), onSubstitute ? [bench.id, dumbbell.id, row.id] : [bench.id, row.id])
            XCTAssertEqual(exercises[0].id, planned.id)
            XCTAssertEqual(exercises[0].sets.map(\.plan.id), onSubstitute ? [plan.sets[0].id, plan.sets[2].id] : plan.sets.map(\.id))
            XCTAssertEqual(exercises[0].sets.first?.id, planned.sets[0].id)
            XCTAssertEqual(exercises.filter { $0.collapsed != true }.map(\.id), [planned.id])
            if onSubstitute { XCTAssertEqual(exercises[1].sets.map(\.id), [substitute.sets[0].id]) }
            XCTAssertNoThrow(try data.validated())
        }
    }

    func testASwapBackOfAnExerciseAddedTodayRejoinsItsCard() throws {
        let bench = Exercise(name: "Bench press")
        let curl = Exercise(name: "Curl")
        let hammer = Exercise(name: "Hammer curl")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
        var (data, day) = oneDayLibrary([bench, curl, hammer], [plan])
        try data.start(routineID: day.id)
        // The curl is added twice. The first is done once, swapped for hammer curls, done once more, and swapped back.
        try data.addExercisesToSession([curl.id, curl.id])
        let planned = data.activeSession!.exercises[0], added = data.activeSession!.exercises[1], copy = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.substitute(sessionExerciseID: added.id, with: hammer.id, future: false)
        let swapped = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: swapped.id, setID: swapped.sets[0].id)
        try data.substitute(sessionExerciseID: swapped.id, with: curl.id, future: false)
        // The curl is back on the card it was added on; the copy added after it stays a card of its own.
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [planned.id, added.id, swapped.id, copy.id])
        XCTAssertEqual(data.activeSession!.exercises[1].sets.count, added.sets.count - 1)
        XCTAssertEqual(data.activeSession!.exercises[3].sets, copy.sets)
        // Swapped away again, the curl's sets still to do join the hammer curl card.
        try data.substitute(sessionExerciseID: added.id, with: hammer.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [planned.id, added.id, swapped.id, copy.id])
        // Saved to the day, the exercise takes one place in it, and its cards stay one exercise.
        try data.saveSessionPlan(swapped.id)
        XCTAssertEqual(data.routines[0].slots.count, 2)
        try data.substitute(sessionExerciseID: swapped.id, with: curl.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [planned.id, added.id, swapped.id, copy.id])
        XCTAssertNoThrow(try data.validated())
    }

    func testTwoCopiesOfAnAddedExerciseOpenAndCloseApart() throws {
        let bench = Exercise(name: "Bench press")
        let curl = Exercise(name: "Curl")
        var (data, day) = oneDayLibrary([bench, curl], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        try data.start(routineID: day.id)
        try data.addExercisesToSession([curl.id, curl.id])
        let planned = data.activeSession!.exercises[0], first = data.activeSession!.exercises[1], copy = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        for set in first.sets { try data.toggleSet(exerciseID: first.id, setID: set.id) }
        // The first copy is done; opening the second closes it, as it is not the sets done before a swap.
        data.setExerciseExpanded(copy.id, expanded: true, focus: true)
        XCTAssertEqual(data.activeSession!.exercises.filter { $0.collapsed != true }.map(\.id), [copy.id])
    }

    func testAnUndoOnOneCopyOfAnAddedExerciseIsNotRefusedForASetAddedToTheOther() throws {
        let bench = Exercise(name: "Bench press")
        let curl = Exercise(name: "Curl")
        var (data, day) = oneDayLibrary([bench, curl], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        try data.start(routineID: day.id)
        try data.addExercisesToSession([curl.id, curl.id])
        let first = data.activeSession!.exercises[1], copy = data.activeSession!.exercises[2]
        // The first copy's last set to do is skipped, then a set is added to the other copy.
        for set in first.sets.dropLast() { try data.toggleSet(exerciseID: first.id, setID: set.id) }
        let before = data.activeSession!
        data.skipSessionSet(exerciseID: first.id, setID: first.sets.last!.id)
        let after = data.activeSession!
        let added = try data.addSessionSet(to: copy.id)
        // The skip still comes back off, and the set added stays.
        try data.undoSessionChange(from: before, to: after, restBefore: data.restDeadline, restAfter: data.restDeadline)
        XCTAssertEqual(data.activeSession!.exercises.first { $0.id == first.id }?.sets.last?.skipped, nil)
        XCTAssertTrue(data.activeSession!.exercises.contains { $0.sets.contains { $0.id == added } })
    }

    func testAnAddedExerciseSwappedWithSetsDoneIsOneMemberOfItsSuperset() throws {
        let curl = Exercise(name: "Curl")
        let hammer = Exercise(name: "Hammer curl")
        let pushdown = Exercise(name: "Pushdown")
        let bench = Exercise(name: "Bench press")
        var (data, day) = oneDayLibrary([bench, curl, hammer, pushdown], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        try data.start(routineID: day.id)
        try data.addExercisesToSession([curl.id, pushdown.id])
        let added = data.activeSession!.exercises[1], partner = data.activeSession!.exercises[2]
        try data.linkSessionExercises([added.id, partner.id], rest: 90)
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.substitute(sessionExerciseID: added.id, with: hammer.id, future: false)
        // The curls done and the hammer curls swapped in for the rest are one exercise of the superset, not two.
        XCTAssertEqual(data.activeSession!.exercises.count, 4)
        XCTAssertEqual(data.activeSession!.linkTitle(for: added.id), "Superset")
    }

    func testACrossTypeSwapAndBackBringsBackOnlyTheSetsStillToDo() throws {
        let squat = Exercise(name: "Squat", equipment: "Barbell")
        let air = Exercise(name: "Air squat", equipment: "Bodyweight", mode: .bodyweight)
        let plan = Variant(exerciseID: squat.id, label: "Legs", workingWeight: 100, sets: [SetPlan(reps: 5, repCeiling: nil), SetPlan(reps: 5, repCeiling: nil)])
        var (data, day) = oneDayLibrary([squat, air], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: air.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: squat.id, future: false)
        // Back on the bar, the set done and the one still to do, each of the plan's sets once.
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [planned.id])
        let back = try XCTUnwrap(data.activeSession!.exercises.last)
        XCTAssertEqual(back.sets.map(\.plan.id), plan.sets.map(\.id))
        XCTAssertEqual(back.sets.map { $0.completedAt != nil }, [true, false])
        // Saved to the plan, with the second set then done at 110, each set carries the weight it was done at.
        let second = try XCTUnwrap(back.sets.last)
        try data.saveSessionPlan(back.id)
        try data.setLoggedWeight(110, exerciseID: back.id, setID: second.id)
        try data.toggleSet(exerciseID: back.id, setID: second.id)
        try data.finish()
        XCTAssertEqual(data.variant(plan.id)?.resolvedWeights, [100, 110])
    }

    func testACrossTypeSwapBackLeavesOutTheSetsDoneOnAnotherExercise() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let bike = Exercise(name: "Bike", mode: .cardio)
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: (0..<4).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        var (data, day) = oneDayLibrary([bench, dumbbell, bike], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
        let swapped = data.activeSession!.exercises[1]
        try data.toggleSet(exerciseID: swapped.id, setID: swapped.sets[0].id)
        try data.substitute(sessionExerciseID: swapped.id, with: bike.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[2].id, with: bench.id, future: false)
        // One set on the bench and one on dumbbells were done, so the bench comes back with the plan's last two.
        let back = try XCTUnwrap(data.activeSession!.exercises.first { $0.id == planned.id })
        XCTAssertEqual(back.sets.map(\.plan.id), [plan.sets[0].id, plan.sets[2].id, plan.sets[3].id])
        XCTAssertEqual(data.activeSession!.exercises.map(\.exerciseID), [bench.id, dumbbell.id])
    }

    func testSaveAllAfterASwapSavesTheExerciseTheSwapsEndedOn() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let row = Exercise(name: "Row")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        let rowPlan = Variant(exerciseID: row.id, label: "Pull", workingWeight: 60)
        for swapBack in [true, false] {
            var (data, day) = oneDayLibrary([bench, dumbbell, row], [plan, rowPlan])
            try data.start(routineID: day.id)
            let planned = data.activeSession!.exercises[0]
            try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
            try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
            let swapped = data.activeSession!.exercises[1]
            try data.toggleSet(exerciseID: swapped.id, setID: swapped.sets[0].id)
            if swapBack { try data.substitute(sessionExerciseID: swapped.id, with: bench.id, future: false) }
            // The day keeps the exercise the bench's place was last swapped to, whichever card is lower.
            try data.saveSessionPlans()
            XCTAssertEqual(data.routines[0].slots.map(\.variantID), [swapBack ? plan.id : swapped.variantID, rowPlan.id])
        }
    }

    func testSaveAllKeepsTheExerciseASwapBackWentToWhenItBroughtNoSets() throws {
        let pullUp = Exercise(name: "Pull-up", equipment: "Bodyweight", mode: .bodyweight)
        let machine = Exercise(name: "Machine pull-up", equipment: "Machine")
        let plan = Variant(exerciseID: pullUp.id, label: "Pull", sets: (0..<3).map { _ in SetPlan(load: .none, reps: 8, repCeiling: nil) })
        var (data, day) = oneDayLibrary([pullUp, machine], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        // Two machine sets stand in for the pull-ups' other two, so the swap back brings no set to do.
        let swapped = try XCTUnwrap(data.substitute(sessionExerciseID: planned.id, with: machine.id, future: false))
        for set in data.activeSession!.exercises[1].sets.prefix(2) { try data.toggleSet(exerciseID: swapped, setID: set.id) }
        let back = try data.substitute(sessionExerciseID: swapped, with: pullUp.id, future: false)
        XCTAssertEqual(back, planned.id)
        XCTAssertFalse(data.activeSession!.exercises.contains { $0.sets.contains { $0.completedAt == nil } })
        XCTAssertEqual(data.activeSession!.currentCard(of: swapped)?.id, planned.id)
        try data.saveSessionPlans()
        XCTAssertEqual(data.routines[0].slots.map(\.variantID), [plan.id])
    }

    func testPlanChangesListEachExerciseOnceAsTheExerciseItEndedAs() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell press")
        let machine = Exercise(name: "Machine press")
        let curl = Exercise(name: "Curl")
        let hammer = Exercise(name: "Hammer curl")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
        var (data, day) = oneDayLibrary([bench, dumbbell, machine, curl, hammer], [plan])
        try data.start(routineID: day.id)
        try data.addExerciseToSession(curl.id)
        let planned = data.activeSession!.exercises[0], added = data.activeSession!.exercises[1]
        // The planned press is swapped twice with a set done before each swap; the added curls once.
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        let first = try XCTUnwrap(data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false))
        let card = try XCTUnwrap(data.activeSession!.exercises.first { $0.id == first })
        try data.toggleSet(exerciseID: first, setID: card.sets[0].id)
        try data.substitute(sessionExerciseID: first, with: machine.id, future: false)
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.substitute(sessionExerciseID: added.id, with: hammer.id, future: false)
        let changes = data.activeSession!.planChanges
        XCTAssertEqual(changes.added, [hammer.name])
        XCTAssertEqual(changes.swapped.map(\.name), [machine.name])
        XCTAssertEqual(changes.swapped.map(\.from), [bench.name])
        XCTAssertEqual(changes.removed, [])
    }

    func testUndoingARemoveAfterAnotherChangeLeavesOneCardMarkedAsThePlacesLastSwap() throws {
        let bench = Exercise(name: "Bench press"), machine = Exercise(name: "Machine press"), cable = Exercise(name: "Cable press")
        let row = Exercise(name: "Row")
        let plans = [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100), Variant(exerciseID: row.id, label: "Pull", workingWeight: 60)]
        var (data, day) = oneDayLibrary([bench, machine, cable, row], plans)
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0], rowCard = data.activeSession!.exercises[1]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        let machineCard = try XCTUnwrap(data.substitute(sessionExerciseID: planned.id, with: machine.id, future: false))
        let machineSet = try XCTUnwrap(data.activeSession!.exercises.first { $0.id == machineCard }?.sets.first)
        try data.toggleSet(exerciseID: machineCard, setID: machineSet.id)
        let cableCard = try XCTUnwrap(data.substitute(sessionExerciseID: machineCard, with: cable.id, future: false))
        let before = data.activeSession!
        data.removeSessionExercise(cableCard)
        let after = data.activeSession!
        // Another change first, so Undo takes the removal back on its own instead of stepping back.
        try data.toggleSet(exerciseID: rowCard.id, setID: rowCard.sets[0].id)
        data.undoSessionChange(from: before, to: after)
        let session = data.activeSession!
        XCTAssertEqual(session.exercises.filter { $0.lastSwappedTo == true }.map(\.id), [cableCard])
        let place = try XCTUnwrap(session.exercises.firstIndex { $0.id == planned.id })
        XCTAssertEqual(session.exercises[session.currentCard(inPlaceOf: place)].id, cableCard)
    }

    func testARemovalCantBeUndoneOnceItsPlaceWasSwappedAgain() throws {
        let bench = Exercise(name: "Bench press"), machine = Exercise(name: "Machine press"), cable = Exercise(name: "Cable press")
        let dumbbell = Exercise(name: "Dumbbell press")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
        var (data, day) = oneDayLibrary([bench, machine, cable, dumbbell], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        let machineCard = try XCTUnwrap(data.substitute(sessionExerciseID: planned.id, with: machine.id, future: false))
        let machineSet = try XCTUnwrap(data.activeSession!.exercises.first { $0.id == machineCard }?.sets.first)
        try data.toggleSet(exerciseID: machineCard, setID: machineSet.id)
        let cableCard = try XCTUnwrap(data.substitute(sessionExerciseID: machineCard, with: cable.id, future: false))
        let before = data.activeSession!
        data.removeSessionExercise(cableCard)
        let after = data.activeSession!
        // A set added to the machine press, then swapped to dumbbells: the place has a card the removal never saw.
        try data.addSessionSet(to: machineCard)
        try data.substitute(sessionExerciseID: machineCard, with: dumbbell.id, future: false)
        let swapped = data.activeSession!
        XCTAssertThrowsError(try data.undoSessionChange(from: before, to: after, restBefore: data.restDeadline, restAfter: data.restDeadline))
        XCTAssertEqual(data.activeSession, swapped)
    }

    func testAPlaceGivenADaysSlotStaysOnePlace() throws {
        let curl = Exercise(name: "Curl"), hammer = Exercise(name: "Hammer curl")
        let curls = Variant(exerciseID: curl.id, label: "Arms"), hammers = Variant(exerciseID: hammer.id, label: "Arms")
        var session = Session(routineID: UUID(), name: "Arms")
        let first = SessionExercise(variant: curls, exercise: curl)
        var swapped = SessionExercise(variant: hammers, exercise: hammer)
        swapped.addedCardID = first.id
        session.exercises = [first, swapped]
        let slots = [(track: curls.id, slot: UUID()), (track: hammers.id, slot: UUID())]
        session.takeSlots(slots)
        XCTAssertEqual(Set(session.exercises.map(\.place)), [slots[0].slot])
        XCTAssertEqual(session.planChanges.added, [])
    }

    func testAFinishedWorkoutKeepsTheExerciseEachPlaceEndedAsThroughHistoryEdits() throws {
        let bench = Exercise(name: "Bench press"), dumbbell = Exercise(name: "Dumbbell press"), machine = Exercise(name: "Machine press")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
        let (library, day) = oneDayLibrary([bench, dumbbell, machine], [plan])
        /// Logs a set on the place's current card, then swaps it to each of `chain` in turn, logging a set after each
        /// swap and every set left on the last card, and finishes.
        func finished(swapping chain: [Exercise]) throws -> TrainingData {
            var data = library
            try data.start(routineID: day.id)
            var card = data.activeSession!.exercises[0].id
            func log(all: Bool) throws {
                let sets = data.activeSession!.exercises.first { $0.id == card }!.sets.filter { $0.completedAt == nil }
                for set in all ? sets : Array(sets.prefix(1)) { try data.toggleSet(exerciseID: card, setID: set.id) }
            }
            for exercise in chain {
                try log(all: false)
                card = try XCTUnwrap(data.substitute(sessionExerciseID: card, with: exercise.id, future: false))
            }
            try log(all: true)
            try data.finish()
            return data
        }
        func swaps(_ data: TrainingData) -> [String] { data.sessions.last!.planChanges.swapped.map { "\($0.from) for \($0.name)" } }
        func card(_ exercise: Exercise, in data: TrainingData) -> SessionExercise { data.sessions.last!.exercises.first { $0.exerciseID == exercise.id }! }

        // Add Set and the Completed toggle time a set at the workout's end, after every set of the card it ended as.
        var data = try finished(swapping: [machine])
        let id = data.sessions.last!.id, benchCard = card(bench, in: data)
        XCTAssertEqual(swaps(data), ["Bench press for Machine press"])
        data.editSavedSession(id) { _ = $0.addSet(to: benchCard.id) }
        XCTAssertEqual(swaps(data), ["Bench press for Machine press"])
        data.editSavedSession(id) { session in
            let end = session.endedAt
            session.exercises[0].sets[0].completedAt = nil; session.exercises[0].sets[0].skipped = true
            session.exercises[0].sets[0].completedAt = end; session.exercises[0].sets[0].skipped = nil
        }
        XCTAssertEqual(swaps(data), ["Bench press for Machine press"])

        // Swapped there and back, the workout ended as planned, whatever is added to the card it left.
        data = try finished(swapping: [machine, bench])
        XCTAssertEqual(swaps(data), [])
        data.editSavedSession(data.sessions.last!.id) { [machineCard = card(machine, in: data)] in _ = $0.addSet(to: machineCard.id) }
        XCTAssertEqual(swaps(data), [])

        // Taking out the card it ended as leaves the card swapped to before it, which set times then do not change,
        // and putting it back restores the swap it ended with.
        data = try finished(swapping: [dumbbell, machine])
        XCTAssertEqual(swaps(data), ["Bench press for Machine press"])
        var session = data.sessions.last!
        let removed = try XCTUnwrap(session.removeExercise(card(machine, in: data).id))
        XCTAssertEqual(session.planChanges.swapped.map(\.name), [dumbbell.name])
        session.addSet(to: card(bench, in: data).id)
        XCTAssertEqual(session.planChanges.swapped.map(\.name), [dumbbell.name])
        session.restoreExercise(removed.item, at: removed.index)
        XCTAssertEqual(session.planChanges.swapped.map(\.name), [machine.name])
        // Kept through a save and reload.
        XCTAssertEqual(swaps(try LocalRepository.decode(LocalRepository.encode(data))), ["Bench press for Machine press"])
    }

    func testSaveAllPutsAnAddedExerciseSwappedBackWhereItsFirstCardIs() throws {
        let bench = Exercise(name: "Bench press")
        let row = Exercise(name: "Row")
        let curl = Exercise(name: "Curl")
        let hammer = Exercise(name: "Hammer curl")
        let plans = [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100), Variant(exerciseID: row.id, label: "Pull", workingWeight: 60)]
        var (data, day) = oneDayLibrary([bench, row, curl, hammer], plans)
        try data.start(routineID: day.id)
        try data.addExerciseToSession(curl.id)
        let planned = data.activeSession!.exercises[0], rowCard = data.activeSession!.exercises[1], added = data.activeSession!.exercises[2]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.toggleSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.substitute(sessionExerciseID: added.id, with: hammer.id, future: false)
        let swapped = try XCTUnwrap(data.activeSession!.exercises.first { $0.exerciseID == hammer.id })
        try data.toggleSet(exerciseID: swapped.id, setID: swapped.sets[0].id)
        // The row is moved between the curls and the hammer curls, and the hammer curls are swapped back to curls.
        data.moveSessionExercise(rowCard.id, relativeTo: swapped.id)
        try data.substitute(sessionExerciseID: swapped.id, with: curl.id, future: false)
        XCTAssertEqual(data.activeSession!.exercises.map(\.id), [planned.id, added.id, rowCard.id, swapped.id])
        // Saved, the curls take one place in the day, where their first card is.
        try data.saveSessionPlans()
        XCTAssertEqual(data.routines[0].slots.map(\.variantID), [plans[0].id, added.variantID, plans[1].id])
    }

    func testPreviousAndAutomaticRepsCarryOnAcrossASwapBack() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 60, sets: (0..<3).map { _ in SetPlan(reps: 8, repCeiling: 12) })
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // Checks the set in the plan's place `planID` with last time's set in its place, as the workout screen does.
        func check(_ planID: UUID, at time: Date) throws {
            let card = try XCTUnwrap(data.activeSession?.exercises.first { $0.sets.contains { $0.plan.id == planID } })
            let set = try XCTUnwrap(card.sets.first { $0.plan.id == planID })
            try data.toggleSet(exerciseID: card.id, setID: set.id, now: time, previous: PreviousSets(sessions: data.sessions).set(matching: set, in: card))
        }
        try data.start(routineID: day.id, now: now)
        let first = data.activeSession!.exercises[0]
        for (set, count) in zip(first.sets, [12.0, 10, 8]) {
            try data.setLoggedReps(count, exerciseID: first.id, setID: set.id)
            try data.toggleSet(exerciseID: first.id, setID: set.id, now: now + 60)
        }
        try data.finish(now: now + 600)
        // Next time the first set is done, then the bench is swapped for dumbbells and back.
        let next = now + 86400
        try data.start(routineID: day.id, now: next)
        try check(plan.sets[0].id, at: next + 60)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        try check(plan.sets[1].id, at: next + 120)
        try check(plan.sets[2].id, at: next + 180)
        // Each set takes the count done in its own place last time.
        XCTAssertEqual(data.activeSession!.exercises.flatMap(\.sets).map(\.repCount), [12, 10, 8])
        try data.finish(now: next + 600)
        // The workout after reads every set of it as last time's.
        try data.start(routineID: day.id, now: next + 86400)
        let third = data.activeSession!.exercises[0], lookup = PreviousSets(sessions: data.sessions)
        XCTAssertEqual(third.sets.map { lookup.set(matching: $0, in: third)?.repCount }, [12, 10, 8])
    }

    func testCorrectingALoggedWeightAfterASwapBackReachesTheSetsStillToDo() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        // The set done before the swap is corrected, and the untouched sets still to do follow it.
        try data.setLoggedWeight(110, exerciseID: planned.id, setID: planned.sets[0].id)
        XCTAssertEqual(data.activeSession!.exercises.flatMap(\.sets).map(\.weight), [110, 110, 110])
    }

    func testAddSetAfterADropOnAnExerciseSwappedBackRepeatsTheSetTheDropCameOff() throws {
        let bench = Exercise(name: "Bench press")
        let machine = Exercise(name: "Machine press", equipment: "Machine")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 125, rounding: 2.5,
                           sets: [SetPlan(reps: 5, repCeiling: nil), SetPlan(kind: .drop, load: .percent, percent: 80, reps: 10, repCeiling: nil)])
        var (data, day) = oneDayLibrary([bench, machine], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: machine.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        let back = try XCTUnwrap(data.activeSession!.exercises.last { $0.exerciseID == bench.id })
        let added = try data.addSessionSet(to: back.id)
        let set = try XCTUnwrap(data.activeSession!.exercises.flatMap(\.sets).first { $0.id == added })
        XCTAssertEqual(set.plan.kind, .working)
        XCTAssertEqual(set.weight, 125)
        XCTAssertEqual(set.reps, 5)
    }

    func testAWorkoutAnEarlierBuildSplitIsOneCardAgainWhenRead() throws {
        let bench = Exercise(name: "Bench press")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
        var (data, day) = oneDayLibrary([bench], [plan])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // A finished workout as an earlier build saved it after a swap away and back: the first set on one card and
        // the other two on a card below it.
        try data.start(routineID: day.id, now: now)
        let done = data.activeSession!.exercises[0]
        for set in done.sets { try data.toggleSet(exerciseID: done.id, setID: set.id, now: now + 60) }
        try data.finish(now: now + 600)
        var rest = data.sessions[0].exercises[0]
        rest.id = UUID(); rest.sets.removeFirst()
        data.sessions[0].exercises[0].sets.removeLast(2)
        data.sessions[0].exercises.append(rest)
        // A running workout Build 46 split after the second set was done first: that set on one card, and on the card
        // below it the first and third, the first under the second's plan id.
        try data.start(routineID: day.id, now: now + 86400)
        let running = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: running.id, setID: running.sets[1].id, now: now + 86460)
        var back = data.activeSession!.exercises[0]
        back.id = UUID(); back.sets = [back.sets[0], back.sets[2]]
        back.sets[0].plan.id = plan.sets[1].id
        data.activeSession!.exercises[0].sets = [data.activeSession!.exercises[0].sets[1]]
        data.activeSession!.exercises.append(back)

        let saved = try LocalRepository.encode(data)
        // The library is joined each time it is read until it is saved again, so every read must join it the same way.
        XCTAssertEqual(try LocalRepository.decode(saved), try LocalRepository.decode(saved))
        data = try LocalRepository.decode(saved)
        // Each is one card again, its sets in the plan's order; the repeated plan id becomes a set of its own.
        XCTAssertEqual(data.sessions[0].exercises.count, 1)
        XCTAssertEqual(data.sessions[0].exercises[0].sets.map(\.id), done.sets.map(\.id))
        let joined = try XCTUnwrap(data.activeSession?.exercises)
        XCTAssertEqual(joined.count, 1)
        XCTAssertEqual(joined[0].sets.map(\.id), [running.sets[1].id, back.sets[0].id, back.sets[1].id])
        XCTAssertEqual(Set(joined[0].sets.map(\.plan.id)).count, 3)
        XCTAssertEqual(joined[0].sets.map(\.plan.id).first, plan.sets[1].id)
        // Last time's sets are read in their places, and the plan saves each set once.
        let lookup = PreviousSets(sessions: data.sessions)
        XCTAssertEqual(joined[0].sets.map { lookup.set(matching: $0, in: joined[0])?.id }, done.sets.map(\.id))
        try data.saveSessionPlan(joined[0].id)
        XCTAssertEqual(data.variant(plan.id)?.sets.count, 3)
        XCTAssertNoThrow(try data.validated())
    }

    func testAWorkoutAnEarlierBuildSplitIsOneCardAgainAfterASyncAndEveryDeviceJoinsItAlike() throws {
        let bench = Exercise(name: "Bench press")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
        var (data, day) = oneDayLibrary([bench], [plan])
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // A finished workout as Build 46 synced it after the second set was done first and the bench swapped away and
        // back: that set on one card, and on the card below it the first and third, the first under the second's plan id.
        try data.start(routineID: day.id, now: now)
        let done = data.activeSession!.exercises[0]
        for set in done.sets { try data.toggleSet(exerciseID: done.id, setID: set.id, now: now + 60) }
        try data.finish(now: now + 600)
        var rest = data.sessions[0].exercises[0]
        rest.id = UUID(); rest.sets = [rest.sets[0], rest.sets[2]]
        rest.sets[0].plan.id = plan.sets[1].id
        data.sessions[0].exercises[0].sets = [data.sessions[0].exercises[0].sets[1]]
        data.sessions[0].exercises.append(rest)
        var sent = DeviceSyncState(); try sent.capture(data)
        let replica = try DeviceSyncState.decode(sent.encoded())
        // Two devices merge it, one of them twice. Each reads one card, and all read the same library.
        var phone = DeviceSyncState(), ipad = DeviceSyncState()
        let onPhone = try phone.merge([replica], into: TrainingData())
        let onIPad = try ipad.merge([replica], into: TrainingData())
        XCTAssertEqual(onPhone.sessions[0].exercises.count, 1)
        XCTAssertEqual(onPhone.sessions[0].exercises[0].sets.map(\.id), [done.sets[1].id, done.sets[0].id, done.sets[2].id])
        XCTAssertEqual(Set(onPhone.sessions[0].exercises[0].sets.map(\.plan.id)).count, 3)
        XCTAssertEqual(onPhone, onIPad)
        XCTAssertEqual(try phone.merge([replica], into: onPhone), onPhone)
    }

    func testUndoingAPinPutsTodaysNoteBackAndKeepsEditsMadeSince() throws {
        var data = TrainingData.starter()
        let variantID = data.routines[0].slots[0].variantID
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let before = try XCTUnwrap(data.variant(variantID)?.notes)
        data.activeSession!.exercises[0].notes = "Seat 4"
        data.pinSessionNote(item.id)
        let pinned = try XCTUnwrap(data.variant(variantID)?.notes)
        // A note written after the pin stays, under the one the undo puts back.
        data.activeSession!.exercises[0].notes = "Elbow sore"
        try data.undoPin(variantID: variantID, before: before, pinned: pinned, today: "Seat 4", exerciseID: item.id)
        XCTAssertEqual(data.variant(variantID)?.notes, before)
        XCTAssertEqual(data.activeSession!.exercises[0].recurringNotes, before)
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Seat 4\nElbow sore")
        // A pinned note edited since the pin, as in the day editor, keeps the edit.
        data.pinSessionNote(item.id)
        let again = try XCTUnwrap(data.variant(variantID)?.notes)
        data.setPinnedNote("Pause at the bottom", variantID: variantID)
        try data.undoPin(variantID: variantID, before: before, pinned: again, today: "Seat 4\nElbow sore", exerciseID: item.id)
        XCTAssertEqual(data.variant(variantID)?.notes, "Pause at the bottom")
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Seat 4\nElbow sore")
    }

    func testUndoingAPinAfterTheExerciseWasSwappedKeepsThePinnedNote() throws {
        var data = TrainingData.starter()
        let variantID = data.routines[0].slots[0].variantID
        let other = try XCTUnwrap(data.exercises.first { $0.id != data.variant(variantID)?.exerciseID && $0.mode == .strength })
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        let before = try XCTUnwrap(data.variant(variantID)?.notes)
        data.activeSession!.exercises[0].notes = "Seat 4"
        data.pinSessionNote(item.id)
        let pinned = try XCTUnwrap(data.variant(variantID)?.notes)
        // Swapped before a set was logged, the exercise has a new card, and today's note has no field to go back to.
        try data.substitute(sessionExerciseID: item.id, with: other.id, future: false)
        XCTAssertThrowsError(try data.undoPin(variantID: variantID, before: before, pinned: pinned, today: "Seat 4", exerciseID: item.id))
        XCTAssertEqual(data.variant(variantID)?.notes, pinned)
    }

    func testUnpinningMovesThePinnedNoteIntoTodaysNoteAndTheUndoPinsItAgain() throws {
        var data = TrainingData.starter()
        let variantID = data.routines[0].slots[0].variantID
        data.setPinnedNote("Seat 4", variantID: variantID)
        try data.start(routineID: data.routines[0].id)
        let item = data.activeSession!.exercises[0]
        XCTAssertEqual(item.recurringNotes, "Seat 4")
        data.activeSession!.exercises[0].notes = "Elbow sore"
        data.unpinSessionNote(item.id)
        // The pinned text goes under what today's note already says, and the plan keeps no pinned note.
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Elbow sore\nSeat 4")
        XCTAssertEqual(data.variant(variantID)?.notes, "")
        XCTAssertEqual(data.activeSession!.exercises[0].recurringNotes, "")
        data.undoUnpin(variantID: variantID, pinned: "Seat 4", before: "Elbow sore", after: "Elbow sore\nSeat 4", exerciseID: item.id)
        XCTAssertEqual(data.variant(variantID)?.notes, "Seat 4")
        XCTAssertEqual(data.activeSession!.exercises[0].recurringNotes, "Seat 4")
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Elbow sore")

        // Edits made since the unpin stay: a note pinned since keeps its line, and today's note keeps what was typed.
        data.unpinSessionNote(item.id)
        data.setPinnedNote("Pause at the bottom", variantID: variantID)
        data.activeSession!.exercises[0].notes = "Seat 5"
        data.undoUnpin(variantID: variantID, pinned: "Seat 4", before: "Elbow sore", after: "Elbow sore\nSeat 4", exerciseID: item.id)
        XCTAssertEqual(data.variant(variantID)?.notes, "Pause at the bottom\nSeat 4")
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Seat 5")

        // With nothing pinned there is nothing to move.
        data.setPinnedNote("  ", variantID: variantID)
        data.unpinSessionNote(item.id)
        XCTAssertEqual(data.activeSession!.exercises[0].notes, "Seat 5")
        XCTAssertEqual(data.variant(variantID)?.notes, "  ")
    }

    func testLoggingASetOnASkippedDayInHistoryMakesItAWorkout() throws {
        var data = TrainingData.starter()
        try data.createProgram(name: "Test", templateIDs: data.dayTemplates.map(\.id))
        let program = data.programs.last!
        try data.skipNextDay(in: program.id)
        let skipped = data.sessions.last!, next = data.program(program.id)?.nextDayID
        // A value changed on a set still not done leaves the day skipped.
        data.editSavedSession(skipped.id) { $0.exercises[0].sets[0].reps = 6 }
        XCTAssertEqual(data.sessions.last?.skipped, true)
        data.editSavedSession(skipped.id) { session in
            session.exercises[0].sets[0].completedAt = session.endedAt
            session.exercises[0].sets[0].skipped = nil
        }
        XCTAssertNil(data.sessions.last?.skipped)
        XCTAssertEqual(data.program(program.id)?.nextDayID, next)
        XCTAssertNoThrow(try data.validated())
    }

    func testANewPlanStartsFromTheLastTimeTheExerciseWasDoneNotSkipped() throws {
        let bench = Exercise(name: "Bench press"), row = Exercise(name: "Row")
        let heavy = Variant(exerciseID: bench.id, label: "A", workingWeight: 100, sets: [SetPlan(reps: 5)])
        let light = Variant(exerciseID: bench.id, label: "B", workingWeight: 60, sets: [SetPlan(reps: 10)])
        let rows = Variant(exerciseID: row.id, label: "B", workingWeight: 50, sets: [SetPlan()])
        var data = TrainingData()
        data.exercises = [bench, row]; data.variants = [heavy, light, rows]
        let a = Routine(name: "A", slots: [RoutineSlot(variantID: heavy.id)])
        let b = Routine(name: "B", slots: [RoutineSlot(variantID: light.id), RoutineSlot(variantID: rows.id)])
        data.routines = [a, b]
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        try data.start(routineID: a.id, now: start)
        let done = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: done.id, setID: done.sets[0].id, now: start)
        try data.finish(now: start.addingTimeInterval(600))
        // Day B skips every bench set and logs the row.
        try data.start(routineID: b.id, now: start.addingTimeInterval(86_400))
        let skipped = data.activeSession!.exercises[0], logged = data.activeSession!.exercises[1]
        data.skipSessionSet(exerciseID: skipped.id, setID: skipped.sets[0].id)
        try data.toggleSet(exerciseID: logged.id, setID: logged.sets[0].id, now: start.addingTimeInterval(86_400))
        try data.finish(now: start.addingTimeInterval(87_000))
        let plan = data.newVariant(for: bench, label: "C", done: DonePlans(data.sessions))
        XCTAssertEqual(plan.workingWeight, 100)
        XCTAssertEqual(plan.sets.map(\.reps), [5])
    }

    func testAnExerciseAddedToADayTakesThePlanItWasLastDoneWithNotOneSkippedThere() throws {
        let bench = Exercise(name: "Bench press"), row = Exercise(name: "Row")
        let heavy = Variant(exerciseID: bench.id, label: "A", workingWeight: 100, sets: [SetPlan(reps: 5)])
        let rows = Variant(exerciseID: row.id, label: "B", workingWeight: 50, sets: [SetPlan()])
        var data = TrainingData()
        data.exercises = [bench, row]; data.variants = [heavy, rows]
        let a = Routine(name: "A", slots: [RoutineSlot(variantID: heavy.id)]), b = Routine(name: "B", slots: [RoutineSlot(variantID: rows.id)])
        data.routines = [a, b]
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        try data.start(routineID: a.id, now: start)
        let done = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: done.id, setID: done.sets[0].id, now: start)
        try data.finish(now: start.addingTimeInterval(600))
        // Day B adds the bench, skips it and logs the row.
        try data.start(routineID: b.id, now: start.addingTimeInterval(86_400))
        try data.addExercisesToSession([bench.id])
        let added = data.activeSession!.exercises[1], logged = data.activeSession!.exercises[0]
        data.skipSessionSet(exerciseID: added.id, setID: added.sets[0].id)
        try data.toggleSet(exerciseID: logged.id, setID: logged.sets[0].id, now: start.addingTimeInterval(86_400))
        try data.finish(now: start.addingTimeInterval(87_000))
        data.variants[0].workingWeight = 110
        // The next day B takes the plan the bench was last done with, as a new plan does, not the one skipped.
        try data.start(routineID: b.id, now: start.addingTimeInterval(2 * 86_400))
        try data.addExercisesToSession([bench.id])
        XCTAssertNotEqual(data.activeSession!.exercises[1].variantID, added.variantID)
        XCTAssertEqual(data.activeSession!.exercises[1].workingWeight, 110)
    }

    func testDeletingADropGivesTheSetBeforeItsRestBack() throws {
        let press = Exercise(name: "Press")
        let plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 50, restSeconds: 90, sets: [SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0], drop = item.sets[1].id
        try data.convertSessionSet(exerciseID: item.id, setID: drop, to: .drop)
        let second = try data.duplicateSessionSet(exerciseID: item.id, setID: drop)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[0].plan.restSeconds, 0)
        // With one drop of two deleted, the other still follows the set straight away.
        data.removeSessionSet(exerciseID: item.id, setID: drop)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[0].plan.restSeconds, 0)
        let before = data.activeSession!
        data.removeSessionSet(exerciseID: item.id, setID: second)
        let left = data.activeSession!.exercises[0]
        XCTAssertNil(left.sets[0].plan.restSeconds)
        XCTAssertEqual(left.rest(after: left.sets[0], settings: data.settings), 90)
        // Undo puts the drop back with no rest before it.
        data.undoSessionChange(from: before, to: data.activeSession!)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.restSeconds), before.exercises[0].sets.map(\.plan.restSeconds))
    }

    func testTheSetBeforeADropRestsAgainOnceNoDropFollowsItInADayAndInAWorkout() throws {
        let press = Exercise(name: "Press")
        var given = SetPlan(); given.restSeconds = 75
        var plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 50, restSeconds: 90, sets: [given, SetPlan()])
        plan.addTechnique(.drop, plans: [SetPlan(kind: .drop, load: .percent, percent: 80)], replacing: false)
        let drop = plan.sets[2].id, second = plan.sets[1].id
        XCTAssertEqual(plan.sets.map(\.restSeconds), [75, 0, nil])
        // Moved up, the drop follows the first set, which keeps the rest given to it; the second rests again.
        var moved = plan
        moved.moveSet(drop, by: -1)
        XCTAssertEqual(moved.sets.map(\.restSeconds), [75, nil, nil])
        // Deleted, or with a copy of the second set between them, the same.
        var removed = plan
        removed.removeSet(drop)
        XCTAssertEqual(removed.sets.map(\.restSeconds), [75, nil])
        var copied = plan
        copied.duplicateSet(second)
        XCTAssertEqual(copied.sets.map(\.restSeconds), [75, nil, 0, nil])
        // A workout moving its drop works the same way.
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        data.moveSessionSet(exerciseID: item.id, setID: item.sets[2].id, offset: -1)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.plan.restSeconds), [75, nil, nil])
        let live = data.activeSession!.exercises[0]
        XCTAssertEqual(live.rest(after: live.sets[2], settings: data.settings), 90)
    }

    func testASetMadeAWarmupJoinsTheWarmupsInADayAndInAWorkout() throws {
        let press = Exercise(name: "Press")
        let plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 50, sets: [SetPlan(reps: 5), SetPlan(reps: 6), SetPlan(reps: 7)])
        var warmup = plan.sets[1]; warmup.kind = .warmup
        var saved = plan
        saved.replaceSet(warmup)
        XCTAssertEqual(saved.sets.map(\.reps), [6, 5, 7])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        warmup = item.sets[1].plan; warmup.kind = .warmup
        try data.replaceSetPlan(exerciseID: item.id, setID: item.sets[1].id, plan: warmup)
        // Stored as the table shows it, so Next Set and the Lock Screen offer the warm-up first.
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.id), [item.sets[1].id, item.sets[0].id, item.sets[2].id])
    }

    func testSkippingRestoringOrRetypingASetWorksTheDropAfterItAgain() throws {
        let press = Exercise(name: "Press")
        let plan = Variant(exerciseID: press.id, label: "Day", workingWeight: 100, rounding: 2.5,
                           sets: [SetPlan(), SetPlan(), SetPlan(kind: .drop, load: .percent, percent: 80)])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0], second = item.sets[1].id
        func drop() -> Double? { data.activeSession!.exercises[0].sets[2].weight }
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        try data.setLoggedWeight(120, exerciseID: item.id, setID: second)
        XCTAssertEqual(drop(), 95)
        // Skipped, the second set no longer leads the drop: the first, done at 100, does.
        data.skipSessionSet(exerciseID: item.id, setID: second)
        XCTAssertEqual(drop(), 80)
        data.restoreSessionSet(exerciseID: item.id, setID: second)
        XCTAssertEqual(drop(), 95)
        // Made a fixed load, it no longer leads it either.
        var fixed = data.activeSession!.exercises[0].sets[1].plan
        fixed.load = .fixed; fixed.fixedWeight = 120; fixed.clearWeightEntry()
        try data.replaceSetPlan(exerciseID: item.id, setID: second, plan: fixed)
        XCTAssertEqual(drop(), 80)
    }

    func testUndoBringsASkippedRestBackOnlyIfTheWorkoutWasNotPausedSince() throws {
        let start = Date(timeIntervalSince1970: 1_790_000_000), rest = start.addingTimeInterval(180)
        var data = TrainingData.starter()
        try data.start(routineID: data.routines[0].id, now: start)
        data.restDeadline = rest
        let before = data.activeSession!
        data.restDeadline = nil
        let after = data.activeSession!
        var undone = data
        try undone.undoSessionChange(from: before, to: after, restBefore: rest, restAfter: nil)
        XCTAssertEqual(undone.restDeadline, rest)
        // A pause ends any rest, so the skipped one stays ended, paused or resumed.
        data.setWorkoutPaused(true, now: start.addingTimeInterval(10))
        var paused = data
        try paused.undoSessionChange(from: before, to: after, restBefore: rest, restAfter: nil)
        XCTAssertNil(paused.restDeadline)
        data.setWorkoutPaused(false, now: start.addingTimeInterval(20))
        try data.undoSessionChange(from: before, to: after, restBefore: rest, restAfter: nil)
        XCTAssertNil(data.restDeadline)
    }

    func testUndoDoesNotBringBackARestAPauseEndedUnderANewerSet() throws {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let bench = Exercise(name: "Bench press")
        var (data, day) = oneDayLibrary([bench], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, restSeconds: 180)])
        try data.start(routineID: day.id, now: start)
        let item = data.activeSession!.exercises[0]
        // The second set, logged during the first one's rest, holds that rest under it.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start)
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: start.addingTimeInterval(60))
        let before = data.activeSession!, restBefore = data.restDeadline
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        let after = data.activeSession!
        data.setWorkoutPaused(true, now: start.addingTimeInterval(70))
        data.setWorkoutPaused(false, now: start.addingTimeInterval(80))
        try data.undoSessionChange(from: before, to: after, restBefore: restBefore, restAfter: data.restDeadline)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.count, item.sets.count)
        // The pause ended the first set's rest, so unchecking the second does not bring it back.
        try data.toggleSet(exerciseID: item.id, setID: item.sets[1].id, now: start.addingTimeInterval(90))
        XCTAssertNil(data.restDeadline)
    }

    func testUndoOfASetChangeRefusesOnceASwapTookTheSetsStillToDo() throws {
        let bench = Exercise(name: "Bench press"), dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        var (data, day) = oneDayLibrary([bench, dumbbell], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let before = data.activeSession!
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        let after = data.activeSession!
        // The swap leaves the bench card the set done and gives the set still to do to the dumbbells.
        try data.substitute(sessionExerciseID: item.id, with: dumbbell.id, future: false)
        let swapped = data.activeSession!
        XCTAssertThrowsError(try data.undoSessionChange(from: before, to: after, restBefore: data.restDeadline, restAfter: data.restDeadline))
        XCTAssertEqual(data.activeSession, swapped)
    }

    func testUndoOfASetChangeRefusesOnceASwapBackTookTheSetsStillToDo() throws {
        let bench = Exercise(name: "Bench press"), dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: (0..<4).map { _ in SetPlan() })
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
        let substitute = data.activeSession!.exercises[1]
        try data.toggleSet(exerciseID: substitute.id, setID: substitute.sets[0].id)
        let before = data.activeSession!
        data.removeSessionSet(exerciseID: substitute.id, setID: substitute.sets[1].id)
        let after = data.activeSession!
        // The swap back leaves the dumbbell card the set done and gives the set still to do back to the bench card.
        try data.substitute(sessionExerciseID: substitute.id, with: bench.id, future: false)
        let swapped = data.activeSession!
        XCTAssertThrowsError(try data.undoSessionChange(from: before, to: after, restBefore: data.restDeadline, restAfter: data.restDeadline))
        XCTAssertEqual(data.activeSession, swapped)
    }

    func testAnExerciseSwappedAwayAndBackIsNotJudgedOnTheSetsAfterTheSwap() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        var plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: (0..<3).map { _ in SetPlan(reps: 5, repCeiling: nil) })
        plan.progression.mode = .linear
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        try data.start(routineID: day.id)
        let planned = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: planned.id, setID: planned.sets[0].id)
        try data.substitute(sessionExerciseID: planned.id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        let back = data.activeSession!.exercises[0]
        XCTAssertFalse(back.progressionEligible)
        for set in back.sets.dropFirst() { try data.toggleSet(exerciseID: back.id, setID: set.id) }
        try data.finish()
        XCTAssertEqual(data.variant(plan.id)?.workingWeight, 100)
    }

    func testUndoOfADeletedSetChangesNothingOnceItsExerciseWasSwapped() throws {
        let bench = Exercise(name: "Bench press")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100, sets: [SetPlan(), SetPlan()])
        var (data, day) = oneDayLibrary([bench, dumbbell], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id)
        let before = data.activeSession!, restBefore = data.restDeadline
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[0].id)
        let after = data.activeSession!, restAfter = data.restDeadline
        try data.substitute(sessionExerciseID: item.id, with: dumbbell.id, future: false)
        let swapped = data
        XCTAssertThrowsError(try data.undoSessionChange(from: before, to: after, restBefore: restBefore, restAfter: restAfter))
        XCTAssertEqual(data, swapped)
    }

    func testSaveToPlanKeepsRoundingChangedInPlanSettingsDuringTheWorkout() throws {
        let press = Exercise(name: "Machine press", equipment: "Machine")
        let plan = Variant(exerciseID: press.id, label: "Push", workingWeight: 50, rounding: 2.5, sets: [SetPlan(), SetPlan(load: .percent, percent: 75)])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        var settings = data.variant(plan.id)!
        settings.rounding = 5
        data.variants[0] = settings
        try data.saveSessionPlan(data.activeSession!.exercises[0].id)
        XCTAssertEqual(data.variant(plan.id)?.rounding, 5)
    }

    func testDeletingOrMovingAWorkingSetReworksThePercentageAfterIt() throws {
        let press = Exercise(name: "Machine press", equipment: "Machine")
        let plan = Variant(exerciseID: press.id, label: "Push", workingWeight: 100, rounding: 2.5, sets: [SetPlan(), SetPlan(), SetPlan(load: .percent, percent: 50)])
        var (data, day) = oneDayLibrary([press], [plan])
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        try data.setLoggedWeight(120, exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets[2].weight, 60)
        var moved = data
        moved.moveSessionSet(exerciseID: item.id, setID: item.sets[2].id, relativeTo: item.sets[1].id, after: false)
        XCTAssertEqual(moved.activeSession!.exercises[0].sets.map(\.weight), [100, 50, 120])
        data.removeSessionSet(exerciseID: item.id, setID: item.sets[1].id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.map(\.weight), [100, 50])
    }

    func testSwappingATimedExerciseCarriesItsClockToTheExerciseSwappedIn() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Exercise(name: "Run", mode: .cardio), bike = Exercise(name: "Bike", mode: .cardio)
        var plan = Variant.standard(for: run, label: "Day")
        var second = plan.sets[0]; second.id = UUID(); plan.sets.append(second)
        for split in [false, true] {
            var (data, day) = oneDayLibrary([run, bike], [plan])
            try data.start(routineID: day.id, now: start)
            let item = data.activeSession!.exercises[0]
            if split { try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(60)) }
            data.activeSession!.exercises[0].timerStartedAt = start.addingTimeInterval(100)
            try data.substitute(sessionExerciseID: item.id, with: bike.id, future: false)
            let exercises = data.activeSession!.exercises
            XCTAssertEqual(exercises.last!.timerStartedAt, start.addingTimeInterval(100))
            XCTAssertEqual(exercises.filter(\.hasTimer).count, 1)
            try data.finish(now: start.addingTimeInterval(400))
            XCTAssertEqual(data.sessions[0].exercises.last!.sets.first { $0.seconds == 300 }?.completedAt, start.addingTimeInterval(400))
        }
    }

    func testASwapLeavesBehindAClockWhoseTimeASetCheckedByHandTook() throws {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Exercise(name: "Run", mode: .cardio), bike = Exercise(name: "Bike", mode: .cardio)
        let plan = Variant(exerciseID: run.id, label: "Intervals", sets: [.standard(for: .cardio), .standard(for: .cardio)])
        var (data, day) = oneDayLibrary([run, bike], [plan])
        try data.start(routineID: day.id, now: start)
        data.activeSession!.exercises[0].timerStartedAt = start
        let item = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: item.id, setID: item.sets[0].id, now: start.addingTimeInterval(600))
        try data.substitute(sessionExerciseID: item.id, with: bike.id, future: false)
        XCTAssertFalse(data.activeSession!.exercises.contains(where: \.hasTimer))
        // The bike's interval was not timed, so Finish leaves it skipped.
        try data.finish(now: start.addingTimeInterval(900))
        XCTAssertEqual(data.sessions[0].completedSets, 1)
        XCTAssertEqual(data.sessions[0].exercises.last?.sets.first?.skipped, true)
    }

    func testOnlyAnExerciseWithAPlaceInTheDayCanBeSwappedForFutureSessions() throws {
        let bench = Exercise(name: "Bench press"), fly = Exercise(name: "Cable fly", equipment: "Cable")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell")
        var (data, day) = oneDayLibrary([bench, fly, dumbbell], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        try data.start(routineID: day.id)
        try data.addExerciseToSession(fly.id)
        let planned = data.activeSession!.exercises[0], added = data.activeSession!.exercises[1]
        XCTAssertTrue(data.swapsForFuture(planned.id))
        XCTAssertFalse(data.swapsForFuture(added.id))
        try data.saveSessionPlan(added.id)
        XCTAssertTrue(data.swapsForFuture(added.id))
        try data.substitute(sessionExerciseID: added.id, with: dumbbell.id, future: true)
        XCTAssertEqual(data.routine(day.id)?.slots.last.flatMap { data.variant($0.variantID)?.exerciseID }, dumbbell.id)
        var empty = TrainingData(); empty.exercises = [bench]
        empty.activeSession = Session(name: Session.unplannedName)
        try empty.addExerciseToSession(bench.id)
        XCTAssertFalse(empty.swapsForFuture(empty.activeSession!.exercises[0].id))
    }

    func testTheRestShownUnderASetIsTheOneItsKeypadStartsFrom() throws {
        let bench = Exercise(name: "Bench press"), row = Exercise(name: "Cable row", equipment: "Cable")
        var out = SetPlan(); out.outOfGroup = true
        let first = Variant(exerciseID: bench.id, label: "Day", workingWeight: 100, restSeconds: 120, sets: [out, SetPlan(), SetPlan(kind: .drop, load: .percent, percent: 80)])
        let second = Variant(exerciseID: row.id, label: "Day", workingWeight: 50)
        var (data, day) = oneDayLibrary([bench, row], [first, second], group: "A")
        try data.start(routineID: day.id)
        let session = data.activeSession!, item = session.exercises[0]
        XCTAssertEqual(item.sets.map { session.shownRest(after: $0, in: item, settings: data.settings) }, [120, 0, nil])
        var rest = DurationEntry(seconds: nil)
        rest.adjust(by: 15, base: 120)
        XCTAssertEqual(rest.text, "2:15")
    }

    func testCancellingAWorkoutDropsThePlansMadeForItAlone() throws {
        let bench = Exercise(name: "Bench press"), fly = Exercise(name: "Cable fly", equipment: "Cable")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell"), row = Exercise(name: "Cable row", equipment: "Cable")
        var (data, day) = oneDayLibrary([bench, fly, dumbbell, row], [Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)])
        let kept = data.variants
        try data.start(routineID: day.id)
        try data.addExerciseToSession(fly.id)
        try data.addExerciseToSession(row.id)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[1].id, with: bench.id, future: false)
        try data.saveSessionPlan(data.activeSession!.exercises[2].id)
        let saved = data.activeSession!.exercises[2].variantID
        data.discardWorkout()
        XCTAssertNil(data.activeSession)
        XCTAssertEqual(Set(data.variants.map(\.id)), Set(kept.map(\.id) + [saved]))
        XCTAssertNoThrow(try data.validated())
    }

    func testCancellingAWorkoutKeepsThePlansFromBeforeItAndDropsEveryPlanItMade() throws {
        let bench = Exercise(name: "Bench press"), fly = Exercise(name: "Cable fly", equipment: "Cable")
        let dumbbell = Exercise(name: "Dumbbell bench press", equipment: "Dumbbell"), machine = Exercise(name: "Machine press", equipment: "Machine")
        let plan = Variant(exerciseID: bench.id, label: "Push", workingWeight: 100)
        var (data, day) = oneDayLibrary([bench, fly, dumbbell, machine], [plan])
        // The day's bench was swapped to dumbbells and back in the day editor, which leaves the dumbbell plan.
        try data.swapSlotExercise(routineID: day.id, slotID: day.slots[0].id, to: dumbbell.id)
        try data.swapSlotExercise(routineID: day.id, slotID: day.slots[0].id, to: bench.id)
        let before = Set(data.variants.map(\.id)), library = data
        XCTAssertEqual(before.count, 2)
        // Cancelled while on the dumbbell plan from before, the workout keeps it.
        try data.start(routineID: day.id)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: dumbbell.id, future: false)
        data.discardWorkout()
        XCTAssertEqual(Set(data.variants.map(\.id)), before)
        data = library
        try data.start(routineID: day.id)
        // Swapped to the dumbbell plan from before, on to a machine, and back, all with nothing logged.
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: dumbbell.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: machine.id, future: false)
        try data.substitute(sessionExerciseID: data.activeSession!.exercises[0].id, with: bench.id, future: false)
        // An exercise added and taken out again.
        try data.addExerciseToSession(fly.id)
        data.removeSessionExercise(data.activeSession!.exercises[1].id)
        XCTAssertEqual(data.variants.count, 4)
        let started = data
        data.discardWorkout()
        XCTAssertEqual(Set(data.variants.map(\.id)), before)
        XCTAssertNoThrow(try data.validated())
        // A workout from Build 46 does not say which plans it made, so cancelling it removes none.
        data = started
        data.activeSession!.createdPlans = nil
        data.discardWorkout()
        XCTAssertEqual(data.variants.count, 4)
    }

    /// The sample program's days in order, each muscle's sets grouped by area as the Muscles screen lists them.
    func testPlannedProgramListsEachDayInOrderWithItsMusclesByArea() {
        let now = Date(timeIntervalSince1970: 1_792_300_000)
        let data = TrainingData.showcase(now: now)
        let program = data.programs.first { $0.name == "Push Pull Legs" }!
        let days = data.plannedDays(program: program.id, now: now)
        XCTAssertEqual(days.map(\.name), ["Push", "Pull", "Legs"])
        XCTAssertEqual(days.map { $0.work.sets(includeSecondary: false) }, [17, 16, 17])
        let push = days[0].work.areas(data.settings.muscleAreaMap, includeSecondary: false)
        XCTAssertEqual(push.map(\.name), ["Chest", "Shoulders", "Arms"])
        XCTAssertEqual(push.map(\.sets), [7, 7, 3])
        XCTAssertTrue(push[0].isOneMuscle)
        XCTAssertEqual(push[1].muscles, [PlannedMuscle(name: "Side Delts", sets: 4), PlannedMuscle(name: "Front Delts", sets: 3)])
        // Secondary muscles at half: the presses add to Triceps and Front Delts.
        let withSecondary = days[0].work.areas(data.settings.muscleAreaMap, includeSecondary: true)
        XCTAssertEqual(withSecondary.first { $0.name == "Arms" }?.sets, 3 + 5)
        let total = days.reduce(PlannedWork()) { $0 + $1.work }
        XCTAssertEqual(total.sets(includeSecondary: false), 50)
        XCTAssertEqual(total.volume, days.reduce(0) { $0 + ($1.work.volume ?? 0) })
        XCTAssertGreaterThan(total.volume ?? 0, 0)
    }
}

extension TrainingTests {
    /// Hevy names its exercise types weight_reps, bodyweight_reps, bodyweight_assisted_reps, weight_duration and so on.
    /// A nested JSON export that carries them at the exercise level reads them as Setform's types.
    func testHevysOwnExerciseTypeNamesAreRead() {
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "weight_reps"), .strength)
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "weight_duration"), .strength)
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "bodyweight_reps"), .bodyweight)
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "bodyweight_assisted_reps"), .bodyweight)
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "reps_only"), .bodyweight)
        XCTAssertEqual(ExternalHistoryCSV.exerciseMode(named: "distance_duration"), .cardio)
    }
}

extension TrainingTests {
    /// The starter's first lift logged twice: a week before, three sets of 90 × 5; then two sets of 100 × 5 and two of
    /// `type` at 120 × 5 (`kind` each), all done. The type is saved before the workouts and its choices after them,
    /// as a lifter changes a type's choices once its sets are logged.
    private func typedWorkouts(_ choices: SetTypeCounting?, kind: SetKind = .working, countsAs: SetKind = .working) throws -> (data: TrainingData, type: CustomSetType) {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        var type = CustomSetType(name: "Paused", badge: "P", countsAs: countsAs)
        try data.saveSetType(type)
        try data.start(routineID: day.id)
        var session = data.activeSession!
        session.exercises = [session.exercises[0]]
        XCTAssertEqual(session.exercises[0].mode, .strength)
        let template = session.exercises[0].sets.first { $0.plan.kind == .working }!
        func sets(_ entries: [(UUID?, Double)]) -> [LoggedSet] {
            entries.map { typeID, weight in
                var set = template; set.id = UUID(); set.plan.id = UUID(); set.plan.kind = typeID == nil ? .working : kind
                set.plan.customTypeID = typeID; set.completedAt = session.startedAt; set.skipped = nil; set.weight = weight; set.reps = 5
                return set
            }
        }
        var earlier = session; earlier.id = UUID()
        earlier.startedAt = session.startedAt.addingTimeInterval(-7 * 86_400); earlier.endedAt = earlier.startedAt.addingTimeInterval(3600)
        earlier.exercises[0].sets = sets([(nil, 90), (nil, 90), (nil, 90)])
        session.endedAt = session.startedAt.addingTimeInterval(3600)
        session.exercises[0].sets = sets([(nil, 100), (nil, 100), (type.id, 120), (type.id, 120)])
        data.sessions = [earlier, session]; data.activeSession = nil
        if let choices { type.count(choices); try data.saveSetType(type) }
        return (data, data.customSetTypes[0])
    }

    func testEachSetTypeChoiceCountsInMusclesWorkoutTotalsAndRecords() throws {
        // Sets, volume, records; then the muscle's sets, its volume, the workout's set total, its volume, and its
        // heaviest set's record weight.
        let cases: [(SetTypeCounting, Double, Double, Double, Double, Double)] = [
            (SetTypeCounting(all: true), 4, 2200, 4, 2200, 120),
            (SetTypeCounting(sets: .half, volume: false, records: false), 3, 1000, 3, 1000, 100),
            (SetTypeCounting(sets: .none, volume: true, records: false), 2, 2200, 2, 2200, 100),
            (SetTypeCounting(sets: .none, volume: false, records: true), 2, 1000, 2, 1000, 120),
            (SetTypeCounting(all: false), 2, 1000, 2, 1000, 100),
        ]
        for (choices, muscleSets, muscleVolume, total, volume, heaviest) in cases {
            let (data, _) = try typedWorkouts(choices)
            let session = data.sessions[1], id = session.exercises[0].exerciseID, counting = data.counting
            let credit = try XCTUnwrap(data.muscleCredits().last)
            XCTAssertEqual(credit.sets, muscleSets); XCTAssertEqual(credit.volume, muscleVolume, accuracy: 0.01)
            XCTAssertEqual(session.countedSets(counting), total)
            XCTAssertEqual(session.volume(counting), volume, accuracy: 0.01)
            // A lift's workouts, charts, and records read the same choices.
            let lift = try XCTUnwrap(data.liftSessions(exerciseID: id).last)
            XCTAssertEqual(lift.volume, volume, accuracy: 0.01)
            XCTAssertEqual(data.points(exerciseID: id, metric: .volume).last?.value ?? 0, volume, accuracy: 0.01)
            XCTAssertEqual(data.points(exerciseID: id, metric: .weight).last?.value ?? 0, heaviest, accuracy: 0.01)
            XCTAssertEqual(data.topSets(exerciseID: id).last?.weight ?? 0, heaviest, accuracy: 0.01)
            let record = try XCTUnwrap(data.records(in: session).first { $0.kind == .weight })
            XCTAssertEqual(record.value, heaviest, accuracy: 0.01)
            XCTAssertEqual(TrainingData.liftBests(data.liftSessions(exerciseID: id), mode: .strength).weight?.value ?? 0, heaviest, accuracy: 0.01)
            let periods = HistoryPeriodStats(interval: DateInterval(start: session.startedAt, duration: 3600), sessions: data.sessions, calendar: .current,
                                             now: session.startedAt.addingTimeInterval(86_400), counting: counting)
            XCTAssertEqual(periods.sets, total)
            XCTAssertEqual(periods.volume, volume, accuracy: 0.01)
        }
    }

    func testARunningWorkoutJudgesItsRecordsByItsSetTypesChoices() throws {
        for records in [true, false] {
            var (data, type) = try typedWorkouts(nil)
            type.count(SetTypeCounting(sets: .whole, volume: true, records: records)); try data.saveSetType(type)
            // The second workout, still running.
            var running = data.sessions.removeLast(); running.endedAt = nil
            data.activeSession = running
            let found = data.records(inRunning: running) { id, mode in data.liftSessions(exerciseID: id, mode: mode) }
            let heaviest = try XCTUnwrap(found.first { $0.kind == .weight })
            XCTAssertEqual(heaviest.value, records ? 120 : 100, accuracy: 0.01)
        }
    }

    func testASetTypeWithNoChoicesCountsAsItsEditorShowsIt() throws {
        // A type that counts: its two sets count fully.
        var (data, type) = try typedWorkouts(nil)
        XCTAssertNil(type.countsToward); XCTAssertEqual(type.counting, SetTypeCounting(all: true))
        XCTAssertEqual(data.muscleCredits().last?.sets, 4)
        XCTAssertEqual(data.sessions[1].countedSets(data.counting), 4)
        // A type that counts as a warm-up now counts toward nothing, the sets it logged as working ones too, as the
        // editor shows it and as storing that same state counts them.
        (data, type) = try typedWorkouts(nil, countsAs: .warmup)
        XCTAssertEqual(type.counting, SetTypeCounting(all: false))
        let shown = (data.muscleCredits().last?.sets, data.sessions[1].countedSets(data.counting), data.sessions[1].volume(data.counting))
        XCTAssertEqual(shown.0, 2); XCTAssertEqual(shown.1, 2); XCTAssertEqual(shown.2, 1000, accuracy: 0.01)
        type.count(SetTypeCounting(all: false)); try data.saveSetType(type)
        XCTAssertEqual(data.muscleCredits().last?.sets, shown.0)
        XCTAssertEqual(data.sessions[1].countedSets(data.counting), shown.1)
        XCTAssertEqual(data.sessions[1].volume(data.counting), shown.2, accuracy: 0.01)
        // Its warm-up sets leave the workout's set total, as they do once it has choices; a built-in warm-up stays
        // in it and counts toward nothing else, as it always has.
        (data, type) = try typedWorkouts(nil, kind: .warmup, countsAs: .warmup)
        XCTAssertEqual(data.sessions[1].countedSets(data.counting), 2)
        var warmup = data.sessions[1].exercises[0].sets[0]; warmup.id = UUID(); warmup.plan.id = UUID(); warmup.plan.kind = .warmup
        data.sessions[1].exercises[0].sets.insert(warmup, at: 0)
        XCTAssertEqual(data.muscleCredits().last?.sets, 2)
        XCTAssertEqual(data.sessions[1].countedSets(data.counting), 3)
        XCTAssertEqual(data.sessions[1].volume(data.counting), 1000, accuracy: 0.01)
    }

    func testADeletedSetTypesDoneSetsKeepCountingAsItsChoicesSaid() throws {
        var (data, type) = try typedWorkouts(SetTypeCounting(sets: .half, volume: true, records: false))
        let id = data.sessions[1].exercises[0].exerciseID
        func counts(_ data: TrainingData) -> [Double] {
            let session = data.sessions[1]
            return [data.muscleCredits().last?.sets ?? -1, session.countedSets(data.counting), session.volume(data.counting),
                    data.records(in: session).first { $0.kind == .weight }?.value ?? -1, data.liftSessions(exerciseID: id).last?.setCount ?? -1]
        }
        let before = counts(data)
        XCTAssertEqual(before, [3, 3, 2200, 100, 3])
        // A running workout's done set of the type keeps the choices too; one still to do counts as its kind.
        try data.start(routineID: data.dayTemplates[0].id)
        let item = data.activeSession!.exercises[0]
        for _ in 0..<2 { try data.addTypedSet(to: item.id, kind: .working, customTypeID: type.id) }
        let added = data.activeSession!.exercises[0].sets.suffix(2).map(\.id)
        try data.toggleSet(exerciseID: item.id, setID: added[0])
        data.removeSetType(type.id)
        XCTAssertEqual(counts(data), before)
        let live = data.activeSession!.exercises[0].sets.filter { added.contains($0.id) }
        XCTAssertEqual(live.map { data.counting.sets($0.plan) }, [0.5, 1])
        // Kept in a backup and through sync.
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(counts(restored), before)
        var state = DeviceSyncState(); try state.capture(data)
        var receiver = DeviceSyncState(); let synced = try receiver.merge([state], into: TrainingData())
        XCTAssertEqual(synced.sessions.flatMap(\.exercises).flatMap(\.sets).filter { $0.plan.customTypeID == type.id }.map { synced.counting.sets($0.plan) }, [0.5, 0.5])
    }

    func testAClusterCountsByItsTopSetWhateverCameBefore() throws {
        var data = TrainingData.starter()
        var half = CustomSetType(name: "Partial", badge: "P"); half.count(SetTypeCounting(sets: .half, volume: true, records: true))
        var none = CustomSetType(name: "Feeder", badge: "F"); none.count(SetTypeCounting(sets: .none, volume: true, records: true))
        try data.saveSetType(half); try data.saveSetType(none)
        let template = LoggedSet(plan: SetPlan(), variant: data.variants[0])
        func sets(_ entries: [(SetKind, UUID?, Bool)]) -> [LoggedSet] {
            entries.map { kind, typeID, done in
                var set = template; set.id = UUID(); set.plan.id = UUID(); set.plan.kind = kind; set.plan.customTypeID = typeID
                set.completedAt = done ? Date() : nil; set.skipped = done ? nil : true
                return set
            }
        }
        let counting = data.counting
        // A Don't Count top set (logged as working before its choices) closes the cluster before it, so its drop
        // counts as its own cluster's, nothing, whether the set before was done or skipped.
        for done in [true, false] {
            let closed = sets([(.working, nil, done), (.working, none.id, true), (.drop, nil, true)])
            XCTAssertEqual(closed.countedSets(.cluster, counting: counting), done ? 1 : 0)
        }
        // A half top set's cluster counts half, done or skipped with its drop done.
        XCTAssertEqual(sets([(.working, half.id, true), (.drop, nil, true)]).countedSets(.cluster, counting: counting), 0.5)
        XCTAssertEqual(sets([(.working, half.id, false), (.drop, nil, true)]).countedSets(.cluster, counting: counting), 0.5)
        // A drop straight after the warm-ups is a cluster of its own.
        XCTAssertEqual(sets([(.warmup, nil, true), (.drop, nil, true)]).countedSets(.cluster, counting: counting), 1)
    }

    func testASetsOnlyTypeAddsALiftsSetsButNoWorkoutToItsCharts() throws {
        let (data, _) = try typedWorkouts(SetTypeCounting(sets: .half, volume: false, records: false))
        let id = data.sessions[1].exercises[0].exerciseID
        XCTAssertEqual(data.liftSessions(exerciseID: id).last?.setCount, 3)
        // A workout of only the type's sets is no workout of the lift's charts, latest or otherwise.
        var only = data
        only.sessions[1].exercises[0].sets.removeAll { $0.plan.customTypeID == nil }
        XCTAssertEqual(only.liftSessions(exerciseID: id).map(\.id), [data.sessions[0].id])
        XCTAssertEqual(only.muscleCredits().last?.sets, 1)
    }

    func testAWorkoutsWarmupVolumeIsOnlyItsWarmups() throws {
        // A working type whose volume does not count is left out of both; a warm-up type whose volume counts is in the total.
        var (data, _) = try typedWorkouts(SetTypeCounting(sets: .whole, volume: false, records: true))
        XCTAssertEqual(data.sessions[1].warmupVolume(data.counting), 0)
        (data, _) = try typedWorkouts(SetTypeCounting(sets: .none, volume: true, records: false), kind: .warmup, countsAs: .warmup)
        XCTAssertEqual(data.customSetTypes[0].countsAs, .warmup)
        XCTAssertEqual(data.sessions[1].warmupVolume(data.counting), 0)
        XCTAssertEqual(data.sessions[1].volume(data.counting), 2200, accuracy: 0.01)
        (data, _) = try typedWorkouts(SetTypeCounting(all: false), kind: .warmup, countsAs: .warmup)
        XCTAssertEqual(data.sessions[1].warmupVolume(data.counting), 1200, accuracy: 0.01)
    }

    func testAHalfSetTypeCountsHalfInWeeklyTargetsAndUnderTheDropAndMyoSetting() throws {
        var data = TrainingData.starter(); let day = data.dayTemplates[0]
        var half = CustomSetType(name: "Partial", badge: "P", countsAs: .working)
        half.count(SetTypeCounting(sets: .half, volume: true, records: false))
        try data.saveSetType(half)
        try data.start(routineID: day.id)
        let item = data.activeSession!.exercises[0]
        let muscle = data.muscles(of: item, exercise: data.exercise(item.exerciseID)).primary
        let before = try XCTUnwrap(data.plannedWork(session: data.activeSession!).muscles[muscle]).direct
        try data.addTypedSet(to: item.id, kind: .working, customTypeID: half.id)
        XCTAssertEqual(data.activeSession!.exercises[0].sets.last?.plan.customTypeID, half.id)
        XCTAssertEqual(data.plannedWork(session: data.activeSession!).muscles[muscle]?.direct, before + 0.5)
        // A type counted as half adds half of what its set would: a drop of it is half of what Drop and MYO Sets gives a drop.
        let template = data.activeSession!.exercises[0].sets[0]
        let sets = [(SetKind.working, nil), (.drop, half.id)].map { kind, typeID -> LoggedSet in
            var set = template; set.id = UUID(); set.plan.id = UUID(); set.plan.kind = kind; set.plan.customTypeID = typeID; set.completedAt = Date()
            return set
        }
        XCTAssertEqual(sets.countedSets(.each, counting: data.counting), 1.5)
        XCTAssertEqual(sets.countedSets(.half, counting: data.counting), 1.25)
        XCTAssertEqual(sets.countedSets(.cluster, counting: data.counting), 1)
        XCTAssertEqual(sets.countedSets(.half), 1.5)
    }

    func testSetTypeChoicesRoundTripAndAreReadAsEarlierBuildsReadThem() throws {
        // What Build 47 and 48 read: a working set when its sets count, a failure set when it goes to failure, and
        // otherwise a warm-up, whatever its volume and records.
        var type = CustomSetType(name: "Partial", badge: "P", countsAs: .warmup)
        type.count(SetTypeCounting(sets: .half, volume: false, records: false)); XCTAssertEqual(type.countsAs, .working)
        type.count(SetTypeCounting(sets: .none, volume: true, records: true)); XCTAssertEqual(type.countsAs, .warmup)
        type.count(SetTypeCounting(all: false)); XCTAssertEqual(type.countsAs, .warmup)
        type.toFailure = true; type.count(SetTypeCounting(sets: .whole, volume: false, records: false)); XCTAssertEqual(type.countsAs, .failure)
        type.count(SetTypeCounting(sets: .none, volume: false, records: true)); XCTAssertEqual(type.countsAs, .warmup)
        // Saving corrects a stored kind that disagrees with the choices, as a sync from another device could leave it.
        var data = TrainingData.starter()
        type.countsAs = .working; try data.saveSetType(type)
        XCTAssertEqual(data.customSetTypes[0].countsAs, .warmup)
        XCTAssertEqual(data.customSetTypes[0].countsToward, SetTypeCounting(sets: .none, volume: false, records: true))

        // A backup and a sync keep the choices.
        let restored = try LocalRepository.decode(LocalRepository.encode(data))
        XCTAssertEqual(restored.customSetTypes, data.customSetTypes)
        var state = DeviceSyncState(); try state.capture(data)
        var receiver = DeviceSyncState(); let synced = try receiver.merge([state], into: TrainingData())
        XCTAssertEqual(synced.customSetTypes[0].countsToward, data.customSetTypes[0].countsToward)

        // A library from an earlier build has no choices; its types count all or nothing as `countsAs` says,
        // whatever kind each set was logged as, and a set of no type counts as its kind.
        try data.saveSetType(CustomSetType(name: "Back-off", badge: "B", countsAs: .working))
        let encoded = try LocalRepository.encode(data)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var types = try XCTUnwrap(json["customSetTypes"] as? [[String: Any]])
        XCTAssertNotNil(types[0]["countsToward"])
        types[0]["countsToward"] = nil; json["customSetTypes"] = types
        let older = try LocalRepository.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(older.customSetTypes[0].countsToward)
        XCTAssertEqual(older.customSetTypes.map(\.counting), [SetTypeCounting(all: false), SetTypeCounting(all: true)])
        for kind in [SetKind.working, .warmup] {
            var plan = SetPlan(kind: kind)
            plan.customTypeID = older.customSetTypes[0].id
            XCTAssertEqual([older.counting.sets(plan), older.counting.total(plan)], [0, 0])
            XCTAssertFalse(older.counting.volume(plan)); XCTAssertFalse(older.counting.records(plan))
            plan.customTypeID = older.customSetTypes[1].id
            XCTAssertEqual([older.counting.sets(plan), older.counting.total(plan)], [1, 1])
            XCTAssertTrue(older.counting.volume(plan)); XCTAssertTrue(older.counting.records(plan))
            plan.customTypeID = nil
            XCTAssertEqual([older.counting.sets(plan), older.counting.total(plan)], [kind == .warmup ? 0 : 1, 1])
            XCTAssertEqual(older.counting.volume(plan), kind != .warmup)
        }
    }
}

private extension TrainingData {
    /// Each muscle's sets and volume from `since` on, as History counts them (`muscleCredits`, `summary`).
    func muscleSummary(programID: UUID? = nil, since: Date = .distantPast) -> [MuscleSummary] {
        muscleCredits(programID: programID).summary(since: since, until: .distantFuture)
    }
}

extension TrainingTests {
    /// The starter's next day, with its first plan and an exercise not in it.
    private func dayChangesSetUp(_ data: inout TrainingData) throws -> (day: UUID, plan: Variant, other: UUID) {
        let day = try XCTUnwrap(data.programs.first?.nextDayID)
        let plan = try XCTUnwrap(data.routine(day)?.slots.first.flatMap { data.variant($0.variantID) })
        let inDay = Set(data.routine(day)!.slots.compactMap { data.variant($0.variantID)?.exerciseID })
        let other = try XCTUnwrap(data.exercises.first { !inDay.contains($0.id) && $0.mode == .strength }).id
        return (day, plan, other)
    }
    private func setWeight(_ weight: Double, of plan: UUID, in data: inout TrainingData) {
        let v = data.variants.firstIndex { $0.id == plan }!
        data.variants[v].workingWeight = weight
        for s in data.variants[v].sets.indices where data.variants[v].sets[s].load == .working { data.variants[v].sets[s].weightOverride = nil }
    }
    /// Checks every set of the workout at its planned weight and reps, and finishes it.
    private func finishAsPlanned(_ data: inout TrainingData, savingDayChanges: Bool = false) throws {
        let now = Date()
        for e in data.activeSession!.exercises.indices {
            for s in data.activeSession!.exercises[e].sets.indices {
                let set = data.activeSession!.exercises[e].sets[s]
                data.activeSession!.exercises[e].sets[s].reps = set.plan.repCeiling ?? set.plan.reps
                data.activeSession!.exercises[e].sets[s].completedAt = now
            }
        }
        try data.finish(now: now.addingTimeInterval(60), savingDayChanges: savingDayChanges)
    }

    func testChangesBeforeAWorkoutAreForThatWorkoutOnly() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        let saved = data.routine(day)!, plans = data.variants
        var heavier = plan; heavier.workingWeight += 20; heavier.sets.append(SetPlan())
        try data.changeForNextWorkout(day) { d in
            d.variants[d.variants.firstIndex { $0.id == plan.id }!] = heavier
            try d.addExercises([other], to: day)
            d.routines[d.routines.firstIndex { $0.id == day }!].notes = "Light knees"
        }
        XCTAssertTrue(data.hasDayChanges(day))
        // The day and the plans read as saved everywhere else.
        XCTAssertEqual(data.routine(day), saved)
        XCTAssertEqual(data.variants, plans)
        // A rename is kept at once and is not one of the changes.
        try data.changeForNextWorkout(day) { d in d.routines[d.routines.firstIndex { $0.id == day }!].name = "Heavy" }
        var renamed = saved; renamed.name = "Heavy"
        XCTAssertEqual(data.routine(day), renamed)
        let changed = data.withChanges(to: day)
        XCTAssertEqual(changed.routine(day)?.notes, "Light knees")
        XCTAssertEqual(changed.variant(plan.id), heavier)
        let added = changed.routine(day)!.slots.last!.variantID

        try data.start(routineID: day)
        let session = try XCTUnwrap(data.activeSession)
        XCTAssertEqual(session.name, "Heavy")
        XCTAssertEqual(session.exercises.count, saved.slots.count + 1)
        XCTAssertEqual(session.exercises.first?.sets.count, plan.sets.count + 1)
        XCTAssertEqual(session.exercises.last?.exerciseID, other)
        XCTAssertEqual(data.routine(day), renamed)
        XCTAssertEqual(data.variant(plan.id), plan)
        XCTAssertFalse(data.hasDayChanges(day))
        XCTAssertNotNil(data.variant(added))
        try finishAsPlanned(&data)
        XCTAssertNil(data.sessions.last?.dayChanges)
        XCTAssertFalse(data.hasDayChanges(day))
        XCTAssertEqual(data.routine(day), renamed)
        _ = try data.validated()
    }

    func testCancellingAWorkoutGivesItsDayTheChangesBack() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        let library = data.variants
        try data.changeForNextWorkout(day) { d in
            try d.addExercises([other], to: day)
            self.setWeight(60, of: plan.id, in: &d)
            d.removeSlot(d.routine(day)!.slots[1].id, from: day)
        }
        let changes = data.dayChanges, changed = data.withChanges(to: day)
        try data.start(routineID: day)
        // The changes last through a relaunch during the workout.
        data = try LocalRepository.decode(LocalRepository.encode(data))
        data.discardWorkout()
        XCTAssertEqual(data.dayChanges, changes)
        XCTAssertEqual(data.withChanges(to: day), changed)
        XCTAssertEqual(data.variants, library)
        try data.start(routineID: day)
        XCTAssertEqual(data.activeSession?.exercises.last?.exerciseID, other)
        XCTAssertEqual(data.activeSession?.exercises.first?.sets.last?.weight, 60)
        _ = try data.validated()
    }

    func testAWeightChangedForOneWorkoutGoesBackAfterIt() throws {
        var data = TrainingData.starter()
        let (day, plan, _) = try dayChangesSetUp(&data)
        setWeight(100, of: plan.id, in: &data)
        data.variants[data.variants.firstIndex { $0.id == plan.id }!].progression.mode = .linear
        let next = try XCTUnwrap(data.routine(day)?.slots.dropFirst().compactMap { data.variant($0.variantID) }.first { data.exercise($0.exerciseID)?.mode == .strength })
        setWeight(80, of: next.id, in: &data)
        data.variants[data.variants.firstIndex { $0.id == next.id }!].progression.mode = .linear
        let saved = data.variant(plan.id)!
        try data.changeForNextWorkout(day) { self.setWeight(60, of: plan.id, in: &$0) }
        try data.start(routineID: day)
        XCTAssertEqual(data.activeSession?.exercises.first?.sets.last?.weight, 60)
        try finishAsPlanned(&data)
        XCTAssertEqual(data.variant(plan.id), saved)
        // The day's other plans progress as they always do, and so does this one when only its sets were changed.
        let increment = next.progression.increment
        XCTAssertEqual(data.variant(next.id)!.workingWeight, 80 + increment, accuracy: 0.001)
        try data.changeForNextWorkout(day) { d in d.variants[d.variants.firstIndex { $0.id == plan.id }!].sets.append(SetPlan()) }
        XCTAssertTrue(data.hasDayChanges(day))
        try data.start(routineID: day)
        try finishAsPlanned(&data)
        XCTAssertEqual(data.variant(plan.id)!.workingWeight, 100 + saved.progression.increment, accuracy: 0.001)
        XCTAssertEqual(data.variant(plan.id)!.sets.count, saved.sets.count)
    }

    func testSaveToPlanTakesAnExerciseAddedBeforeTheWorkout() throws {
        for all in [false, true] {
            var data = TrainingData.starter()
            let (day, plan, other) = try dayChangesSetUp(&data)
            let count = data.routine(day)!.slots.count
            try data.changeForNextWorkout(day) { d in
                try d.addExercises([other], to: day)
                let slots = d.routine(day)!.slots
                d.moveSlot(slots.last!.id, routineID: day, relativeTo: slots[0].id, after: true)
                self.setWeight(60, of: plan.id, in: &d)
            }
            try data.start(routineID: day)
            let item = data.activeSession!.exercises[1]
            XCTAssertEqual(item.exerciseID, other)
            // Linking it for future sessions says what to do first.
            let pair = Set(data.activeSession!.exercises.prefix(2).map(\.id))
            var linked = data
            do { try linked.linkSessionExercises(pair, rest: 60, saveFuture: true); XCTAssertTrue(false) }
            catch { XCTAssertEqual(error as? TrainingError, .invalid("Save added exercises to the day before linking future sessions.")) }
            if all { try data.saveSessionPlans() } else { try data.saveSessionPlan(item.id) }
            XCTAssertEqual(data.routine(day)!.slots.count, count + 1)
            XCTAssertEqual(data.routine(day)!.slots[1].variantID, item.variantID)
            try data.linkSessionExercises(pair, rest: 60, saveFuture: true)
            // What was saved stays when the workout is cancelled, and is in the day once.
            data.discardWorkout()
            XCTAssertNotNil(data.variant(item.variantID))
            XCTAssertEqual(data.withChanges(to: day).routine(day)!.slots.count, count + 1)
            XCTAssertEqual(data.variant(plan.id)!.workingWeight, all ? 60 : plan.workingWeight, accuracy: 0.001)
            XCTAssertEqual(data.withChanges(to: day).variant(plan.id)!.workingWeight, 60, accuracy: 0.001)
            _ = try data.validated()
        }
    }

    func testFinishCanSaveTheDaysChanges() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        try data.changeForNextWorkout(day) { self.setWeight(60, of: plan.id, in: &$0) }
        try data.start(routineID: day)
        XCTAssertFalse(data.workoutHasUnsavedExercises)
        data.discardWorkout()
        let removed = data.routine(day)!.slots[1].id
        try data.changeForNextWorkout(day) { d in
            try d.addExercises([other], to: day)
            d.removeSlot(removed, from: day)
        }
        let changed = data.withChanges(to: day).routine(day)!
        try data.start(routineID: day)
        XCTAssertTrue(data.workoutHasUnsavedExercises)
        try finishAsPlanned(&data, savingDayChanges: true)
        XCTAssertEqual(data.routine(day), changed)
        XCTAssertFalse(data.hasDayChanges(day))
        XCTAssertTrue(data.variant(plan.id)!.workingWeight >= 60)
        XCTAssertLessThan(data.variant(plan.id)!.workingWeight, 60 + plan.progression.increment + 0.001)
        _ = try data.validated()
    }

    func testDayChangesStayOnTheirDeviceAndLeaveProgressAlone() throws {
        let start = TrainingData.starter()
        var a = start, b = start
        let (day, plan, other) = try dayChangesSetUp(&a)
        setWeight(100, of: plan.id, in: &a)
        var stateA = DeviceSyncState(), stateB = DeviceSyncState()
        try stateA.capture(a)
        b = try stateB.merge([stateA], into: b)
        try a.changeForNextWorkout(day) { d in
            try d.addExercises([other], to: day)
            d.variants[d.variants.firstIndex { $0.id == plan.id }!].sets.append(SetPlan())
        }
        try stateA.capture(a)
        b = try stateB.merge([stateA], into: b)
        XCTAssertEqual(b.routine(day)?.slots.count, start.routine(day)?.slots.count)
        XCTAssertNil(b.dayChanges)
        // The other device moves the plan on and adds an exercise of its own to the day.
        setWeight(110, of: plan.id, in: &b)
        try b.addExercises([other], to: day)
        let theirs = b.routine(day)!.slots.last!
        try stateB.capture(b)
        a = try stateA.merge([stateB], into: a)
        XCTAssertTrue(a.hasDayChanges(day))
        XCTAssertEqual(a.withChanges(to: day).routine(day)?.slots.count, start.routine(day)!.slots.count + 2)
        XCTAssertTrue(a.withChanges(to: day).routine(day)!.slots.contains(theirs))
        for discards in [true, false] {
            var next = a
            if discards { next.discardDayChanges(day) } else { try next.start(routineID: day); try finishAsPlanned(&next) }
            XCTAssertTrue(next.variant(plan.id)!.workingWeight >= 110)
            XCTAssertTrue(next.routine(day)!.slots.contains(theirs))
        }
    }

    func testSaveDayKeepsTheChangesForEveryWorkout() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        try data.changeForNextWorkout(day) { d in try d.addExercises([other], to: day); self.setWeight(60, of: plan.id, in: &d) }
        let changed = data.withChanges(to: day)
        data.saveDayChanges(day)
        XCTAssertFalse(data.hasDayChanges(day))
        XCTAssertNil(data.dayChanges)
        XCTAssertEqual(data.routine(day), changed.routine(day))
        XCTAssertEqual(data.variants, changed.variants)
        try data.start(routineID: day)
        XCTAssertEqual(data.activeSession?.exercises.last?.exerciseID, other)
        data.discardWorkout()
        XCTAssertFalse(data.hasDayChanges(day))
    }

    func testDiscardChangesPutsTheDayBackAndUndoBringsThemBack() throws {
        var data = TrainingData.starter()
        let (day, _, other) = try dayChangesSetUp(&data)
        let before = data, saved = data.routine(day)!
        try data.changeForNextWorkout(day) { d in
            try d.addExercises([other], to: day)
            d.removeSlot(saved.slots[0].id, from: day)
        }
        let changed = data
        let undo = try XCTUnwrap(data.discardDayChanges(day))
        XCTAssertEqual(data, before)
        try data.restoreDayChanges(undo)
        XCTAssertEqual(data, changed)
        // Taking the changes back by hand leaves none.
        try data.changeForNextWorkout(day) { d in d.routines[d.routines.firstIndex { $0.id == day }!].slots = saved.slots }
        XCTAssertEqual(data, before)
    }

    func testAnExerciseRemovedForOneWorkoutComesBackWithItsPlan() throws {
        var data = TrainingData.starter()
        let (day, _, other) = try dayChangesSetUp(&data)
        // One added for the workout and then swapped: neither plan is in the library.
        try data.changeForNextWorkout(day) { try $0.addExercises([other], to: day) }
        let slotID = data.withChanges(to: day).routine(day)!.slots.last!.id
        let inDay = Set(data.withChanges(to: day).routine(day)!.slots.compactMap { data.withChanges(to: day).variant($0.variantID)?.exerciseID })
        let swap = data.exercises.first { !inDay.contains($0.id) && $0.mode == .strength }!.id
        try data.changeForNextWorkout(day) { try $0.swapSlotExercise(routineID: day, slotID: slotID, to: swap) }
        let changed = data, view = data.withChanges(to: day)
        let slot = view.routine(day)!.slots.last!, plans = view.planWithSource(slot.variantID)
        XCTAssertEqual(plans.count, 2)
        try data.changeForNextWorkout(day) { $0.removeSlot(slot.id, from: day) }
        XCTAssertFalse(data.hasDayChanges(day))
        try data.changeForNextWorkout(day) { try $0.restoreSlot(slot, at: 99, in: day, plans: plans) }
        XCTAssertEqual(Set(data.withChanges(to: day).variants.map(\.id)), Set(changed.withChanges(to: day).variants.map(\.id)))
        XCTAssertEqual(data.withChanges(to: day).routine(day), view.routine(day))
        try data.start(routineID: day)
        XCTAssertEqual(data.activeSession?.exercises.last?.exerciseID, swap)
        _ = try data.validated()
        data.discardWorkout()
        XCTAssertEqual(data.variants, changed.variants)
        // Undoing a removal leaves nothing behind that a later saved edit could be taken for.
        data.discardDayChanges(day)
        let first = data.routine(day)!.slots[0], firstPlans = data.planWithSource(first.variantID)
        try data.changeForNextWorkout(day) { $0.removeSlot(first.id, from: day) }
        try data.changeForNextWorkout(day) { try $0.restoreSlot(first, at: 0, in: day, plans: firstPlans) }
        XCTAssertNil(data.dayChanges)
        data.variants[data.variants.firstIndex { $0.id == first.variantID }!].sets.append(SetPlan())
        let edited = data.variant(first.variantID)
        XCTAssertFalse(data.hasDayChanges(day))
        try data.start(routineID: day)
        XCTAssertEqual(data.variant(first.variantID), edited)
    }

    func testChangesSavedAtOnce() throws {
        var data = TrainingData.starter()
        let (day, _, other) = try dayChangesSetUp(&data)
        // A day whose workout is running keeps what is changed in it, as does an empty day being built.
        try data.start(routineID: day)
        try data.changeForNextWorkout(day) { try $0.addExercises([other], to: day) }
        XCTAssertNil(data.dayChanges)
        XCTAssertEqual(data.routine(day)?.slots.last.flatMap { data.variant($0.variantID)?.exerciseID }, other)
        data.discardWorkout()
        let program = data.programs[0].id
        let empty = try data.addDay(to: program, name: "New")
        try data.changeForNextWorkout(empty) { try $0.addExercises([other], to: empty) }
        XCTAssertNil(data.dayChanges)
        XCTAssertEqual(data.routine(empty)?.slots.count, 1)
        // A change elsewhere is kept as made, a copy of the changed day included, and a deleted day's changes go with it.
        try data.changeForNextWorkout(day) { $0.settings.fillsRepsOnCheck.toggle() }
        XCTAssertNil(data.dayChanges)
        try data.changeForNextWorkout(day) { try $0.addExercises([other], to: day) }
        let count = data.withChanges(to: day).routine(day)!.slots.count
        var copy: UUID?
        try data.changeForNextWorkout(day) { copy = try $0.addDay(to: program, templateID: day, name: "Copy") }
        XCTAssertEqual(data.routine(copy!)?.slots.count, count)
        XCTAssertFalse(data.hasDayChanges(copy!))
        XCTAssertTrue(data.hasDayChanges(day))
        _ = try data.validated()
        data.removeDay(day)
        XCTAssertNil(data.dayChanges)
    }

    func testEditsToTheWholeLibraryReachDayChanges() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        let type = CustomSetType(name: "Pause", badge: "P", countsAs: .working)
        try data.saveSetType(type)
        try data.changeForNextWorkout(day) { d in
            try d.addExercises([other], to: day)
            let v = d.variants.firstIndex { $0.id == plan.id }!
            d.variants[v].sets[d.variants[v].sets.count - 1].customTypeID = type.id
        }
        let added = data.withChanges(to: day).routine(day)!.slots.last!.variantID
        XCTAssertFalse(data.canDeleteExercise(other))
        data.setAppUnit(data.settings.unit == .lb ? .kg : .lb)
        XCTAssertEqual(data.withChanges(to: day).variant(added)?.rounding, data.settings.unit.defaultRounding)
        data.removeSetType(type.id)
        XCTAssertFalse(data.withChanges(to: day).variants.flatMap(\.sets).contains { $0.customTypeID == type.id })
    }

    func testDayChangesSurviveARelaunchAndOlderLibrariesStillRead() throws {
        var data = TrainingData.starter()
        let (day, plan, other) = try dayChangesSetUp(&data)
        let saved = data
        try data.changeForNextWorkout(day) { d in try d.addExercises([other], to: day); self.setWeight(60, of: plan.id, in: &d) }
        XCTAssertEqual(try LocalRepository.decode(LocalRepository.encode(data)), data)
        // A library without the field, or with changes this build can't read or use, still opens with its days as saved.
        func json(_ data: TrainingData) throws -> [String: Any] { try XCTUnwrap(JSONSerialization.jsonObject(with: LocalRepository.encode(data)) as? [String: Any]) }
        func read(_ json: [String: Any]) throws -> TrainingData { try LocalRepository.decode(JSONSerialization.data(withJSONObject: json)) }
        var file = try json(data)
        file["dayChanges"] = nil
        XCTAssertEqual(try read(file), saved)
        file["dayChanges"] = ["not a day"]
        XCTAssertEqual(try read(file), saved)
        var broken = data
        broken.dayChanges![0].plans[0].restSeconds = -5
        XCTAssertEqual(try read(json(broken)), saved)
        // One written while a changed day was kept in place reads as the saved day with its changes.
        let changed = data.withChanges(to: day)
        var held = try json({ var d = changed; d.dayChanges = nil; return d }())
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        func object<T: Encodable>(_ value: T) throws -> Any { try JSONSerialization.jsonObject(with: encoder.encode(value)) }
        held["heldDays"] = [["day": try object(saved.routine(day)!), "plans": try object(saved.routine(day)!.slots.compactMap { saved.variant($0.variantID) })]]
        let moved = try read(held)
        XCTAssertEqual(moved.routine(day), saved.routine(day))
        XCTAssertEqual(moved.variant(plan.id), plan)
        XCTAssertEqual(moved.withChanges(to: day).routine(day), changed.routine(day))
        XCTAssertEqual(moved.withChanges(to: day).variant(plan.id), changed.variant(plan.id))
    }
}

extension TrainingTests {
    func testPlannedExercisesLeftUndoneWhenAWorkoutEndsAreLeftOut() throws {
        var data = TrainingData.starter()
        let day = try XCTUnwrap(data.programs.first?.nextDayID)
        try data.start(routineID: day)
        let names = data.activeSession!.exercises.map(\.name)
        XCTAssertGreaterThan(names.count, 1)
        // While the workout runs nothing is left out yet.
        let first = data.activeSession!.exercises[0]
        try data.toggleSet(exerciseID: first.id, setID: first.sets[0].id)
        XCTAssertEqual(data.activeSession!.planChanges.removed, [])
        try data.finish()
        XCTAssertEqual(data.sessions.last!.planChanges.removed, Array(names.dropFirst()))
        // A skipped workout was skipped whole, so it lists nothing left out.
        var skipped = data.sessions.last!; skipped.skipped = true
        XCTAssertEqual(skipped.planChanges.removed, [])
    }
}
