import SwiftUI
import LiftingCore

extension View {
    /// A hold that opens a value's extra settings, also offered as a named accessibility action.
    /// Holding, or running the action, counts as having learned the gesture, which retires its hint.
    func longPress(_ label: String, teaches hint: GestureHint? = nil, perform action: @escaping () -> Void) -> some View {
        modifier(Hold(label: label, hint: hint, action: action))
    }
}

private struct Hold: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let label: String
    let hint: GestureHint?
    let action: () -> Void
    func body(content: Content) -> some View {
        let held = { if let hint { store.learn(hint) }; action() }
        #if os(iOS)
        if #available(iOS 18, *) {
            // UIKit's long press gives way once the finger moves, so a swipe that starts on the value still scrolls.
            // SwiftUI's LongPressGesture held the touch and the scroll never started.
            content.gesture(PressRecognizer(action: held)).accessibilityAction(named: label, held)
        } else {
            content.highPriorityGesture(LongPressGesture().onEnded { _ in held() }).accessibilityAction(named: label, held)
        }
        #else
        content.highPriorityGesture(LongPressGesture().onEnded { _ in held() }).accessibilityAction(named: label, held)
        #endif
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct PressRecognizer: UIGestureRecognizerRepresentable {
    let action: () -> Void
    /// The value's own tap waits for the hold to fail, so a hold doesn't also fire the tap on release.
    /// Scrolling doesn't wait; it starts as soon as the finger moves.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            !(other is UIPanGestureRecognizer)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began { action() }
    }
}
#endif

/// The set badge. Tap to change the set's type, hold for Set Details. Drop and MYO convert the set
/// into a working drop or MYO activation set, with the lifter's Drop and MYO setup.
/// Given a reordering, in a workout or a day, holding and dragging the badge moves the set; a hold without moving
/// still opens Set Details.
struct SetTypeButton<Label: View>: View {
    @EnvironmentObject private var store: AppStore
    let plan: SetPlan
    let change: (SetPlan) -> Void
    let convert: (Technique) -> Void
    let details: () -> Void
    /// Duplicate Set and Delete Set end the list, in a workout and in a day; swiping the row does the same.
    var duplicate: (() -> Void)? = nil
    var delete: (() -> Void)? = nil
    /// The set as VoiceOver names it, "Working, set 2"; the type alone when not given.
    var spokenName: String? = nil
    var reorder: (id: UUID, reordering: Reordering, enabled: Bool)? = nil
    @ViewBuilder let label: () -> Label
    @State private var choosing = false

    var body: some View {
        badge
            .confirmationDialog("Set Type", isPresented: $choosing, titleVisibility: .visible) {
                Button(marked("Working")) { select(.working) }
                Button(marked("Warm-up")) { select(.warmup) }
                Button(marked("Drop")) { convert(.drop) }
                Button(marked("MYO")) { convert(.myo) }
                Button(marked("Failure")) { select(.failure) }
                ForEach(store.data.customSetTypes) { type in Button(marked(type.name)) { var edited = plan; type.assign(to: &edited); change(edited) } }
                Button("Set Details", action: details)
                if let duplicate { Button("Duplicate Set", action: duplicate) }
                if let delete { Button("Delete Set", role: .destructive, action: delete) }
                Button("Cancel", role: .cancel) {}
            }
            .accessibilityLabel("\(spokenName ?? plan.kind.title), change set type")
            .accessibilityValue(plan.load == .percent ? "\(number(plan.percent))% of working weight" : "")
    }
    @ViewBuilder private var badge: some View {
        // A percentage label shares the badge's cell, so the badge gives up half its height.
        let face = label().frame(minWidth: 44, minHeight: plan.load == .percent ? 26 : 44).contentShape(Rectangle())
        if let reorder, reorder.enabled {
            // The tap and the hold-to-drag sit on the same view; a Button's own gesture would outrank the drag.
            face.onTapGesture { choosing = true }
                .reorderHandle(reorder.id, reorder.reordering, hold: { store.learn(.badge); details() })
                .accessibilityAddTraits(.isButton).accessibilityAction { choosing = true }
                .accessibilityAction(named: "Set details") { store.learn(.badge); details() }
        } else {
            Button { choosing = true } label: { face }.buttonStyle(.plain).longPress("Set details", teaches: .badge, perform: details)
        }
    }
    /// The type the set has now, checked in the list.
    private func marked(_ name: String) -> String {
        let current: String
        if let id = plan.customTypeID, let type = store.data.customSetTypes.first(where: { $0.id == id }) { current = type.name }
        else {
            switch plan.kind {
            case .working: current = "Working"
            case .warmup: current = "Warm-up"
            case .drop: current = "Drop"
            case .myoActivation, .myoMini: current = "MYO"
            case .failure: current = "Failure"
            }
        }
        return name == current ? "✓ \(name)" : name
    }
    private func select(_ kind: SetKind, customID: UUID? = nil) {
        var edited = plan
        edited.changeType(to: kind, customTypeID: customID)
        change(edited)
    }
}

