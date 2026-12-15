import SwiftUI
import Charts
import LiftingCore

struct ProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var detailLiftID: UUID?
    /// The lift held in the list for its goal.
    @State private var goalRequest: GoalRequest?
    /// What Muscles or Body has on screen to hold or swipe, for the hint line above its card.
    @State private var viewHints: [GestureHint] = []
    // Every choice here is kept on the device until it is changed.
    /// The range of Muscles, Cardio, and Body Weight.
    @AppStorage("progress.range") private var range = ProgressRange.all
    /// The program filter; a program no longer in history reads as All programs.
    @AppStorage("progress.program") private var savedProgramID = ""
    @AppStorage("progress.view") private var view = ProgressMode.exercises
    /// The lift in the Exercises card; one no longer listed reads as the most recently trained.
    @AppStorage("progress.lift") private var savedLiftID = ""
    private var liftMeasures = LiftMeasures()
    @AppStorage("progress.liftRange") private var liftRange = ProgressRange.quarter
    /// Whether the card compares several lifts on one chart instead of showing one.
    @AppStorage("progress.compare") private var comparing = false
    /// The compare chart's measure, shared by its lifts; one it no longer offers reads as estimated 1RM.
    @AppStorage("progress.metric") private var savedCompareMeasure = Metric.estimatedMax
    /// Up to six compared lifts. Each keeps its slot, and so its color, until it is removed.
    @AppStorage("progress.chartLifts") private var liftSlots = ""
    /// Compared lifts switched off from the legend.
    @AppStorage("progress.hiddenLifts") private var hiddenLifts = ""
    private static let liftCard = "progress.liftCard"

    private var recordedPrograms: [RecordedProgram] { ProgressHistory.recordedPrograms(store.data) }
    private var selectedProgramID: UUID? {
        guard let id = UUID(uuidString: savedProgramID), recordedPrograms.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Picker("View", selection: $view.animatedSet()) { ForEach(ProgressMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("progress.view")
                    if view == .exercises {
                        exercises(scroller)
                    } else {
                        // The hint shares the card's place in the lazy stack: as a place of its own, leaving it while
                        // the card was scrolled into view emptied the page and dropped the sheet a hold had opened.
                        VStack(alignment: .leading, spacing: 20) {
                            // A hint left from the view shown before is not this view's.
                            GestureHintRow(hints: view.hints.filter(viewHints.contains), lifts: true)
                            VStack(alignment: .leading, spacing: 14) {
                                RangeMenu(range: $range)
                                switch view {
                                case .muscles: MuscleAnalyticsView(programID: selectedProgramID, since: range.since, days: range.rawValue) { detailLiftID = $0 }
                                case .cardio: CardioProgressView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                                default: BodyWeightView(since: range.since)
                                }
                            }
                            .card()
                            .onPreferenceChange(GestureHintsKey.self) { viewHints = $0 }
                        }
                    }
                }
                .padding(16).padding(.bottom, tabBarRoom).readableWidth()
            }
        }
        .background(palette.background)
        .navigationTitle("Progress")
        .navigationDestination(item: $detailLiftID) { ExerciseProgress(exerciseID: $0, programID: selectedProgramID) }
        .sheet(item: $goalRequest) { LiftGoalSheet(request: $0).environmentObject(store) }
        .onChange(of: selectedProgramID) { _, _ in search = "" }
        // Exercises has no card to report hints, so Muscles or Body starts from none when it comes back.
        .onChange(of: view) { _, shown in if shown == .exercises { viewHints = [] } }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Program", selection: Binding(get: { selectedProgramID }, set: { value in withAnimation(.snappy(duration: 0.35)) { savedProgramID = value?.uuidString ?? "" } })) {
                        Text("All programs").tag(UUID?.none)
                        ForEach(recordedPrograms) { program in Text(program.name).tag(Optional(program.id)) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedProgramID.flatMap { store.data.program($0)?.name } ?? recordedPrograms.first { $0.id == selectedProgramID }?.name ?? "All programs").lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                    }
                }.accessibilityLabel("Program filter").accessibilityIdentifier("progress.program")
            }
        }
    }
}

// MARK: Exercises

