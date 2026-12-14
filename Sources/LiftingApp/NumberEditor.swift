import SwiftUI
import LiftingCore

struct NumericEdit: Identifiable {
    enum Format { case number, signed, duration }
    let id = UUID()
    let title: String
    /// The exercise and set, read by VoiceOver; the keypad shows only the value.
    var context: String? = nil
    /// The lift's bar, chosen by holding the plates line.
    var bar: BarChoice? = nil
    let value: Double?
    /// Shown in grey while the value is empty, such as a target RPE; a step key starts from it.
    var base: Double? = nil
    /// When the grey count would be logged, Clear declines that count for this set.
    var canClearSuggestion = false
    /// A value is needed before saving: for a check or correction on a weighted lift, or a percentage.
    var requiresValue = false
    let step: Double
    let maximum: Double
    var integer = false
    /// The most digits typed after the decimal point; nil takes any number.
    var decimals: Int? = nil
    var format = Format.number
    /// One-tap durations, in seconds.
    var presets: [Double] = []
    var previous: (() -> NumericEdit?)? = nil
    var next: (() -> NumericEdit?)? = nil
    /// Runs after an entry is confirmed: the checkmark, Next Set, or a changed value dismissed by swipe.
    /// It can return a keypad to go on to, such as the weight a set still needs before it is logged.
    var confirm: (() -> NumericEdit?)? = nil
    let onSave: (Double?) -> Bool
}

/// The bar a lift is loaded on. It changes only the plates line and the rounding of percentage loads to what the
/// plates make; the weight logged is the whole weight either way.
struct BarChoice {
    let unit: WeightUnit
    /// The lift's own bar in kilograms, read when the choice opens; nil is the bar in Settings.
    let own: () -> Double?
    /// The bar in Settings, in kilograms.
    let settingsBar: Double
    let plates: (Double) -> String?
    /// Returns the current set's weight in the display unit after recalculating percentages.
    let set: (Double?) -> Double?
    /// Bars in the unit: a Smith machine counted without its bar, fixed and EZ bars, standard and trap bars.
    var sizes: [Double] { unit == .lb ? [0, 15, 20, 25, 35, 45, 55, 60] : [0, 7, 10, 15, 20, 25] }
    func shown(_ kilograms: Double) -> String { "\(weightNumber(unit.display(kilograms))) \(unit.rawValue)" }
}

/// Rest durations offered on the rest keypad.
let restPresets: [Double] = [60, 90, 120, 180, 300]

/// The region's decimal separator, which `number` also uses. Typed values are kept with a period.
private var decimalSeparator: String { Locale.current.decimalSeparator ?? "." }

/// The keypad's value: a number, or a duration typed like a microwave timer.
enum KeypadValue: Equatable {
    case number(NumericEntry), duration(DurationEntry)
    enum Key { case digit(String), sign, backspace, clear(includingSuggestion: Bool), set(Double) }

    init(_ edit: NumericEdit, value: Double?? = nil) {
        let value = value ?? edit.value
        self = edit.format == .duration
            ? .duration(DurationEntry(seconds: value, maximum: edit.maximum))
            : .number(NumericEntry(value: value, maximum: edit.maximum, integer: edit.integer, signed: edit.format == .signed, decimals: edit.decimals))
    }
    static func integer(_ value: Int?) -> KeypadValue { .number(NumericEntry(value: value.map(Double.init), maximum: 10000, integer: true)) }

    var value: Double? { switch self { case .number(let e): return e.value; case .duration(let e): return e.seconds } }
    var text: String { switch self { case .number(let e): return e.text; case .duration(let e): return e.digits.isEmpty ? "" : e.text } }
    /// The value as shown and read, with the region's decimal separator, as every other number in the app has.
    var displayText: String {
        switch self {
        case .number(let e): return e.text.replacingOccurrences(of: ".", with: decimalSeparator)
        case .duration: return text
        }
    }
    var changed: Bool { switch self { case .number(let e): return e.changed; case .duration(let e): return e.changed } }
    var isValid: Bool { switch self { case .number(let e): return e.isValid; case .duration(let e): return e.isValid } }
    var allowsDecimal: Bool { if case .number(let e) = self { return !e.integer }; return false }
    var allowsSign: Bool { if case .number(let e) = self { return e.signed }; return false }
    var maximum: Double { switch self { case .number(let e): return e.maximum; case .duration(let e): return e.maximum } }

