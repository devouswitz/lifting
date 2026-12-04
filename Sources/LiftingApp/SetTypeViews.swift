import SwiftUI
import LiftingCore

/// What a quick-add button adds.
enum QuickAdd: Hashable {
    case drop, myo, warmup, failure, working, custom(UUID)
    init?(_ raw: String) {
        switch raw {
        case "drop": self = .drop
        case "myo": self = .myo
        case "warmup": self = .warmup
        case "failure": self = .failure
        case "working": self = .working
        // Earlier builds offered the MYO parts separately; they now add the MYO cluster.
        case "myoActivation", "myoMini": self = .myo
        default:
            guard raw.hasPrefix("type:"), let id = UUID(uuidString: String(raw.dropFirst(5))) else { return nil }
            self = .custom(id)
        }
    }
    var raw: String {
        switch self { case .drop: return "drop"; case .myo: return "myo"; case .warmup: return "warmup"; case .failure: return "failure"; case .working: return "working"; case .custom(let id): return "type:\(id.uuidString)" }
    }
    var technique: Technique? { self == .drop ? .drop : self == .myo ? .myo : nil }
    static let defaults: [QuickAdd] = [.drop, .myo]
    /// The two buttons in use, falling back to the defaults for a missing or deleted choice.
    static func slots(_ data: TrainingData) -> [QuickAdd] {
        let saved = data.settings.quickAdd ?? []
        return (0..<2).map { index in
            guard saved.indices.contains(index), let value = QuickAdd(saved[index]), value.isAvailable(in: data) else { return defaults[index] }
            return value
        }
    }
    static func options(_ data: TrainingData) -> [QuickAdd] { [.drop, .myo, .warmup, .failure, .working] + data.customSetTypes.map { .custom($0.id) } }
    func isAvailable(in data: TrainingData) -> Bool { if case .custom(let id) = self { return data.setType(id) != nil }; return true }
    func title(_ data: TrainingData) -> String {
        switch self { case .drop: return "Drop"; case .myo: return "MYO"; case .warmup: return "Warm-up"; case .failure: return "Failure"; case .working: return "Working"; case .custom(let id): return data.setType(id)?.name ?? "Set" }
    }
    func color(_ palette: Palette) -> Color {
        switch self {
        case .drop, .myo: return palette.technique
        case .working: return palette.action
        case .warmup: return palette.warmup
        case .failure: return palette.failure
        case .custom(let id): return palette.color(for: SetPlan(customTypeID: id))
        }
    }
}

extension SetPlan {
    init(customTypeID: UUID?) { self.init(); self.customTypeID = customTypeID }
}

