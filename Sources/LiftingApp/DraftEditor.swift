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
    @ViewBuilder let content: () -> Content
    @State private var resolved = false
    @State private var discarding = false

    var body: some View {
        NavigationStack {
            content()
                .keepActionsVisible()
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        if confirmation != nil || !valid {
                            Button("Cancel") {
                                if confirmation != nil && changed { discarding = true } else { resolved = true; dismiss() }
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
        .discardAlert(isPresented: $discarding) { resolved = true; dismiss() }
        .storeErrorAlert()
        .onDisappear {
            guard confirmation == nil, !resolved, changed, valid else { return }
            resolved = true
            _ = save()
        }
    }
    private func finish() {
        guard !resolved, valid else { return }
        guard confirmation != nil || changed else { resolved = true; dismiss(); return }
        if save() { resolved = true; dismiss() }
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