    mutating func press(_ key: Key) {
        switch self {
        case .number(var e):
            switch key {
            case .digit(let d): e.insert(d)
            case .sign: e.toggleSign()
            case .backspace: e.backspace()
            case .clear(let suggestion): e.clear(includingSuggestion: suggestion)
            case .set(let value): e.set(value)
            }
            self = .number(e)
        case .duration(var e):
            switch key {
            case .digit(let d): e.insert(d)
            case .sign: break
            case .backspace: e.backspace()
            case .clear: e.clear()
            case .set(let value): e.set(value)
            }
            self = .duration(e)
        }
    }
    mutating func select() { if case .number(var e) = self { e.select(); self = .number(e) } }
    /// Steps the value, as a step key or a drag across the number does. An empty entry steps from `base`, the grey
    /// value shown in its place, so −1 on a grey 12 enters 11.
    mutating func nudge(by delta: Double, base: Double?) {
        switch self {
        case .number(var e): e.adjust(by: delta, base: base); self = .number(e)
        case .duration(var e): e.adjust(by: delta, base: base); self = .duration(e)
        }
    }
}

/// A keypad stays open while moving through sets. Only edited values become overrides.
struct NumberEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @State private var edit: NumericEdit
    @State private var entry: KeypadValue
    @State private var resolved = false
    @State private var choosingBar = false
    /// The keypad for a bar weight not among the sizes.
    @State private var typingBar: NumericEdit?
    /// Bumped when the bar changes, so the plates line is worked out again on it.
    @State private var barRevision = 0
    /// A swipe can confirm reps that need a weight after this sheet has gone away.
    private let followAfterDismissal: ((NumericEdit) -> Void)?
    private var canSave: Bool { entry.isValid && (!edit.requiresValue || entry.value != nil) }
    init(edit: NumericEdit, followAfterDismissal: ((NumericEdit) -> Void)? = nil) {
        self.followAfterDismissal = followAfterDismissal
        _edit = State(initialValue: edit)
        _entry = State(initialValue: KeypadValue(edit))
    }
    var body: some View {
        NavigationStack {
            let base = edit.canClearSuggestion && entry.changed ? nil : edit.base
            KeypadScroll {
                if let bar = edit.bar {
                    // Keep the keys in place through Clear, the first digit below the bar, and a wrapped load.
                    let line = entry.isValid ? entry.value.flatMap(bar.plates) : nil
                    let current = bar.shown(bar.own() ?? bar.settingsBar)
                    // The bar itself remains available on a lighter set that needs a different bar.
                    Text(line ?? "\(current) bar").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                        .lineLimit(2, reservesSpace: true).multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle()).padding(.vertical, -6).id(barRevision)
                        .accessibilityIdentifier("number.plates")
                        .modifier(BarLineTap { choosingBar = true })
                        .longPress("Bar", teaches: .bar) { choosingBar = true }
                        .confirmationDialog("Bar, \(current)", isPresented: $choosingBar, titleVisibility: .visible) {
                            Button("Settings Bar, \(bar.shown(bar.settingsBar))") { chooseBar(nil, for: bar) }
                            ForEach(bar.sizes, id: \.self) { size in
                                Button(bar.shown(bar.unit.kilograms(size))) { chooseBar(bar.unit.kilograms(size), for: bar) }
                            }
                            Button("Other…") { typingBar = barEdit(bar) }
                        }
                        // Any bar weight, typed on a keypad of its own; this keypad keeps what is typed on it.
                        .sheet(item: $typingBar) { NumberEditor(edit: $0) }
                }
                if edit.previous != nil || edit.next != nil {
                    SetSteps(previous: edit.previous.map { destination in { advance(destination, confirming: false) } },
                             next: edit.next.map { destination in { advance(destination, confirming: true) } }).disabled(!canSave)
                }
            } value: {
                NumericDisplay(entry: $entry, title: edit.title, placeholder: base.map(edit.format == .duration ? clockText : weightNumber), step: edit.step, base: base,
                               canClearSuggestion: edit.canClearSuggestion && base != nil)
                    .id(edit.id)
                    .accessibilityHint(edit.context ?? "")
            } keys: {
                NumericKeys(entry: $entry, step: edit.step, presets: edit.presets, base: base)
            }.navigationTitle(edit.title).inlineTitle()
                .keepActionsVisible()
                .toolbar {
                    if !canSave { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { resolved = true; dismiss() } } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done", systemImage: "checkmark") { finish() }
                            .labelStyle(.iconOnly).disabled(!canSave).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("number.done")
                    }
                }
        }
        .interactiveDismissDisabled(!entry.isValid)
        // An error from saving shows over the keypad, not after it closes.
        .storeErrorAlert()
        .onDisappear {
            guard !resolved else { return }
            let changed = entry.changed
            if commit(), changed, let follow = edit.confirm?() { followAfterDismissal?(follow) }
        }
        .modifier(KeypadPresentation(height: (edit.presets.isEmpty ? 540 : 590) + (edit.bar == nil ? 0 : 20)))
    }
    private func chooseBar(_ kilograms: Double?, for bar: BarChoice) {
        let refreshed = bar.set(kilograms)
        if !entry.changed { entry = KeypadValue(edit, value: .some(refreshed)) }
        barRevision += 1
    }
    /// The lift's bar as a value to type, saved as its own bar as a size from the list is.
    private func barEdit(_ bar: BarChoice) -> NumericEdit {
        var typed = NumericEdit(title: "Bar (\(bar.unit.rawValue))", context: edit.context, value: bar.unit.display(bar.own() ?? bar.settingsBar),
                                step: bar.unit == .lb ? 5 : 2.5, maximum: bar.unit == .lb ? 1100 : 500) { value in
            guard let value else { return false }
            chooseBar(bar.unit.kilograms(value), for: bar)
            return true
        }
        typed.requiresValue = true
        return typed
    }
    private func commit() -> Bool {
        guard canSave else { return false }
        guard entry.changed else { return true }
        guard edit.onSave(entry.value) else { return false }
        entry = KeypadValue(edit, value: entry.value)
        return true
    }
    /// Confirms the entry and closes, unless the confirmation asks for another value first.
    private func finish() {
        guard !resolved, commit() else { return }
        if let follow = edit.confirm?() { show(follow); return }
        resolved = true; dismiss()
    }
    private func advance(_ destination: (() -> NumericEdit?)?, confirming: Bool) {
        guard !resolved, commit() else { return }
        if confirming, let follow = edit.confirm?() { show(follow); return }
        // Completing the last set of a circuit, or ending a MYO chain, can remove the destination.
        guard let next = destination?() else { resolved = true; dismiss(); return }
        show(next)
    }
    private func show(_ next: NumericEdit) {
        edit = next
        entry = KeypadValue(next)
    }
}

