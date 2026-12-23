import SwiftUI
import LiftingCore

/// An exercise in a saved day: the same card as the live workout, editing the prescription instead of logged sets.
struct TemplateExerciseCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.changingDay) private var changingDay
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Binding var variant: Variant
    let expanded: Bool
    var groupTitle: String?
    let toggle: () -> Void
    var link: (() -> Void)? = nil
    let move: (Int) -> Void
    let canMoveUp: Bool
    let canMoveDown: Bool
    let slotID: UUID
    var reordering = Reordering.none
    var remove: (() -> Void)? = nil
    /// Points this day's slot at another exercise, such as the same movement on other equipment.
    var swap: ((UUID) -> Void)? = nil
    /// Opens the exercise picker to swap this slot's exercise.
    var substitute: (() -> Void)? = nil
    /// Opens the max's keypad, after a swap to an exercise whose max is not known.
    var asksMax: Binding<Bool> = .constant(false)
    @State private var sheet: Sheet?
    @State private var liftedSet: LiftedRow?
    @State private var setRows = RowFrames()
    private var unit: WeightUnit { store.data.unit(for: variant.exerciseID) }
    private var exercise: Exercise? { store.data.exercise(variant.exerciseID) }
    private var mode: ExerciseMode { exercise?.mode ?? .strength }
    private var week: (week: CycleWeek, number: Int, count: Int)? { store.data.weeks(shownFor: variant).map { ($0.current, $0.week + 1, $0.weeks.count) } }

    /// A plan made for the next workout alone has no weeks to come.
    private var isSaved: Bool { store.data.isOnADay(variant.id) }
    /// Also in a week it rests, whose sets say nothing of the others'.
    private var hasPercentages: Bool { variant.hasPercentages || store.data.weeks(shownFor: variant)?.weeks.hasPercentages == true }

    private enum Sheet: Identifiable {
        case keypad(NumericEdit), reps(SetPlan), load(SetPlan), details(SetPlan), technique(Technique), settings, warmups, weeks(WeekPreset?), rest, setup
        var id: String {
            switch self {
            case .keypad(let edit): return "keypad.\(edit.id)"
            case .reps(let plan): return "reps.\(plan.id)"
            case .load(let plan): return "load.\(plan.id)"
            case .details(let plan): return "details.\(plan.id)"
            case .technique(let technique): return "technique.\(technique.rawValue)"
            case .settings: return "settings"
            case .warmups: return "warmups"
            case .weeks: return "weeks"
            case .rest: return "rest"
            case .setup: return "setup"
            }
        }
    }

    var body: some View {
        let plates = store.data.plateSet(for: variant.exerciseID)
        let weights = variant.resolvedWeights(plates: plates)
        let badgeWidth = setBadgeWidth(hasPercentage: variant.sets.contains { $0.load == .percent }, roomy: sizeClass == .regular)
        ExerciseCard(name: exercise?.name ?? "Exercise", link: groupTitle, summary: planSummary(variant, mode: mode, unit: unit, plates: plates), expanded: expanded, toggle: toggle,
                     order: CardOrder(id: slotID, canMoveUp: canMoveUp, canMoveDown: canMoveDown, reordering: reordering, move: move), remove: remove, swap: substitute,
                     linking: link.map { SwipeAction(title: "Superset or circuit with \(exercise?.name ?? "exercise")", symbol: "link", label: "Link", role: .technique, run: $0) }) {
            EmptyView()
        } menu: { menuItems } content: {
            ExerciseInfoRow(exerciseID: variant.exerciseID, swap: swap, load: workingLoadSummary(variant.sets, weights: weights, mode: mode, unit: unit),
                            rest: variant.restSeconds,
                            warmupRest: variant.sets.contains { $0.kind == .warmup } ? variant.warmupRestSeconds ?? store.data.settings.warmupRestDefault : nil,
                            editRest: { sheet = .keypad(.rest(variant.restSeconds, context: exercise?.name) { seconds in var edited = variant; edited.restSeconds = seconds; return store.saveVariant(edited, forNextWorkout: changingDay) }) },
                            editWarmupRest: {
                                sheet = .keypad(.rest(variant.warmupRestSeconds ?? store.data.settings.warmupRestDefault, title: "Rest After Warm-ups", context: exercise?.name) { seconds in
                                    var edited = variant; edited.warmupRestSeconds = seconds; return store.saveVariant(edited, forNextWorkout: changingDay)
                                })
                            }, restSettings: { sheet = .rest }, setup: exercise?.setup, editSetup: { sheet = .setup })
            DeferredTextField(title: "Add a note", value: variant.notes, axis: .vertical) { value in
                var edited = variant; edited.notes = value; _ = store.saveVariant(edited, forNextWorkout: changingDay)
            }.font(.subheadline).lineLimit(1...5).padding(.bottom, 4)
            if week != nil || hasPercentages {
                HStack(spacing: 16) {
                    if let week {
                        Button { sheet = .weeks(nil) } label: { planLine(weekProgress(week), symbol: "calendar") }.buttonStyle(.plain).disabled(!isSaved).accessibilityIdentifier("day.weeks")
                    }
                    if hasPercentages {
                        Button { sheet = .keypad(maxEdit) } label: { planLine(variant.workingWeight > 0 ? "Max \(weightNumber(unit.display(variant.workingWeight))) \(unit.rawValue)" : "Enter Max", symbol: "scalemass") }
                            .buttonStyle(.plain).accessibilityIdentifier("day.max")
                    }
                }.padding(.vertical, -8)
            }
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 8) {
                    Text("Set").frame(width: badgeWidth)
                    // Cardio reads as it does in the workout: time and distance.
                    if mode == .cardio {
                        Text("Time").frame(maxWidth: .infinity)
                        Text(DistanceDisplay.unit.rawValue).frame(maxWidth: .infinity)
                    } else {
                        Text(mode == .bodyweight ? "+\(unit.rawValue)" : unit.rawValue).frame(maxWidth: .infinity)
                        Text("Reps").frame(maxWidth: .infinity)
                    }
                    Text("RPE").frame(width: 50)
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(variant.sets.enumerated()), id: \.element.id) { index, plan in
                    if plan.kind == .warmup && (index == 0 || variant.sets[index - 1].kind != .warmup) {
                        SetGroupLabel(title: "Warm-up", color: palette.warmup) { sheet = .warmups }
                    } else if index > 0 && plan.kind != .warmup && variant.sets[index - 1].kind == .warmup {
                        SetGroupLabel(title: "Working sets", color: .secondary).padding(.top, 6)
                    }
                    SwipeToDelete(action: { deleteSet(plan) }) { row(plan, index: index, weight: weights[index], badgeWidth: badgeWidth) }
                        .reorderRow(plan.id, setReordering)
                }
            }.reorderingStack("sets.\(slotID)")
            ExerciseActions(addTitle: "Add Set", quickAdds: mode != .cardio, adder: adder, customize: { sheet = .technique($0) })
        }
        .sheet(item: $sheet) { sheetContent($0).environmentObject(store) }
        .onChange(of: asksMax.wrappedValue) { _, asks in if asks { asksMax.wrappedValue = false; sheet = .keypad(maxEdit) } }
    }
    private func planLine(_ text: String, symbol: String) -> some View {
        HStack(spacing: 6) { Image(systemName: symbol); Text(text) }
            .font(.footnote.weight(.semibold)).foregroundStyle(palette.action).frame(minHeight: 44).contentShape(Rectangle())
    }
    /// What the percentages are of: this plan's, or the one its exercise has in the program.
    private var maxEdit: NumericEdit {
        NumericEdit(title: "Max (\(unit.rawValue))", context: exercise?.name, value: variant.workingWeight > 0 ? unit.display(variant.workingWeight) : nil, step: unit == .kg ? 2.5 : 5, maximum: 10000) { value in
            let max = unit.kilograms(value ?? 0)
            guard changingDay != nil else { return store.perform { try $0.setTrainingMax(max, for: variant.id) } }
            var edited = variant; edited.workingWeight = max
            return store.saveVariant(edited, forNextWorkout: changingDay)
        }
    }

    /// Deletes a set from the plan at once; the undo pill puts the plan's sets back as they were, as the workout's
    /// set delete does.
    private func deleteSet(_ plan: SetPlan) {
        let before = variant
        guard let index = before.sets.firstIndex(where: { $0.id == plan.id }) else { return }
        let badge = setBadge(before.sets, index: index, types: store.data.customSetTypes)
        variant.removeSet(plan.id)
        guard let after = store.library(for: changingDay).variant(before.id), after != before else { return }
        store.announce("Deleted set \(badge)", symbol: "trash.fill", role: .failure) { [weak store, changingDay] in
            store?.perform(forNextWorkout: changingDay) { d in
                guard let i = d.variants.firstIndex(where: { $0.id == before.id }), d.variants[i] == after else {
                    throw TrainingError.invalid("This has changed since, so it can't be undone.")
                }
                d.variants[i] = before
            } ?? false
        }
    }

    @ViewBuilder private var menuItems: some View {
        if let substitute { Button("Swap Exercise", systemImage: "arrow.triangle.2.circlepath", action: substitute) }
        Button("Plan Settings", systemImage: "slider.horizontal.3") { sheet = .settings }
        if let link { Button("Superset / Circuit", systemImage: "link", action: link) }
        if mode != .cardio { Button("Warm-ups…", systemImage: "flame") { sheet = .warmups } }
        if isSaved {
            Menu("Weeks", systemImage: "calendar") {
                WeekPresetItems(exercise: exercise, unit: unit) { sheet = .weeks($0) }
                Divider()
                Button("Edit Weeks…") { sheet = .weeks(nil) }.accessibilityIdentifier("day.editWeeks")
            }
        }
        if let remove {
            Divider()
            DestructiveMenuButton(title: "Remove Exercise", systemImage: "trash", action: remove)
        }
    }

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .keypad(let edit): NumberEditor(edit: edit)
        case .reps(let plan): RepValuesEditor(plan: plan, save: saveReps, adjacent: adjacentPlan)
        case .load(let plan):
            let inherited = variant.inheritedWeight(for: plan, plates: store.data.plateSet(for: variant.exerciseID))
            LoadRuleEditor(plan: plan, unit: unit, suggestedWeight: inherited, mode: mode) { edited in update(plan.id) { $0 = edited } }
        case .details(let plan): TemplatePlanEditor(variant: variant, plan: plan) { edited in store.saveVariant(edited, forNextWorkout: changingDay) }.sheetSize()
        case .technique(let technique):
            TechniqueEditor(technique: technique, exerciseID: variant.exerciseID) { plans, replace, _ in
                var edited = variant; edited.addTechnique(technique, plans: plans, replacing: replace); return store.saveVariant(edited, forNextWorkout: changingDay)
            }.sheetSize()
        case .settings: PlanSettingsEditor(variant: variant).sheetSize()
        case .warmups: WarmupsSheet(variantID: variant.id).sheetSize()
        case .weeks(let preset): WeeksSheet(variantID: variant.id, edit: store.data.weeksEdit(for: variant.id), taking: preset).sheetSize()
        case .rest:
            RestSettingsEditor(name: exercise?.name ?? "Rest", rest: $variant.restSeconds, warmupRest: $variant.warmupRestSeconds, failRest: $variant.failRestSeconds)
        case .setup: SetupEditor(exerciseID: variant.exerciseID)
        }
    }

    private func row(_ plan: SetPlan, index: Int, weight: Double?, badgeWidth: CGFloat) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))
        let labeled = typeSize.isAccessibilitySize
        let load = loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–"
        // VoiceOver names each set by its badge, W1 or 1, as the workout does.
        let badge = setBadge(variant.sets, index: index, types: store.data.customSetTypes)
        let group = variant.sets.filter { ($0.kind == .warmup) == (plan.kind == .warmup) }
        let canMoveUp = group.first?.id != plan.id, canMoveDown = group.last?.id != plan.id
        return layout {
            SetBadgeControls(plan: plan, editPercent: { open(plan.id, .percent) }, loadSettings: { sheet = .load(plan) }) {
                // Hold the badge and drag to move the set; hold without moving for Set Details.
                SetTypeButton(plan: plan, preceding: variant.sets.prefix(index).last, change: { edited in update(plan.id) { $0 = edited } }, convert: { technique in
                    withAnimation(.snappy) { var edited = variant; edited.convertSet(plan.id, to: technique, defaults: store.data.techniqueDefaults(for: variant.exerciseID)); variant = edited }
                }, details: { sheet = .details(plan) }, duplicate: { withAnimation(.snappy) { duplicate(plan) } }, delete: { withAnimation(.snappy) { deleteSet(plan) } },
                    group: groupTitle.flatMap { title in plan.canLeaveGroup ? (title, plan.isOutOfGroup, { withAnimation(.snappy) { _ = update(plan.id) { $0.setOutOfGroup(!plan.isOutOfGroup) } } }) : nil },
                    reorder: (plan.id, setReordering, canMoveUp || canMoveDown)) {
                    SetBadge(text: badge, plan: plan, out: groupTitle != nil && plan.isOutOfGroup)
                }.accessibilityLabel("\(palette.title(plan)), set \(badge), change set type")
                .modifier(ReorderActions(canMoveUp: canMoveUp, canMoveDown: canMoveDown) { moveSet(plan.id, by: $0) })
            }.frame(width: labeled ? nil : badgeWidth)
            if mode == .cardio {
                let time = plan.seconds.map(clockText), distance = plan.meters.map { number(DistanceDisplay.value($0), decimals: 2) }
                SetValueCell(title: "Time", value: time ?? "–", labeled: labeled) { open(plan.id, .time) }
                    .accessibilityLabel("Set \(badge), time, \(time ?? "none")")
                SetValueCell(title: "Distance", value: distance ?? "–", labeled: labeled) { open(plan.id, .distance) }
                    .accessibilityLabel("Set \(badge), distance, \(distance.map { "\($0) \(DistanceDisplay.unit.rawValue)" } ?? "none")")
            } else {
                SetValueCell(title: "Weight", value: load, labeled: labeled) { open(plan.id, .weight) }
                    .longPress("Weight settings", teaches: .weight) { sheet = .load(plan) }
                    .accessibilityLabel("Set \(badge), weight, \(loadTextWithUnit(plan.initialWeight(weight), mode: mode, unit: unit) ?? load)")
                SetValueCell(title: "Reps", value: plan.repTarget.map(displayTarget) ?? "–", labeled: labeled) { sheet = .reps(plan) }
                    .accessibilityLabel("Set \(badge), rep target, \(plan.repTarget ?? "none")")
            }
            SetValueCell(title: "RPE", value: plan.rpe.map { number($0) } ?? "–", labeled: labeled) { open(plan.id, .rpe) }
                .frame(maxWidth: labeled ? .infinity : 50)
                .accessibilityLabel("Set \(badge), RPE, \(plan.rpe.map { number($0) } ?? "none")")
        }
        .accessibilityAction(named: "Duplicate Set") { duplicate(plan) }
    }

    @discardableResult private func update(_ id: UUID, _ change: (inout SetPlan) -> Void) -> Bool {
        var edited = variant
        guard var plan = edited.sets.first(where: { $0.id == id }) else { return false }
        change(&plan)
        edited.replaceSet(plan)
        return store.saveVariant(edited, forNextWorkout: changingDay)
    }
    private func open(_ id: UUID, _ field: SetField) {
        if let edit = numericEdit(id, field: field) { sheet = .keypad(edit) }
    }
    private func numericEdit(_ id: UUID, field: SetField) -> NumericEdit? {
        guard let index = variant.sets.firstIndex(where: { $0.id == id }) else { return nil }
        let plan = variant.sets[index]
        let value: Double?
        switch field {
        case .weight:
            let weight = variant.weight(for: plan, plates: store.data.plateSet(for: variant.exerciseID))
            value = plan.initialWeight(weight).map(unit.display)
        case .time: value = plan.seconds
        case .distance: value = plan.meters.map(DistanceDisplay.value)
        case .rpe: value = plan.rpe
        case .percent: value = plan.percent
        default: return nil
        }
        return field.edit(value: value, context: "\(exercise?.name ?? "Exercise"), set \(setBadge(variant.sets, index: index, types: store.data.customSetTypes))", unit: unit, mode: mode,
            previous: adjacentNumericID(id, offset: -1, field: field) != nil ? { adjacentNumeric(id, offset: -1, field: field) } : nil,
            next: adjacentNumericID(id, offset: 1, field: field) != nil ? { adjacentNumeric(id, offset: 1, field: field) } : nil
        ) { value in
            if field == .weight, let value {
                var edited = variant; edited.setWeight(unit.kilograms(value), for: id, mode: mode)
                return store.saveVariant(edited, forNextWorkout: changingDay)
            }
            return update(id) { plan in
                switch field {
                // A percentage's weight is worked out, not entered, so Clear leaves it as it is.
                case .weight where plan.load != .percent:
                    plan.load = plan.kind == .warmup || mode == .bodyweight ? .none : .working
                    plan.clearWeightEntry()
                    if mode == .bodyweight { plan.bodyweightEntry = true }
                case .time: plan.seconds = value
                case .distance: plan.meters = value.map(DistanceDisplay.meters)
                case .rpe: plan.rpe = value
                case .percent: plan.percent = value ?? 0
                default: break
                }
            }
        }
    }
    private func adjacentPlan(_ id: UUID, offset: Int) -> SetPlan? {
        guard let index = variant.sets.firstIndex(where: { $0.id == id }), variant.sets.indices.contains(index + offset) else { return nil }
        return variant.sets[index + offset]
    }
    private func adjacentNumeric(_ id: UUID, offset: Int, field: SetField) -> NumericEdit? {
        adjacentNumericID(id, offset: offset, field: field).flatMap { numericEdit($0, field: field) }
    }
    private func adjacentNumericID(_ id: UUID, offset: Int, field: SetField) -> UUID? {
        let ids = variant.sets.filter { field != .percent || $0.load == .percent }.map(\.id)
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + offset) else { return nil }
        return ids[index + offset]
    }
    private func saveReps(_ edited: SetPlan) -> Bool {
        var changed = variant; changed.setRepTarget(edited); return store.saveVariant(changed, forNextWorkout: changingDay)
    }
    private func duplicate(_ plan: SetPlan) {
        var edited = variant; edited.duplicateSet(plan.id); variant = edited
    }
    private func moveSet(_ id: UUID, by offset: Int) {
        var edited = variant; edited.moveSet(id, by: offset); variant = edited
    }
    /// Dragging a set's number moves it among its group, warm-ups or work, as in a workout: the rows of the held
    /// set's group are the only places it can land. One table holds every set's frame, so a set whose type changes
    /// leaves no frame behind in the group it left.
    private var setReordering: Reordering {
        let warmups = Set(variant.sets.filter { $0.kind == .warmup }.map(\.id))
        return Reordering(space: "sets.\(slotID)", lifted: $liftedSet, rows: setRows, canLand: { warmups.contains($0) == warmups.contains($1) }) { source, target, after in
            var edited = variant; edited.moveSet(source, relativeTo: target, after: after); variant = edited
        }
    }
    private var adder: SetAdder {
        SetAdder(set: addSet, warmup: addWarmup, typed: { kind, id in
            if let type = store.data.setType(id), type.hasRules {
                variant.addCustomSets(type, mode: exercise?.mode ?? .strength)
            } else if kind == .warmup {
                addWarmup()
                if let index = variant.sets.lastIndex(where: { $0.kind == .warmup }) { variant.sets[index].customTypeID = id }
            } else {
                addSet()
                guard let index = variant.sets.indices.last else { return }
                variant.sets[index].changeType(to: kind, customTypeID: id)
            }
        }, technique: { technique in
            variant.addTechnique(technique, plans: store.data.techniqueDefaults(for: variant.exerciseID).plans(technique), replacing: false)
        })
    }
    private func addWarmup() {
        let index = variant.sets.lastIndex(where: { $0.kind == .warmup }).map { $0 + 1 } ?? 0
        variant.sets.insert(SetPlan(kind: .warmup, load: .percent, reps: 5, repCeiling: nil), at: index)
    }
    private func addSet() {
        let last = variant.sets.lastIndex { $0.kind == .working }
        var plan = last.map { variant.sets[$0] } ?? SetPlan.standard(for: exercise?.mode ?? .strength)
        // The rest before a drop belongs to that drop, not to a copy of the set.
        if let last, variant.sets.dropFirst(last + 1).first?.kind == .drop { plan.restSeconds = nil }
        plan.id = UUID(); plan.clearWeightEntry(); variant.sets.append(plan)
    }
}
