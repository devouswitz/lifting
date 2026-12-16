import SwiftUI
import XCTest
import LiftingCore
@testable import LiftingApp

/// The rules behind a set's keypads, rows and text, checked without drawing the screens.
final class SetEditingTests: XCTestCase {
    func testAPercentageCannotBeConfirmedEmpty() throws {
        // The workout, the day, the Warm-ups sheet and a warm-up's details all build this keypad.
        let keypad = SetField.percent.edit(value: 50, context: "Squat", unit: .lb, mode: .strength, previous: nil, next: nil) { _ in true }
        XCTAssertTrue(keypad.requiresValue)

        // Weight Settings on the Percent rule.
        let plan = SetPlan(kind: .warmup, load: .percent, percent: 50, reps: 5, repCeiling: nil)
        var entry = KeypadValue.number(NumericEntry(value: plan.percent, maximum: 1000, integer: false))
        XCTAssertEqual(LoadRuleEditor.applying(entry, to: plan, unit: .lb), plan)
        entry.press(.clear(includingSuggestion: false))
        XCTAssertNil(LoadRuleEditor.applying(entry, to: plan, unit: .lb))
        entry.press(.digit("6"))
        entry.press(.digit("5"))
        XCTAssertEqual(LoadRuleEditor.applying(entry, to: plan, unit: .lb)?.percent, 65)

        // An empty Working entry still saves: the set follows the sets before it.
        var working = plan
        working.load = .working
        working.weightOverride = 50
        var weight = KeypadValue.number(NumericEntry(value: 110, maximum: 100000, integer: false))
        weight.press(.clear(includingSuggestion: false))
        XCTAssertNil(try XCTUnwrap(LoadRuleEditor.applying(weight, to: working, unit: .lb)).weightOverride)
    }

    @MainActor func testTypingAnRPEPastTenSavesTenWithoutAnError() throws {
        let store = AppStore(arguments: ["--showcase"])
        store.start(try XCTUnwrap(store.data.routines.first))
        let item = try XCTUnwrap(store.data.activeSession?.exercises.first)
        let setID = try XCTUnwrap(item.sets.first?.id)
        func logged() -> Double? { store.data.activeSession?.exercises.first { $0.id == item.id }?.sets.first { $0.id == setID }?.rpe }
        // A set's details save each digit of a logged RPE as it is typed: 1, then 11.
        let row = NumberRow("Logged RPE", value: Binding(get: logged, set: { rpe in
            store.editExercise(item.id) { exercise in if let i = exercise.sets.firstIndex(where: { $0.id == setID }) { exercise.sets[i].rpe = rpe } }
        }), range: rpeScale)
        row.value = 1
        row.value = 11
        XCTAssertNil(store.error)
        XCTAssertEqual(logged(), 10)
        row.value = nil
        XCTAssertNil(logged())

        // A percentage beside its stepper stops at the stepper's bounds.
        var percent = 70.0
        let drop = NumberRow("Reduce each drop (%)", value: Binding(get: { percent }, set: { percent = $0 }), range: 0...95)
        drop.value = 120
        XCTAssertEqual(percent, 95)
    }

    func testWeightAndRepsStayOnOneLineAt320PointsWide() throws {
        var data = TrainingData.starter(unit: .lb)
        try data.start(routineID: data.routines[0].id)
        var item = try XCTUnwrap(data.activeSession?.exercises.first)
        var settings = data.settings
        settings.rpeOnlyWhenUsed = true
        // The set table is the screen less 64 points of padding: 256 points at 320 wide, 311 at 375.
        func columns(_ width: CGFloat) -> SetTableColumns { SetTableColumns(item: item, settings: settings, typeSize: .large, roomy: false, width: width) }
        XCTAssertTrue(columns(256).weight && columns(256).reps && !columns(256).rpe)
        XCTAssertFalse(columns(256).wraps(at: .large))
        XCTAssertTrue(columns(250).wraps(at: .large))
        // With RPE as well, the row wraps at 320 and stays on one line at 375.
        item.sets[0].plan.rpe = 8
        XCTAssertTrue(columns(256).wraps(at: .large))
        XCTAssertFalse(columns(311).wraps(at: .large))
    }