/// A form row for a duration, entered on the m:ss keypad.
struct DurationRow: View {
    @Environment(\.palette) private var palette
    let title: String
    @Binding var seconds: Double?
    var placeholder = "None"
    var presets: [Double] = []
    var maximum: Double = 86400
    @State private var editing: NumericEdit?
    var body: some View {
        Button {
            editing = NumericEdit(title: title, value: seconds, step: 15, maximum: maximum, format: .duration, presets: presets) { value in seconds = value; return true }
        } label: {
            LabeledContent(title) { Text(seconds.map(clockText) ?? placeholder).monospacedDigit().foregroundStyle(seconds == nil ? Color.secondary : palette.rest) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
        .sheet(item: $editing) { NumberEditor(edit: $0) }
    }
}

extension DurationRow {
    init(_ title: String, seconds: Binding<Int?>, placeholder: String = "None", presets: [Double] = restPresets, maximum: Double = 86400) {
        self.init(title: title, seconds: Binding(get: { seconds.wrappedValue.map(Double.init) }, set: { seconds.wrappedValue = $0.map { Int($0) } }), placeholder: placeholder, presets: presets, maximum: maximum)
    }
    init(_ title: String, seconds: Binding<Int>, presets: [Double] = restPresets) {
        self.init(title: title, seconds: Binding(get: { Double(seconds.wrappedValue) }, set: { seconds.wrappedValue = Int($0 ?? 0) }), placeholder: "0:00", presets: presets)
    }
}

/// A set's rep target on the keypad: No count, Reps, Rep range, or AMRAP with an optional goal.
/// Ranges keep both bounds, and moving between sets commits only a complete target.
struct RepValuesEditor: View {
    @State var plan: SetPlan
    let save: (SetPlan) -> Bool
    var adjacent: ((UUID, Int) -> SetPlan?)? = nil
    /// The exercise and set, "Bench press, set 2", as the other keypads name them.
    var context: String? = nil
    @State private var mode: RepTargetMode
    @State private var lower: KeypadValue
    @State private var upper: KeypadValue
    @State private var exact: KeypadValue = .integer(nil)
    /// Which value the keys type into while a range is shown.
    private enum Bound { case lower, upper, exact }
    @State private var bound = Bound.lower
    init(plan: SetPlan, context: String? = nil, save: @escaping (SetPlan) -> Bool, adjacent: ((UUID, Int) -> SetPlan?)? = nil) {
        _plan = State(initialValue: plan); self.save = save; self.adjacent = adjacent; self.context = context
        _mode = State(initialValue: RepTargetMode(plan))
        _lower = State(initialValue: .integer(plan.reps))
        _upper = State(initialValue: .integer(plan.repCeiling))
    }
    private var edited: SetPlan {
        var target = plan
        // The goal goes on the set as it was, so a failure set keeps the range it aims past.
        if mode == .amrap { target.setAMRAPGoal(lower.value.map(Int.init)); return target }
        target.amrap = false
        // A number typed in Exact replaces the range with that one count.
        if mode == .range, bound == .exact, let value = exact.value { target.reps = Int(value); target.repCeiling = nil; return target }
        target.reps = mode == .none ? nil : lower.value.map(Int.init)
        target.repCeiling = mode == .range ? upper.value.map(Int.init) : nil
        return target
    }
    private var valid: Bool {
        switch mode {
        case .none: return true
        case .amrap: return lower.isValid
        case .exact: return lower.isValid && lower.value != nil
        case .range:
            if bound == .exact, exact.value != nil { return exact.isValid }
            return lower.isValid && upper.isValid && (lower.value.flatMap { l in upper.value.map { $0 >= l } } ?? false)
        }
    }
    var body: some View {
        DraftEditor(valid: valid, changed: !edited.hasSameTarget(as: plan), save: commit) {
            KeypadScroll {
                Picker("Target", selection: $mode.animatedSet()) { ForEach(RepTargetMode.allCases) { Text($0.rawValue).tag($0) } }
                    .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("reps.mode")
                    .onChange(of: mode) { _, value in
                        bound = .lower; lower.select()
                        if value == .range, upper.value == nil, let low = lower.value { upper = .integer(Int(low) + 2) }
                    }
                if let adjacent {
                    SetSteps(previous: adjacent(plan.id, -1) == nil ? nil : { advance(-1) },
                             next: adjacent(plan.id, 1) == nil ? nil : { advance(1) }).disabled(!valid)
                }
            } value: {
                switch mode {
                case .none: EmptyView()
                case .exact: NumericDisplay(entry: $lower, title: "Target reps", step: 1)
                case .amrap: NumericDisplay(entry: $lower, title: "Goal", step: 1)
                case .range:
                    HStack(spacing: 12) {
                        field("Minimum", entry: $lower, bound: .lower)
                        field("Maximum", entry: $upper, bound: .upper)
                    }
                    field("Exact", entry: $exact, bound: .exact)
                }
            } keys: {
                if mode != .none { NumericKeys(entry: mode == .range ? keyed : $lower, step: 1) }
                if mode == .range && !valid { Text("Maximum reps must be at least the minimum.").font(.footnote).foregroundStyle(.red) }
            }.navigationTitle("Rep Target").inlineTitle()
        }.modifier(KeypadPresentation(height: (mode == .range ? 580 : 500) + (adjacent == nil ? 0 : 44)))
    }
    private func commit() -> Bool {
        guard valid else { return false }
        guard !edited.hasSameTarget(as: plan) else { return true }
        let target = edited
        guard save(target) else { return false }
        load(target)
        return true
    }
    private var keyed: Binding<KeypadValue> { bound == .upper ? $upper : bound == .exact ? $exact : $lower }
    private func load(_ value: SetPlan) {
        plan = value; mode = RepTargetMode(value); bound = .lower
        lower = .integer(value.reps); upper = .integer(value.repCeiling); exact = .integer(nil)
    }
    private func advance(_ offset: Int) {
        guard commit(), let next = adjacent?(plan.id, offset) else { return }
        load(next)
    }
    private func field(_ title: String, entry: Binding<KeypadValue>, bound value: Bound) -> some View {
        let layout = value == .exact ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return Button { bound = value; entry.wrappedValue.select() } label: {
            layout {
                Text(title).font(.subheadline)
                if value == .exact { Spacer() }
                Text(entry.wrappedValue.text.isEmpty ? "–" : entry.wrappedValue.displayText).font((value == .exact ? Font.title2 : .largeTitle).monospacedDigit())
            }.lineLimit(1).minimumScaleFactor(0.6).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .padding(.horizontal, value == .exact ? 16 : 0).frame(maxWidth: .infinity, minHeight: value == .exact ? 44 : 80)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(bound == value ? Color.accentColor : .clear, lineWidth: 2))
        }.buttonStyle(.plain).accessibilityAddTraits(bound == value ? .isSelected : [])
    }
}

/// How a set's weight is set, on the keypad: working weight (with an optional entry), a percentage of it,
/// a fixed load, or none.
struct LoadRuleEditor: View {
    @State var plan: SetPlan
    let unit: WeightUnit
    var suggestedWeight: Double?
    var mode: ExerciseMode = .strength
    let save: (SetPlan) -> Bool
    @State private var original: SetPlan?
    @State private var entry: KeypadValue = .integer(nil)
    @State private var drafts: [LoadRule: KeypadValue] = [:]
    private var edited: SetPlan? { Self.applying(entry, to: plan, unit: unit) }
    /// `plan` with the keypad's entry applied to its rule. Nil while it cannot be saved: an invalid entry or plan,
    /// or the Percent rule with no percentage, which a percentage set always has, as on its Percent keypad.
    static func applying(_ entry: KeypadValue, to plan: SetPlan, unit: WeightUnit) -> SetPlan? {
        guard entry.isValid else { return nil }
        var value = plan
        // A rule change alone must not round a converted weight through the display.
        if entry.changed {
            switch plan.load {
            case .working: value.weightOverride = entry.value.map(unit.kilograms)
            case .percent:
                guard let percent = entry.value else { return nil }
                value.percent = percent
            case .fixed: value.fixedWeight = unit.kilograms(entry.value ?? 0)
            case .none: break
            }
        }
        return value.isValid ? value : nil
    }
    var body: some View {
        // Changed means a key was pressed or the rule switched; reopening never rewrites a load through display rounding.
        DraftEditor(valid: edited != nil, changed: entry.changed || original.map { $0.load != plan.load } == true, save: { edited.map(save) ?? false }) {
            let step: Double = plan.load == .percent || unit == .lb ? 5 : 2.5
            let base = plan.load == .working ? suggestedWeight.map { unit.display($0) } : nil
            KeypadScroll {
                Picker("Based on", selection: Binding(get: { plan.load }, set: selectRule).animatedSet()) {
                    Text("Working").tag(LoadRule.working); Text("Percent").tag(LoadRule.percent)
                    Text("Fixed").tag(LoadRule.fixed); Text(mode == .bodyweight ? "BW" : "None").tag(LoadRule.none)
                }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("load.rule")
            } value: {
                switch plan.load {
                case .working:
                    // Empty follows the earlier sets; their weight shows dimmed.
                    NumericDisplay(entry: $entry, title: "Weight (\(unit.rawValue))", placeholder: base.map(weightNumber), step: step, base: base)
                case .percent: NumericDisplay(entry: $entry, title: "Percent of working set", step: step)
                case .fixed: NumericDisplay(entry: $entry, title: "Weight (\(unit.rawValue))", step: step)
                case .none: EmptyView()
                }
            } keys: {
                if plan.load != .none { NumericKeys(entry: $entry, step: step, base: base) }
            }.navigationTitle("Weight Settings").inlineTitle()
        }
        .modifier(KeypadPresentation(height: 510))
        .onAppear { if original == nil { original = plan; reload() } }
    }
    /// Keep partial digits, including an open decimal, if a thumb slips onto a different rule.
    /// Only the rule showing when the sheet closes is applied to the plan.
    private func selectRule(_ rule: LoadRule) {
        guard rule != plan.load else { return }
        drafts[plan.load] = entry
        plan.load = rule
        if let draft = drafts[rule] { entry = draft } else { reload() }
    }
    private func reload() {
        let signed = mode == .bodyweight
        switch plan.load {
        case .working: entry = .number(NumericEntry(value: plan.weightOverride.map(unit.display), maximum: 100000, integer: false, signed: signed))
        case .percent: entry = .number(NumericEntry(value: plan.percent, maximum: 1000, integer: false))
        case .fixed: entry = .number(NumericEntry(value: unit.display(plan.fixedWeight), maximum: 100000, integer: false, signed: signed))
        case .none: entry = .integer(nil)
        }
    }
}

/// Keep the number in view when a short screen or larger text puts the last keys below the fold.
private struct KeypadScroll<Controls: View, Value: View, Keys: View>: View {
    @Environment(\.palette) private var palette
    @ViewBuilder let controls: () -> Controls
    @ViewBuilder let value: () -> Value
    @ViewBuilder let keys: () -> Keys

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12, pinnedViews: .sectionHeaders) {
                controls()
                Section { keys() } header: {
                    VStack(spacing: 12) { value() }.background(palette.card)
                }
            }.padding(20)
        }
    }
}

