import SwiftUI
import LiftingCore

/// A program's draft with the ones before it, so any change can be taken back.
struct DraftHistory: Equatable {
    var draft: ProgramDraft
    /// The draft before a change, and the maxes just after it.
    private struct Step: Equatable { let before: ProgramDraft; let maxes: [UUID: Double] }
    private var past: [Step] = []
    var canUndo: Bool { !past.isEmpty }
    init(_ draft: ProgramDraft) { self.draft = draft }
    mutating func change(_ body: (inout ProgramDraft) -> Void) {
        let before = draft
        body(&draft)
        guard draft != before else { return }
        past.append(Step(before: before, maxes: Dictionary(draft.lifts.map { ($0.id, $0.max) }, uniquingKeysWith: { first, _ in first })))
        if past.count > 100 { past.removeFirst() }
    }
    /// Puts the last change back. A name, a max or the percentage of 1RM entered since stays.
    mutating func undo() {
        guard let step = past.popLast() else { return }
        var before = step.before
        if before.start == draft.start {
            before.name = draft.name; before.share = draft.share
            for l in before.lifts.indices { if let lift = draft.lift(before.lifts[l].id), lift.exerciseID == before.lifts[l].exerciseID, lift.max != step.maxes[lift.id] { before.lifts[l].max = lift.max; before.lifts[l].isSuggested = lift.isSuggested } }
        }
        draft = before
    }
}

/// The weeks of a program in the library, all its days on one screen. Edits are saved as it closes.
struct ProgramWeeksSheet: View {
    @EnvironmentObject private var store: AppStore
    let programID: UUID
    /// The program as the sheet opened on it.
    @State private var original: ProgramDraft
    @State private var history: DraftHistory
    init(programID: UUID, draft: ProgramDraft) { self.programID = programID; _original = State(initialValue: draft); _history = State(initialValue: DraftHistory(draft)) }
    var body: some View {
        DraftEditor(valid: history.draft.isValid, changed: history.draft != original, save: { store.perform { try $0.saveDraft(history.draft, since: original, to: programID) } }) {
            ProgramDraftForm(history: $history, isNew: false) { EmptyView() }
                .navigationTitle(original.name).inlineTitle()
                .toolbar { DraftUndo(history: $history) }
        }
    }
}

struct DraftUndo: ToolbarContent {
    @Binding var history: DraftHistory
    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("Undo", systemImage: "arrow.uturn.backward") {
                // A field being typed in would keep showing what was typed.
                #if os(iOS)
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                #endif
                withAnimation(.snappy) { history.undo() } }
                .disabled(!history.canUndo).accessibilityIdentifier("builder.undo")
        }
        #if os(iOS)
        if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        #endif
    }
}

