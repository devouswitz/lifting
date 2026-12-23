import XCTest
@testable import LiftingApp
@testable import LiftingCore

final class DraftHistoryTests: XCTestCase {
    /// A max typed for a block's weeks was a 1RM, and undo puts back an exercise that had none or a training max.
    func testUndoingABlockLeavesTheMaxTypedForItOut() throws {
        let data = TrainingData()
        var draft = data.draft(of: ProgramPreset.all(.lb)[0])
        for l in draft.lifts.indices { draft.lifts[l].max = 100 }
        let item = draft.days[0].items[0], block = ProgramPreset.all(.lb)[2].blocks(for: nil)[0]
        var history = DraftHistory(draft)
        history.change { data.take(block, for: item.id, in: &$0) }
        history.draft.lifts[history.draft.lifts.firstIndex { $0.id == history.draft.item(item.id)!.liftID }!].max = 205
        history.undo()
        XCTAssertEqual(history.draft.lift(item.liftID)?.max, 100)
        // One typed for the same weeks stays.
        history.change { $0.removeItem($0.days[1].items[0].id) }
        history.draft.lifts[history.draft.lifts.firstIndex { $0.id == item.liftID }!].max = 110
        history.undo()
        XCTAssertEqual(history.draft.lift(item.liftID)?.max, 110)
    }

    /// Taking out a week changes no exercise for another.
    func testUndoingADeletedWeekKeepsAMaxTypedSince() throws {
        let data = TrainingData()
        var draft = data.draft(of: ProgramPreset.all(.lb)[0])
        for l in draft.lifts.indices { draft.lifts[l].max = 180 }
        var history = DraftHistory(draft)
        history.change { $0.removeWeek(0) }
        XCTAssertTrue(history.canUndo)
        history.draft.lifts[0].max = 190
        history.undo()
        XCTAssertEqual(history.draft.days[0].items[0].weeks.count, draft.days[0].items[0].weeks.count)
        XCTAssertEqual(history.draft.lifts[0].max, 190)
    }

    /// The days left as they were still read the max.
    func testUndoingOneDaysWeeksKeepsTheMaxTheOthersRead() throws {
        let data = TrainingData()
        var draft = data.draft(of: ProgramPreset.all(.lb)[2])
        draft.lifts[0].max = 200
        var history = DraftHistory(draft)
        history.change { $0.copyWeeks(from: draft.days[0].items[0].id, to: draft.days[1].items[0].id) }
        XCTAssertTrue(history.canUndo)
        history.draft.lifts[0].max = 210
        history.undo()
        XCTAssertEqual(history.draft.lifts[0].max, 210)
    }

    /// GZCLP's tiers have weights of their own.
    func testUndoingAnotherTierPutsItsWeightBack() throws {
        let data = TrainingData(), gzclp = ProgramPreset.all(.lb)[1]
        var draft = data.draft(of: gzclp)
        let item = draft.days[0].items[0], l = draft.lifts.firstIndex { $0.id == item.liftID }!
        draft.lifts[l].max = 120
        var history = DraftHistory(draft)
        history.change { data.take(gzclp.blocks(for: nil)[1], for: item.id, in: &$0) }
        history.draft.lifts[history.draft.lifts.firstIndex { $0.id == history.draft.item(item.id)!.liftID }!].max = 80
        history.undo()
        XCTAssertEqual(history.draft.lift(item.liftID)?.max, 120)
        // A weight typed after its sets were changed in part stays.
        history.change { $0.adjust(page: 0, item: item.id, reps: 1) }
        history.draft.lifts[l].max = 125
        history.undo()
        XCTAssertEqual(history.draft.lift(item.liftID)?.max, 125)
    }
}
