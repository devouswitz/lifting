import SwiftUI
import LiftingCore
#if os(iOS)
import UIKit
#endif

/// Where a card sits among its siblings: hold the header and drag to reorder; Move Up/Down stay available to assistive tech.
struct CardOrder {
    let id: UUID
    let canMoveUp: Bool
    let canMoveDown: Bool
    let reordering: Reordering
    let move: (Int) -> Void
}

/// One exercise, in the live workout or a saved day. The header collapses it and drags to reorder;
/// the ellipsis holds the exercise's actions; the content shows while expanded.
struct ExerciseCard<Status: View, MenuItems: View, Content: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let name: String
    var link: String? = nil
    /// Shown under the name while collapsed.
    let summary: String
    let expanded: Bool
    let toggle: () -> Void
    let order: CardOrder
    var accessibilityValue = ""
    /// Swiping the header left removes the exercise, and nothing else. Swiping it right shows Swap, when one is
    /// given, and `linking`, each named on the strip.
    var remove: (() -> Void)? = nil
    var swap: (() -> Void)? = nil
    /// Link or Unlink, beside Swap.
    var linking: SwipeAction? = nil
    /// The name is struck through: every set was skipped and nothing logged.
    var struck = false
    /// Prefix for UI-test identifiers on the header and menu.
    var identifier: String? = nil
    @ViewBuilder let status: () -> Status
    @ViewBuilder let menu: () -> MenuItems
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let remove {
                let swapping = swap.map { SwipeAction(title: "Swap \(name)", symbol: "arrow.triangle.2.circlepath", label: "Swap", run: $0) }
                // The first exercise's name shows its swipes once, by sliding open and shut.
                let teaches = !order.canMoveUp && !reduceMotion && !voiceOver && store.teachesSwipe(.swipe)
                SwipeToDelete(deleteLabel: "Remove \(name)", covers: true, used: { store.learn(.swipe) }, leading: [swapping, linking].compactMap { $0 },
                              lesson: teaches ? { store.learn(.swipe) } : nil, action: remove) { headerRow }
            } else { headerRow }
            if expanded { content().transition(.opacity) }
        }.card(padding: 16).reorderRow(order.id, order.reordering)
    }

    private var headerRow: some View {
        HStack(spacing: 4) {
            // A tap toggles; holding lifts the card to drag. Both live on the header itself, so neither steals the other.
            header
                .onTapGesture(perform: toggle)
                .reorderHandle(order.id, order.reordering, enabled: order.canMoveUp || order.canMoveDown)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction(.default, toggle)
                .modifier(ReorderActions(canMoveUp: order.canMoveUp, canMoveDown: order.canMoveDown, move: order.move))
                .accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(name)").accessibilityValue([link, accessibilityValue.isEmpty ? nil : accessibilityValue].compactMap { $0 }.joined(separator: ", "))
                .accessibilityIdentifier(identifier.map { "\($0).collapse" } ?? "")
            Menu(content: menu) {
                // Drawn where it always was, at the trailing edge; the hit area is 44 points wide.
                Image(systemName: "ellipsis").font(.system(size: 18, weight: .semibold)).frame(width: 32, height: 44)
                    .frame(width: 44, alignment: .trailing).contentShape(Rectangle())
            }.compactMenu().foregroundStyle(.secondary)
                .accessibilityLabel("Options for \(name)").accessibilityIdentifier(identifier.map { "\($0).options" } ?? "")
        }.background(palette.card)
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline).foregroundStyle(struck ? .secondary : .primary).strikethrough(struck)
                if let link { Label(link, systemImage: "link").font(.footnote.weight(.medium)).foregroundStyle(palette.technique).lineLimit(2) }
                if !expanded { Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(typeSize.isAccessibilitySize ? nil : 1) }
            }
            // The text takes the row's width before the spacer, so a superset line wraps only when it must.
            .layoutPriority(1)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 4) }
            status()
        }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
    }
}

/// An exercise's working weight wherever it is summed up, open or collapsed, in a workout, a day, or on Train: a weight
/// or range over its working sets (`prescribedWork`), so warm-ups and the drop and MYO sets after the work do not widen it.
func workingLoadSummary(_ plans: [SetPlan], weights: [Double?], mode: ExerciseMode, unit: WeightUnit) -> String? {
    let main = Set(prescribedWork(plans).map(\.id))
    return loadSummary(zip(plans, weights).filter { main.contains($0.0.id) }.map(\.1), mode: mode, unit: unit)
}

/// A destructive menu row. A menu draws every icon in its tint, so this icon is drawn red to match its title.
struct DestructiveMenuButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void
    var body: some View {
        Button(role: .destructive, action: action) { Label { Text(title) } icon: { icon } }
    }
    @ViewBuilder private var icon: some View {
        #if os(iOS)
        if let image = UIImage(systemName: systemImage)?.withTintColor(.systemRed, renderingMode: .alwaysOriginal) { Image(uiImage: image) }
        else { Image(systemName: systemImage) }
        #else
        Image(systemName: systemImage)
        #endif
    }
}

