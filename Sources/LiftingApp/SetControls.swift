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
        // UIKit's long press gives way once the finger moves, so a swipe that starts on the value still scrolls.
        // SwiftUI's LongPressGesture held the touch and the scroll never started.
        content.gesture(PressRecognizer(action: held)).accessibilityAction(named: label, held)
        #else
        content.highPriorityGesture(LongPressGesture().onEnded { _ in held() }).accessibilityAction(named: label, held)
        #endif
    }
}

#if os(iOS)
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

/// Reserve the same column for the heading and all sets, including rows without a percentage.
/// The set column's width: a percentage sits beside the badge where the table is roomy, under it otherwise.
func setBadgeWidth(hasPercentage: Bool, roomy: Bool) -> CGFloat { hasPercentage && roomy ? 44 + 4 + 44 : 44 }

/// Side by side when the table has room, each in a 44-point target. Stacked, the two share a row only a little taller
/// than a working set's: the badge sits at the foot of the upper 30 points and the percentage 5 points under it, at
/// the head of the lower 28. Both keep the column's 44 points of width, and neither target covers the other.
struct SetBadgeControls<Badge: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.horizontalSizeClass) private var sizeClass
    let plan: SetPlan
    let editPercent: () -> Void
    let loadSettings: () -> Void
    @ViewBuilder var badge: () -> Badge

    var body: some View {
        if plan.load == .percent {
            if sizeClass == .regular {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) { badge(); percentage(.center, height: 44) }
                    stacked
                }
            } else { stacked }
        } else { badge() }
    }

    private var stacked: some View {
        VStack(spacing: 0) {
            badge().environment(\.setBadgeFace, SetBadgeFace(alignment: .bottom, height: 30))
            percentage(.top, height: 28)
        }
    }

    private func percentage(_ alignment: Alignment, height: CGFloat) -> some View {
        Button(action: editPercent) {
            Text("\(number(plan.percent))%").font(.caption).lineLimit(1).minimumScaleFactor(0.6)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.top, alignment == .top ? 5 : 0)
                .frame(width: 44, height: height, alignment: alignment).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(palette.action)
        .longPress("Weight settings", teaches: .weight, perform: loadSettings)
    }
}

/// The set badge. Tap to change the set's type, hold for Set Details. Drop and MYO convert the set
/// into a working drop or MYO activation set, with the lifter's Drop and MYO setup.
/// Given a reordering, in a workout or a day, holding and dragging the badge moves the set; a hold without moving
/// still opens Set Details.
struct SetTypeButton<Label: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.setBadgeFace) private var target
    let plan: SetPlan
    let preceding: SetPlan?
    let change: (SetPlan) -> Void
    let convert: (Technique) -> Void
    let details: () -> Void
    /// Duplicate Set and Delete Set end the list, in a workout and in a day; swiping the row does the same.
    var duplicate: (() -> Void)? = nil
    /// Opens the plates of a set lifted on a bar.
    var plates: (() -> Void)? = nil
    var delete: (() -> Void)? = nil
    /// The set as VoiceOver names it, "Working, set 2"; the type alone when not given.
    var spokenName: String? = nil
    /// In a superset or circuit, a set that can leave it: "Superset" or "Circuit", whether the set is out, and the
    /// action that takes it out or puts it back. Listed before Duplicate Set.
    var group: (title: String, out: Bool, toggle: () -> Void)? = nil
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
                ForEach(store.data.customSetTypes) { type in
                    Button(marked(type.name)) {
                        var edited = plan
                        type.assign(to: &edited, after: preceding)
                        change(edited)
                    }
                }
                Button("Set Details", action: details)
                if let plates { Button("Plates", action: plates).accessibilityIdentifier("set.plates") }
                if let group {
                    Button(group.out ? "Join \(group.title)" : "Leave \(group.title)", action: group.toggle)
                        .accessibilityIdentifier(group.out ? "set.joinGroup" : "set.leaveGroup")
                }
                if let duplicate { Button("Duplicate Set", action: duplicate) }
                if let delete { Button("Delete Set", role: .destructive, action: delete) }
                Button("Cancel", role: .cancel) {}
            }
            .accessibilityLabel("\(spokenName ?? plan.kind.title), change set type")
            .accessibilityValue(spokenValue)
    }
    /// The percentage of a percentage load, and "Out of superset" for a set out of the rounds.
    private var spokenValue: String {
        let percent = plan.load == .percent ? "\(number(plan.percent))% of working weight" : nil
        let out = group.flatMap { $0.out ? "Out of \($0.title.lowercased())" : nil }
        return [percent, out].compactMap { $0 }.joined(separator: ", ")
    }
    @ViewBuilder private var badge: some View {
        let face = label().dynamicTypeSize(...DynamicTypeSize.xxxLarge).frame(width: 44, height: target.height, alignment: target.alignment).contentShape(Rectangle())
        if let reorder, reorder.enabled {
            // The tap and the hold-to-drag sit on the same view; a Button's own gesture would outrank the drag.
            face.onTapGesture { choosing = true }
                .reorderHandle(reorder.id, reorder.reordering, teaches: .badge, hold: { store.learn(.badge); details() })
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
    private func select(_ kind: SetKind) {
        var edited = plan
        edited.changeType(to: kind)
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
        if let exercise = store.data.exerciseOrCatalog(exerciseID), exercise.mode != .cardio {
            let family = store.data.equipmentFamily(of: exerciseID)
            let used = Set(family.map { ExerciseCategory.key(EquipmentFamily.equipment($0)) })
            let titles = EquipmentFamily.titles(family)
            Menu {
                ForEach(Array(zip(family, titles)), id: \.0.id) { member, title in
                    Button { if member.id != exerciseID { choose(member.id) } } label: {
                        if member.id == exerciseID { Label(title, systemImage: "checkmark") } else { Text(title) }
                    }
                }
                let others = EquipmentFamily.choices.filter { !used.contains(ExerciseCategory.key($0)) }
                if !others.isEmpty {
                    Section("New Version") {
                        ForEach(others, id: \.self) { equipment in
                            Button(equipment) {
                                if let created = store.create({ try $0.equipmentVersion(of: exerciseID, equipment: equipment).id }) { choose(created) }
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

/// A set badge's target and where the badge sits in it: 44 points with the badge centered, or the upper 30 with the
/// badge at its foot when its percentage is stacked under it.
struct SetBadgeFace { var alignment: Alignment = .center; var height: CGFloat = 44 }
private struct SetBadgeFaceKey: EnvironmentKey { static let defaultValue = SetBadgeFace() }
extension EnvironmentValues {
    var setBadgeFace: SetBadgeFace {
        get { self[SetBadgeFaceKey.self] }
        set { self[SetBadgeFaceKey.self] = newValue }
    }
}