/// One of the two quick-add buttons under each exercise. Tap adds the set type; Drop and MYO add a chain
/// with the lifter's setup. Hold to customize that chain or change the button.
struct QuickAddButton: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    let index: Int
    let run: (QuickAdd) -> Void
    let customize: (Technique) -> Void
    private var slot: QuickAdd { QuickAdd.slots(store.data)[index] }
    var body: some View {
        Button { run(slot) } label: {
            Text(slot.title(store.data)).lineLimit(1).minimumScaleFactor(0.75).foregroundStyle(slot.color(palette))
        }.buttonStyle(FieldButtonStyle(role: .technique))
            .contextMenu {
                if let technique = slot.technique {
                    Button("\(slot.title(store.data)) Setup…", systemImage: "slider.horizontal.3") { store.learn(.quick); customize(technique) }
                }
                Section("Change Button") {
                    ForEach(QuickAdd.options(store.data), id: \.self) { option in
                        Button { assign(option) } label: {
                            if option == slot { SwiftUI.Label(option.title(store.data), systemImage: "checkmark") }
                            else { Text(option.title(store.data)) }
                        }
                    }
                }
                NavigationLink { SetTypesView() } label: { SwiftUI.Label("Manage Set Types", systemImage: "square.stack.3d.up") }
            }
            .accessibilityHint("Hold to customize or change this button")
            .accessibilityActions {
                if let technique = slot.technique { Button("\(slot.title(store.data)) Setup") { store.learn(.quick); customize(technique) } }
                ForEach(QuickAdd.options(store.data), id: \.self) { option in
                    Button("Change to \(option.title(store.data))") { assign(option) }
                }
            }
    }
    private func assign(_ option: QuickAdd) {
        store.learn(.quick)
        store.perform { data in
            var slots = QuickAdd.slots(data).map(\.raw)
            slots[index] = option.raw
            data.settings.quickAdd = slots
        }
    }
}

/// The exercise's equipment as a choice menu. Choosing other equipment switches to that version of the
/// movement, creating it the first time; each version keeps its own history.
struct EquipmentMenu: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    let exerciseID: UUID
    let choose: (UUID) -> Void
    var body: some View {
        if let exercise = store.data.exercise(exerciseID), exercise.mode != .cardio {
            let family = store.data.equipmentFamily(of: exerciseID)
            let used = Set(family.map { ExerciseCategory.key(EquipmentFamily.equipment($0)) })
            Menu {
                ForEach(family) { member in
                    Button { if member.id != exerciseID { choose(member.id) } } label: {
                        if member.id == exerciseID { Label(title(member), systemImage: "checkmark") } else { Text(title(member)) }
                    }
                }
                let others = EquipmentFamily.choices.filter { !used.contains(ExerciseCategory.key($0)) }
                if !others.isEmpty {
                    Section("New Version") {
                        ForEach(others, id: \.self) { equipment in
                            Button(equipment) {
                                var created: UUID?
                                if store.perform({ created = try $0.equipmentVersion(of: exerciseID, equipment: equipment).id }), let created { choose(created) }
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(title(exercise)).fontWeight(.semibold)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }.font(.subheadline).foregroundStyle(palette.action).frame(minHeight: 30).padding(.vertical, 7).contentShape(Rectangle())
            }.compactMenu().padding(.vertical, -7).accessibilityLabel("Equipment, \(title(exercise))") // A 44-point hit area that takes the row's 30 points.
        }
    }
    private func title(_ exercise: Exercise) -> String {
        let equipment = EquipmentFamily.equipment(exercise)
        return equipment.isEmpty ? "Equipment" : equipment
    }
}