/// Equipment, working load, and rest, under an expanded exercise, and under them the exercise's setup line when
/// it has one: how the lifter sets it up on every day (seat height, pin hole, grip).
struct ExerciseInfoRow: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let exerciseID: UUID
    /// Switches to the same movement on other equipment. Nil hides the menu.
    var swap: ((UUID) -> Void)? = nil
    var swapDisabled = false
    let load: String?
    let rest: Int
    /// Shown when the exercise has warm-ups.
    var warmupRest: Int? = nil
    let editRest: () -> Void
    var editWarmupRest: () -> Void = {}
    /// Rest between sets, after warm-ups, and after a missed target, together. Opened by holding Rest.
    var restSettings: () -> Void = {}
    var setup: String? = nil
    /// Opens the setup line's editor. A hold on the line does, and so does a hold on the working load or on the
    /// row's empty space, which is the way in before there is a line.
    var editSetup: (() -> Void)? = nil
    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        // The setup line keeps clear of the rest time above it: a hold near the rest's edge is matched to the rest.
        VStack(alignment: .leading, spacing: 10) {
            layout {
                if let swap { EquipmentMenu(exerciseID: exerciseID, choose: swap).disabled(swapDisabled).fixedSize() }
                // The working load gives way first, so the row stays on one line in either unit.
                if let load { held(Text(load).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7).frame(minHeight: 30).contentShape(Rectangle()).accessibilityLabel("Working sets, " + load)) }
                HStack(spacing: 12) {
                    token("Rest", rest, action: editRest).accessibilityLabel("Rest between sets, \(clockText(Double(rest)))")
                    if let warmupRest { token("Warm-up", warmupRest, action: editWarmupRest).accessibilityLabel("Rest after warm-ups, \(clockText(Double(warmupRest)))") }
                }.fixedSize().longPress("Rest settings", teaches: .rest, perform: restSettings).modifier(SetupAction(edit: onlySpace ? editSetup : nil))
                // The empty space gives way to the load. With nothing else to hold it stays at accessibility sizes, as a row of its own.
                if !typeSize.isAccessibilitySize || onlySpace {
                    held(Color.clear.frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle()).accessibilityHidden(true)).layoutPriority(-1)
                }
            }
            if let setup, !setup.isEmpty {
                held(Label(setup, systemImage: "wrench.adjustable").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
                    .accessibilityLabel("Setup: \(setup)").accessibilityIdentifier("exercise.setup"))
            }
        }.buttonStyle(.plain)
    }
    /// A part of the row that takes a still hold for the setup editor, where there is one.
    @ViewBuilder private func held<V: View>(_ view: V) -> some View {
        if let editSetup { view.longPress("Edit Setup", teaches: .setup, perform: editSetup) } else { view }
    }
    /// The setup editor has no working load or setup line to hold, only the row's empty space.
    private var onlySpace: Bool { editSetup != nil && load == nil && (setup ?? "").isEmpty }
}

/// Edit Setup as an action on the rest, for VoiceOver, which does not reach the row's empty space.
private struct SetupAction: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let edit: (() -> Void)?
    func body(content: Content) -> some View {
        if let edit { content.accessibilityAction(named: "Edit Setup") { store.learn(.setup); edit() } } else { content }
    }
}

/// How an exercise is set up, wherever it is done: one line of the lifter's own words, saved as it is typed.
struct SetupEditor: View {
    @EnvironmentObject private var store: AppStore
    let exerciseID: UUID
    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    DeferredTextField(title: "Setup", value: store.data.exercise(exerciseID)?.setup ?? "", axis: .vertical, startsFocused: true) { value in
                        store.perform { $0.setExerciseSetup(value, exerciseID: exerciseID) }
                    }.lineLimit(1...4).accessibilityIdentifier("setup.field")
                }
            }.formStyle(.grouped).navigationTitle(store.data.exercise(exerciseID)?.name ?? "Exercise").inlineTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("setup.done") } }
        }.presentationDetents([.medium, .large])
    }
}

private extension ExerciseInfoRow {
    func token(_ title: String, _ seconds: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title).foregroundStyle(.secondary)
                Text(clockText(Double(seconds))).foregroundStyle(palette.rest).fontWeight(.semibold).monospacedDigit()
            }.font(.subheadline).frame(minHeight: 30).padding(.vertical, 7).contentShape(Rectangle())
        }.padding(.vertical, -7) // A 44-point hit area that takes the row's 30 points.
    }
}