extension ProgressView {
    /// One lift's card, then every lift, the most recently trained first.
    @ViewBuilder private func exercises(_ scroller: ScrollViewProxy) -> some View {
        let history = ProgressHistory.current(store.data, programID: selectedProgramID, includeHidden: false)
        let lifts = history.recentLifts
        let hidden = ProgressHistory.current(store.data, programID: selectedProgramID).exercises.filter { $0.hiddenFromProgress == true }
        if let lift = lifts.first(where: { $0.id.uuidString == savedLiftID }) ?? lifts.first {
            // The hint shares the card's place in the lazy stack, as on the other views.
            VStack(alignment: .leading, spacing: 20) {
            // The goal holds are on one lift's card and its list; compared lifts have no figure to hold.
            if !comparing { GestureHintRow(hints: view.hints, lifts: true) }
            Group {
                if comparing {
                    compareCard(history)
                } else {
                    LiftCard(lift: lift, lifts: history.lifts, history: history, unit: store.data.unit(for: lift.id), programID: selectedProgramID,
                             liftID: Binding(get: { lift.id }, set: { savedLiftID = $0.uuidString }),
                             measure: Binding(get: { measure(for: lift, in: history) }, set: { liftMeasures.set($0, for: lift.id, in: store.data) }),
                             range: $liftRange, compare: { withAnimation(.snappy(duration: 0.35)) { comparing = true } },
                             allTime: allPrograms.series(lift.id, metric: measure(for: lift, in: history)))
                }
            }
            }
            .id(Self.liftCard)
        } else {
            EmptyState(symbol: "chart.xyaxis.line", text: selectedProgramID == nil ? "No lifts logged." : "No lifts logged in this program.", compact: true).card()
        }
        if !lifts.isEmpty || !hidden.isEmpty { liftList(lifts, hidden: hidden, history: history, scroller: scroller) }
    }

    /// History over every program: records and bests are judged on it, as History's are.
    private var allPrograms: ProgressHistory { ProgressHistory.current(store.data, includeHidden: false) }

