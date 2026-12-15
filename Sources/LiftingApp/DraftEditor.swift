import SwiftUI

/// Existing records commit on dismissal; creation and batch commands require confirmation.
/// Child navigation never commits the parent draft.
struct DraftEditor<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let valid: Bool
    let changed: Bool
    var saveID = "editor.save"
    var confirmation: String? = nil
    let save: () -> Bool
    /// The form. It is handed `close`, which shuts the editor without saving, for an action such as Delete that
    /// leaves nothing to save.
    @ViewBuilder let content: (_ close: @escaping () -> Void) -> Content
    @State private var resolved = false
    @State private var discarding = false

    var body: some View {
        NavigationStack {
            content(close)
                .keepActionsVisible()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if confirmation != nil || !valid {
                            Button("Cancel") {
                                if confirmation != nil && changed { discarding = true } else { close() }
                            }.keyboardShortcut(.cancelAction)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        if let confirmation {
                            Button(confirmation, action: finish).disabled(!valid)
                                .keyboardShortcut(.defaultAction).accessibilityIdentifier(saveID)
                        } else {
                            // Closing keeps the edits, so it reads as done rather than dismiss.
                            Button("Done", systemImage: "checkmark", action: finish).labelStyle(.iconOnly)
                                .disabled(!valid).keyboardShortcut(.cancelAction)
                        }
                    }
                }
        }
        // Unconfirmed choices are not swiped away: Cancel asks first. An edit that can't be saved needs a fix or Cancel.
        .interactiveDismissDisabled(changed && (confirmation != nil || !valid))
        .discardAlert(isPresented: $discarding, discard: close)
        .storeErrorAlert()
        .onDisappear {
            guard confirmation == nil, !resolved, changed, valid else { return }
            resolved = true
            _ = save()
        }
    }
    private func finish() {
        guard !resolved, valid else { return }
        guard confirmation != nil || changed else { close(); return }
        if save() { close() }
    }
    private func close() { resolved = true; dismiss() }
}

extension DraftEditor {
    /// An editor whose form has no action that closes it without saving.
    init(valid: Bool, changed: Bool, saveID: String = "editor.save", confirmation: String? = nil, save: @escaping () -> Bool,
         @ViewBuilder content: @escaping () -> Content) {
        self.init(valid: valid, changed: changed, saveID: saveID, confirmation: confirmation, save: save) { _ in content() }
    }
}

/// A record as an editor opened it, and the user's edit of it. Sync can change the record while its editor is open,
/// so the edit is measured against the opening copy, and saving applies only the fields the user changed to the
/// record as it is now. Where both changed a field, the user's edit wins.
struct EditedCopy<Value: Equatable> {
    let original: Value
    var value: Value
    init(_ value: Value) { original = value; self.value = value }
    var changed: Bool { value != original }
    /// `latest` with each of `fields` the user changed set to its edited value. `fields` must hold every field the
    /// editor's form changes, or saving drops that edit; a debug build stops where one is missing.
    func applied<each Field: Equatable>(to latest: Value, _ fields: repeat WritableKeyPath<Value, each Field>) -> Value {
        assert(merged(onto: original, repeat each fields) == value, "The editor changed a field it does not save.")
        return merged(onto: latest, repeat each fields)
    }
    private func merged<each Field: Equatable>(onto latest: Value, _ fields: repeat WritableKeyPath<Value, each Field>) -> Value {
        var result = latest
        repeat apply(each fields, to: &result)
        return result
    }
    private func apply<Field: Equatable>(_ field: WritableKeyPath<Value, Field>, to result: inout Value) {
        if value[keyPath: field] != original[keyPath: field] { result[keyPath: field] = value[keyPath: field] }
    }
}

/// An editor's copy of a record, held as view state like `@State`. `_name.changed` and `_name.applied(to:)` read it
/// against the copy the editor opened with, which later changes to the record do not replace.
@propertyWrapper struct Draft<Value: Equatable>: DynamicProperty {
    @State private var copy: EditedCopy<Value>
    init(wrappedValue: Value) { _copy = State(initialValue: EditedCopy(wrappedValue)) }
    var wrappedValue: Value {
        get { copy.value }
        nonmutating set { copy.value = newValue }
    }
    var projectedValue: Binding<Value> { $copy.value }
    var edit: EditedCopy<Value> { copy }
    var changed: Bool { copy.changed }
    func applied<each Field: Equatable>(to latest: Value, _ fields: repeat WritableKeyPath<Value, each Field>) -> Value {
        copy.applied(to: latest, repeat each fields)
    }
}

extension View {
    /// Asks before unsaved choices in a sheet are thrown away.
    func discardAlert(isPresented: Binding<Bool>, discard: @escaping () -> Void) -> some View {
        alert("Discard changes?", isPresented: isPresented) {
            Button("Discard", role: .destructive, action: discard)
            Button("Keep Editing", role: .cancel) {}
        }
    }
}
