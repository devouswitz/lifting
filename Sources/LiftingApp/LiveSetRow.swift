import SwiftUI
import LiftingCore

struct LiveSetRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dynamicTypeSize) var typeSize
    let exerciseID: UUID
    let setID: UUID
    let index: Int
    let present: (ExerciseSheet) -> Void
    var item: SessionExercise? { store.workoutSession?.exercises.first { $0.id == exerciseID } }
    var set: LoggedSet? { item?.sets.first { $0.id == setID } }
    var previous: LoggedSet? {
        guard let item, let set else { return nil }
        return store.previousSet(set, in: item)
    }
    var body: some View {
        if let set, let item {
            let columns = SetTableColumns(item: item)
            let unit = store.data.settings.unit
            let previous = self.previous
            SwipeToDelete(action: removeSet) {
            VStack(alignment: .leading, spacing: 3) {
                let stacked = typeSize.isAccessibilitySize || (item.mode == .cardio && (set.weight != nil || set.reps != nil))
                let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    VStack(spacing: 0) {
                        SetTypeButton(plan: set.plan, change: { plan in
                            store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: setID, plan: plan) }
                        }, convert: { technique in
                            store.perform { try $0.convertSessionSet(exerciseID: exerciseID, setID: setID, to: technique) }
                        }, details: { present(.details(setID)) }, delete: removeSet, spokenName: "\(palette.title(set.plan)), set \(setLabel(item))") {
                            SetBadge(text: setLabel(item), plan: set.plan)
                        }
                        if set.plan.load == .percent {
                            Button("\(number(set.plan.percent))%") { open(.percent) }
                                .font(.caption).frame(minWidth: 44, minHeight: 20)
                                .longPress("Weight settings", teaches: .weight) { present(.load(setID)) }
                        }
                    }.frame(width: typeSize.isAccessibilitySize ? nil : 44)
                    let measurements = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                    measurements {
                        if let previous {
                            let summary = loggedSetSummary(previous, mode: item.mode, unit: unit)
                            if stacked { Button("Copy previous: \(summary)") { copy(previous) }.font(.footnote).buttonStyle(.plain) }
                            else {
                                Button { copy(previous) } label: { Text(previousValue(previous, mode: item.mode)).font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).frame(width: 64, height: 44) }
                                    .buttonStyle(.plain).accessibilityLabel("Copy previous: \(summary)")
                            }
                        } else if !stacked { Text("–").foregroundStyle(.tertiary).frame(width: 64, height: 44) }
                        if columns.weight {
                            cell(title: item.mode == .bodyweight ? "+\(unit.rawValue.uppercased())" : unit.rawValue.uppercased(), value: loadText(set.weight, mode: item.mode, unit: unit), field: .weight, labeled: stacked)
                                .longPress("Weight settings", teaches: .weight) { present(.load(setID)) }
                        }
                        if columns.reps {
                            // A range or AMRAP set shows the count checking it will log, with its target under it.
                            // Logged without a count, it shows a dash over its target.
                            let target = untypedTarget(set.plan)
                            let fill = store.fillCount(set, in: item)
                            let caption = fill != nil || (set.completedAt != nil && set.reps == nil) ? target : nil
                            cell(title: set.plan.amrap ? "AMRAP" : "REPS", value: set.reps.map(String.init), field: .reps, labeled: stacked,
                                 placeholder: fill.map(String.init) ?? (set.completedAt == nil ? target : nil), caption: caption,
                                 spokenPlaceholder: fill.map { "\($0) when checked" + (target.map { ", target \($0)" } ?? "") } ?? target.map { "target \($0)" })
                                .longPress("Edit rep target", teaches: .reps) { present(.reps(setID)) }
                        }
                        if columns.time { cell(title: "TIME", value: set.seconds.map(clockText), field: .time, labeled: stacked) }
                        if columns.distance { cell(title: DistanceDisplay.unit.rawValue.uppercased(), value: set.meters.map { number(DistanceDisplay.value($0), decimals: 2) }, field: .distance, labeled: stacked) }
                        // The target RPE shows in grey; only an entered RPE is logged.
                        cell(title: "RPE", value: set.rpe.map { number($0) }, field: .rpe, labeled: stacked, placeholder: set.plan.rpe.map { number($0) })
                            .frame(maxWidth: stacked || !columns.hasMeasurements ? .infinity : 44)
                        let record = store.recordKind(set)
                        Button {
                            // A weighted lift is never logged without a weight: the check asks for it first.
                            if let weight = store.weightBeforeLogging(exerciseID: exerciseID, setID: setID) { present(.keypad(weight)) }
                            else { withAnimation(.snappy(duration: 0.25)) { store.toggle(exerciseID, setID) } }
                        } label: {
                            let done = set.completedAt != nil
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).symbolEffect(.bounce, value: done)
                                .foregroundStyle(done ? palette.on(.completed) : Color.secondary.opacity(0.5))
                                .frame(width: 32, height: 32)
                                .background(done ? palette.completed : palette.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                // A record so far, starred as History will star it: filled for weight or estimated 1RM, outlined for reps.
                                .overlay(alignment: .topTrailing) {
                                    if let record {
                                        Image(systemName: record == .reps ? "star" : "star.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.best)
                                            .padding(3).background(palette.card, in: Circle()).offset(x: 6, y: -6)
                                            .transition(.scale.combined(with: .opacity))
                                    }
                                }
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("\(set.completedAt == nil ? "Complete" : "Undo") \(palette.title(set.plan).lowercased()) set \(setLabel(item))").accessibilityValue(record == nil ? "" : record == .reps ? "Reps record" : "Record").accessibilityIdentifier("workout.\(exerciseID).\(setID).complete")
                    }
                }
                if let rest = set.plan.restSeconds {
                    // The hit area runs to the row's edge and 6 points above and below the label, behind the values so they keep their taps.
                    Button { open(.rest) } label: {
                        Label(rest == 0 ? "No rest" : "\(clockText(Double(rest))) rest", systemImage: "timer")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
                    }
                    .buttonStyle(.plain).font(.caption2).foregroundStyle(palette.rest).padding(.leading, 40).padding(.bottom, 2).zIndex(-1)
                }
            }.padding(.horizontal, 2)
            .background(set.completedAt != nil ? palette.wash(.completed) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .accessibilityAction(named: "Set Details") { present(.details(setID)) }
            .accessibilityAction(named: "Log Time") { open(.time) }
            .accessibilityAction(named: "Log Distance") { open(.distance) }
            .accessibilityAction(named: "Rest After Set") { open(.rest) }
        }
    }
    func cell(title: String, value: String?, field: SetField, labeled: Bool = false, placeholder: String? = nil, caption: String? = nil, spokenPlaceholder: String? = nil) -> some View {
        let set = self.set
        // Named as the badge and the checkmark name it: "Working set 1", not its place among the warm-ups.
        let name = set.flatMap { set in item.map { "\(palette.title(set.plan)) set \(setLabel($0))" } } ?? "Set \(index + 1)"
        let spoken = spokenPlaceholder ?? placeholder.map { "target \($0)" }
        return SetValueCell(title: title, value: value ?? placeholder ?? "–", labeled: labeled, filled: set?.completedAt == nil,
                            dimmed: value == nil || (field == .weight && set?.weightIsEdited != true && set?.completedAt == nil), caption: caption) { open(field) }
            .accessibilityLabel("\(name), \(field.spokenTitle(mode: item?.mode)), \(value ?? "not set")\(spoken.map { ", \($0)" } ?? "")").accessibilityIdentifier("workout.\(exerciseID).\(setID).\(field.rawValue)")
    }
    func previousValue(_ set: LoggedSet, mode: ExerciseMode) -> String { lastTimeText(set, mode: mode, unit: store.data.settings.unit) }
    func copy(_ previous: LoggedSet) {
        store.perform { data in
            try data.setLoggedWeight(previous.weight, exerciseID: exerciseID, setID: setID)
            guard let e = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }), let s = data.activeSession?.exercises[e].sets.firstIndex(where: { $0.id == setID }) else { return }
            data.activeSession!.exercises[e].sets[s].reps = previous.reps
            data.activeSession!.exercises[e].sets[s].seconds = previous.seconds
            data.activeSession!.exercises[e].sets[s].meters = previous.meters
            data.activeSession!.exercises[e].sets[s].rpe = previous.rpe
        }
    }
    func removeSet() { store.editExercise(exerciseID) { $0.sets.removeAll { $0.id == setID } } }
    func open(_ field: SetField) {
        if let edit = store.liveEdit(exerciseID: exerciseID, setID: setID, field: field) { present(.keypad(edit)) }
    }
    func setLabel(_ item: SessionExercise) -> String { setBadge(item.sets.map(\.plan), index: index, types: store.data.customSetTypes) }
}

