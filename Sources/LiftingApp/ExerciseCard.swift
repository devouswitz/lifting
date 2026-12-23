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
    var fullSwipeRemoval = true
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
                // The first exercise's name hints its swipes once.
                let teaches = !order.canMoveUp && !reduceMotion && !voiceOver && store.teachesSwipe(.swipe)
                SwipeToDelete(deleteLabel: "Remove \(name)", covers: true, used: { store.learn(.swipe) }, leading: [swapping, linking].compactMap { $0 },
                              fullSwipe: fullSwipeRemoval, lesson: teaches ? { store.learn(.swipe) } : nil, action: remove) { headerRow }
            } else { headerRow }
            if expanded { content().transition(.opacity) }
        }.card(padding: 16).reorderRow(order.id, order.reordering)
    }

    private var headerRow: some View {
        HStack(spacing: 4) {
            // A tap toggles; holding lifts the card to drag. Both live on the header itself, so neither steals the other.
            header
                .onTapGesture(perform: toggle)
                .reorderHandle(order.id, order.reordering, enabled: order.canMoveUp || order.canMoveDown, teaches: .move)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction(.default, toggle)
                .modifier(ReorderActions(canMoveUp: order.canMoveUp, canMoveDown: order.canMoveDown) { store.learn(.move); order.move($0) })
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
            // Let a long superset name wrap before it squeezes the count into a column of letters.
            .frame(maxWidth: .infinity, alignment: .leading)
            status().fixedSize()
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
        VStack(alignment: .leading, spacing: 10) {
            // Move the timers to another line before a weight can lose digits.
            ViewThatFits(in: .horizontal) {
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 0) {
                        HStack(spacing: 8) { equipmentAndLoad; timers }
                        setupSpace
                    }
                }
                // Wrapped, the lines sit close and their 44-point targets overlap; the timers, drawn last, take the overlap.
                VStack(alignment: .leading, spacing: typeSize.isAccessibilitySize ? 14 : 0) {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(spacing: 10))
                    layout { equipmentAndLoad }
                    HStack(spacing: 0) { timers; setupSpace }
                }
            }
            if let setup, !setup.isEmpty {
                held(Label(setup, systemImage: "wrench.adjustable").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading).contentShape(Rectangle())
                    .accessibilityLabel("Setup: \(setup)").accessibilityIdentifier("exercise.setup"))
            }
        }.buttonStyle(.plain)
    }
    @ViewBuilder private var equipmentAndLoad: some View {
        if let swap { EquipmentMenu(exerciseID: exerciseID, choose: swap).disabled(swapDisabled) }
        if let load {
            held(Text(load).font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).frame(minHeight: 30).contentShape(Rectangle())
                .accessibilityLabel("Working sets, " + load))
        }
    }
    private var timers: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { restButtons }
            VStack(alignment: .leading, spacing: 14) { restButtons }
        }
        .longPress("Rest settings", teaches: .rest, perform: restSettings)
        .modifier(SetupAction(edit: onlySpace ? editSetup : nil))
    }
    @ViewBuilder private var restButtons: some View {
        token("Rest", rest, action: editRest).accessibilityLabel("Rest between sets, \(clockText(Double(rest)))")
        if let warmupRest { token("Warm-up", warmupRest, action: editWarmupRest).accessibilityLabel("Rest after warm-ups, \(clockText(Double(warmupRest)))") }
    }
    private var setupSpace: some View {
        held(Color.clear.frame(maxWidth: .infinity).frame(height: 30).contentShape(Rectangle()).accessibilityHidden(true)).layoutPriority(-1)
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
        if let hold {
            label.padding(.vertical, 11).contentShape(Rectangle()).longPress("Warm-ups", perform: hold).padding(.vertical, -11)
        } else { label }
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
                    .foregroundStyle(dimmed || struck ? .secondary : .primary).strikethrough(struck).lineLimit(1)
                    .minimumScaleFactor(labeled ? 0.7 : min(0.7, 12 / valueSize))
                    // Digits roll when a value is filled in or put back, rather than switching.
                    .contentTransition(.numericText())
                if let caption { Text(caption).font(.caption2).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }.frame(minWidth: 44, maxWidth: .infinity, minHeight: 44)
                .background(filled ? palette.field : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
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
    /// A set of the type chosen by holding Add Set. Working changes the copy's type, as the other types do, so it
    /// adds a working set also after a failure set or a MYO set, which a tap on Add Set would repeat.
    func add(_ choice: QuickAdd, types: [CustomSetType]) {
        if choice == .working { typed(.working, nil) } else { run(choice, types: types) }
    }
    /// What holding Add Set offers: Working, then what a quick-add button can be.
    static func choices(_ data: TrainingData) -> [QuickAdd] { [.working] + QuickAdd.options(data) }
}

/// Add Set and the two quick-add buttons under an exercise. Holding Add Set chooses the type of the set it adds.
struct ExerciseActions: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let addTitle: String
    let quickAdds: Bool
    let adder: SetAdder
    let customize: (Technique) -> Void
    var identifier: String? = nil
    /// The Add Set button's own.
    var addIdentifier: String? = nil
    /// Add Mini-set repeats the MYO cluster's mini-set and takes a tap only.
    var choosesType = true
    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            // A new set's row comes in and the card grows to it, as a duplicated set's does.
            Button { withAnimation(.snappy(duration: 0.35)) { adder.set() } } label: { Label(addTitle, systemImage: "plus").lineLimit(1).minimumScaleFactor(0.75) }.buttonStyle(FieldButtonStyle())
                .modifier(AddSetTypes(enabled: quickAdds && choosesType, adder: adder)).accessibilityIdentifier(addIdentifier ?? "")
            if quickAdds {
                ForEach(0..<2, id: \.self) { index in
                    QuickAddButton(index: index, run: { slot in withAnimation(.snappy(duration: 0.35)) { adder.run(slot, types: store.data.customSetTypes) } }, customize: customize)
                        .frame(width: typeSize.isAccessibilitySize ? nil : 96)
                        .accessibilityIdentifier(identifier.map { "\($0).quickAdd.\(index + 1)" } ?? "")
                }
            }
        }.padding(.top, 2)
    }
}

/// The hold on Add Set: a list of the set types, each adding a set of that type the way its quick-add button does.
private struct AddSetTypes: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let enabled: Bool
    let adder: SetAdder
    func body(content: Content) -> some View {
        if enabled {
            let choices = SetAdder.choices(store.data)
            content
                .contextMenu {
                    ForEach(choices, id: \.self) { choice in Button(choice.title(store.data)) { add(choice) } }
                }
                .accessibilityHint("Hold to choose the set type")
                .accessibilityActions {
                    ForEach(choices, id: \.self) { choice in Button("Add \(choice.title(store.data)) Set") { add(choice) } }
                }
        } else { content }
    }
    private func add(_ choice: QuickAdd) {
        store.learn(.quick)
        withAnimation(.snappy(duration: 0.35)) { adder.add(choice, types: store.data.customSetTypes) }
    }
}