/// The keypad's big number. Dragging across it steps the value, by the keypad's step: one tick and one step for
/// every stretch of the drag. Nothing is saved until the keypad is confirmed or closed, as with typed digits.
private struct NumericDisplay: View {
    @Environment(\.palette) private var palette
    @Binding var entry: KeypadValue
    let title: String
    var placeholder: String? = nil
    /// How much one step of a drag, or one VoiceOver adjustment, changes the value. Nil leaves the number still.
    var step: Double? = nil
    /// The grey value an empty entry steps from.
    var base: Double? = nil
    var canClearSuggestion = false
    @State private var drag = StepDrag()

    /// Always derive a preview from the original entry. A drag back to the start preserves
    /// inheritance, a grey suggestion, and even a partially typed decimal.
    private func preview(_ steps: Int) -> KeypadValue {
        guard let step, steps != 0 else { return entry }
        var next = entry
        next.nudge(by: step * Double(steps), base: base)
        return next.value == entry.value ? entry : next
    }

    var body: some View {
        let shown = preview(drag.steps)
        // The value stays centered; the side buttons sit over equal margins instead of pushing it over.
        Text(shown.text.isEmpty ? placeholder ?? "–" : shown.displayText).font(.system(size: 44, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(shown.text.isEmpty && placeholder != nil ? .secondary : .primary)
            .contentTransition(.numericText()).animation(.snappy(duration: 0.15), value: drag.steps)
            .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, minHeight: 56).padding(.horizontal, 64)
            .contentShape(Rectangle())
            .modifier(Nudge(enabled: step != nil, dragged: { translation in
                var next = drag
                next.update(translation: translation)
                guard next != drag else { return }
                if preview(next.steps).value != preview(drag.steps).value { Haptic.step.play() }
                drag = next
            }, ended: {
                if drag.steps != 0 { entry = preview(drag.steps) }
                drag = StepDrag()
            }, cancelled: { drag = StepDrag() }, adjust: nudge))
            .accessibilityLabel(title).accessibilityValue(shown.text.isEmpty ? placeholder ?? "not set" : shown.displayText).accessibilityIdentifier("number.value")
            // Each takes taps across its 44 points, and stops growing with the text size where it would cover the value.
            .overlay(alignment: .leading) {
                if entry.allowsSign {
                    Button { entry.press(.sign) } label: { Text("±").font(.title2.weight(.medium)).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle()) }
                        .buttonStyle(KeypadButtonStyle()).foregroundStyle(palette.action)
                        .dynamicTypeSize(...DynamicTypeSize.xxxLarge).accessibilityLabel("Change sign")
                }
            }
            .overlay(alignment: .trailing) {
                Button { entry.press(.clear(includingSuggestion: canClearSuggestion)) } label: {
                    Text("Clear").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(KeypadButtonStyle()).foregroundStyle(palette.action).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
    }
    /// Steps the value, with a tick when it moved; none at zero or the maximum, where it has nowhere to go.
    private func nudge(_ steps: Int) {
        let next = preview(steps)
        guard entry != next else { return }
        entry = next
        Haptic.step.play()
    }

    /// The sideways drag, and VoiceOver's swipe up and down on the number, which step it the same way.
    private struct Nudge: ViewModifier {
        let enabled: Bool
        let dragged: (CGFloat) -> Void
        let ended: () -> Void
        let cancelled: () -> Void
        let adjust: (Int) -> Void
        func body(content: Content) -> some View {
            if enabled {
                content.modifier(HorizontalSwipe(fromTouchDown: true, changed: { _, translation in dragged(translation.width) }, ended: ended, cancelled: cancelled))
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: adjust(1)
                        case .decrement: adjust(-1)
                        @unknown default: break
                        }
                    }
            } else { content }
        }
    }
}