extension AppStore {
    /// The keypad for one value of a set in the workout. It belongs to the store rather than the row, so Next Set
    /// can move to another exercise's set: in a superset or circuit, Next Set on reps logs this set and opens the
    /// reps of the set the workout moved on to.
    func liveEdit(exerciseID: UUID, setID id: UUID, field: SetField) -> NumericEdit? {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let index = item.sets.firstIndex(where: { $0.id == id }) else { return nil }
        let set = item.sets[index]
        let unit = data.settings.unit
        let value: Double?
        switch field {
        case .percent: value = set.plan.percent
        case .weight: value = set.weight.map(unit.display)
        case .reps: value = set.reps.map(Double.init)
        case .time: value = set.seconds
        case .distance: value = set.meters.map(DistanceDisplay.value)
        case .rpe: value = set.rpe
        case .rest: value = set.plan.restSeconds.map(Double.init)
        }
        let confirms = field == .reps && data.settings.completesSetOnReps
        let linked = confirms && data.activeSession?.linkTitle(for: exerciseID) != nil
        let previous = previousSet(set, in: item)
        // What the lifter needs while entering reps or weight: the target and last time's set.
        let note = field == .reps || field == .weight
            ? [set.plan.repTarget.map { "Target \(displayTarget($0))" }, previous.map { "Last \(lastTimeText($0, mode: item.mode, unit: unit))" }].compactMap { $0 }.joined(separator: " · ")
            : ""
        return field.edit(value: value, context: "\(item.name), set \(setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes))", unit: unit, mode: item.mode,
            previous: adjacentSetID(id, in: item, offset: -1, field: field).map { other in { self.liveEdit(exerciseID: exerciseID, setID: other, field: field) } },
            next: linked || adjacentSetID(id, in: item, offset: 1, field: field) != nil ? { self.nextLiveEdit(after: id, in: exerciseID, field: field, linked: linked) } : nil,
            // Confirming a rep count logs the set.
            confirm: confirms ? { self.completeIfLogged(exerciseID, id) } : nil,
            note: note.isEmpty ? nil : note,
            plates: field == .weight ? data.plateSet(for: item.exerciseID).map { plates in { plateLine($0, plates: plates) } } : nil,
            counts: field == .reps ? repChoices(set.plan, last: previous?.reps) : [],
            // Grey on the keypad: the target RPE, or the count a range or AMRAP set will be logged with.
            placeholder: field == .rpe ? set.plan.rpe.map { number($0) } : field == .reps ? fillCount(set, in: item).map(String.init) : nil
        ) { newValue in
            self.perform { data in
                switch field {
                case .weight: try data.setLoggedWeight(newValue.map(unit.kilograms), exerciseID: exerciseID, setID: id)
                case .percent:
                    guard var plan = data.activeSession?.exercises.first(where: { $0.id == exerciseID })?.sets.first(where: { $0.id == id })?.plan else { throw TrainingError.invalid("Set unavailable.") }
                    plan.percent = newValue ?? 0
                    try data.replaceSetPlan(exerciseID: exerciseID, setID: id, plan: plan)
                default:
                    guard let e = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
                          let s = data.activeSession?.exercises[e].sets.firstIndex(where: { $0.id == id }) else { throw TrainingError.invalid("Set unavailable.") }
                    switch field {
                    case .reps: data.activeSession!.exercises[e].sets[s].reps = newValue.map(Int.init)
                    case .time: data.activeSession!.exercises[e].sets[s].seconds = newValue
                    case .distance: data.activeSession!.exercises[e].sets[s].meters = newValue.map(DistanceDisplay.meters)
                    case .rpe: data.activeSession!.exercises[e].sets[s].rpe = newValue
                    case .rest: data.activeSession!.exercises[e].sets[s].plan.restSeconds = newValue.map(Int.init)
                    case .weight, .percent: break
                    }
                }
            }
        }
    }
    /// The weight keypad for a pending set of a weighted lift that has no weight, which its check would otherwise log
    /// without one. Confirming a weight logs the set as the check would have. Nil when the set can be logged as it is.
    func weightBeforeLogging(exerciseID: UUID, setID: UUID) -> NumericEdit? {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let set = item.sets.first(where: { $0.id == setID }),
              item.needsWeight(set), var edit = liveEdit(exerciseID: exerciseID, setID: setID, field: .weight) else { return nil }
        edit.confirm = { [weak self] in
            guard let self, let item = self.data.activeSession?.exercises.first(where: { $0.id == exerciseID }),
                  let set = item.sets.first(where: { $0.id == setID }), set.completedAt == nil, !item.needsWeight(set) else { return nil }
            self.toggle(exerciseID, setID)
            return nil
        }
        return edit
    }
    /// After a set in a superset or circuit is logged, the set the workout does next; otherwise this exercise's next set.
    private func nextLiveEdit(after id: UUID, in exerciseID: UUID, field: SetField, linked: Bool) -> NumericEdit? {
        if linked, let session = data.activeSession,
           session.exercises.first(where: { $0.id == exerciseID })?.sets.first(where: { $0.id == id })?.completedAt != nil,
           let next = session.nextSet, next.set.id != id {
            return liveEdit(exerciseID: next.exercise.id, setID: next.set.id, field: field)
        }
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }) else { return nil }
        return adjacentSetID(id, in: item, offset: 1, field: field).flatMap { liveEdit(exerciseID: exerciseID, setID: $0, field: field) }
    }
    private func adjacentSetID(_ id: UUID, in item: SessionExercise, offset: Int, field: SetField) -> UUID? {
        let ids = item.sets.filter { field != .percent || $0.plan.load == .percent }.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }
}