    func testADraggedSetLandsOnlyAmongItsOwnGroup() throws {
        // A day's exercise card: two warm-ups, a set just changed from warm-up to work, and a work set, in one table.
        let first = UUID(), second = UUID(), changed = UUID(), work = UUID()
        let resting = Dictionary(uniqueKeysWithValues: [first, second, changed, work].enumerated().map { index, id in
            (id, CGRect(x: 0, y: CGFloat(index) * 52, width: 300, height: 44))
        })
        let warmups: Set<UUID> = [first, second]
        let rows = RowFrames()
        let reordering = Reordering(space: "sets", lifted: .constant(nil), rows: rows, canLand: { warmups.contains($0) == warmups.contains($1) }) { _, _, _ in }
        func drag(_ id: UUID, by offset: CGFloat) throws -> (id: UUID, after: Bool)? {
            let frame = try XCTUnwrap(resting[id])
            // A lifted row's frame follows the finger.
            rows.frames = resting
            rows.frames[id] = frame.offsetBy(dx: 0, dy: offset)
            return reordering.target(for: LiftedRow(id: id, offset: offset, location: CGPoint(x: frame.midX, y: frame.midY + offset)))
        }
        // The first warm-up held over the changed set goes after the last warm-up.
        let warmup = try drag(first, by: 104)
        XCTAssertEqual(warmup?.id, second)
        XCTAssertEqual(warmup?.after, true)
        // The work set held between the warm-ups goes before the changed set, now the first work set.
        let set = try drag(work, by: -130)
        XCTAssertEqual(set?.id, changed)
        XCTAssertEqual(set?.after, false)
    }

    func testALoadReadsWithItsUnitAlikeInRecordsSummariesAndVoiceOver() throws {
        XCTAssertNil(loadTextWithUnit(nil, mode: .strength, unit: .kg))
        XCTAssertEqual(loadTextWithUnit(70.625, mode: .strength, unit: .kg), "70.625 kg")
        XCTAssertEqual(loadTextWithUnit(nil, mode: .bodyweight, unit: .kg), "BW")
        XCTAssertEqual(loadTextWithUnit(-20, mode: .bodyweight, unit: .kg), "−20 kg")
        XCTAssertEqual(recordWeightText(nil, mode: .strength, unit: .kg), "0 kg")
        XCTAssertEqual(recordWeightText(0, mode: .bodyweight, unit: .kg), "BW")
        XCTAssertEqual(recordWeightText(WeightUnit.lb.kilograms(25), mode: .bodyweight, unit: .lb), "+25 lb")

        var set = LoggedSet(plan: SetPlan(), variant: try XCTUnwrap(TrainingData.starter().variants.first))
        set.weight = 70.625
        set.reps = 8
        set.rpe = 8.5
        XCTAssertEqual(loggedSetSummary(set, unit: .kg), "70.625 kg · 8 reps · RPE 8.5")
        XCTAssertEqual(setText(set, mode: .strength, unit: .kg), "70.625 kg × 8 · RPE 8.5")
        XCTAssertEqual(setText(set, mode: .strength, unit: .kg, unitLabel: false), "70.625 × 8 · RPE 8.5")
        set.weight = nil
        XCTAssertEqual(loggedSetSummary(set, unit: .kg), "8 reps · RPE 8.5")
        XCTAssertEqual(loggedSetSummary(set, mode: .bodyweight, unit: .kg), "BW · 8 reps · RPE 8.5")
        XCTAssertEqual(setText(set, mode: .bodyweight, unit: .kg), "BW × 8 · RPE 8.5")
    }