    @ViewBuilder private func liftList(_ lifts: [Exercise], hidden: [Exercise], history: ProgressHistory, scroller: ScrollViewProxy) -> some View {
        let searchable = lifts.count > 15
        let shown = searchable && !search.isEmpty ? lifts.filter { $0.name.localizedCaseInsensitiveContains(search) } : lifts
        VStack(alignment: .leading, spacing: 0) {
            if searchable { liftSearch.padding(.vertical, 8) }
            if shown.isEmpty && !lifts.isEmpty { EmptyState(symbol: "magnifyingglass", text: "No matching lifts.", compact: true) }
            ForEach(shown) { lift in
                Button { show(lift, scroller) } label: { liftRow(lift, history: history) }
                    .buttonStyle(.plain)
                    // Any choice here shows the hold was found, and Set Goal with it.
                    .contextMenu {
                        Button("Show Details", systemImage: "chart.xyaxis.line") { store.learn(.goal); detailLiftID = lift.id }
                        Button(lift.goal == nil ? "Set Goal" : "Edit Goal", systemImage: "target") {
                            store.learn(.goal)
                            goalRequest = GoalRequest(id: lift.id, measure: lift.goal?.metric ?? measure(for: lift, in: history))
                        }
                        Button("Hide from Progress", systemImage: "eye.slash") {
                            store.learn(.goal)
                            withAnimation(.snappy(duration: 0.35)) { store.setHiddenFromProgress(lift.id, true) }
                        }
                    }
                if lift.id != shown.last?.id { Divider() }
            }
            if !hidden.isEmpty {
                if !shown.isEmpty { Divider() }
                NavigationLink { HiddenExercisesView(programID: selectedProgramID) } label: {
                    HStack {
                        Text("Hidden exercises").foregroundStyle(Color.primary)
                        Spacer()
                        Text("\(hidden.count)").foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }.padding(.vertical, 12).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("progress.hidden")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 4).card(padding: 0)
    }

    /// The name, the latest top set and its date, and the change over the card's range in the lift's measure.
    private func liftRow(_ lift: Exercise, history: ProgressHistory) -> some View {
        let unit = store.data.unit(for: lift.id)
        let measure = measure(for: lift, in: history)
        let series = history.series(lift.id, metric: measure)
        let change = TrainingData.change(series.points(since: liftRange.since), light: series.light)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(lift.name).foregroundStyle(Color.primary)
                Text(Self.latestSet(lift, history: history, unit: unit)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(change.map { changeText($0, metric: measure, unit: unit) ?? "same" } ?? "–")
                .font(.subheadline.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
                .foregroundStyle(change.map { isUp($0, metric: measure) } == true ? palette.completed : Color.secondary)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this lift in the chart")
    }

    /// The heaviest set of the lift's latest workout and its date, as entered: "190 × 8 · Dec 3", "BW × 12 · Dec 3".
    static func latestSet(_ lift: Exercise, history: ProgressHistory, unit: WeightUnit) -> String {
        guard let session = history.latestSession(lift.id) else { return "" }
        // Drop and MYO mini-sets are done fatigued; they are the top set only when nothing else has reps.
        let main = session.sets.filter { !$0.kind.isFatigued }
        guard let top = (main.isEmpty ? session.sets : main).max(by: { outlifts(($1.weight ?? 0, $1.reps), ($0.weight ?? 0, $0.reps)) }) else {
            return shortDate(session.date)
        }
        let set = loadText(top.weight, mode: top.mode, unit: unit).map { "\($0) × \(repsText(top.reps))" } ?? "\(repsText(top.reps)) \(top.reps == 1 ? "rep" : "reps")"
        return "\(set) · \(shortDate(session.date))"
    }

    private var liftSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search lifts", text: $search).textFieldStyle(.plain).focused($searching).accessibilityIdentifier("progress.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(palette.field, in: Capsule())
    }

    private func show(_ lift: Exercise, _ scroller: ScrollViewProxy) {
        withAnimation(.snappy(duration: 0.35)) {
            savedLiftID = lift.id.uuidString
            comparing = false
        }
        searching = false
        withAnimation { scroller.scrollTo(Self.liftCard, anchor: .top) }
    }

    private func measure(for lift: Exercise, in history: ProgressHistory) -> Metric { liftMeasures.measure(for: lift, in: history) }
}

/// Each lift's measure on the Progress card, kept as sorted "id=metric" pairs. The lift's own screen reads and sets the
/// same one, so its chart is the card's.
@MainActor struct LiftMeasures: DynamicProperty {
    @AppStorage("progress.liftMeasures") private var saved = ""

    /// The measure kept for the lift; one it no longer has reads as its default.
    func measure(for lift: Exercise, in history: ProgressHistory) -> Metric {
        if let kept = kept[lift.id], history.measures(for: lift).contains(kept) { return kept }
        return history.defaultMeasure(for: lift)
    }

    /// Keeps `metric` for the lift and drops lifts no longer in `data`.
    func set(_ metric: Metric, for id: UUID, in data: TrainingData) {
        var measures = kept.filter { data.exercise($0.key) != nil }
        measures[id] = metric
        saved = measures.map { "\($0.key.uuidString)=\($0.value.rawValue)" }.sorted().joined(separator: ",")
    }

    private var kept: [UUID: Metric] {
        Dictionary(saved.split(separator: ",").compactMap { pair -> (UUID, Metric)? in
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), let metric = Metric(rawValue: String(parts[1])) else { return nil }
            return (id, metric)
        }, uniquingKeysWith: { _, last in last })
    }
}

// MARK: Compared lifts

struct ComparedLift {
    let slot: Int
    let exercise: Exercise
    let on: Bool
}

let compareLimit = 6

extension ProgressView {
    private var compareMeasures: [Metric] { CompareCard.measures + (store.data.bodyWeights.isEmpty ? [] : [.bodyWeightRatio]) }
    private var compareMeasure: Metric { compareMeasures.contains(savedCompareMeasure) ? savedCompareMeasure : .estimatedMax }

    private func compareCard(_ history: ProgressHistory) -> some View {
        let lifts = comparedLifts(history)
        return CompareCard(measures: compareMeasures, lifts: lifts, choices: history.lifts, tracks: history.liftTracks(lifts, metric: compareMeasure, range: liftRange),
                           unit: store.data.settings.unit, full: slots.compactMap { $0 }.count >= compareLimit,
                           measure: Binding(get: { compareMeasure }, set: { value in withAnimation(.snappy(duration: 0.35)) { savedCompareMeasure = value } }), range: $liftRange,
                           setCompared: setCompared, toggleShown: toggleShown, showOne: { withAnimation(.snappy(duration: 0.35)) { comparing = false } })
            // A restore gives exercises new identities; start again from the defaults when none of the lifts remain.
            .onChange(of: history.lifts.map(\.id), initial: true) { _, _ in chooseLifts(history) }
    }

    private var slots: [UUID?] {
        var ids = liftSlots.split(separator: ",", omittingEmptySubsequences: false).map { UUID(uuidString: String($0)) }
        while ids.count < compareLimit { ids.append(nil) }
        return Array(ids.prefix(compareLimit))
    }
    private var hiddenIDs: Set<UUID> { Set(hiddenLifts.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }
    private func save(_ slots: [UUID?], hidden: Set<UUID>) {
        liftSlots = slots.map { $0?.uuidString ?? "" }.joined(separator: ",")
        hiddenLifts = hidden.filter { slots.contains($0) }.map(\.uuidString).joined(separator: ",")
    }

    /// The compared lifts logged in the current program filter, in slot order.
    private func comparedLifts(_ history: ProgressHistory) -> [ComparedLift] {
        let hidden = hiddenIDs
        return slots.enumerated().compactMap { slot, id in
            guard let id, let exercise = history.lifts.first(where: { $0.id == id }) else { return nil }
            return ComparedLift(slot: slot, exercise: exercise, on: !hidden.contains(id))
        }
    }

    /// First use, or after a restore left none of the compared lifts: the six lifts logged in the most sessions
    /// (the main lifts, not one day's accessories), the most recent first among equals, with four switched on.
    /// Slots the lifter emptied on purpose stay empty.
    private func chooseLifts(_ history: ProgressHistory) {
        let ids = slots.compactMap { $0 }
        guard liftSlots.isEmpty || (!ids.isEmpty && !ids.contains(where: { store.data.exercise($0) != nil })) else { return }
        var count: [UUID: Int] = [:], last: [UUID: Date] = [:]
        for session in history.data.sessions {
            for item in Set(session.exercises.filter(\.hasLoggedWork).map(\.exerciseID)) {
                count[item, default: 0] += 1
                last[item] = max(last[item] ?? .distantPast, session.startedAt)
            }
        }
        let chosen = history.lifts.sorted {
            count[$0.id, default: 0] != count[$1.id, default: 0] ? count[$0.id, default: 0] > count[$1.id, default: 0] : (last[$0.id] ?? .distantPast) > (last[$1.id] ?? .distantPast)
        }.prefix(compareLimit).map(\.id)
        guard !chosen.isEmpty else { return }
        save(chosen.map(Optional.some), hidden: Set(chosen.dropFirst(4)))
    }

    private func setCompared(_ id: UUID, _ compared: Bool) {
        var current = slots
        var hidden = hiddenIDs
        if compared {
            guard !current.contains(id), let empty = current.firstIndex(where: { $0 == nil }) else { return }
            current[empty] = id; hidden.remove(id)
        } else if let index = current.firstIndex(of: id) {
            current[index] = nil
        }
        withAnimation(.snappy(duration: 0.35)) { save(current, hidden: hidden) }
    }

    private func toggleShown(_ id: UUID) {
        var hidden = hiddenIDs
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
        withAnimation(.snappy(duration: 0.35)) { save(slots, hidden: hidden) }
    }
}

/// Exercises left out of Progress's lift list and chart, with a way to show each again.
struct HiddenExercisesView: View {
    @EnvironmentObject var store: AppStore
    let programID: UUID?
    private var exercises: [Exercise] { ProgressHistory.current(store.data, programID: programID).exercises.filter { $0.hiddenFromProgress == true } }
    var body: some View {
        ThemedForm {
            Section {
                if exercises.isEmpty { Text("No hidden exercises").foregroundStyle(.secondary) }
                ForEach(exercises) { exercise in
                    HStack {
                        Text(exercise.name)
                        Spacer()
                        Button("Show") { withAnimation(.snappy(duration: 0.35)) { store.setHiddenFromProgress(exercise.id, false) } }.buttonStyle(.borderless).accessibilityLabel("Show \(exercise.name) in Progress")
                    }
                }
            }
        }
        .formStyle(.grouped).navigationTitle("Hidden Exercises").inlineTitle()
    }
}

enum ProgressRange: Int, CaseIterable, Identifiable {
    case month = 30, quarter = 90, year = 365, all = 0
    var id: Int { rawValue }
    var title: String {
        switch self { case .month: return "1M"; case .quarter: return "3M"; case .year: return "1Y"; case .all: return "All" }
    }
    var spokenTitle: String {
        switch self { case .month: return "1 month"; case .quarter: return "3 months"; case .year: return "1 year"; case .all: return "All" }
    }
    /// From the start of the day, so a range holds whole days.
    var since: Date {
        self == .all ? .distantPast : Calendar.current.date(byAdding: .day, value: -rawValue, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
    }
}

private enum ProgressMode: String, CaseIterable, Identifiable {
    case exercises = "Exercises", muscles = "Muscles", cardio = "Cardio", body = "Body Weight"
    var id: Self { self }
    /// Body Weight reads Body; the stored value keeps its name, so a kept choice survives.
    var title: String { self == .body ? "Body" : rawValue }
    /// The gestures taught in the line above the view, in the order they are taught. Cardio has none.
    var hints: [GestureHint] {
        switch self {
        case .exercises: return [.goal]
        case .muscles: return [.target, .muscleSwipe]
        case .cardio: return []
        case .body: return [.bodyGoal]
        }
    }
}

/// The range of a Progress chart, the same control on every card: the range showing, opening 1M, 3M, 1Y, and All.
/// Each card keeps its own range.
struct RangeMenu: View {
    @Environment(\.palette) private var palette
    @Binding var range: ProgressRange
    var body: some View {
        Menu {
            Picker("Range", selection: $range.animatedSet()) { ForEach(ProgressRange.allCases) { Text($0.title).tag($0) } }
        } label: {
            HStack(spacing: 5) {
                Text(range.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(Color.secondary)
            }
            .padding(.horizontal, 14).frame(minWidth: 64, minHeight: 36).background(palette.field, in: Capsule())
            // A 44-point hit area around the 36-point capsule, taking no extra room.
            .padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
        }
        .compactMenu()
        .accessibilityLabel("Range").accessibilityValue(range.spokenTitle).accessibilityIdentifier("progress.range")
    }
}

/// A logged exercise's completed sets past the warm-ups (or the warm-ups, when nothing else was done), with
/// matching sets grouped: "3 × 8 · 190 lb".
func loggedExerciseSummary(_ exercise: SessionExercise, unit: WeightUnit) -> String {
    let completed = exercise.sets.filter { $0.completedAt != nil }
    let working = completed.filter { $0.plan.kind != .warmup }
    let sets = working.isEmpty ? completed : working
    guard !sets.isEmpty else { return "0 sets" }
    var groups: [[LoggedSet]] = []
    for set in sets {
        if let last = groups.last?.last,
           last.weight == set.weight, last.repCount == set.repCount, last.seconds == set.seconds,
           last.meters == set.meters, last.rpe == set.rpe, last.plan.kind == set.plan.kind,
           (set.reps != nil || last.plan.repTarget == set.plan.repTarget) {
            groups[groups.count - 1].append(set)
        } else { groups.append([set]) }
    }
    return groups.map { group in
        guard let set = group.first else { return "" }
        var parts: [String] = []
        // Sets done without a count read as sets: "2 sets · 135 lb".
        if let count = loggedRepsText(set), count != "–" { parts.append("\(group.count) × \(count)") }
        else if group.count > 1 || (set.seconds == nil && set.meters == nil && set.weight == nil) { parts.append(counted(group.count, "set")) }
        if let weight = set.weight, let load = loadText(weight, mode: exercise.mode, unit: unit), load != "BW" { parts.append("\(load) \(unit.rawValue)") }
        if let seconds = set.seconds { parts.append(clockText(seconds)) }
        if let meters = set.meters { parts.append(distanceText(meters)) }
        if let rpe = set.rpe { parts.append("RPE \(number(rpe))") }
        switch set.plan.kind {
        case .working: break
        case .warmup: parts.append("Warm-up")
        case .drop: parts.append("Drop")
        case .myoActivation: parts.append("Activation")
        case .myoMini: parts.append("Mini-set")
        case .failure: parts.append("Failure")
        }
        return parts.joined(separator: " · ")
    }.joined(separator: "\n")
}
