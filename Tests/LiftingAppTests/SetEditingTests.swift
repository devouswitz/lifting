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
}