    func testACompletedSetWithoutACountShowsADashNotItsTarget() throws {
        let data = TrainingData.starter()
        let variant = try XCTUnwrap(data.variants.first), exercise = try XCTUnwrap(data.exercise(variant.exerciseID))
        func set() -> LoggedSet {
            var set = LoggedSet(plan: SetPlan(reps: 8, repCeiling: 12), variant: variant)
            set.weight = WeightUnit.lb.kilograms(135); set.reps = nil
            return set
        }
        // A set still to do shows the range it aims for.
        var pending = set()
        XCTAssertEqual(loggedRepsText(pending), "8–12")
        XCTAssertEqual(loggedSetSummary(pending, unit: .lb), "135 lb · 8–12 reps")
        // Done without a count, History, History > Edit and Progress show a dash.
        pending.completedAt = .now
        XCTAssertEqual(loggedRepsText(pending), "–")
        XCTAssertEqual(loggedSetSummary(pending, unit: .lb), "135 lb")
        XCTAssertEqual(setText(pending, mode: .strength, unit: .lb), "135 lb × –")
        var item = SessionExercise(variant: variant, exercise: exercise)
        item.sets = [set(), set()].map { var done = $0; done.completedAt = .now; return done }
        XCTAssertEqual(loggedExerciseSummary(item, unit: .lb), "2 sets · 135 lb")
    }

    func testOneRepAndOneSetAreSingular() throws {
        var set = LoggedSet(plan: SetPlan(), variant: try XCTUnwrap(TrainingData.starter().variants.first))
        set.weight = WeightUnit.lb.kilograms(315); set.reps = 1
        XCTAssertEqual(loggedSetSummary(set, unit: .lb), "315 lb · 1 rep")
        set.weight = nil
        XCTAssertEqual(setText(set, mode: .strength, unit: .lb), "1 rep")
        set.reps = 2
        XCTAssertEqual(setText(set, mode: .strength, unit: .lb), "2 reps")
        XCTAssertEqual(counted(1, "set"), "1 set")
    }

    func testABodyweightLoadRangePutsTheUnitOnTheNumber() {
        let lb = WeightUnit.lb
        XCTAssertEqual(loadSummary([lb.kilograms(-20), nil], mode: .bodyweight, unit: .lb), "−20 lb to BW")
        XCTAssertEqual(loadSummary([nil, lb.kilograms(25)], mode: .bodyweight, unit: .lb), "BW to +25 lb")
        XCTAssertEqual(loadSummary([lb.kilograms(10), lb.kilograms(25)], mode: .bodyweight, unit: .lb), "+10 to +25 lb")
        XCTAssertEqual(loadSummary([lb.kilograms(25)], mode: .bodyweight, unit: .lb), "+25 lb")
    }

    func testGoalRepsOnAFailureSetNeverLeavesAHiddenMaximum() {
        // An 8-12 set made a Failure set aims at 8+ and keeps its range behind the goal.
        var plan = SetPlan(reps: 8, repCeiling: 12)
        plan.changeType(to: .failure)
        let fields = RepTargetFields(plan: Binding(get: { plan }, set: { plan = $0 }))
        // Set Details saves each digit as it is typed: 1, then 15, past the range.
        fields.goalReps.wrappedValue = 1
        fields.goalReps.wrappedValue = 15
        XCTAssertTrue(plan.isValid)
        XCTAssertEqual(plan.repTarget, "15+")
        // A goal within the range keeps it, so leaving Failure brings it back.
        var within = SetPlan(reps: 8, repCeiling: 12)
        within.changeType(to: .failure)
        RepTargetFields(plan: Binding(get: { within }, set: { within = $0 })).goalReps.wrappedValue = 10
        within.changeType(to: .working)
        XCTAssertEqual(within.repTarget, "10-12")
        // A cleared goal leaves no range either.
        fields.goalReps.wrappedValue = nil
        XCTAssertTrue(plan.isValid)
        XCTAssertNil(plan.repCeiling)
    }

    @MainActor func testRemovingAnExerciseFromADayOffersUndoOnlyForWhatWasRemoved() throws {
        let store = AppStore(arguments: ["--showcase"])
        let day = try XCTUnwrap(store.data.routines.first { $0.slots.count > 1 })
        let slot = day.slots[1]
        // A removal the store refuses leaves the day as it was and offers nothing to undo.
        store.storageBlocked = true
        store.removeSlot(slot.id, from: day.id)
        XCTAssertEqual(store.data.routine(day.id)?.slots, day.slots)
        XCTAssertNil(store.undoStep)
        store.storageBlocked = false
        store.error = nil
        // Undo puts the exercise back in its place.
        store.removeSlot(slot.id, from: day.id)
        XCTAssertEqual(store.data.routine(day.id)?.slots.count, day.slots.count - 1)
        store.undo()
        XCTAssertEqual(store.data.routine(day.id)?.slots, day.slots)
        XCTAssertNil(store.error)
        // Once the day is deleted, Undo brings nothing back and says why.
        store.removeSlot(slot.id, from: day.id)
        store.perform { $0.removeDay(day.id) }
        store.undo()
        XCTAssertNil(store.data.routine(day.id))
        XCTAssertNotNil(store.error)
    }

