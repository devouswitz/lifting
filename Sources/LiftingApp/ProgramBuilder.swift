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
            for l in before.lifts.indices {
                let was = before.lifts[l]
                // One entered for other weeks, as a block's 1RM is, was not for the ones put back.
                guard let lift = draft.lift(was.id), lift.max != step.maxes[lift.id], (lift.exerciseID, lift.share, lift.workoutsPerWeek) == (was.exerciseID, was.share, was.workoutsPerWeek),
                      draft.hasPercentages(lift: lift.id) == before.hasPercentages(lift: lift.id), !draft.isReplaced(lift: lift.id, since: before) else { continue }
                before.lifts[l].max = lift.max; before.lifts[l].isSuggested = lift.isSuggested
            }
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

/// A draft's maxes, its weeks, and every day's exercises with the sets of the week shown, under the rows given. The
/// exercises are the cards a day has, with the same gestures.
struct ProgramDraftForm<Leading: View>: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Binding var history: DraftHistory
    /// Days are added, named and removed here too. A program already made has its own screen for them.
    let isNew: Bool
    private let leading: Leading
    @State private var page: Int
    /// The session shown of each exercise whose weeks go by its own workouts, until then the one in progress.
    @State private var sessions: [UUID: Int] = [:]
    @State private var collapsed: Set<UUID> = []
    @State private var lifted: LiftedRow?
    @State private var rows = RowFrames()
    @State private var liftedSet: LiftedRow?
    @State private var setRows = RowFrames()
    @State private var sheet: Sheet?
    /// The lift given an exercise whose max is not known, asked for once the picker has closed.
    @State private var needsMax: UUID?
    @State private var naming: Naming?
    @State private var text = ""
    @AppStorage("builder.everyWeek") private var everyWeek = false
    @AppStorage("builder.everyLift") private var everyLift = false

    init(history: Binding<DraftHistory>, isNew: Bool, @ViewBuilder leading: () -> Leading) {
        _history = history; self.isNew = isNew; self.leading = leading()
        _page = State(initialValue: history.wrappedValue.draft.currentWeek ?? 0)
    }

    private enum Sheet: Identifiable {
        case keypad(NumericEdit), reps(UUID, Int, SetPlan), load(UUID, Int, SetPlan), details(UUID, Int, SetPlan), addSets(UUID), rules(UUID), adjust(UUID?)
        case add(UUID), swapLift(UUID), swap(UUID), link(UUID), warmups(UUID), technique(UUID, Technique)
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
            case .swap(let id): return "swap.\(id)"
            case .link(let id): return "link.\(id)"
            case .warmups(let id): return "warmups.\(id)"
            case .technique(let id, let technique): return "technique.\(id).\(technique.rawValue)"
            }
        }
    }
    private enum Naming { case week(Int), newDay, day(UUID) }
    private enum SwapScope: String { case day = "This Day", everywhere = "Every Day", week = "This Week" }

    private var draft: ProgramDraft { history.draft }
    private var items: [ProgramDraft.Item] { draft.days.flatMap(\.items) }
    private var unit: WeightUnit { store.data.settings.unit }
    /// The week shown, held inside the draft's as weeks come and go.
    private var shown: Int { min(page, draft.weekCount - 1) }
    /// The week shown of an exercise: the program's, or its own session.
    private func page(of item: ProgramDraft.Item) -> Int {
        draft.keepsOwnPace(item) ? min(sessions[item.id] ?? item.current, item.weeks.count - 1) : shown
    }
    private func page(of id: UUID) -> Int { draft.item(id).map(page) ?? shown }
    private var hasWeeks: Bool { draft.weekCount > 1 || items.contains(where: draft.keepsOwnPace) }
    private var reach: ProgramDraft.Reach { .init(lifts: everyLift && draft.hasAlikeLifts, weeks: everyWeek && hasWeeks) }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                leading
                maxes
                if !items.isEmpty {
                    let lifts = items.contains { exercise($0)?.mode != .cardio }
                    GestureHintRow(hints: GestureHint.program(lifts: lifts, moves: items.count > 1), lifts: lifts)
                }
                ForEach(Array(draft.days.enumerated()), id: \.element.id) { index, day in
                    dayHeader(day, index: index).padding(.top, 8).reorderRow(day.id, reordering)
                    ForEach(day.items) { card($0, in: day, dayIndex: index) }
                    Button { sheet = .add(day.id) } label: { Label("Add Exercises", systemImage: "plus") }.buttonStyle(FieldButtonStyle())
                        .accessibilityIdentifier("builder.addExercise.\(day.name)").reorderRow(Self.end(of: day.id), reordering)
                }
                if isNew {
                    Button { text = "Day \(draft.days.count + 1)"; naming = .newDay } label: { Label("Add Day", systemImage: "plus") }.buttonStyle(FieldButtonStyle())
                        .padding(.top, 8).accessibilityIdentifier("builder.addDay")
                }
            }.padding(16).readableWidth().reorderingStack("builder")
        }
        .reorderingScroll().scrollDismissesKeyboard(.interactively).background(palette.background)
        .safeAreaInset(edge: .bottom, spacing: 0) { if !draft.days.isEmpty { weeks } }
        .onChange(of: draft.start) { _, _ in page = 0; sessions = [:]; collapsed = [] }
        .alert(namingTitle, isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) { namingFields }
        .sheet(item: $sheet, onDismiss: askMax) { sheetContent($0).environmentObject(store) }
    }

    // MARK: Maxes

    @ViewBuilder private var maxes: some View {
        let lifts = draft.liftsWithMax
        if !lifts.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text(maxTitle).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 12).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
                if draft.share != nil {
                    NumberRow("Percent of 1RM", value: Binding(get: { draft.share ?? 100 }, set: setShare), range: 1...100).frame(minHeight: 48).accessibilityIdentifier("builder.share")
                }
                ForEach(lifts) { lift in
                    if draft.share != nil || lift.id != lifts.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Button { sheet = .swapLift(lift.id) } label: { Text(title(lift)).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain)
                        MaxField(title: "\(name(lift.exerciseID)) (\(unit.rawValue))", value: Binding(get: { draft.lift(lift.id).flatMap { $0.max > 0 ? $0.max : nil } }, set: { setMax($0, of: lift.id) }), factor: unit.kilograms(1))
                    }.frame(minHeight: 48)
                }
            }.padding(.horizontal, 16).card(padding: 0)
        }
    }
    private func title(_ lift: ProgramDraft.Lift) -> String { [name(lift.exerciseID), lift.tier].compactMap { $0 }.joined(separator: " · ") }
    private var maxTitle: String {
        guard draft.hasPercentages else { return "\(isNew ? "Starting" : "Working") Weight (\(unit.rawValue))" }
        return "\(draft.share.map { $0 < 100 } ?? false ? "Training Max" : draft.share == nil ? "Max" : "1RM") (\(unit.rawValue))"
    }
    private func setMax(_ value: Double?, of id: UUID) {
        if let l = history.draft.lifts.firstIndex(where: { $0.id == id }) { history.draft.lifts[l].max = value ?? 0; history.draft.lifts[l].isSuggested = false }
    }
    /// Maxes still as they were worked out follow the percentage; one typed, or at a share of its own, stays.
    private func setShare(_ share: Double) {
        for l in history.draft.lifts.indices where history.draft.lifts[l].isSuggested && history.draft.lifts[l].share == nil {
            if let next = store.data.suggestedMax(history.draft.lifts[l].exerciseID, share: share) { history.draft.lifts[l].max = next }
        }
        history.draft.share = share
    }
    private func maxEdit(_ lift: ProgramDraft.Lift) -> NumericEdit {
        NumericEdit(title: "Max (\(unit.rawValue))", context: title(lift), value: lift.max > 0 ? unit.display(lift.max) : nil, step: unit == .kg ? 2.5 : 5, maximum: 10000) { value in
            setMax(value.map(unit.kilograms), of: lift.id); return true
        }
    }
    private func askMax() {
        guard let id = needsMax else { return }
        needsMax = nil
        if let lift = draft.lift(id) { sheet = .keypad(maxEdit(lift)) }
    }
    /// The lift of an exercise just given percentages of a max nobody has entered.
    private func missingMax(of id: UUID) -> UUID? {
        guard let item = draft.item(id), item.weeks.hasPercentages, let lift = draft.lift(item.liftID), lift.max == 0 else { return nil }
        return lift.id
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
            if hasWeeks || draft.hasAlikeLifts {
                HStack(spacing: 8) {
                    Text("Change").font(.subheadline).foregroundStyle(.secondary)
                    if hasWeeks { toggle("Every Week", $everyWeek).accessibilityIdentifier("builder.everyWeek") }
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

    private func dayHeader(_ day: ProgramDraft.Day, index: Int) -> some View {
        HStack {
            Text(day.name).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if isNew {
                Menu {
                    Button("Rename", systemImage: "pencil") { text = day.name; naming = .day(day.id) }
                    Button("Duplicate", systemImage: "plus.square.on.square") { change { $0.addDay(named: "Day \($0.days.count + 1)", copying: day.id) } }
                    if index > 0 { Button("Move Up", systemImage: "arrow.up") { change { $0.moveDay(day.id, by: -1) } } }
                    if index + 1 < draft.days.count { Button("Move Down", systemImage: "arrow.down") { change { $0.moveDay(day.id, by: 1) } } }
                    Button("Delete", systemImage: "trash", role: .destructive) { change { $0.removeDay(day.id) } }
                } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle()) }
                    .accessibilityLabel("\(day.name) options").accessibilityIdentifier("builder.day.\(day.name)")
            }
        }.padding(.horizontal, 4)
    }
    /// The row under a day's last exercise, as a place to drop one. Its id is the day's own with one byte changed.
    private static func end(of day: UUID) -> UUID { var bytes = day.uuid; bytes.0 ^= 0xFF; return UUID(uuid: bytes) }
    /// An exercise is dropped beside another, or under a day's name or over its last row, on any day.
    private var reordering: Reordering {
        let starts = Set(draft.days.map(\.id)), ends = Dictionary(draft.days.map { (Self.end(of: $0.id), $0.id) }, uniquingKeysWith: { first, _ in first })
        return Reordering(space: "builder", lifted: $lifted, rows: rows, linked: { id in
            let members = draft.linked(id).map(\.id)
            return members.isEmpty ? [id] : members
        }, side: { starts.contains($0) ? true : ends[$0] != nil ? false : nil }) { source, target, after in
            change {
                if starts.contains(target) { $0.moveItem(source, toDay: target, atEnd: false) }
                else if let day = ends[target] { $0.moveItem(source, toDay: day) }
                else { $0.moveItem(source, relativeTo: target, after: after) }
            }
        }
    }

    // MARK: Exercises

    private func card(_ item: ProgramDraft.Item, in day: ProgramDraft.Day, dayIndex: Int) -> some View {
        let exercise = exercise(item), mode = exercise?.mode ?? .strength, name = exercise?.name ?? "Choose Exercise"
        let page = page(of: item), sets = draft.sets(of: item, page: page), groups = ProgramDraft.groups(sets)
        let basis = basis(item, sets: sets), weights = basis.resolvedWeights(plates: store.data.plateSet(for: basis.exerciseID))
        let linked = draft.linked(item.id)
        let order = CardOrder(id: item.id, canMoveUp: dayIndex > 0 || day.items.first?.id != item.id, canMoveDown: dayIndex + 1 < draft.days.count || day.items.last?.id != item.id,
                              reordering: reordering) { offset in change { $0.moveItem(item.id, by: offset) } }
        return ExerciseCard(name: name, link: linked.isEmpty ? nil : linked.count > 2 ? "Circuit" : "Superset", summary: groups.isEmpty ? "Rest" : groups.map { summary($0, mode: mode) }.joined(separator: ", "),
                            expanded: !collapsed.contains(item.id), toggle: { withAnimation(.snappy) { if collapsed.remove(item.id) == nil { collapsed.insert(item.id) } } }, order: order,
                            remove: { change { $0.removeItem(item.id) } }, swap: { sheet = .swap(item.id) },
                            linking: day.items.count > 1 ? SwipeAction(title: "Superset or circuit with \(name)", symbol: "link", label: "Link", role: .technique) { sheet = .link(item.id) } : nil,
                            identifier: "builder.exercise") {
            EmptyView()
        } menu: { itemMenu(item, in: day) } content: {
            if let exercise {
                let rest = draft.rest(of: item.id) ?? Variant.standard(for: exercise, label: "").restSeconds
                let edit = { sheet = .keypad(.rest(rest, context: name) { seconds in change { $0.setRest(seconds, of: item.id) }; return true }) }
                ExerciseInfoRow(exerciseID: exercise.id, swap: { swap(item.id, to: $0) }, load: workingLoadSummary(sets, weights: weights, mode: mode, unit: unit), rest: rest, editRest: edit, restSettings: edit)
            }
            planLines(item, page: page)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(groups.enumerated()), id: \.element.id) { index, group in
                    let first = sets.firstIndex { $0.id == group.id } ?? 0
                    SwipeToDelete(deleteLabel: "Delete sets", leading: groupActions(index, group, of: item), action: { change { $0.removeGroup(index, of: item.id, page: page, reach: reach) } }) {
                        row(group, index: index, groups: groups, badge: setBadge(sets, index: first, types: store.data.customSetTypes), of: item, mode: mode, weight: weights.indices.contains(first) ? weights[first] : nil)
                    }.reorderRow(group.id, setReordering(item, groups: groups))
                }
            }.reorderingStack("sets.\(item.id)")
            let rules = item.weeks[draft.week(page, of: item)].rules ?? []
            if !rules.isEmpty {
                Button { sheet = .rules(item.id) } label: {
                    VStack(alignment: .leading, spacing: 4) { ForEach(Array(rules.enumerated()), id: \.offset) { Text(ruleText($1, weeks: item.weeks, unit: unit)) } }
                        .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("builder.rules")
            }
            ExerciseActions(addTitle: "Add Sets", quickAdds: mode != .cardio, adder: adder(item, mode: mode), customize: { sheet = .technique(item.id, $0) }, addIdentifier: "builder.addSets")
        }
    }
    private func summary(_ group: ProgramDraft.Group, mode: ExerciseMode) -> String {
        guard mode != .cardio else { return group.count == 1 ? "1 set" : "\(group.count) sets" }
        return "\(group.count) × \(group.set.repTarget.map(displayTarget) ?? "–")" + (group.set.load == .percent ? " at \(percentText(group.set, unit: unit))" : "")
    }

    /// The session of an exercise at its own pace, the max its percentages are of, and its warm-ups.
    @ViewBuilder private func planLines(_ item: ProgramDraft.Item, page: Int) -> some View {
        let own = draft.keepsOwnPace(item), lift = item.weeks.hasPercentages ? draft.lift(item.liftID) : nil
        let same = draft.weekCount > 1 && !item.changesByWeek
        if own || lift != nil || same || !item.warmups.isEmpty {
            let lines = Group {
                if own {
                    HStack(spacing: 0) {
                        sessionStep(item, to: page - 1, symbol: "chevron.left", title: "Previous Workout")
                        Menu {
                            ForEach(item.weeks.indices, id: \.self) { index in
                                Button { show(index, of: item) } label: { if index == page { Label(session(item, index), systemImage: "checkmark") } else { Text(session(item, index)) } }
                            }
                        } label: { planLine("\(session(item, page)) of \(item.weeks.count)", symbol: "calendar") }.compactMenu().accessibilityIdentifier("builder.session")
                        sessionStep(item, to: page + 1, symbol: "chevron.right", title: "Next Workout")
                    }.padding(.leading, -12)
                }
                if let lift {
                    Button { sheet = .keypad(maxEdit(lift)) } label: {
                        planLine((item.exerciseID == nil ? "" : "\(name(lift.exerciseID)) ") + (lift.max > 0 ? "Max \(weightNumber(unit.display(lift.max))) \(unit.rawValue)" : "Max –"), symbol: "scalemass")
                    }.buttonStyle(.plain).accessibilityIdentifier("builder.max")
                }
                if !item.warmups.isEmpty {
                    Button { sheet = .warmups(item.id) } label: { planLine(item.warmups.count == 1 ? "1 Warm-up" : "\(item.warmups.count) Warm-ups", symbol: "flame") }.buttonStyle(.plain).accessibilityIdentifier("builder.warmups")
                }
                if same { Text("Same every week").font(.footnote).foregroundStyle(.secondary).frame(minHeight: 44) }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { lines }.fixedSize()
                VStack(alignment: .leading, spacing: -8) { lines }
            }.padding(.vertical, -8)
        }
    }
    private func show(_ session: Int, of item: ProgramDraft.Item) { withAnimation(.snappy) { sessions[item.id] = session } }
    private func sessionStep(_ item: ProgramDraft.Item, to index: Int, symbol: String, title: String) -> some View {
        Button { show(index, of: item) } label: { Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(palette.action).frame(width: 36, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).disabled(!item.weeks.indices.contains(index)).opacity(item.weeks.indices.contains(index) ? 1 : 0.3).accessibilityLabel(title)
    }
    private func planLine(_ text: String, symbol: String) -> some View {
        HStack(spacing: 6) { Image(systemName: symbol); Text(text) }
            .font(.footnote.weight(.semibold)).foregroundStyle(palette.action).frame(minHeight: 44).contentShape(Rectangle())
    }
    private func session(_ item: ProgramDraft.Item, _ page: Int) -> String { item.weeks[page].name.map { "\($0) · \(page + 1)" } ?? "Workout \(page + 1)" }

    @ViewBuilder private func itemMenu(_ item: ProgramDraft.Item, in day: ProgramDraft.Day) -> some View {
        let page = page(of: item), own = draft.keepsOwnPace(item)
        Button("Swap Exercise", systemImage: "arrow.triangle.2.circlepath") { sheet = .swap(item.id) }
        if day.items.count > 1 { Button("Superset / Circuit", systemImage: "link") { sheet = .link(item.id) } }
        if exercise(item)?.mode != .cardio { Button("Warm-ups…", systemImage: "flame") { sheet = .warmups(item.id) } }
        Menu("Weeks", systemImage: "calendar") {
            weekSources(item)
            Divider()
            if own, !isNew, page != item.current { Button("Make Current") { change { $0.makeCurrent(page, of: item.id) } } }
            if item.changesByWeek {
                if !own, !draft.sets(of: item, page: page).isEmpty { Button("Rest This Week") { change { $0.rest(item.id, page: page) } } }
                Button("Same Every Week") { change { $0.sameEveryWeek(item.id, as: page) } }
            } else if draft.weekCount > 1 { Button("Change by Week") { change { $0.changeByWeek(item.id) } } }
            Button("When the Week Ends…") { sheet = .rules(item.id) }
        }
        let maxes = draft.liftsToShare(with: item), shares = items.filter { $0.liftID == item.liftID }.count > 1
        if item.weeks.hasPercentages, !maxes.isEmpty || item.exerciseID != nil || shares {
            Menu("Percent Of", systemImage: "percent") {
                Button { } label: { Label("\(name(draft.lift(item.liftID)?.exerciseID)) max", systemImage: "checkmark") }
                ForEach(maxes) { lift in Button("\(title(lift)) max") { change { $0.setMax(of: item.id, from: lift.id) } } }
                if shares || item.exerciseID != nil { Button("Its Own Max") { change { $0.setMax(of: item.id, from: nil); suggestMissing(in: &$0) }; sheet = missingMax(of: item.id).flatMap(draft.lift).map { .keypad(maxEdit($0)) } } }
            }
        }
        Button("Adjust Sets", systemImage: "plusminus") { sheet = .adjust(item.id) }
        if draft.days.count > 1 {
            Menu("Move to Day", systemImage: "arrow.up.arrow.down") {
                ForEach(draft.days.filter { $0.id != day.id }) { other in Button(other.name) { change { $0.moveItem(item.id, toDay: other.id) } } }
            }
        }
        Divider()
        DestructiveMenuButton(title: "Remove Exercise", systemImage: "trash") { change { $0.removeItem(item.id) } }
    }
    @ViewBuilder private func weekSources(_ item: ProgramDraft.Item) -> some View {
        WeekPresetItems(exercise: exercise(item), unit: unit) { preset in
            change { store.data.take(preset, for: item.id, in: &$0) }
            tookWeeks(item.id)
        }
        let others = draft.days.flatMap { day in day.items.filter { $0.id != item.id && $0.changesByWeek }.map { (day, $0) } }
        if !others.isEmpty {
            Menu("From This Program") {
                ForEach(others, id: \.1.id) { day, other in
                    Button("\(self.exercise(other)?.name ?? "Exercise") · \(day.name)") { change { $0.copyWeeks(from: other.id, to: item.id); suggestMissing(in: &$0) }; tookWeeks(item.id) }
                }
            }
        }
    }
    private func tookWeeks(_ id: UUID) {
        sessions[id] = nil
        if let lift = missingMax(of: id).flatMap(draft.lift) { sheet = .keypad(maxEdit(lift)) }
    }

    // MARK: Sets

    private func groupActions(_ index: Int, _ group: ProgramDraft.Group, of item: ProgramDraft.Item) -> [SwipeAction] {
        let details = SwipeAction(title: "Set details", symbol: "slider.horizontal.3", label: "Details") { sheet = .details(item.id, index, group.set) }
        guard item.changesByWeek else { return [details] }
        return [details, SwipeAction(title: "Add to every week", symbol: "calendar.badge.plus", label: "All Weeks", neutral: true) { change { $0.addToEveryWeek(index, of: item.id, page: page(of: item), reach: reach) } }]
    }
    private func setReordering(_ item: ProgramDraft.Item, groups: [ProgramDraft.Group]) -> Reordering {
        let ids = groups.map(\.id), page = page(of: item)
        return Reordering(space: "sets.\(item.id)", lifted: $liftedSet, rows: setRows, canLand: { ids.contains($0) && ids.contains($1) }) { source, target, after in
            guard let from = ids.firstIndex(of: source), let to = ids.firstIndex(of: target) else { return }
            change { $0.moveGroup(from: from, to: after ? (to > from ? to : to + 1) : (to > from ? to - 1 : to), of: item.id, page: page, reach: reach) }
        }
    }
    private func row(_ group: ProgramDraft.Group, index: Int, groups: [ProgramDraft.Group], badge: String, of item: ProgramDraft.Item, mode: ExerciseMode, weight: Double?) -> some View {
        let plan = group.set, page = page(of: item)
        return HStack(spacing: 6) {
            // Hold the badge and drag to move the sets; hold without moving for their details.
            SetTypeButton(plan: plan, preceding: index > 0 ? groups[index - 1].set : nil, change: { write($0, index, item.id, from: plan) }, convert: { technique in
                change { $0.convertGroup(index, of: item.id, page: page, to: technique, defaults: store.data.techniqueDefaults(for: draft.exerciseID(of: item)), reach: reach) }
            }, details: { sheet = .details(item.id, index, plan) }, delete: { change { $0.removeGroup(index, of: item.id, page: page, reach: reach) } },
                reorder: (group.id, setReordering(item, groups: groups), groups.count > 1)) {
                    // A set's number beside how many there are would read as one more count.
                    if plan.kind == .working && plan.customTypeID == nil { Image(systemName: "line.3.horizontal").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary) }
                    else { SetBadge(text: badge, plan: plan) }
                }
                .accessibilityLabel("\(palette.title(plan)), set \(badge), change set type")
                .modifier(ReorderActions(canMoveUp: index > 0, canMoveDown: index + 1 < groups.count) { offset in change { $0.moveGroup(from: index, to: index + offset, of: item.id, page: page, reach: reach) } })
            SetValueCell(title: "Sets", value: "\(group.count)") { sheet = .keypad(countEdit(group, index: index, of: item)) }
                .accessibilityLabel("\(group.count) sets").accessibilityIdentifier("builder.count").frame(maxWidth: 52)
            if mode == .cardio {
                SetValueCell(title: "Target", value: [plan.seconds.map(clockText), plan.meters.map(distanceText)].compactMap { $0 }.joined(separator: " · ")) { sheet = .details(item.id, index, plan) }
            } else {
                Text("×").foregroundStyle(.secondary).accessibilityHidden(true)
                SetValueCell(title: "Reps", value: plan.repTarget.map(displayTarget) ?? "–") { sheet = .reps(item.id, index, plan) }.accessibilityIdentifier("builder.reps").frame(maxWidth: plan.load == .percent ? 72 : .infinity)
                if plan.load == .percent {
                    SetValueCell(title: "Percent", value: percentText(plan, unit: unit)) { sheet = .keypad(percentEdit(plan, index: index, of: item)) }
                        .longPress("Weight settings", teaches: .weight) { sheet = .load(item.id, index, plan) }.accessibilityIdentifier("builder.percent")
                    Text(loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–").font(.figure(15, weight: .regular)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7).frame(width: 48)
                } else {
                    SetValueCell(title: "Weight", value: loadText(plan.initialWeight(weight), mode: mode, unit: unit) ?? "–") { sheet = .load(item.id, index, plan) }.accessibilityIdentifier("builder.weight")
                }
            }
        }.background(palette.card)
    }
    /// Sets by number open their own screen; the types beside it add as they do on a day, wherever changes go.
    private func adder(_ item: ProgramDraft.Item, mode: ExerciseMode) -> SetAdder {
        func edit(_ body: @escaping (inout Variant) -> Void) { change { $0.editSets(of: item.id, page: page(of: item), reach: reach, body) } }
        return SetAdder(set: { addSets(item, mode: mode) }, warmup: { sheet = .warmups(item.id) }, typed: { kind, id in
            guard kind != .warmup else { sheet = .warmups(item.id); return }
            let type = store.data.setType(id)
            edit { plan in
                if let type, type.hasRules { plan.addCustomSets(type, mode: mode); return }
                var set = plan.sets.last { $0.kind == .working } ?? .standard(for: mode)
                set.id = UUID(); set.restSeconds = nil; set.clearWeightEntry(); set.changeType(to: kind, customTypeID: id)
                plan.sets.append(set)
            }
        }, technique: { technique in
            let plans = store.data.techniqueDefaults(for: draft.exerciseID(of: item)).plans(technique)
            edit { $0.addTechnique(technique, plans: plans, replacing: false) }
        })
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ sheet: Sheet) -> some View {
        switch sheet {
        case .keypad(let edit): NumberEditor(edit: edit)
        case .reps(let id, let group, let plan):
            RepValuesEditor(plan: plan) { edited in var set = plan; set.takeTarget(from: edited); write(set, group, id); return true }
        case .load(let id, let group, let plan):
            if let item = draft.item(id) {
                let max = draft.lift(item.liftID).flatMap { $0.max > 0 ? $0.max : nil }, own = draft.weightOnlyInSets(of: item, group: group, page: page(of: item))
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
            AddSetsSheet(last: lastSet(id), first: draft.item(id).flatMap { draft.sets(of: $0, page: page(of: $0)).first { $0.load == .percent && !$0.isReduction }?.percent },
                         mode: draft.item(id).flatMap(exercise)?.mode ?? .strength, percentages: draft.hasPercentages) { set, count, atFirst in
                change {
                    $0.sharingMax(of: id) { $0.addSets(set, count: count, to: id, page: page(of: id), reach: reach, atFirstPercent: atFirst) }
                    if set.load == .percent { suggestMissing(in: &$0) }
                }
            }
        case .rules(let id):
            if let item = draft.item(id) {
                let week = draft.week(page(of: item), of: item)
                RulesSheet(title: item.weeks[week].name ?? (draft.keepsOwnPace(item) ? "Workout \(week + 1)" : "Week \(week + 1)"), rules: item.weeks[week].rules ?? [], weeks: item.weeks, reps: item.weeks[week].sets.last?.reps ?? 0, unit: unit) { rules in
                    change { $0.setRules(rules, of: id, page: page(of: id)) }
                }.sheetSize()
            }
        case .adjust(let id):
            let own = id.flatMap(draft.item).flatMap { draft.keepsOwnPace($0) ? $0 : nil }, page = own.map(page) ?? shown
            AdjustSetsSheet(week: own.map { session($0, page) } ?? draft.weekName(page) ?? "Week \(page + 1)", weeks: own?.weeks.count ?? draft.weekCount, unit: unit) { all, percent, weight, reps in
                change { $0.adjust(page: all ? nil : page, item: id, percent: percent, weight: weight, reps: reps, bodyweight: bodyweight) }
            }
        case .add(let day):
            ExercisePicker(title: "Add Exercises", onAdd: { exercises in
                change { draft in for exercise in exercises { draft.add(exercise, to: day) } }
                return true
            }).sheetSize()
        case .swapLift(let id):
            ExercisePicker(title: "Swap Exercise", similarMuscle: draft.lift(id)?.exerciseID.flatMap(store.data.exerciseOrCatalog)?.muscle, onSelect: { exercise in
                if let item = items.first(where: { $0.liftID == id && $0.exerciseID == nil }) { change { store.data.swap(item.id, for: exercise, everywhere: true, in: &$0) } }
                else { let was = mode(draft.lift(id)?.exerciseID); change { $0.swapLift(id, for: exercise, was: was); suggestMissing(in: &$0) } }
                if draft.lift(id)?.max == 0, draft.hasPercentages(lift: id) { needsMax = id }
            }).sheetSize()
        case .swap(let id):
            let scopes = swapScopes(id)
            ExercisePicker(title: "Swap Exercise", similarMuscle: draft.item(id).flatMap(exercise)?.muscle, excluded: Set(draft.item(id).flatMap(draft.exerciseID).map { [$0] } ?? []),
                           scopes: scopes.count > 1 ? scopes.map(\.rawValue) : [], onSwap: { exercise, choice in
                let scope = scopes.indices.contains(choice) ? scopes[choice] : .day, known = Set(items.map(\.id))
                change { store.data.swap(id, for: exercise, everywhere: scope == .everywhere, onlyIn: scope == .week ? shown : nil, in: &$0) }
                needsMax = missingMax(of: items.first { !known.contains($0.id) }?.id ?? id)
            }).sheetSize()
        case .link(let id):
            if let day = draft.days.first(where: { $0.items.contains { $0.id == id } }) {
                LinkedExerciseEditor(exerciseID: id, draft: .init(members: day.items.map { item in
                    let rests = draft.linkRests(of: item.id)
                    return .init(id: item.id, name: exercise(item)?.name ?? "Choose Exercise", group: draft.linked(item.id).first?.id.uuidString ?? "", rest: rests?.rest, transition: rests?.transition)
                }, link: { ids, rest, transition in change { $0.link(ids, rest: rest, transition: transition, changing: id) } }, unlink: { change { $0.unlink(id) } })).sheetSize()
            }
        case .warmups(let id):
            if let day = draft.days.first(where: { $0.items.contains { $0.id == id } }) {
                WarmupsSheet(draft: .init(focus: id, plans: day.items.compactMap { item in
                    guard let exercise = exercise(item), exercise.mode != .cardio else { return nil }
                    return (exercise.name, basis(item, sets: item.warmups + draft.sets(of: item, page: page(of: item))))
                }, apply: { given, replacing in change { for (id, sets) in given { $0.setWarmups(sets, of: [id], replacing: replacing) } } })).sheetSize()
            }
        case .technique(let id, let technique):
            TechniqueEditor(technique: technique, exerciseID: draft.item(id).flatMap(draft.exerciseID)) { plans, replace, _ in
                change { $0.editSets(of: id, page: page(of: id), reach: reach) { $0.addTechnique(technique, plans: plans, replacing: replace) } }
                return true
            }.sheetSize()
        }
    }
    /// Every Day where the exercise is trained on the same max more than once. A week alone is swapped where the
    /// program's weeks go one after another.
    private func swapScopes(_ id: UUID) -> [SwapScope] {
        guard let item = draft.item(id) else { return [] }
        return [.day] + (items.filter { $0.liftID == item.liftID && $0.exerciseID == item.exerciseID }.count > 1 ? [.everywhere] : [])
            + (draft.weekCount > 1 && !item.weeks.haveJumps && !draft.keepsOwnPace(item) ? [.week] : [])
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
        change { $0.addSets(set, count: 1, to: item.id, page: page(of: item), reach: reach) }
    }
    /// Every change goes in the history whole, with the other days of a block it was made to.
    private func change(_ body: (inout ProgramDraft) -> Void) {
        withAnimation(.snappy) { history.change { let before = $0; body(&$0); $0.shareSessions(since: before) } }
    }
    private func swap(_ id: UUID, to exercise: UUID) {
        guard let exercise = store.data.exerciseOrCatalog(exercise) else { return }
        change { store.data.swap(id, for: exercise, in: &$0) }
        if let lift = missingMax(of: id).flatMap(draft.lift) { sheet = .keypad(maxEdit(lift)) }
    }
    private func write(_ set: SetPlan, _ group: Int, _ id: UUID, from old: SetPlan? = nil) {
        change {
            $0.sharingMax(of: id) { $0.change(group, of: id, page: page(of: id), to: set, reach: reach) }
            if set.load == .percent, let old, old.load != .percent { suggestMissing(in: &$0) }
        }
    }
    private func name(_ id: UUID?) -> String { id.flatMap(store.data.exerciseOrCatalog)?.name ?? "Choose Exercise" }
    private func mode(_ exercise: UUID?) -> ExerciseMode { exercise.flatMap(store.data.exerciseOrCatalog)?.mode ?? .strength }
    private var bodyweight: Set<UUID> { Set(items.compactMap(draft.exerciseID).filter { mode($0) == .bodyweight }) }
    private func exercise(_ item: ProgramDraft.Item) -> Exercise? { draft.exerciseID(of: item).flatMap(store.data.exerciseOrCatalog) }
    /// The item as a plan, for the weights its sets come to.
    private func basis(_ item: ProgramDraft.Item, sets: [SetPlan]) -> Variant {
        var basis = Variant(id: item.id, exerciseID: draft.exerciseID(of: item) ?? UUID(), label: "", rounding: draft.rounding(of: item) ?? unit.defaultRounding, sets: sets)
        basis.workingWeight = draft.lift(item.liftID)?.max ?? 0
        return basis
    }
    private func lastSet(_ id: UUID) -> SetPlan? {
        guard let item = draft.item(id) else { return nil }
        return draft.sets(of: item, page: page(of: item)).last ?? item.weeks.flatMap(\.sets).last
    }
    /// Fills in from history the maxes that are not entered.
    private func suggestMissing(in draft: inout ProgramDraft) {
        for lift in draft.liftsWithMax where lift.max == 0 && draft.hasPercentages(lift: lift.id) {
            guard let max = store.data.suggestedMax(lift.exerciseID, share: lift.share ?? draft.share), let l = draft.lifts.firstIndex(where: { $0.id == lift.id }) else { continue }
            draft.lifts[l].max = max; draft.lifts[l].isSuggested = true
        }
    }

    private func countEdit(_ group: ProgramDraft.Group, index: Int, of item: ProgramDraft.Item) -> NumericEdit {
        NumericEdit(title: "Sets", context: exercise(item)?.name, value: Double(group.count), requiresValue: true, step: 1, maximum: 100, integer: true) { count in
            guard let count, count >= 1 else { return false }
            change { $0.change(index, of: item.id, page: page(of: item), to: group.set, count: Int(count), reach: reach) }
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
    /// The percentage of each week's first set, which other weeks have at their own.
    @State private var atFirst = false
    private let last: SetPlan?
    private let first: Double?
    private let mode: ExerciseMode
    let add: (SetPlan, Int, _ atFirstPercent: Bool) -> Void
    init(last: SetPlan?, first: Double?, mode: ExerciseMode, percentages: Bool, add: @escaping (SetPlan, Int, Bool) -> Void) {
        self.last = last; self.first = first; self.mode = mode; self.add = add
        _reps = State(initialValue: Double(last?.reps ?? 5))
        _percent = State(initialValue: last?.load == .percent ? last?.percent : last == nil && percentages && mode == .strength ? 70 : nil)
    }
    var body: some View {
        DraftEditor(valid: (1...100).contains(count) && count.rounded() == count && (reps != nil || amrap), changed: false, saveID: "addSets.add", confirmation: "Add", save: {
            var set = SetPlan(load: percent == nil ? SetPlan.standard(for: mode).load : .percent, reps: reps.map { Int($0) }, repCeiling: nil, amrap: amrap)
            if atFirst, let first { set.load = .percent; set.percent = first } else if let percent { set.percent = percent } else if let last, last.load != .percent, last.kind == .working { set.load = last.load; set.fixedWeight = last.fixedWeight; set.weightOverride = last.weightOverride }
            add(set, Int(count), atFirst)
            return true
        }) {
            ThemedForm {
                Section {
                    NumberRow("Sets", value: Binding(get: { count }, set: { count = $0 ?? 1 }), integer: true, range: 1...100).accessibilityIdentifier("addSets.count")
                    NumberRow("Reps", value: $reps, integer: true, range: 0...10_000).accessibilityIdentifier("addSets.reps")
                    if first != nil { Toggle("Percent of First Set", isOn: $atFirst.animatedSet()).accessibilityIdentifier("addSets.first") }
                    if !atFirst { NumberRow("Percent of Max", value: $percent, range: 0...1000).accessibilityIdentifier("addSets.percent") }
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