/// A draft's maxes, its weeks, and every day's exercises with the sets of the week shown, under the rows given.
struct ProgramDraftForm<Leading: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Binding var history: DraftHistory
    /// Days are added, named and removed here too. A program already made has its own screen for them.
    let isNew: Bool
    private let leading: Leading
    @State private var page: Int
    @State private var sheet: Sheet?
    @State private var naming: Naming?
    @State private var text = ""
    @AppStorage("builder.everyWeek") private var everyWeek = false
    @AppStorage("builder.everyLift") private var everyLift = false

    init(history: Binding<DraftHistory>, isNew: Bool, @ViewBuilder leading: () -> Leading) {
        _history = history; self.isNew = isNew; self.leading = leading()
        _page = State(initialValue: history.wrappedValue.draft.currentWeek ?? 0)
    }

    private enum Swap: String { case everywhere, day, week }
    private enum Sheet: Identifiable {
        case keypad(NumericEdit), reps(UUID, Int, SetPlan), load(UUID, Int, SetPlan), details(UUID, Int, SetPlan), addSets(UUID), rules(UUID), adjust(UUID?)
        case add(UUID), swapLift(UUID), swap(UUID, Swap)
        var id: String {
            switch self {
            case .keypad(let edit): return "keypad.\(edit.id)"
            case .reps(let id, let group, _): return "reps.\(id).\(group)"
            case .load(let id, let group, _): return "load.\(id).\(group)"
            case .details(let id, let group, _): return "details.\(id).\(group)"
            case .addSets(let id): return "addSets.\(id)"
            case .rules(let id): return "rules.\(id)"
            case .adjust(let id): return "adjust.\(id?.uuidString ?? "")"
            case .add(let id): return "add.\(id)"
            case .swapLift(let id): return "swapLift.\(id)"
            case .swap(let id, let scope): return "swap.\(id).\(scope.rawValue)"
            }
        }
    }
    private enum Naming { case week(Int), newDay, day(UUID) }

    private var draft: ProgramDraft { history.draft }
    private var unit: WeightUnit { store.data.settings.unit }
    /// The week shown, held inside the draft's as weeks come and go.
    private var shown: Int { min(page, draft.weekCount - 1) }
    private var reach: ProgramDraft.Reach { .init(lifts: everyLift && draft.hasAlikeLifts, weeks: everyWeek && draft.weekCount > 1) }

    var body: some View {
        ThemedForm {
            leading
            maxes
            ForEach(draft.days) { day in
                Section { dayRows(day) } header: { dayHeader(day) }
            }
            if isNew {
                Section { AddRow(title: "Add Day") { text = "Day \(draft.days.count + 1)"; naming = .newDay }.accessibilityIdentifier("builder.addDay") }
            }
        }.formStyle(.grouped)
        .safeAreaInset(edge: .bottom, spacing: 0) { if !draft.days.isEmpty { weeks } }
        .onChange(of: draft.start) { _, _ in page = 0 }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) { namingFields }
        .sheet(item: $sheet) { sheetContent($0).environmentObject(store) }
    }

    // MARK: Maxes

    @ViewBuilder private var maxes: some View {
        let lifts = draft.liftsWithMax
        if !lifts.isEmpty {
            Section(maxTitle) {
                if draft.share != nil {
                    NumberRow("Percent of 1RM", value: Binding(get: { draft.share ?? 100 }, set: setShare), range: 1...100).accessibilityIdentifier("builder.share")
                }
                ForEach(lifts) { lift in
                    HStack(spacing: 12) {
                        Button { sheet = .swapLift(lift.id) } label: {
                            Text([name(lift.exerciseID), lift.tier].compactMap { $0 }.joined(separator: " · ")).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.borderless)
                        MaxField(title: "\(name(lift.exerciseID)) (\(unit.rawValue))", value: Binding(get: { draft.lift(lift.id).flatMap { $0.max > 0 ? $0.max : nil } }, set: { setMax($0, of: lift.id) }), factor: unit.kilograms(1))
                    }
                }
            }
        }
    }
    private var maxTitle: String {
        guard draft.hasPercentages else { return "\(isNew ? "Starting" : "Working") Weight (\(unit.rawValue))" }
        return "\(draft.share.map { $0 < 100 } ?? false ? "Training Max" : draft.share == nil ? "Max" : "1RM") (\(unit.rawValue))"
    }
    private func setMax(_ value: Double?, of id: UUID) {
        if let l = history.draft.lifts.firstIndex(where: { $0.id == id }) { history.draft.lifts[l].max = value ?? 0; history.draft.lifts[l].isSuggested = false }
    }
    /// The program's share of the lift's best estimated 1RM, down to a weight that can be loaded.
    private func suggestedMax(_ exercise: UUID?, share: Double?) -> Double? {
        exercise.flatMap(store.data.bestEstimatedMax).map { roundDown($0 * (share ?? 100) / 100, to: unit.defaultRounding) }
    }
    /// Maxes still as they were worked out follow the percentage; one typed stays.
    private func setShare(_ share: Double) {
        for l in history.draft.lifts.indices where history.draft.lifts[l].isSuggested {
            if let next = suggestedMax(history.draft.lifts[l].exerciseID, share: share) { history.draft.lifts[l].max = next }
        }
        history.draft.share = share
    }

    // MARK: Weeks

    /// The weeks and how far a change goes, under the days so both are in view wherever the form is.
    private var weeks: some View {
        VStack(spacing: 8) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<draft.weekCount, id: \.self) { week in
                            Button(draft.weekName(week) ?? "\(week + 1)") { withAnimation(.snappy) { page = week } }
                                .buttonStyle(ChipStyle(selected: week == shown, onCard: true))
                                .overlay(alignment: .topTrailing) { if !isNew, draft.weekCount > 1, week == draft.currentWeek { Circle().fill(palette.action).frame(width: 8, height: 8).accessibilityLabel("Current") } }
                                .contextMenu { weekMenu(week) }
                                .accessibilityLabel(draft.weekName(week) ?? "Week \(week + 1)").accessibilityAddTraits(week == shown ? .isSelected : [])
                                .accessibilityIdentifier("builder.week.\(week + 1)").id(week)
                        }
                        Menu {
                            Button("Add Week") { addWeek() }
                            if draft.canRepeatWeeks { Button("Repeat Weeks 1–\(draft.weekCount)") { let next = draft.weekCount; change { $0.repeatWeeks() }; if draft.weekCount > next { page = next } } }
                        } label: { Image(systemName: "plus").font(.body.weight(.semibold)).foregroundStyle(palette.action).frame(width: 44, height: 36).contentShape(Rectangle()) }
                            primaryAction: { addWeek() }
                            .accessibilityLabel("Add Week").accessibilityIdentifier("builder.addWeek")
                    }.padding(.horizontal, 16).padding(.top, 8)
                }
                .onChange(of: shown, initial: true) { _, week in withAnimation(.snappy) { scroll.scrollTo(week) } }
            }
            if draft.weekCount > 1 || draft.hasAlikeLifts {
                HStack(spacing: 8) {
                    Text("Change").font(.subheadline).foregroundStyle(.secondary)
                    if draft.weekCount > 1 { toggle("Every Week", $everyWeek).accessibilityIdentifier("builder.everyWeek") }
                    if draft.hasAlikeLifts { toggle("Every Exercise", $everyLift).accessibilityIdentifier("builder.everyLift") }
                    Spacer(minLength: 0)
                }.padding(.horizontal, 16)
            }
        }.padding(.bottom, 8).background(palette.card).overlay(alignment: .top) { Divider() }
    }
    private func toggle(_ title: String, _ value: Binding<Bool>) -> some View {
        Button(title) { withAnimation(.snappy) { value.wrappedValue.toggle() } }.buttonStyle(ChipStyle(selected: value.wrappedValue, onCard: true))
            .accessibilityAddTraits(value.wrappedValue ? .isSelected : [])
    }
    @ViewBuilder private func weekMenu(_ week: Int) -> some View {
        Button("Rename", systemImage: "pencil") { text = draft.weekName(week) ?? ""; naming = .week(week) }
        Button("Duplicate", systemImage: "plus.square.on.square") { change { $0.addWeek(after: week) }; page = week + 1 }
        Button("Adjust Sets", systemImage: "plusminus") { page = week; sheet = .adjust(nil) }
        if !isNew, draft.weekCount > 1, week != draft.currentWeek { Button("Make Current", systemImage: "checkmark") { change { $0.makeCurrent(week) } } }
        if week > 0 { Button("Move Left", systemImage: "arrow.left") { change { $0.moveWeek(from: week, to: week - 1) }; page = week - 1 } }
        if week + 1 < draft.weekCount { Button("Move Right", systemImage: "arrow.right") { change { $0.moveWeek(from: week, to: week + 1) }; page = week + 1 } }
        if draft.weekCount > 1 { Button("Delete", systemImage: "trash", role: .destructive) { change { $0.removeWeek(week) }; if page >= draft.weekCount || page > week { page = max(0, page - 1) } } }
    }
    private func addWeek() { change { $0.addWeek() }; page = draft.weekCount - 1 }

    // MARK: Days

    private func dayHeader(_ day: ProgramDraft.Day) -> some View {
        HStack {
            Text(day.name)
            Spacer()
            if isNew {
                Menu {
                    Button("Rename", systemImage: "pencil") { text = day.name; naming = .day(day.id) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { change { $0.addDay(named: "Day \($0.days.count + 1)", copying: day.id) } }
                    Button("Delete", systemImage: "trash", role: .destructive) { change { $0.removeDay(day.id) } }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 30).contentShape(Rectangle()) }
                    .accessibilityLabel("\(day.name) options").accessibilityIdentifier("builder.day.\(day.name)")
            }
        }
    }
    @ViewBuilder private func dayRows(_ day: ProgramDraft.Day) -> some View {
        ForEach(day.items) { item in
            let exercise = exercise(item), mode = exercise?.mode ?? .strength
            let sets = draft.sets(of: item, page: shown), groups = ProgramDraft.groups(sets)
            let basis = basis(item, sets: sets)
            let weights = basis.resolvedWeights(plates: store.data.plateSet(for: basis.exerciseID))
            itemHeader(item, exercise: exercise)
            if groups.isEmpty { AddRow(title: "Add Sets") { addSets(item, mode: mode) } }
            ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                row(group, index: index, of: item, mode: mode, weight: sets.firstIndex { $0.id == group.id }.flatMap { weights[$0] })
                    .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { change { $0.removeGroup(index, of: item.id, page: shown, reach: reach) } }.tint(.red) }
                    .swipeActions(edge: .leading) {
                        Button("Details") { sheet = .details(item.id, index, group.set) }.tint(palette.action)
                        if item.changesByWeek { Button("Add to Every Week") { change { $0.addToEveryWeek(index, of: item.id, page: shown, reach: reach) } }.tint(.gray) }
                    }
                    .modifier(ReorderActions(canMoveUp: index > 0, canMoveDown: index + 1 < groups.count) { offset in change { $0.moveGroup(from: index, to: index + offset, of: item.id, page: shown, reach: reach) } })
            }
            let week = item.weeks[draft.week(shown, of: item)]
            ForEach(Array((week.rules ?? []).enumerated()), id: \.offset) { _, rule in
                Button { sheet = .rules(item.id) } label: { Text(ruleText(rule, weeks: item.weeks, unit: unit)).font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
        }
        AddRow(title: "Add Exercise") { sheet = .add(day.id) }.accessibilityIdentifier("builder.addExercise.\(day.name)")
    }

    private func itemHeader(_ item: ProgramDraft.Item, exercise: Exercise?) -> some View {
        HStack(spacing: 4) {
            Button { sheet = .swap(item.id, .day) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise?.name ?? "Choose Exercise").font(.headline).foregroundStyle(exercise == nil ? palette.action : .primary)
                    if item.exerciseID != nil, let lift = draft.lift(item.liftID) { Text("\(name(lift.exerciseID)) max").font(.caption).foregroundStyle(.secondary) }
                    else if draft.weekCount > 1, !item.changesByWeek { Text("Same every week").font(.caption).foregroundStyle(.secondary) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.borderless).accessibilityIdentifier("builder.exercise")
            Button { addSets(item, mode: exercise?.mode ?? .strength) } label: { Image(systemName: "plus").foregroundStyle(palette.action).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .buttonStyle(.borderless).accessibilityLabel("Add Sets").accessibilityIdentifier("builder.addSets")
            Menu { itemMenu(item) } label: { Image(systemName: "ellipsis").foregroundStyle(palette.action).frame(width: 40, height: 44).contentShape(Rectangle()) }
                .accessibilityLabel("\(exercise?.name ?? "Exercise") options").accessibilityIdentifier("builder.menu")
        }
        .swipeActions(edge: .trailing) { Button("Delete", role: .destructive) { change { $0.removeItem(item.id) } }.tint(.red) }
    }

    @ViewBuilder private func itemMenu(_ item: ProgramDraft.Item) -> some View {
        Menu("Swap Exercise", systemImage: "arrow.left.arrow.right") {
            Button("Everywhere") { sheet = .swap(item.id, .everywhere) }
            Button("This Day") { sheet = .swap(item.id, .day) }
            if draft.weekCount > 1, !item.weeks.haveJumps { Button("This Week") { sheet = .swap(item.id, .week) } }
        }
        Menu("Use Weeks From", systemImage: "calendar") { weekSources(item) }
        let maxes = draft.liftsWithMax.filter { $0.id != item.liftID }
        if item.weeks.hasPercentages, !maxes.isEmpty || item.exerciseID != nil || shares(item) {
            Menu("Percent Of", systemImage: "percent") {
                Button { } label: { Label("\(name(draft.lift(item.liftID)?.exerciseID)) max", systemImage: "checkmark") }
                ForEach(maxes) { lift in Button("\([name(lift.exerciseID), lift.tier].compactMap { $0 }.joined(separator: " · ")) max") { change { $0.setMax(of: item.id, from: lift.id) } } }
                if shares(item) || item.exerciseID != nil { Button("Its Own Max") { change { $0.setMax(of: item.id, from: nil) } } }
            }
        }
        Button("Adjust Sets", systemImage: "plusminus") { sheet = .adjust(item.id) }
        Button("When the Week Ends", systemImage: "flag.checkered") { sheet = .rules(item.id) }
        if item.changesByWeek { Button("Same Every Week", systemImage: "equal") { change { $0.sameEveryWeek(item.id, as: shown) } } }
        else if draft.weekCount > 1 { Button("Change by Week", systemImage: "calendar.badge.plus") { change { $0.changeByWeek(item.id) } } }
        if item.changesByWeek, !draft.sets(of: item, page: shown).isEmpty { Button("Rest This Week", systemImage: "moon") { change { $0.rest(item.id, page: shown) } } }
        Button("Delete", systemImage: "trash", role: .destructive) { change { $0.removeItem(item.id) } }
    }
    private func shares(_ item: ProgramDraft.Item) -> Bool { draft.days.flatMap(\.items).filter { $0.liftID == item.liftID }.count > 1 }
    @ViewBuilder private func weekSources(_ item: ProgramDraft.Item) -> some View {
        ForEach(draft.days) { day in
            ForEach(day.items.filter { $0.id != item.id && $0.changesByWeek }) { other in
                Button("\(self.exercise(other)?.name ?? "Exercise") · \(day.name)") { change { $0.copyWeeks(from: other.id, to: item.id); suggestMissing(in: &$0) } }
            }
        }
        ForEach(store.data.weekPresets) { preset in Button(preset.name) { change { $0.take(preset, for: item.id); suggestMissing(in: &$0) } } }
        ForEach(ProgramPreset.all(unit)) { program in
            let tables = program.weekPresets
            if tables.count == 1 { Button(program.name) { change { $0.take(tables[0], for: item.id); suggestMissing(in: &$0) } } }
            else { Menu(program.name) { ForEach(tables) { table in Button(table.name) { change { $0.take(table, for: item.id); suggestMissing(in: &$0) } } } } }
        }
    }

    private func row(_ group: ProgramDraft.Group, index: Int, of item: ProgramDraft.Item, mode: ExerciseMode, weight: Double?) -> some View {
        let plan = group.set
        return HStack(spacing: 8) {
            if plan.kind != .working || plan.customTypeID != nil {
                Button { sheet = .details(item.id, index, plan) } label: { SetBadge(text: setBadge([plan], index: 0, types: store.data.customSetTypes), plan: plan) }.buttonStyle(.plain)
            }
            SetValueCell(title: "Sets", value: "\(group.count)") { sheet = .keypad(countEdit(group, index: index, of: item)) }
                .accessibilityLabel("\(group.count) sets").accessibilityIdentifier("builder.count").frame(maxWidth: 56)
            if mode == .cardio {
                SetValueCell(title: "Target", value: [plan.seconds.map(clockText), plan.meters.map(distanceText)].compactMap { $0 }.joined(separator: " · ")) { sheet = .details(item.id, index, plan) }
            } else {
                Text("×").foregroundStyle(.secondary).accessibilityHidden(true)
                SetValueCell(title: "Reps", value: plan.repTarget.map(displayTarget) ?? "–") { sheet = .reps(item.id, index, plan) }.accessibilityIdentifier("builder.reps")
                if plan.load == .percent {
                    SetValueCell(title: "Percent", value: percentText(plan, unit: unit)) { sheet = .keypad(percentEdit(plan, index: index, of: item)) }
                        .longPress("Weight settings") { sheet = .load(item.id, index, plan) }.accessibilityIdentifier("builder.percent")
                    Text(loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–").font(.figure(15, weight: .regular)).foregroundStyle(.secondary).frame(width: 52)
                } else {
                    SetValueCell(title: "Weight", value: loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–") { sheet = .load(item.id, index, plan) }.accessibilityIdentifier("builder.weight")
                }
            }
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .keypad(let edit): NumberEditor(edit: edit)
        case .reps(let id, let group, let plan):
            RepValuesEditor(plan: plan) { edited in var set = plan; set.takeTarget(from: edited); write(set, group, id); return true }
        case .load(let id, let group, let plan):
            if let item = draft.item(id) {
                let max = draft.lift(item.liftID).flatMap { $0.max > 0 ? $0.max : nil }, own = draft.weightOnlyInSets(of: item, group: group, page: shown)
                LoadRuleEditor(plan: own.map { var set = plan; set.weightOverride = $0; return set } ?? plan, unit: unit, suggestedWeight: max, mode: exercise(item)?.mode ?? .strength) { edited in
                    var edited = edited
                    let cleared = own != nil && edited.load == .working && edited.weightOverride == nil
                    if own != nil, edited.weightOverride == own { edited.weightOverride = nil }
                    if cleared { change { draft in if let l = draft.lifts.firstIndex(where: { $0.id == item.liftID }) { draft.lifts[l].max = 0 } } } else { write(edited, group, id, from: plan) }
                    return true
                }
            }
        case .details(let id, let group, let plan):
            GroupDetails(plan: plan, unit: unit, mode: draft.item(id).flatMap(exercise)?.mode ?? .strength) { write($0, group, id, from: plan) }.sheetSize()
        case .addSets(let id):
            AddSetsSheet(last: lastSet(id), mode: draft.item(id).flatMap(exercise)?.mode ?? .strength, percentages: draft.hasPercentages) { set, count in
                change {
                    $0.sharingMax(of: id) { $0.addSets(set, count: count, to: id, page: shown, reach: reach) }
                    if set.load == .percent { suggestMissing(in: &$0) }
                }
            }
        case .rules(let id):
            if let item = draft.item(id) {
                let week = draft.week(shown, of: item)
                RulesSheet(title: item.weeks[week].name ?? "Week \(week + 1)", rules: item.weeks[week].rules ?? [], weeks: item.weeks, reps: item.weeks[week].sets.last?.reps ?? 0, unit: unit) { rules in
                    change { $0.setRules(rules, of: id, page: shown) }
                }.sheetSize()
            }
        case .adjust(let id):
            AdjustSetsSheet(week: draft.weekName(shown) ?? "Week \(shown + 1)", weeks: draft.weekCount, unit: unit) { all, percent, weight, reps in
                change { $0.adjust(page: all ? nil : shown, item: id, percent: percent, weight: weight, reps: reps, bodyweight: bodyweight) }
            }
        case .add(let day):
            ExercisePicker(title: "Add Exercises", onAdd: { exercises in
                change { draft in for exercise in exercises { draft.add(exercise, to: day) } }
                return true
            }).sheetSize()
        case .swapLift(let id):
            ExercisePicker(title: "Exercise", onSelect: { exercise in let was = mode(draft.lift(id)?.exerciseID); change { $0.swapLift(id, for: exercise, was: was); suggest(id, in: &$0) } }).sheetSize()
        case .swap(let id, let scope):
            ExercisePicker(title: "Exercise", onSelect: { exercise in
                guard let item = draft.item(id) else { return }
                let had = draft.lift(item.liftID)?.exerciseID, was = mode(draft.exerciseID(of: item))
                change {
                    if scope == .everywhere { $0.swapEverywhere(id, for: exercise, was: was) } else { $0.swapItem(id, for: exercise, onlyIn: scope == .week ? shown : nil, was: was) }
                    if $0.lift(item.liftID)?.exerciseID != had { suggest(item.liftID, in: &$0) }
                }
            }).sheetSize()
        }
    }

    private var namingTitle: String {
        switch naming { case .week: return "Rename Week"; case .day: return "Rename Day"; default: return "New Day" }
    }
    @ViewBuilder private var namingFields: some View {
        TextField("Name", text: $text)
        Button(namingTitle == "New Day" ? "Create" : "Save") {
            let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch naming {
            case .week(let week): change { $0.nameWeek(week, clean) }
            case .newDay: if isValidName(clean) { change { $0.addDay(named: clean) } }
            case .day(let id): if isValidName(clean) { change { draft in if let d = draft.days.firstIndex(where: { $0.id == id }) { draft.days[d].name = clean } } }
            case nil: break
            }
        }
        Button("Cancel", role: .cancel) {}
    }

    // MARK: Changes

    private func addSets(_ item: ProgramDraft.Item, mode: ExerciseMode) {
        // A cardio set's time and distance are typed on its own screen.
        guard mode == .cardio else { sheet = .addSets(item.id); return }
        let set = lastSet(item.id) ?? .standard(for: .cardio)
        change { $0.addSets(set, count: 1, to: item.id, page: shown, reach: reach) }
    }
    private func change(_ body: (inout ProgramDraft) -> Void) { withAnimation(.snappy) { history.change(body) } }
    private func write(_ set: SetPlan, _ group: Int, _ id: UUID, from old: SetPlan? = nil) {
        change {
            $0.sharingMax(of: id) { $0.change(group, of: id, page: shown, to: set, reach: reach) }
            if set.load == .percent, let old, old.load != .percent { suggestMissing(in: &$0) }
        }
    }
    private func name(_ id: UUID?) -> String { id.flatMap(store.data.exerciseOrCatalog)?.name ?? "Choose Exercise" }
    private func mode(_ exercise: UUID?) -> ExerciseMode { exercise.flatMap(store.data.exerciseOrCatalog)?.mode ?? .strength }
    private var bodyweight: Set<UUID> { Set(draft.days.flatMap(\.items).compactMap(draft.exerciseID).filter { mode($0) == .bodyweight }) }
    private func exercise(_ item: ProgramDraft.Item) -> Exercise? { draft.exerciseID(of: item).flatMap(store.data.exerciseOrCatalog) }
    /// The item as a plan, for the weights its sets come to.
    private func basis(_ item: ProgramDraft.Item, sets: [SetPlan]) -> Variant {
        var basis = Variant(exerciseID: draft.exerciseID(of: item) ?? UUID(), label: "", rounding: draft.rounding(of: item) ?? unit.defaultRounding, sets: sets)
        basis.workingWeight = draft.lift(item.liftID)?.max ?? 0
        return basis
    }
    private func lastSet(_ id: UUID) -> SetPlan? {
        guard let item = draft.item(id) else { return nil }
        return draft.sets(of: item, page: shown).last ?? item.weeks.flatMap(\.sets).last
    }
    /// Fills in a lift's max from its history when it has another exercise, or none yet.
    private func suggest(_ id: UUID, in draft: inout ProgramDraft) {
        guard draft.hasPercentages(lift: id), let l = draft.lifts.firstIndex(where: { $0.id == id }) else { return }
        let max = suggestedMax(draft.lifts[l].exerciseID, share: draft.share)
        draft.lifts[l].max = max ?? 0; draft.lifts[l].isSuggested = max != nil
    }
    private func suggestMissing(in draft: inout ProgramDraft) { for lift in draft.liftsWithMax where lift.max == 0 { suggest(lift.id, in: &draft) } }

    private func countEdit(_ group: ProgramDraft.Group, index: Int, of item: ProgramDraft.Item) -> NumericEdit {
        NumericEdit(title: "Sets", context: exercise(item)?.name, value: Double(group.count), requiresValue: true, step: 1, maximum: 100, integer: true) { count in
            guard let count, count >= 1 else { return false }
            change { $0.change(index, of: item.id, page: shown, to: group.set, count: Int(count), reach: reach) }
            return true
        }
    }
    private func percentEdit(_ plan: SetPlan, index: Int, of item: ProgramDraft.Item) -> NumericEdit {
        SetField.percent.edit(value: plan.percent, context: exercise(item)?.name ?? "", unit: unit, mode: .strength, previous: nil, next: nil) { percent in
            guard let percent else { return false }
            var edited = plan; edited.percent = percent; write(edited, index, item.id); return true
        }
    }
}

/// A set's own screen, for every set of its group.
private struct GroupDetails: View {
    @Environment(\.dismiss) private var dismiss
    @State var plan: SetPlan
    let unit: WeightUnit
    let mode: ExerciseMode
    let save: (SetPlan) -> Void
    @State private var saved: SetPlan?
    var body: some View {
        NavigationStack { PlanEditor(plan: $plan, unit: unit, mode: mode, warmups: false).toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } } }
            .onAppear { if saved == nil { saved = plan } }
            .onDisappear { if let saved, saved != plan, plan.isValid { save(plan) } }
    }
}