/// One-tap counts on the reps keypad: each count in a range (six at most, around last time's count), or for
/// AMRAP the goal, or last time's count without one, and the three above it. None for an exact target.
/// The plates on each side for a weight on the keypad, in the display unit: "45 + 10 + 5 per side", "Bar only", or
/// what the plates make when they cannot make it, "25 per side makes 95 lb, not 97.5". Nothing under the bar.
func plateLine(_ value: Double, plates: PlateSet) -> String? {
    guard let loading = plates.loading(plates.unit.kilograms(value)) else { return nil }
    let side = loading.plates.isEmpty ? "Bar only" : loading.plates.map { number($0, decimals: 2) }.joined(separator: " + ") + " per side"
    if loading.exact { return side }
    return "\(side) makes \(number(value - loading.short, decimals: 2)) \(plates.unit.rawValue), not \(number(value, decimals: 2))"
}

func repChoices(_ plan: SetPlan, last: Int?) -> [Int] {
    if let range = plan.repRange {
        guard range.count > 6 else { return Array(range) }
        let start = min(max(range.lowerBound, (last ?? range.lowerBound) - 2), range.upperBound - 5)
        return Array(start...(start + 5))
    }
    guard plan.amrap, let base = plan.reps ?? last else { return [] }
    return Array(base...(base + 3))
}

