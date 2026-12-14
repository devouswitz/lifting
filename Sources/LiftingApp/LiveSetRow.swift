import SwiftUI
import LiftingCore

struct LiveSetRow: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let exerciseID: UUID
    let setID: UUID
    let index: Int
    let columns: SetTableColumns
    /// Holding the set's number and dragging moves the set among its group, warm-ups or work.
    var reorder: (reordering: Reordering, canMoveUp: Bool, canMoveDown: Bool)? = nil
    let present: (ExerciseSheet) -> Void
    var item: SessionExercise? { store.workoutSession?.exercises.first { $0.id == exerciseID } }
    var set: LoggedSet? { item?.sets.first { $0.id == setID } }
    var previous: LoggedSet? {
        guard let item, let set else { return nil }
        return store.previousSet(set, in: item)
    }
    var body: some View {
        if let set, let item {
            let unit = store.data.unit(for: item.exerciseID)
            let previous = self.previous
            // Right: Skip at the outer edge and Duplicate inside, each named on the strip; a long swipe skips outright.
            // A skipped set offers Restore in Skip's place, and a logged set Duplicate alone. Left: Delete. A logged
            // set is never deleted by a long swipe alone: the swipe stops at Delete and waits for a tap.
            // An exercise's first set hints its swipes once, after the exercise's name has.
            let teaches = index == 0 && !reduceMotion && !voiceOver && store.teachesSwipe(.sets)
            let copying = SwipeAction(title: "Duplicate set", symbol: "plus.square.on.square", label: "Duplicate", run: duplicate)
            let skipping = set.isSkipped ? SwipeAction(title: "Restore set", symbol: "arrow.uturn.backward", label: "Restore", neutral: true, run: restore)
                : set.isPending ? SwipeAction(title: "Skip set", symbol: "forward.fill", label: "Skip", neutral: true, run: skip) : nil
            SwipeToDelete(used: { store.learn(.sets) }, leading: [skipping, copying].compactMap { $0 }, leadingCommits: true,
                          fullSwipe: set.completedAt == nil, lesson: teaches ? { store.learn(.sets) } : nil, action: removeSet) {
            VStack(alignment: .leading, spacing: 3) {
                if columns.wraps(at: typeSize) {
                    // Extra measurements and large text get their own labeled targets. A mixed
                    // time/weight row must not squeeze five values beside the previous set and check.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 10) {
                            badge(set, item: item)
                            if !typeSize.isAccessibilitySize, let previous { copyPrevious(previous, item: item, unit: unit, inline: false) }
                            Spacer(minLength: 0)
                            check(set, item: item, large: typeSize.isAccessibilitySize)
                        }
                        if typeSize.isAccessibilitySize, let previous {
                            copyPrevious(previous, item: item, unit: unit, inline: false)
                        }
                        let count = columns.gridWidth(at: typeSize)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: count), spacing: 6) {
                            values(set, item: item, columns: columns, unit: unit, labeled: true)
                        }
                    }
                } else {
                    HStack(spacing: 6) {
                        badge(set, item: item).frame(width: columns.badgeWidth)
                        if let previous { copyPrevious(previous, item: item, unit: unit, inline: true) }
                        else { Text("–").foregroundStyle(.tertiary).frame(minWidth: 44, maxWidth: 64, minHeight: 44) }
                        values(set, item: item, columns: columns, unit: unit, labeled: false)
                        check(set, item: item, large: false)
                    }
                }
                if let rest = store.workoutSession?.shownRest(after: set, in: item, settings: store.data.settings) {
                    // The hit area runs to the row's edge and 6 points above and below the label, behind the values so they keep their taps.
                    Button { open(.rest) } label: {
                        Label(rest == 0 ? "No rest" : "\(clockText(Double(rest))) rest", systemImage: "timer")
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6).contentShape(Rectangle()).padding(.vertical, -6)
                    }
                    .buttonStyle(.plain).font(.caption2).foregroundStyle(palette.rest).padding(.leading, 40).padding(.bottom, 2).zIndex(-1)
                }
            }.padding(.horizontal, 2)
            .background(set.completedAt != nil ? palette.wash(.completed) : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityElement(children: .contain)
            }
            .accessibilityAction(named: "Set Details") { store.learn(.badge); present(.details(setID)) }
            .accessibilityAction(named: "Fill All Sets from Previous") { store.fillFromPrevious(exerciseID) }
            .accessibilityAction(named: "Log Time") { open(.time) }
            .accessibilityAction(named: "Log Distance") { open(.distance) }
            .accessibilityAction(named: "Rest After Set") { open(.rest) }
        }
    }
    /// A set's type and, for a percentage load, its percentage.
    private func badge(_ set: LoggedSet, item: SessionExercise) -> some View {
        SetBadgeControls(plan: set.plan, editPercent: { open(.percent) }, loadSettings: { present(.load(setID)) }) {
            SetTypeButton(plan: set.plan, preceding: item.sets.prefix(index).last?.plan, change: { plan in
                store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: setID, plan: plan) }
            }, convert: { technique in
                withAnimation(.snappy) { _ = store.perform { try $0.convertSessionSet(exerciseID: exerciseID, setID: setID, to: technique) } }
            }, details: { present(.details(setID)) }, duplicate: duplicate, delete: removeSet, spokenName: "\(palette.title(set.plan)), set \(setLabel(item))",
                group: groupChoice(set),
                reorder: reorder.map { (setID, $0.reordering, $0.canMoveUp || $0.canMoveDown) }) {
                SetBadge(text: setLabel(item), plan: set.plan, out: set.plan.isOutOfGroup && isOut(item))
            }
            .modifier(ReorderActions(canMoveUp: reorder?.canMoveUp ?? false, canMoveDown: reorder?.canMoveDown ?? false) { offset in
                store.perform { $0.moveSessionSet(exerciseID: exerciseID, setID: setID, offset: offset) }
            })
        }
    }
    /// Last time's set: in its column, or written out where there is room. Tapping it fills a set still to do;
    /// on a logged set it only reads, so a tap never overwrites what was logged.
    @ViewBuilder private func copyPrevious(_ previous: LoggedSet, item: SessionExercise, unit: WeightUnit, inline: Bool) -> some View {
        let summary = setText(previous, mode: item.mode, unit: unit, rpe: false)
        // Only a set still to do is filled; a logged or skipped one reads last time's set and takes no tap.
        let logged = set?.isPending != true
        if inline {
            // The column header names the unit, so the column leaves it out. A time and a distance stack so both fit.
            let lines = setText(previous, mode: item.mode, unit: unit, rpe: false, unitLabel: false).components(separatedBy: " · ")
            let text = Text(lines.joined(separator: "\n")).font(.footnote).monospacedDigit().foregroundStyle(.secondary).multilineTextAlignment(.center)
                .lineLimit(lines.count).minimumScaleFactor(0.7).frame(minWidth: 44, maxWidth: 64, minHeight: 44)
            if logged { text.contentShape(Rectangle()).accessibilityLabel("Previous: \(summary)") }
            else { Button { copy() } label: { text.contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Copy previous: \(summary)") }
        } else if logged {
            Text("Previous: \(summary)").font(.footnote).foregroundStyle(.secondary)
        } else {
            Button { copy() } label: {
                Text("Copy previous: \(summary)").frame(minHeight: 44).contentShape(Rectangle())
            }.font(.footnote).buttonStyle(.plain)
        }
    }
    /// The set's value cells: weight, reps, time, distance, and RPE, as the exercise uses them.
    @ViewBuilder private func values(_ set: LoggedSet, item: SessionExercise, columns: SetTableColumns, unit: WeightUnit, labeled: Bool) -> some View {
        if columns.weight {
            cell(title: item.mode == .bodyweight ? "+\(unit.rawValue.uppercased())" : unit.rawValue.uppercased(), value: loadText(set.weight, mode: item.mode, unit: unit),
                 spokenValue: spokenLoadText(set.weight, mode: item.mode, unit: unit), field: .weight, labeled: labeled)
                .frame(minWidth: labeled ? nil : SetTableColumns.minimumWeightWidth)
                .longPress("Weight settings", teaches: .weight) { present(.load(setID)) }
        }
        if columns.reps {
            // A range or AMRAP set shows the count checking it will log, with its target under it.
            // Logged without a count, it shows a dash over its target.
            let target = untypedTarget(set.plan)
            let fill = store.fillCount(set, in: item)
            let caption = fill != nil || (set.completedAt != nil && set.reps == nil) ? target : nil
            cell(title: set.plan.amrap ? "AMRAP" : "REPS", value: set.repCount.map(repsText), field: .reps, labeled: labeled,
                 placeholder: fill.map(repsText) ?? (set.completedAt == nil ? target : nil), caption: caption,
                 spokenPlaceholder: fill.map { "\(repsText($0)) when checked" + (target.map { ", target \($0)" } ?? "") } ?? target.map { "target \($0)" })
                .longPress("Edit rep target", teaches: .reps) { present(.reps(setID)) }
        }
        if columns.time { cell(title: "TIME", value: set.seconds.map(clockText), field: .time, labeled: labeled) }
        if columns.distance {
            let distance = set.meters.map { number(DistanceDisplay.value($0), decimals: 2) }
            cell(title: DistanceDisplay.unit.rawValue.uppercased(), value: distance, spokenValue: distance.map { "\($0) \(DistanceDisplay.unit.rawValue)" }, field: .distance, labeled: labeled)
        }
        // The target RPE shows in grey; only an entered RPE is logged.
        if columns.rpe {
            cell(title: "RPE", value: set.rpe.map { number($0) }, field: .rpe, labeled: labeled, placeholder: set.plan.rpe.map { number($0) })
                .frame(maxWidth: labeled || !columns.hasMeasurements ? .infinity : 44)
        }
    }
    /// The check that logs the set, starred when the set holds a record. Larger at accessibility text sizes.
    private func check(_ set: LoggedSet, item: SessionExercise, large: Bool) -> some View {
        let record = store.recordKind(set)
        let done = set.completedAt != nil
        // A skipped set shows the forward glyph skipped days use where the check was; tapping it restores the set.
        let skipped = set.isSkipped
        return Button {
            if skipped { restore() }
            // A weighted lift is never logged without a weight: the check asks for it first.
            else if let weight = store.weightBeforeLogging(exerciseID: exerciseID, setID: setID) { present(.keypad(weight)) }
            else { withAnimation(.snappy(duration: 0.25)) { store.toggle(exerciseID, setID) } }
        } label: {
            Image(systemName: skipped ? "forward.fill" : "checkmark").font(.system(size: large ? 24 : 14, weight: .bold)).symbolEffect(.bounce, value: done)
                .foregroundStyle(done ? palette.on(.completed) : skipped ? Color.secondary : Color.secondary.opacity(0.5))
                .frame(width: large ? 56 : 32, height: large ? 56 : 32)
                .background(done ? palette.completed : palette.field, in: RoundedRectangle(cornerRadius: large ? 12 : 8, style: .continuous))
                // A record so far, starred as History will star it: filled for weight or estimated 1RM, outlined for reps.
                .overlay(alignment: .topTrailing) {
                    if let record {
                        Image(systemName: record == .reps ? "star" : "star.fill").font(.system(size: large ? 14 : 10, weight: .bold)).foregroundStyle(palette.best)
                            .padding(3).background(palette.card, in: Circle()).offset(x: 6, y: -6)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .frame(width: large ? 60 : 44, height: large ? 60 : 44).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(skipped ? "Restore" : done ? "Undo" : "Complete") \(spokenType(set.plan).lowercased()) \(setLabel(item))")
            .accessibilityValue(skipped ? "Skipped" : record == nil ? "" : record == .reps ? "Reps record" : "Record")
            .accessibilityIdentifier("workout.\(exerciseID).\(setID).\(skipped ? "restore" : "complete")")
    }
    private func spokenType(_ plan: SetPlan) -> String {
        let title = palette.title(plan)
        let last = title.lowercased().split(whereSeparator: { $0 == " " || $0 == "-" }).last
        return last == "set" ? title : "\(title) set"
    }
    /// `spokenValue` is read in place of `value` where the column title, not the cell, shows the value's unit.
    func cell(title: String, value: String?, spokenValue: String? = nil, field: SetField, labeled: Bool = false, placeholder: String? = nil, caption: String? = nil,
              spokenPlaceholder: String? = nil) -> some View {
        let set = self.set
        // Named as the badge and the checkmark name it: "Working set 1", not its place among the warm-ups.
        let name = set.flatMap { set in item.map { "\(spokenType(set.plan)) \(setLabel($0))" } } ?? "Set \(index + 1)"
        let spoken = spokenPlaceholder ?? placeholder.map { "target \($0)" }
        let skipped = set?.isSkipped == true
        return SetValueCell(title: title, value: value ?? placeholder ?? "–", labeled: labeled, filled: set?.isPending == true,
                            dimmed: value == nil || (field == .weight && set?.weightIsEdited != true && set?.completedAt == nil), struck: skipped, caption: caption) { open(field) }
            .accessibilityLabel("\(name), \(field.spokenTitle(mode: item?.mode)), \(spokenValue ?? value ?? "not set")\(spoken.map { ", \($0)" } ?? "")").accessibilityValue(skipped ? "Skipped" : "")
            .accessibilityIdentifier("workout.\(exerciseID).\(setID).\(field.rawValue)")
    }
    /// The superset or circuit the exercise is in, when the set can leave it.
    private func groupChoice(_ set: LoggedSet) -> (title: String, out: Bool, toggle: () -> Void)? {
        guard set.plan.canLeaveGroup, let title = store.workoutSession?.linkTitle(for: exerciseID) else { return nil }
        let out = set.plan.isOutOfGroup
        return (title, out, { store.setOutOfGroup(!out, exerciseID, setID) })
    }
    /// In a superset or circuit, a set done on its own: one out of the rounds, or a drop or MYO mini-set after one.
    /// Only the set taken out is marked.
    private func isOut(_ item: SessionExercise) -> Bool { store.workoutSession?.linkTitle(for: exerciseID) != nil && item.isOutOfGroup(at: index) }
    func copy() { store.fillFromPrevious(exerciseID, setID: setID) }
    func removeSet() { store.removeSet(exerciseID, setID) }
    func duplicate() { store.duplicateSet(exerciseID, setID) }
    func skip() { store.skipSet(exerciseID, setID) }
    func restore() { store.restoreSet(exerciseID, setID) }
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
        let unit = data.unit(for: item.exerciseID)
        let value: Double?
        switch field {
        case .percent: value = set.plan.percent
        case .weight: value = set.weight.map(unit.display)
        case .reps: value = set.repCount
        case .time: value = set.seconds
        case .distance: value = set.meters.map(DistanceDisplay.value)
        case .rpe: value = set.rpe
        case .rest: value = set.plan.restSeconds.map(Double.init)
        }
        let liftID = item.exerciseID, barLift = field == .weight && data.plateSet(for: liftID) != nil
        let confirms = field == .reps && data.settings.completesSetOnReps
        let linked = confirms && data.activeSession?.linkTitle(for: exerciseID) != nil
        let hasNext = linked || adjacentSetID(id, in: item, offset: 1, field: field) != nil
        let next: (() -> NumericEdit?)? = hasNext ? {
            self.nextLiveEdit(after: id, in: exerciseID, field: field, linked: linked)
        } : nil
        var edit = field.edit(value: value, context: "\(item.name), set \(setBadge(item.sets.map(\.plan), index: index, types: data.customSetTypes))", unit: unit, mode: item.mode,
            previous: adjacentSetID(id, in: item, offset: -1, field: field).map { other in { self.liveEdit(exerciseID: exerciseID, setID: other, field: field) } },
            next: next,
            confirm: confirms ? {
                guard var prompt = self.completeIfLogged(exerciseID, id) else { return nil }
                // Filling a missing weight is part of confirming these reps. In a
                // circuit, Next still follows the workout to the partner's field.
                if linked { prompt.next = next }
                return prompt
            } : nil,
            bar: barLift ? BarChoice(unit: unit, own: { [weak self] in self?.data.exercise(liftID)?.bar },
                                     settingsBar: data.settings.bar(in: unit),
                                     plates: { [weak self] in self?.liftPlateLine($0, liftID: liftID) }) { [weak self] kilograms in
                self?.perform { $0.setExerciseBar(kilograms, exerciseID: liftID) }
                return self?.data.activeSession?.exercises.first { $0.id == exerciseID }?.sets.first { $0.id == id }?.weight.map(unit.display)
            } : nil,
            // Grey on the keypad: the target RPE, the count a range or AMRAP set will be logged with, or the rest the
            // row shows while the set has none of its own.
            base: field == .rpe ? set.plan.rpe : field == .reps ? fillCount(set, in: item)
                : field == .rest ? data.activeSession?.shownRest(after: set, in: item, settings: data.settings).map(Double.init) : nil
        ) { newValue in
            self.perform { data in
                switch field {
                case .weight: try data.setLoggedWeight(newValue.map(unit.kilograms), exerciseID: exerciseID, setID: id)
                case .reps: try data.setLoggedReps(newValue, exerciseID: exerciseID, setID: id)
                case .percent:
                    guard var plan = data.activeSession?.exercises.first(where: { $0.id == exerciseID })?.sets.first(where: { $0.id == id })?.plan else { throw TrainingError.invalid("Set unavailable.") }
                    plan.percent = newValue ?? 0
                    try data.replaceSetPlan(exerciseID: exerciseID, setID: id, plan: plan)
                default:
                    guard let e = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }),
                          let s = data.activeSession?.exercises[e].sets.firstIndex(where: { $0.id == id }) else { throw TrainingError.invalid("Set unavailable.") }
                    switch field {
                    case .time: data.activeSession!.exercises[e].sets[s].seconds = newValue
                    case .distance: data.activeSession!.exercises[e].sets[s].meters = newValue.map(DistanceDisplay.meters)
                    case .rpe: data.activeSession!.exercises[e].sets[s].rpe = newValue
                    case .rest: data.activeSession!.exercises[e].sets[s].plan.restSeconds = newValue.map(Int.init)
                    case .weight, .percent, .reps: break
                    }
                }
            }
        }
        if field == .weight, set.completedAt != nil, item.requiresWeight(set) { edit.requiresValue = true }
        return edit
    }
    /// The weight keypad for a pending set of a weighted lift that has no weight, which its check would otherwise log
    /// without one. Confirming a weight logs the set as the check would have. Nil when the set can be logged as it is.
    func weightBeforeLogging(exerciseID: UUID, setID: UUID) -> NumericEdit? {
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }), let set = item.sets.first(where: { $0.id == setID }),
              item.needsWeight(set), var edit = liveEdit(exerciseID: exerciseID, setID: setID, field: .weight) else { return nil }
        // A second tap on Done can arrive just after Reps switched to Weight.
        // Keep the prompt open until a load is present or the lifter cancels.
        edit.requiresValue = true
        edit.confirm = { [weak self] in
            guard let self, let item = self.data.activeSession?.exercises.first(where: { $0.id == exerciseID }),
                  let set = item.sets.first(where: { $0.id == setID }), set.isPending, !item.needsWeight(set) else { return nil }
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
            // A circuit can move from a lift to a timed or distance-only exercise.
            // Offer a field the partner actually shows, so a run never acquires invented reps.
            let columns = SetTableColumns(item: next.exercise)
            return liveEdit(exerciseID: next.exercise.id, setID: next.set.id, field: columns.fieldAfterReps)
        }
        guard let item = data.activeSession?.exercises.first(where: { $0.id == exerciseID }) else { return nil }
        return adjacentSetID(id, in: item, offset: 1, field: field).flatMap { liveEdit(exerciseID: exerciseID, setID: $0, field: field) }
    }
    /// The set Previous Set or Next Set on a keypad moves to. Skipped sets are passed over.
    private func adjacentSetID(_ id: UUID, in item: SessionExercise, offset: Int, field: SetField) -> UUID? {
        let ids = item.sets.filter { $0.id == id || (!$0.isSkipped && (field != .percent || $0.plan.load == .percent)) }.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }
}