/// Sets to add: how many, of how many reps, at which percentage.
private struct AddSetsSheet: View {
    @State private var count = 3.0
    @State private var reps: Double?
    @State private var percent: Double?
    @State private var amrap = false
    private let last: SetPlan?
    private let mode: ExerciseMode
    let add: (SetPlan, Int) -> Void
    init(last: SetPlan?, mode: ExerciseMode, percentages: Bool, add: @escaping (SetPlan, Int) -> Void) {
        self.last = last; self.mode = mode; self.add = add
        _reps = State(initialValue: Double(last?.reps ?? 5))
        _percent = State(initialValue: last?.load == .percent ? last?.percent : last == nil && percentages && mode == .strength ? 70 : nil)
    }
    var body: some View {
        DraftEditor(valid: (1...100).contains(count) && count.rounded() == count && (reps != nil || amrap), changed: false, saveID: "addSets.add", confirmation: "Add", save: {
            var set = SetPlan(load: percent == nil ? SetPlan.standard(for: mode).load : .percent, reps: reps.map { Int($0) }, repCeiling: nil, amrap: amrap)
            if let percent { set.percent = percent } else if let last, last.load != .percent, last.kind == .working { set.load = last.load; set.fixedWeight = last.fixedWeight; set.weightOverride = last.weightOverride }
            add(set, Int(count))
            return true
        }) {
            ThemedForm {
                Section {
                    NumberRow("Sets", value: Binding(get: { count }, set: { count = $0 ?? 1 }), integer: true, range: 1...100).accessibilityIdentifier("addSets.count")
                    NumberRow("Reps", value: $reps, integer: true, range: 0...10_000).accessibilityIdentifier("addSets.reps")
                    NumberRow("Percent of Max", value: $percent, range: 0...1000).accessibilityIdentifier("addSets.percent")
                    Toggle("AMRAP", isOn: $amrap)
                }
            }.formStyle(.grouped).navigationTitle("Add Sets").inlineTitle()
        }.presentationDetents([.medium, .large])
    }
}