/// SwiftUI's plain buttons can coalesce rapid taps inside a scroll view. Give each iOS key
/// one native touch-up action, retaining the same label, keyboard and accessibility actions.
private struct KeypadButtonStyle: PrimitiveButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        #if os(iOS)
        configuration.label
            .opacity(enabled ? 1 : 0.35)
            .overlay { KeyTouch(trigger: configuration.trigger).accessibilityHidden(true) }
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { configuration.trigger() }
        #else
        Button(configuration).buttonStyle(.plain)
        #endif
    }

    #if os(iOS)
    private struct KeyTouch: UIViewRepresentable {
        let trigger: () -> Void

        final class Key: UIControl {
            var trigger: (() -> Void)?
            override var isHighlighted: Bool {
                didSet { backgroundColor = isHighlighted ? .label.withAlphaComponent(0.12) : .clear }
            }
            // UIControl's usual drag tolerance can reach well inside the next key.
            // Allow drift halfway across the gap, then cancel for the rest of this touch.
            override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
                guard bounds.insetBy(dx: -4, dy: -4).contains(touch.location(in: self)) else {
                    isHighlighted = false
                    return false
                }
                return super.continueTracking(touch, with: event)
            }
            @objc func pressed() { trigger?() }
        }
        func makeUIView(context: Context) -> Key {
            let key = Key()
            key.layer.cornerRadius = 12
            key.addTarget(key, action: #selector(Key.pressed), for: .touchUpInside)
            return key
        }
        func updateUIView(_ key: Key, context: Context) {
            key.isEnabled = context.environment.isEnabled
            key.trigger = trigger
        }
    }
    #endif
}