/// Last time's set as the Previous column shows it: "190 × 7", "BW × 12", "8 reps", "20:00".
func lastTimeText(_ set: LoggedSet, mode: ExerciseMode, unit: WeightUnit) -> String {
    let load = loadText(set.weight, mode: mode, unit: unit)
    if let reps = set.reps { return load.map { "\($0) × \(reps)" } ?? "\(reps) reps" }
    if let target = untypedTarget(set.plan) { return load.map { "\($0) × \(target)" } ?? target }
    if let seconds = set.seconds { return clockText(seconds) }
    if let rpe = set.rpe { return "RPE \(number(rpe))" }
    return load ?? "·"
}

/// A value in a set row. Workouts and saved days share each field's keypad.
enum SetField: String {
    case weight, reps, time, distance, rpe, rest, percent

    /// Read aloud in place of the column title, which can be a unit such as "LB".
    func spokenTitle(mode: ExerciseMode?) -> String {
        switch self {
        case .weight: return mode == .bodyweight ? "Added weight" : "Weight"
        case .reps: return "Reps"
        case .time: return "Time"
        case .distance: return "Distance"
        case .rpe: return "RPE"
        case .rest: return "Rest"
        case .percent: return "Percent"
        }
    }

    func edit(value: Double?, context: String, unit: WeightUnit, mode: ExerciseMode, previous: (() -> NumericEdit?)?, next: (() -> NumericEdit?)?,
              confirm: (() -> NumericEdit?)? = nil, note: String? = nil, plates: ((Double) -> String?)? = nil, counts: [Int] = [], placeholder: String? = nil,
              save: @escaping (Double?) -> Bool) -> NumericEdit {
        let title: String, step: Double, maximum: Double
        var format = NumericEdit.Format.number
        switch self {
        case .weight:
            // Pound plates jump by 5 and 10; kilogram plates by 2.5 and 5.
            title = mode == .bodyweight ? "Added Weight (\(unit.rawValue))" : "Weight (\(unit.rawValue))"; step = unit == .lb ? 5 : 2.5; maximum = 100000
            if mode == .bodyweight { format = .signed }
        case .reps: title = "Reps"; step = 1; maximum = 10000
        case .time: title = "Time"; step = 60; maximum = 359999; format = .duration
        case .distance: title = "Distance (\(DistanceDisplay.unit.rawValue))"; step = 0.1; maximum = 10000
        case .rpe: title = "RPE"; step = 0.5; maximum = 10
        case .rest: title = "Rest After Set"; step = 15; maximum = 86400; format = .duration
        case .percent: title = "Percent of Working Set"; step = 5; maximum = 1000
        }
        return NumericEdit(title: title, context: context, note: note, plates: plates, value: value, placeholder: placeholder, step: step, maximum: maximum, integer: self == .reps, format: format,
                           presets: self == .rest ? restPresets : counts.map(Double.init), previous: previous, next: next, confirm: confirm, onSave: save)
    }
}