/// An exercise's three rests. Empty warm-up and missed-target rests use the app settings.
struct RestSettingsEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let name: String
    @Binding var rest: Int
    @Binding var warmupRest: Int?
    @Binding var failRest: Int?
    var body: some View {
        NavigationStack {
            ThemedForm {
                StoreErrorRow()
                Section {
                    DurationRow("Between sets", seconds: $rest)
                    DurationRow("After warm-ups", seconds: $warmupRest, placeholder: "\(clockText(Double(store.data.settings.warmupRestDefault))) default")
                    DurationRow("After a missed target", seconds: $failRest, placeholder: store.data.settings.failRest.map { "\(clockText(Double($0))) default" } ?? "Off")
                }
            }.formStyle(.grouped).navigationTitle(name).inlineTitle()
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { dismiss() }.labelStyle(.iconOnly) } }
        }.presentationDetents([.medium, .large])
    }
}

extension NumericEdit {
    /// Rest between an exercise's sets, on the m:ss keypad.
    static func rest(_ seconds: Int, title: String = "Rest Between Sets", context: String?, save: @escaping (Int) -> Bool) -> NumericEdit {
        NumericEdit(title: title, context: context, value: Double(seconds), step: 15, maximum: 86400, format: .duration, presets: title == "Rest Between Sets" ? restPresets : [30, 45, 60, 90, 120]) { save(Int($0 ?? 0)) }
    }
}

/// "Warm-up" or "Working sets" above a group of rows. Holding the warm-up label opens the Warm-ups sheet.
struct SetGroupLabel: View {
    let title: String
    let color: Color
    var hold: (() -> Void)? = nil
    var body: some View {
        let label = Text(title).font(.footnote.weight(.semibold)).foregroundStyle(color).padding(.leading, 2).padding(.vertical, 2)
        if let hold { label.contentShape(Rectangle()).longPress("Warm-ups", perform: hold) } else { label }
    }
}

/// One tappable value in a set row.
struct SetValueCell: View {
    @Environment(\.palette) private var palette
    /// Follows Dynamic Type up to the largest standard size; accessibility sizes use the labeled layout.
    @ScaledMetric(relativeTo: .body) private var valueSize: CGFloat = 17
    let title: String
    let value: String
    /// Shows the title above the value, for accessibility text sizes.
    var labeled = false
    var filled = true
    var dimmed = false
    /// Struck through in the secondary color: the value of a skipped set.
    var struck = false
    /// A small line under the value, such as a range target under the count it will log.
    var caption: String? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: caption == nil ? 3 : 0) {
                if labeled { Text(title).font(.caption2).foregroundStyle(.secondary) }
                Text(value).font(labeled ? .title3.monospacedDigit() : .system(size: min(valueSize, 24), weight: .semibold).monospacedDigit())
                    .foregroundStyle(dimmed || struck ? .secondary : .primary).strikethrough(struck).lineLimit(1).minimumScaleFactor(0.7)
                    // Digits roll when a value is filled in or put back, rather than switching.
                    .contentTransition(.numericText())
                if let caption { Text(caption).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }.frame(maxWidth: .infinity, minHeight: 44)
                .background(filled ? palette.field : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }.buttonStyle(.plain)
    }
}

/// How a card adds each kind of set. The live workout and a saved day apply these to their own records.
struct SetAdder {
    let set: () -> Void
    let warmup: () -> Void
    /// A set of a built-in kind or a custom type; a custom type may count as a warm-up.
    let typed: (SetKind, UUID?) -> Void
    /// A drop or MYO chain with the exercise's setup.
    let technique: (Technique) -> Void
    func run(_ slot: QuickAdd, types: [CustomSetType]) {
        switch slot {
        case .drop: technique(.drop)
        case .myo: technique(.myo)
        case .warmup: warmup()
        case .working: set()
        case .failure: typed(.failure, nil)
        case .custom(let id): typed(types.first { $0.id == id }?.countsAs ?? .working, id)
        }
    }
}

/// Add Set and the two quick-add buttons under an exercise.
struct ExerciseActions: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let addTitle: String
    let quickAdds: Bool
    let adder: SetAdder
    let customize: (Technique) -> Void
    var identifier: String? = nil
    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            // A new set's row comes in and the card grows to it, as a duplicated set's does.
            Button { withAnimation(.snappy(duration: 0.35)) { adder.set() } } label: { Label(addTitle, systemImage: "plus") }.buttonStyle(FieldButtonStyle())
            if quickAdds {
                ForEach(0..<2, id: \.self) { index in
                    QuickAddButton(index: index, run: { slot in withAnimation(.snappy(duration: 0.35)) { adder.run(slot, types: store.data.customSetTypes) } }, customize: customize)
                        .frame(width: typeSize.isAccessibilitySize ? nil : 96)
                        .accessibilityIdentifier(identifier.map { index == 0 ? "\($0).addDrop" : "\($0).addMyo" } ?? "")
                }
            }
        }.padding(.top, 2)
    }
}
