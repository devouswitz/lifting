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
    /// What a button can be changed to. Working is not offered, since Add Set adds a working set; a button already
    /// set to it keeps working until it is changed.
    static func options(_ data: TrainingData) -> [QuickAdd] { [.drop, .myo, .warmup, .failure] + data.customSetTypes.map { .custom($0.id) } }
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

/// Built-in and custom set types. Which two are the quick-add buttons is chosen by holding a button in a workout or a day.
struct SetTypesView: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: CustomSetType?
    @State private var setup: Technique?
    var body: some View {
        ThemedForm {
            Section("Built in") {
                builtIn("W1", SetPlan(kind: .warmup), "Warm-up")
                builtIn("1", SetPlan(kind: .working), "Working")
                technique(.drop, badge: "D1", "Drop")
                technique(.myo, badge: "A", "MYO")
                builtIn("F", SetPlan(kind: .failure), "Failure")
            }
            Section {
                ForEach(store.data.customSetTypes) { type in
                    Button { editing = type } label: {
                        HStack(spacing: 12) {
                            SetBadge(text: type.badge, plan: SetPlan(customTypeID: type.id)).frame(minWidth: 34)
                            Text(type.name).foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                AddRow(title: "New Set Type") { editing = CustomSetType(name: "", badge: "", countsAs: .working) }.accessibilityIdentifier("settypes.new")
            } header: { Text("Custom") }
        }
        .formStyle(.grouped).navigationTitle("Set Types").inlineTitle()
        .sheet(item: $editing) { SetTypeEditor(type: $0).environmentObject(store).sheetSize() }
        .sheet(item: $setup) { TechniqueEditor(technique: $0).environmentObject(store).sheetSize() }
    }
    /// Drop and MYO open their app-wide setup.
    private func technique(_ technique: Technique, badge: String, _ name: String) -> some View {
        Button { setup = technique } label: {
            HStack { builtIn(badge, SetPlan(kind: technique == .drop ? .drop : .myoActivation), name); Spacer(); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private func builtIn(_ badge: String, _ plan: SetPlan, _ name: String) -> some View {
        HStack(spacing: 12) {
            SetBadge(text: badge, plan: plan).frame(minWidth: 34)
            Text(name).foregroundStyle(Color.primary)
        }
    }
}

/// One custom set type on one page: its name, badge, and color, then the rules that make its sets. Starting
/// from a built-in type fills the rules in for changing.
struct SetTypeEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Draft var type: CustomSetType
    @State private var deleting = false
    init(type: CustomSetType) { _type = Draft(wrappedValue: type.withRules) }
    private var saved: CustomSetType? { store.data.customSetTypes.first { $0.id == type.id } }
    private var isNew: Bool { saved == nil }
    private var preview: Palette { var p = palette; p.setTypes = [type]; return p }
    /// The type to save: the fields the user changed, applied to the type as it is now, which sync may have changed
    /// while the editor was open. A new type, or one deleted meanwhile, is saved as edited.
    static func saving(_ edit: EditedCopy<CustomSetType>, onto latest: CustomSetType?) -> CustomSetType {
        latest.map { edit.applied(to: $0, \.name, \.badge, \.color, \.rules) } ?? edit.value
    }
    var body: some View {
        // Measured against the type as the editor opened it, so an untouched new type closes without asking.
        DraftEditor(valid: type.isValid, changed: _type.changed, confirmation: isNew ? "Create" : nil,
                    save: { store.perform { try $0.saveSetType(Self.saving(_type.edit, onto: $0.setType(type.id))) } }) { close in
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
                    Toggle("Use the Drop and MYO color", isOn: Binding(get: { type.color == nil }, set: { type.color = $0 ? nil : ColorTheme.format(palette.colors.hex(.technique, dark: palette.dark, increased: palette.increased)) }).animatedSet())
                    if type.color != nil {
                        ColorPicker("Color", selection: Binding(get: { type.color.flatMap(ColorTheme.parse).map { Color(hex: UInt($0)) } ?? palette.technique }, set: { type.color = $0.hexValue.map(ColorTheme.format) }), supportsOpacity: false)
                    }
                    if isNew {
                        Picker("Start From", selection: Binding<CustomSetType.Preset?>(get: { nil }, set: { preset in
                            if let preset { type = type.starting(from: preset, setup: store.data.settings.techniques ?? TechniqueDefaults()) }
                        }).animatedSet()) {
                            Text("Choose").tag(CustomSetType.Preset?.none)
                            ForEach(CustomSetType.Preset.allCases) { Text($0.rawValue).tag(Optional($0)) }
                        }.accessibilityIdentifier("settype.start")
                    }
                }
                Section {
                    Picker("Weight", selection: weight.animatedSet()) {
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
                    NumberRow("Reps", value: count($type.reps), placeholder: "As planned", integer: true)
                        .accessibilityIdentifier("settype.reps")
                    Toggle("To failure", isOn: toFailure).accessibilityIdentifier("settype.failure")
                    Picker("RPE", selection: $type.rpe) {
                        Text("None").tag(Double?.none)
                        ForEach(Array(stride(from: 6.0, through: 10.0, by: 0.5)), id: \.self) { Text(number($0)).tag(Optional($0)) }
                    }
                } header: { Text("Each set") }
                Section {
                    Toggle("No rest before it", isOn: Binding(get: { type.noRestBefore == true }, set: { type.noRestBefore = $0 ? true : nil })).accessibilityIdentifier("settype.noRest")
                    // The rows under it come in or leave as the count passes zero; other steps change at once.
                    Stepper(value: Binding(get: { type.more ?? 0 }, set: { value in
                        withAnimation(((type.more ?? 0) > 0) != (value > 0) ? .snappy(duration: 0.35) : nil) {
                            type.more = value > 0 ? value : nil
                            // An invalid count must not block Save after its field disappears.
                            if value == 0, let count = type.moreReps, !CustomSetType.repCounts.contains(count) { type.moreReps = nil }
                        }
                    }), in: 0...20) {
                        LabeledContent("More sets after it", value: (type.more ?? 0) > 0 ? "\(type.more ?? 0)" : "None")
                    }.accessibilityIdentifier("settype.more")
                    if (type.more ?? 0) > 0 {
                        NumberRow("Reps each", value: count($type.moreReps), placeholder: "Same as the first", integer: true)
                        DurationRow("Rest between", seconds: $type.restBetween, placeholder: type.isDrop ? "None" : "Usual",
                                    presets: [0, 10, 15, 20, 30, 60], maximum: 3600)
                    }
                } header: { Text("In a row") }
                Section {
                    Picker("Sets", selection: counting(\.sets)) {
                        ForEach(SetShare.allCases) { Text($0.title).tag($0) }
                    }.accessibilityIdentifier("settype.sets")
                    Toggle("Volume", isOn: counting(\.volume)).accessibilityIdentifier("settype.volume")
                    Toggle("Records", isOn: counting(\.records)).accessibilityIdentifier("settype.records")
                } header: { Text("Counts toward") }
                if !isNew {
                    Section { Button("Delete Set Type", role: .destructive) { deleting = true } }
                }
            }
            .formStyle(.grouped).navigationTitle(isNew ? "New Set Type" : type.name).inlineTitle()
            .alert("Delete \(type.name)?", isPresented: $deleting) {
                Button("Delete Set Type", role: .destructive) { if store.perform({ $0.removeSetType(type.id) }) { close() } }
                Button("Cancel", role: .cancel) {}
            }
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
    /// One of what it counts toward. Changing one stores all three, with what earlier builds read from them
    /// (`CustomSetType.count`).
    private func counting<Value>(_ choice: WritableKeyPath<SetTypeCounting, Value>) -> Binding<Value> {
        Binding(get: { type.counting[keyPath: choice] }, set: { value in
            var choices = type.counting
            choices[keyPath: choice] = value
            type.count(choices)
            if !type.counts && type.weight == .lighter { type.weight = .ofWorking; type.percent = 50 }
        })
    }
    private var toFailure: Binding<Bool> {
        Binding(get: { type.toFailure == true }, set: { on in
            type.toFailure = on
            if type.counts { type.countsAs = on ? .failure : .working }
        })
    }
    /// Keep the full entry for validation. Filtering individual characters can turn "1.5" into 15.
    private func count(_ value: Binding<Int?>) -> Binding<Double?> {
        Binding(get: { value.wrappedValue.map(Double.init) }, set: { input in
            value.wrappedValue = input.flatMap(Int.init(exactly:))
        })
    }
}