/// Adds to the percentage, weight or reps of every set at once.
private struct AdjustSetsSheet: View {
    let week: String
    let weeks: Int
    let unit: WeightUnit
    let apply: (_ everyWeek: Bool, _ percent: Double, _ weight: Double, _ reps: Int) -> Void
    @State private var all = false
    @State private var percent: Double?
    @State private var weight: Double?
    @State private var reps: Double?
    private var changed: Bool { [percent, weight, reps].contains { ($0 ?? 0) != 0 } }
    var body: some View {
        DraftEditor(valid: changed, changed: changed, saveID: "adjust.apply", confirmation: "Apply", save: { apply(all, percent ?? 0, weight ?? 0, Int(reps ?? 0)); return true }) {
            ThemedForm {
                Section {
                    if weeks > 1 {
                        Picker("Weeks", selection: $all.animatedSet()) { Text(week).tag(false); Text("Every Week").tag(true) }.pickerStyle(.segmented).labelsHidden()
                    }
                    NumberRow("Add Percent", value: $percent, signed: true, range: -100...100).accessibilityIdentifier("adjust.percent")
                    NumberRow("Add Weight (\(unit.rawValue))", value: $weight, factor: unit.kilograms(1), signed: true, range: -1000...1000).accessibilityIdentifier("adjust.weight")
                    NumberRow("Add Reps", value: $reps, integer: true, signed: true, range: -100...100).accessibilityIdentifier("adjust.reps")
                }
            }.formStyle(.grouped).navigationTitle("Adjust Sets").inlineTitle()
        }.presentationDetents([.medium, .large])
    }
}

private struct RulesSheet: View {
    let title: String
    @Draft private var rules: [CycleRule]
    let weeks: [CycleWeek]
    let reps: Int
    let unit: WeightUnit
    let save: ([CycleRule]) -> Void
    init(title: String, rules: [CycleRule], weeks: [CycleWeek], reps: Int, unit: WeightUnit, save: @escaping ([CycleRule]) -> Void) {
        self.title = title; _rules = Draft(wrappedValue: rules); self.weeks = weeks; self.reps = reps; self.unit = unit; self.save = save
    }
    var body: some View {
        DraftEditor(valid: rules.allSatisfy(\.isValid), changed: _rules.changed, save: { save(rules); return true }) {
            ThemedForm {
                WeekRulesSection(rules: Binding(get: { rules }, set: { rules = $0 }), weeks: weeks, reps: reps, unit: unit)
            }.formStyle(.grouped).navigationTitle(title).inlineTitle()
        }
    }
}