/// The plates on each side for a weight on the keypad, in the display unit: "45 + 10 + 5 per side", "Bar only", or
/// what the plates make when they cannot make it, "25 per side makes 95 lb, not 97.5". Nothing under the bar.
extension AppStore {
    /// The plates line for a lift's weight on its bar, naming the bar when it is the lift's own.
    func liftPlateLine(_ value: Double, liftID: UUID) -> String? {
        guard let plates = data.plateSet(for: liftID), let line = plateLine(value, plates: plates) else { return nil }
        guard let own = data.exercise(liftID)?.bar else { return line }
        return "\(line), \(weightNumber(plates.unit.display(own))) \(plates.unit.rawValue) bar"
    }
}

func plateLine(_ value: Double, plates: PlateSet) -> String? {
    guard let loading = plates.loading(plates.unit.kilograms(value)) else { return nil }
    // Keep heavy loads and their rounding visible in the same two lines as a single plate.
    let groups = Dictionary(grouping: loading.plates, by: { $0 }).sorted { $0.key > $1.key }
    let sizes = groups.map { size, copies in
        let label = number(size, decimals: 3)
        return copies.count == 1 ? label : "\(copies.count) × \(label)"
    }
    let side = sizes.isEmpty ? "Bar only" : sizes.joined(separator: " + ") + " per side"
    if loading.exact { return side }
    let made = weightNumber(value - loading.short), target = weightNumber(value)
    return made == target ? side : "\(side) makes \(made) \(plates.unit.rawValue), not \(target)"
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

    /// `unit` is the app's (Settings), read through `TrainingData.unit(for:)`.
    func edit(value: Double?, context: String, unit: WeightUnit, mode: ExerciseMode, previous: (() -> NumericEdit?)?, next: (() -> NumericEdit?)?,
              confirm: (() -> NumericEdit?)? = nil, bar: BarChoice? = nil, base: Double? = nil,
              save: @escaping (Double?) -> Bool) -> NumericEdit {
        let title: String, step: Double, maximum: Double
        var format = NumericEdit.Format.number
        switch self {
        case .weight:
            // Pound plates jump by 5 and 10; kilogram plates by 2.5 and 5.
            title = "\(mode == .bodyweight ? "Added Weight" : "Weight") (\(unit.rawValue))"; step = unit == .lb ? 5 : 2.5; maximum = 100000
            if mode == .bodyweight { format = .signed }
        case .reps: title = "Reps"; step = 1; maximum = 10000
        case .time: title = "Time"; step = 60; maximum = 359999; format = .duration
        case .distance: title = "Distance (\(DistanceDisplay.unit.rawValue))"; step = 0.1; maximum = 10000
        case .rpe: title = "RPE"; step = 0.5; maximum = 10
        case .rest: title = "Rest After Set"; step = 15; maximum = 86400; format = .duration
        case .percent: title = "Percent of Working Set"; step = 5; maximum = 1000
        }
        // A percentage set always has a percentage, so its keypad cannot be confirmed empty.
        return NumericEdit(title: title, context: context, bar: bar, value: value, base: base, canClearSuggestion: self == .reps,
                           requiresValue: self == .percent, step: step, maximum: maximum, decimals: self == .reps ? 2 : nil, format: format,
                           presets: self == .rest ? restPresets : [], previous: previous, next: next, confirm: confirm, onSave: save)
    }
}

