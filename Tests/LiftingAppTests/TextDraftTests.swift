import XCTest
@testable import LiftingApp

final class TextDraftTests: XCTestCase {
    /// Today's note is being typed and has been saved; last time's note is then copied in, or an undo puts back an
    /// earlier note, while the field still has the keyboard. Ending the edit, or the app leaving the front, saves
    /// nothing, and the field shows the new note.
    func testAChangeMadeElsewhereWhileTheFieldHasTheKeyboardIsNotSavedOver() {
        var draft = TextDraft("")
        draft.type("Felt heavy")
        XCTAssertTrue(draft.typed)
        draft.markSaved("Felt heavy")
        draft.savedChanged(to: "Felt heavy")
        XCTAssertFalse(draft.typed)
        draft.savedChanged(to: "Felt heavy\nElbows in")
        XCTAssertFalse(draft.typed)
        XCTAssertEqual(draft.text, "Felt heavy\nElbows in")
        // The same with the store saving the typing just before its own change, as Copy and Pin do.
        var held = TextDraft("Old")
        held.type("Old, then new")
        held.markSaved("Old, then new")
        held.savedChanged(to: "")
        XCTAssertFalse(held.typed)
        XCTAssertEqual(held.text, "")
    }

    func testTypingNotSavedYetStaysAndIsWhatTheFieldSaves() {
        var draft = TextDraft("Bench")
        draft.type("Bench day")
        draft.savedChanged(to: "Synced name")
        XCTAssertTrue(draft.typed)
        XCTAssertEqual(draft.text, "Bench day")
    }

    func testAFieldsOwnSaveComingBackLeavesWhatIsBeingTypedAlone() {
        var draft = TextDraft("Push")
        draft.type("Push ")
        // A name is saved without the space at its end; the field keeps the space being typed.
        draft.markSaved("Push ")
        draft.savedChanged(to: "Push")
        XCTAssertEqual(draft.text, "Push ")
        XCTAssertFalse(draft.typed)
        draft.type("Push A")
        draft.markSaved("Push A")
        draft.type("Push AB")
        draft.savedChanged(to: "Push A")
        XCTAssertEqual(draft.text, "Push AB")
        XCTAssertTrue(draft.typed)
    }
}