/// Built-in and custom set types, and which two appear as quick-add buttons in workouts.
struct SetTypesView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @State private var editing: CustomSetType?
    @State private var setup: Technique?
    var body: some View {
        ThemedForm {
            Section("Built in") {
                builtIn("W1", SetPlan(kind: .warmup), "Warm-up", "Not counted in volume or progress")
                builtIn("1", SetPlan(kind: .working), "Working", "Counted")
                technique(.drop, badge: "D1", "Drop", "Counted. Lighter sets right after a work set")
                technique(.myo, badge: "A", "MYO", "Counted. Activation set, then mini-sets")
                builtIn("F", SetPlan(kind: .failure), "Failure", "Counted. Taken to failure")
            }
            Section {
                ForEach(store.data.customSetTypes) { type in
                    Button { editing = type } label: {
                        HStack(spacing: 12) {
                            SetBadge(text: type.badge, plan: SetPlan(customTypeID: type.id)).frame(minWidth: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(type.name).foregroundStyle(Color.primary)
                                Text(setTypeSummary(type)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                AddRow(title: "New Set Type") { editing = CustomSetType(name: "", badge: "", countsAs: .working) }.accessibilityIdentifier("settypes.new")
            } header: { Text("Custom") }
            Section {
                ForEach(0..<2, id: \.self) { index in
                    Picker(index == 0 ? "First button" : "Second button", selection: slotBinding(index)) {
                        ForEach(QuickAdd.options(store.data), id: \.self) { Text($0.title(store.data)).tag($0) }
                    }
                }
            } header: { Text("Quick-add buttons") } footer: { Text("Shown next to Add Set in templates and workouts.") }
        }
        .formStyle(.grouped).navigationTitle("Set Types").inlineTitle()
        .sheet(item: $editing) { SetTypeEditor(type: $0).environmentObject(store).sheetSize() }
        .sheet(item: $setup) { TechniqueEditor(technique: $0).environmentObject(store).sheetSize() }
    }
    /// Drop and MYO open their app-wide setup.
    private func technique(_ technique: Technique, badge: String, _ name: String, _ detail: String) -> some View {
        Button { setup = technique } label: {
            HStack { builtIn(badge, SetPlan(kind: technique == .drop ? .drop : .myoActivation), name, detail); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func builtIn(_ badge: String, _ plan: SetPlan, _ name: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            SetBadge(text: badge, plan: plan).frame(minWidth: 34)
            VStack(alignment: .leading, spacing: 2) { Text(name).foregroundStyle(Color.primary); Text(detail).font(.caption).foregroundStyle(.secondary) }
        }
    }
    private func slotBinding(_ index: Int) -> Binding<QuickAdd> {
        Binding(get: { QuickAdd.slots(store.data)[index] }, set: { value in
            store.perform { d in var slots = QuickAdd.slots(d).map(\.raw); slots[index] = value.raw; d.settings.quickAdd = slots }
        })
    }
}

func countsText(_ kind: SetKind) -> String {
    switch kind { case .warmup: return "Counts as a warm-up"; case .failure: return "Counts as a failure set"; default: return "Counts as a working set" }
}

/// One custom set type on one page: its name, badge, and color, then the rules that make its sets. Starting
/// from a built-in type fills the rules in for changing.
struct SetTypeEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @Environment(\.palette) var palette
    @State var type: CustomSetType
    @State private var deleting = false
    @State private var deleted = false
    init(type: CustomSetType) { _type = State(initialValue: type.withRules) }
    private var saved: CustomSetType? { store.data.customSetTypes.first { $0.id == type.id } }
    private var isNew: Bool { saved == nil }
    private var preview: Palette { var p = palette; p.setTypes = [type]; return p }
    var body: some View {
        DraftEditor(valid: type.isValid && !deleted, changed: !deleted && saved?.withRules != type, confirmation: isNew ? "Create" : nil, save: { store.perform { try $0.saveSetType(type) } }) {
            ThemedForm {
                Section {
                    LabeledContent("Name") {
                        TextField("Back-off", text: $type.name).multilineTextAlignment(.trailing)
                            .onChange(of: type.name) { old, new in if type.badge.isEmpty || type.badge == CustomSetType.suggestedBadge(for: old) { type.badge = CustomSetType.suggestedBadge(for: new) } }
                    }
                    LabeledContent("Badge") {
                        HStack(spacing: 12) {
                            TextField("B", text: Binding(get: { type.badge }, set: { type.badge = String($0.prefix(3)).uppercased() })).multilineTextAlignment(.trailing)
                            SetBadge(text: type.badge.isEmpty ? "?" : type.badge, plan: SetPlan(customTypeID: type.id)).environment(\.palette, preview)
                        }
                    }
                    Toggle("Use the Drop and MYO color", isOn: Binding(get: { type.color == nil }, set: { type.color = $0 ? nil : ColorTheme.format(ColorRole.technique.defaultHex(dark: palette.dark)) }))
                    if type.color != nil {
                        ColorPicker("Color", selection: Binding(get: { type.color.flatMap(ColorTheme.parse).map { Color(hex: UInt($0)) } ?? palette.technique }, set: { type.color = $0.hexValue.map(ColorTheme.format) }), supportsOpacity: false)
                    }
                    if isNew {
                        Picker("Start From", selection: Binding<CustomSetType.Preset?>(get: { nil }, set: { preset in
                            if let preset { type = type.starting(from: preset, setup: store.data.settings.techniques ?? TechniqueDefaults()) }
                        })) {
                            Text("Choose").tag(CustomSetType.Preset?.none)
                            ForEach(CustomSetType.Preset.allCases) { Text($0.rawValue).tag(Optional($0)) }
                        }.accessibilityIdentifier("settype.start")
                    }
                }
                Section {
                    Picker("Weight", selection: weight) {
                        Text("Working weight").tag(SetTypeWeight.working)
                        Text("% of working weight").tag(SetTypeWeight.ofWorking)
                        if type.counts { Text("Lighter than the set before").tag(SetTypeWeight.lighter) }
                        Text("No weight").tag(SetTypeWeight.none)
                    }.accessibilityIdentifier("settype.weight")
                    if type.weight == .ofWorking || type.weight == .lighter {
                        let lighter = type.weight == .lighter
                        Stepper(value: Binding(get: { type.percent ?? (lighter ? 20 : 50) }, set: { type.percent = $0 }), in: lighter ? 5...90 : 5...150, step: 5) {
                            LabeledContent(lighter ? "Lighter by" : "Percent", value: "\(number(type.percent ?? (lighter ? 20 : 50)))%")
                        }.accessibilityIdentifier("settype.percent")
                    }
                    LabeledContent("Reps") {
                        TextField("As planned", text: count($type.reps)).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }.accessibilityIdentifier("settype.reps")
                    Toggle("To failure", isOn: toFailure).accessibilityIdentifier("settype.failure")
                    Picker("RPE", selection: $type.rpe) {
                        Text("None").tag(Double?.none)
                        ForEach(Array(stride(from: 6.0, through: 10.0, by: 0.5)), id: \.self) { Text(number($0)).tag(Optional($0)) }
                    }
                    Toggle("Counts toward progress", isOn: counts).accessibilityIdentifier("settype.counts")
                } header: { Text("Each set") } footer: {
                    if !type.counts { Text("Goes with the warm-ups, before the work sets, and is left out of volume, records, and progression.") }
                }
                Section {
                    Toggle("No rest before it", isOn: Binding(get: { type.noRestBefore == true }, set: { type.noRestBefore = $0 ? true : nil })).accessibilityIdentifier("settype.noRest")
                    Stepper(value: Binding(get: { type.more ?? 0 }, set: { type.more = $0 > 0 ? $0 : nil }), in: 0...20) {
                        LabeledContent("More sets after it", value: (type.more ?? 0) > 0 ? "\(type.more ?? 0)" : "None")
                    }.accessibilityIdentifier("settype.more")
                    if (type.more ?? 0) > 0 {
                        LabeledContent("Reps each") {
                            TextField("Same as the first", text: count($type.moreReps)).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                        DurationRow("Rest between", seconds: $type.restBetween, placeholder: type.isDrop ? "None" : "Usual", presets: [0, 10, 15, 20, 30, 60])
                    }
                } header: { Text("In a row") } footer: { Text(setTypeSummary(type)).accessibilityIdentifier("settype.summary") }
                if !isNew {
                    Section { Button("Delete Set Type", role: .destructive) { deleting = true } }
                }
            }
            .formStyle(.grouped).navigationTitle(isNew ? "New Set Type" : type.name).inlineTitle()
            .alert("Delete \(type.name)?", isPresented: $deleting) {
                Button("Delete Set Type", role: .destructive) { if store.perform({ $0.removeSetType(type.id) }) { deleted = true; dismiss() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Sets that used it keep their weights and targets and show as the built-in type they count as.") }
        }
    }

    /// Switching to a percentage starts it where that rule usually sits.
    private var weight: Binding<SetTypeWeight> {
        Binding(get: { type.weight ?? .working }, set: { value in
            guard value != type.weight else { return }
            type.weight = value
            type.percent = value == .lighter ? 20 : value == .ofWorking ? (type.counts ? 80 : 50) : nil
        })
    }
    /// Whether it counts, kept with what earlier builds read: warm-up, failure, or working.
    private var counts: Binding<Bool> {
        Binding(get: { type.counts }, set: { on in
            type.countsAs = on ? (type.toFailure == true ? .failure : .working) : .warmup
            if !on && type.weight == .lighter { type.weight = .ofWorking; type.percent = 50 }
        })
    }
    private var toFailure: Binding<Bool> {
        Binding(get: { type.toFailure == true }, set: { on in
            type.toFailure = on
            if type.counts { type.countsAs = on ? .failure : .working }
        })
    }
    /// A whole number typed into a field; empty is none.
    private func count(_ value: Binding<Int?>) -> Binding<String> {
        Binding(get: { value.wrappedValue.map(String.init) ?? "" }, set: { text in
            let digits = String(text.filter(\.isNumber).prefix(4))
            value.wrappedValue = Int(digits).flatMap { $0 > 0 ? $0 : nil }
        })
    }
}

/// What one tap adds, in a sentence: "15+ reps at RPE 9 at the working weight, then 4 more of 5 reps, 20 s apart."
func setTypeSummary(_ type: CustomSetType) -> String {
    guard type.hasRules else { return countsText(type.countsAs) }
    let failure = type.toFailure == true
    var reps = type.reps.map { "\($0)\(failure ? "+" : "") rep\($0 == 1 && !failure ? "" : "s")" } ?? (failure ? "To failure" : "The planned reps")
    if let rpe = type.rpe { reps += " at RPE \(number(rpe))" }
    let percent = number(type.percent ?? 0)
    let weight: String
    switch type.weight ?? .working {
    case .working: weight = "at the working weight"
    case .ofWorking: weight = "at \(percent)% of the working weight"
    case .lighter: weight = "\(percent)% lighter than the set before"
    case .none: weight = "with no weight"
    }
    var parts = ["\(reps) \(weight)"]
    if type.noRestBefore == true { parts.append("with no rest before it") }
    if let more = type.more, more > 0 {
        var then = "then \(more) more"
        if let each = type.moreReps { then += " of \(each) rep\(each == 1 ? "" : "s")" }
        if type.weight == .lighter { then += ", each \(percent)% lighter" }
        if let rest = type.restBetween ?? (type.isDrop ? 0 : nil) { then += rest == 0 ? ", no rest between" : ", \(durationText(Double(rest))) apart" }
        parts.append(then)
    }
    if !type.counts { parts.append("not counted") }
    return parts.joined(separator: ", ") + "."
}