/// Short set label used in workout and prescription tables: W1, 1, D1, A, M1, F.
func setBadge(_ plans: [SetPlan], index: Int, types: [CustomSetType]) -> String {
    guard plans.indices.contains(index) else { return "" }
    if let id = plans[index].customTypeID, let type = types.first(where: { $0.id == id }) {
        let count = plans.prefix(index + 1).filter { $0.customTypeID == id }.count
        return type.badge.count >= 3 || plans.filter({ $0.customTypeID == id }).count == 1 ? type.badge : "\(type.badge)\(count)"
    }
    let kinds = plans.map(\.kind)
    let prefix = kinds.prefix(index + 1)
    switch kinds[index] {
    case .warmup: return "W\(prefix.filter { $0 == .warmup }.count)"
    case .drop: return "D\(prefix.filter { $0 == .drop }.count)"
    case .myoActivation: return "A"
    case .failure: return "F"
    case .myoMini: return "M\(prefix.reversed().prefix { $0 == .myoMini }.count)"
    case .working: return "\(prefix.filter { $0 == .working }.count)"
    }
}

/// What a set logged without a count was aiming for, "8–12", "8+" or "AMRAP", in the set's own terms.
func untypedTarget(_ plan: SetPlan) -> String? { plan.repRange != nil || plan.amrap ? plan.repTarget.map(displayTarget) : nil }

func loggedSetSummary(_ set: LoggedSet, mode: ExerciseMode = .strength, unit: WeightUnit) -> String {
    var parts: [String] = []
    if let load = loadText(set.weight, mode: mode, unit: unit) { parts.append(mode == .bodyweight && load == "BW" ? load : "\(load) \(unit.rawValue)") }
    if let reps = set.reps { parts.append("\(reps) reps") }
    else if let target = untypedTarget(set.plan) { parts.append(set.plan.amrap && set.plan.reps == nil ? target : "\(target) reps") }
    if let seconds = set.seconds { parts.append(clockText(seconds)) }
    if let meters = set.meters { parts.append(distanceText(meters)) }
    if let rpe = set.rpe { parts.append("RPE \(number(rpe))") }
    return parts.joined(separator: " · ")
}

struct SetTableColumns {
    let weight: Bool
    let reps: Bool
    let time: Bool
    let distance: Bool
    var hasMeasurements: Bool { weight || reps || time || distance }
    init(item: SessionExercise) {
        let sets = item.sets
        weight = item.mode == .bodyweight || sets.contains { $0.weight != nil || $0.plan.load != .none }
        reps = sets.contains { $0.reps != nil || $0.plan.reps != nil || $0.plan.amrap }
        time = item.mode == .cardio || sets.contains { $0.seconds != nil }
        distance = item.mode == .cardio || sets.contains { $0.meters != nil }
    }
}