    @MainActor func testAddDayOpensOnlyADayThatWasSaved() throws {
        let store = AppStore(arguments: ["--showcase"])
        let program = try XCTUnwrap(store.data.programs.first)
        // An edit refused after the day is made, here by a name too long to save, leaves no day to open.
        XCTAssertNil(store.create { try $0.addDay(to: program.id, name: String(repeating: "A", count: 201)) })
        XCTAssertEqual(store.data.program(program.id)?.dayIDs, program.dayIDs)
        let day = try XCTUnwrap(store.create { try $0.addDay(to: program.id, name: "Arms") })
        XCTAssertEqual(store.data.routine(day)?.name, "Arms")
    }

    func testNoSwipeBeginsInTheHomeFlickStripAtTheBottomOfTheWindow() {
        // An iPhone with a home indicator: an 852-point window with a 34-point bottom inset.
        XCTAssertTrue(startsAtHomeEdge(y: 840, windowHeight: 852, bottomInset: 34))
        XCTAssertTrue(startsAtHomeEdge(y: 818, windowHeight: 852, bottomInset: 34))
        XCTAssertFalse(startsAtHomeEdge(y: 817, windowHeight: 852, bottomInset: 34))
        XCTAssertFalse(startsAtHomeEdge(y: 400, windowHeight: 852, bottomInset: 34))
        // A phone with a Home button has no strip.
        XCTAssertFalse(startsAtHomeEdge(y: 666, windowHeight: 667, bottomInset: 0))
    }

    func testHoldingAddSetAddsASetOfTheChosenType() throws {
        var data = TrainingData.starter(unit: .lb)
        let paused = CustomSetType(name: "Paused", badge: "P", countsAs: .warmup)
        try data.saveSetType(paused)
        XCTAssertEqual(SetAdder.choices(data), [.working, .drop, .myo, .warmup, .failure, .custom(paused.id)])
        try data.start(routineID: data.routines[0].id)
        let item = try XCTUnwrap(data.activeSession?.exercises.first { $0.mode == .strength })
        // The workout card's adder.
        var techniques: [Technique] = []
        let adder = SetAdder(set: { _ = try? data.addSessionSet(to: item.id) }, warmup: { _ = try? data.addSessionSet(to: item.id, warmup: true) },
                             typed: { kind, id in try? data.addTypedSet(to: item.id, kind: kind, customTypeID: id) },
                             technique: { techniques.append($0) })
        func sets() -> [LoggedSet] { data.activeSession!.exercises.first { $0.id == item.id }!.sets }

        // After a failure set, a tap repeats it; Working from the hold adds a working set.
        adder.add(.failure, types: data.customSetTypes)
        XCTAssertEqual(sets().last?.plan.kind, .failure)
        adder.set()
        XCTAssertEqual(sets().last?.plan.kind, .failure)
        adder.add(.working, types: data.customSetTypes)
        XCTAssertEqual(sets().last?.plan.kind, .working)
        XCTAssertNil(sets().last?.plan.customTypeID)
        XCTAssertEqual(sets().last?.plan.amrap, false)

        // A warm-up goes among the warm-ups, a custom type takes its own kind, and Drop and MYO add their chains.
        let count = sets().count
        adder.add(.warmup, types: data.customSetTypes)
        XCTAssertEqual(sets().count, count + 1)
        XCTAssertEqual(sets().first?.plan.kind, .warmup)
        adder.add(.custom(paused.id), types: data.customSetTypes)
        XCTAssertTrue(sets().contains { $0.plan.customTypeID == paused.id && $0.plan.kind == .warmup })
        adder.add(.drop, types: data.customSetTypes)
        adder.add(.myo, types: data.customSetTypes)
        XCTAssertEqual(techniques, [.drop, .myo])
    }
}