private struct NumericKeys: View {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @FocusState private var focused: Bool
    @Binding var entry: KeypadValue
    let step: Double
    var presets: [Double] = []
    /// The grey value shown while the entry is empty: a step key starts from it, so −1 on a grey 12 enters 11.
    var base: Double? = nil
    private var duration: Bool { if case .duration = entry { return true }; return false }
    private var stepColumns: Int {
        // The short rep steps fit across even at the largest size, leaving room for both range bounds.
        if case .number(let value) = entry, value.integer || value.decimals != nil { return 4 }
        return typeSize.isAccessibilitySize ? 2 : 4
    }
    var body: some View {
        VStack(spacing: 10) {
            if !presets.isEmpty {
                let role: ColorRole = .rest
                HStack(spacing: 6) {
                    ForEach(presets, id: \.self) { value in
                        // The value on the display is the chosen one, filled.
                        let chosen = entry.value.map { abs($0 - value) < 0.001 } ?? false
                        Button { entry.press(.set(value)) } label: {
                            Text(duration ? clockText(value) : number(value))
                                .font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                                .foregroundStyle(chosen ? palette.on(role) : palette.color(role))
                                .frame(maxWidth: .infinity, minHeight: 44).background(chosen ? palette.color(role) : palette.wash(role), in: Capsule()).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
                    }
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: stepColumns), spacing: 8) {
                ForEach([-2.0, -1, 1, 2], id: \.self) { multiplier in
                    Button { entry.nudge(by: step * multiplier, base: base) } label: {
                        Text("\(multiplier > 0 ? "+" : "−")\(duration ? clockText(step * abs(multiplier)) : number(step * abs(multiplier)))")
                            .font(.subheadline.weight(.semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(palette.wash(.action), in: Capsule())
                            .contentShape(Rectangle())
                    }.buttonStyle(KeypadButtonStyle()).foregroundStyle(palette.action)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
                ForEach(["1", "2", "3", "4", "5", "6", "7", "8", "9", duration ? "00" : ".", "0", "⌫"], id: \.self) { key in
                    // Whole numbers have no decimal key; its place stays empty so the other keys keep theirs.
                    if key == "." && !entry.allowsDecimal {
                        Color.clear.frame(maxWidth: .infinity, minHeight: 52).accessibilityHidden(true)
                    } else {
                    Button { key == "⌫" ? entry.press(.backspace) : entry.press(.digit(key)) } label: {
                        // The decimal key types a period and shows the region's separator.
                        Group { if key == "⌫" { Image(systemName: "delete.left") } else { Text(key == "." ? decimalSeparator : key) } }
                            .font(.title2.weight(.medium)).frame(maxWidth: .infinity, minHeight: 52)
                            .background(palette.field, in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                    }.buttonStyle(KeypadButtonStyle())
                        .accessibilityLabel(key == "⌫" ? "Backspace" : key == "." ? (decimalSeparator == "," ? "Decimal comma" : "Decimal point") : key)
                    }
                }
            }
            if !entry.isValid { Text(duration ? "Enter up to \(clockText(entry.maximum))." : "Enter a value up to \(number(entry.maximum)).").font(.footnote).foregroundStyle(palette.failure) }
        }
        .focusable().focused($focused).focusEffectDisabled().onAppear { focused = true }
        .onKeyPress { key in
            if key.key == .delete { entry.press(.backspace); return .handled }
            let input = NumericEntry.normalized(key.characters)
            if input == "-" { entry.press(.sign); return .handled }
            if !input.isEmpty, input.allSatisfy({ "0123456789.".contains($0) }) { entry.press(.digit(input)); return .handled }
            return .ignored
        }
    }
}

/// Previous Set and Next Set on a keypad, in the Action color, each chevron on its outer side.
private struct SetSteps: View {
    let previous: (() -> Void)?
    let next: (() -> Void)?
    var body: some View {
        // Each takes taps across its half of the row and all 44 points of its height, not only on its words.
        HStack {
            Button { previous?() } label: {
                HStack(spacing: 6) { Image(systemName: "chevron.left"); Text("Previous Set") }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }.disabled(previous == nil).accessibilityLabel("Previous Set")
            Button { next?() } label: {
                HStack(spacing: 6) { Text("Next Set"); Image(systemName: "chevron.right") }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
            }.disabled(next == nil).accessibilityLabel("Next Set")
        }.font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.68)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .buttonStyle(.borderless)
    }
}

/// A tap on the plates line opens the bar choice its hold opens, and counts as learning that hold.
private struct BarLineTap: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let action: () -> Void
    func body(content: Content) -> some View {
        content.onTapGesture { store.learn(.bar); action() }.accessibilityAddTraits(.isButton)
    }
}

private struct KeypadPresentation: ViewModifier {
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let height: CGFloat
    func body(content: Content) -> some View {
        content.frame(idealWidth: 420, idealHeight: height)
            .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.height(height), .large])
            .presentationDragIndicator(.visible).presentationBackground(palette.card)
    }
}