/// Include an unsaved type change when numbering the set in its editor.
func draftSetBadge(_ draft: SetPlan, in plans: [SetPlan], types: [CustomSetType]) -> String? {
    guard let index = plans.firstIndex(where: { $0.id == draft.id }) else { return nil }
    var preview = plans
    preview[index] = draft
    return setBadge(preview, index: index, types: types)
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
    if let reps = set.repCount { parts.append("\(repsText(reps)) reps") }
    else if let target = untypedTarget(set.plan) { parts.append(set.plan.amrap && set.plan.reps == nil ? target : "\(target) reps") }
    if let seconds = set.seconds { parts.append(clockText(seconds)) }
    if let meters = set.meters { parts.append(distanceText(meters)) }
    if let rpe = set.rpe { parts.append("RPE \(number(rpe))") }
    return parts.joined(separator: " · ")
}

struct SetTableColumns {
    /// Keep fractional weights such as 155.625 readable without shifting
    /// the other targets when the lifter types or checks a set.
    static let minimumWeightWidth: CGFloat = 60
    /// How far a row's cells may run past the set table, into the card's padding, and stay side by side, so weight
    /// and reps keep to one line at 320 points wide.
    static let overhang: CGFloat = 4
    let badgeWidth: CGFloat
    let weight: Bool
    let reps: Bool
    let time: Bool
    let distance: Bool
    /// With `rpeWhenUsed`, RPE shows only on an exercise with a planned or logged RPE, or with no other column.
    let rpe: Bool
    /// The set table's width, once measured.
    var width: CGFloat?
    var hasMeasurements: Bool { weight || reps || time || distance }
    var fieldAfterReps: SetField {
        if reps { return .reps }
        if time { return .time }
        if distance { return .distance }
        if weight { return .weight }
        return .rpe
    }
    private var measurementCount: Int { [weight, reps, time, distance].filter { $0 }.count }
    /// The narrowest a row's cells fit side by side: the badge, Previous, each value and the check, 6 points apart.
    /// A row's 2-point insets are left out: at 375 points they give way, and the cells still sit inside the card.
    private var sideBySideWidth: CGFloat {
        let values: [CGFloat?] = [weight ? Self.minimumWeightWidth : nil, reps ? 44 : nil, time ? 44 : nil, distance ? 44 : nil, rpe ? 44 : nil]
        let cells = [badgeWidth, 44] + values.compactMap { $0 } + [44]
        return cells.reduce(0, +) + 6 * CGFloat(cells.count - 1)
    }
    /// Each set's values go under its badge at large text sizes, with more than two measurements, or in a table too
    /// narrow for them side by side, such as a narrow iPad window.
    func wraps(at size: DynamicTypeSize) -> Bool { size >= .xxLarge || measurementCount > 2 || (width ?? .infinity) + Self.overhang < sideBySideWidth }
    func gridWidth(at size: DynamicTypeSize) -> Int {
        let fields = measurementCount + (rpe ? 1 : 0)
        if size >= .accessibility3 || fields == 1 { return 1 }
        return size.isAccessibilitySize || fields == 2 || fields == 4 ? 2 : 3
    }
    init(item: SessionExercise, rpeWhenUsed: Bool = false, roomy: Bool = false) {
        let sets = item.sets
        badgeWidth = setBadgeWidth(hasPercentage: sets.contains { $0.plan.load == .percent }, roomy: roomy)
        weight = item.mode == .bodyweight || sets.contains { $0.weight != nil || $0.plan.load != .none }
        reps = sets.contains { $0.reps != nil || $0.plan.reps != nil || $0.plan.amrap }
        time = item.mode == .cardio || sets.contains { $0.seconds != nil }
        distance = item.mode == .cardio || sets.contains { $0.meters != nil }
        rpe = !rpeWhenUsed || sets.contains { $0.rpe != nil || $0.plan.rpe != nil } || !(weight || reps || time || distance)
    }
    /// The workout's columns for an exercise, in a table `width` wide. At accessibility text sizes each value is
    /// labeled, so RPE always shows.
    init(item: SessionExercise, settings: LiftingCore.Settings, typeSize: DynamicTypeSize, roomy: Bool, width: CGFloat?) {
        self.init(item: item, rpeWhenUsed: settings.rpeOnlyWhenUsed == true && !typeSize.isAccessibilitySize, roomy: roomy)
        self.width = width
    }
}
