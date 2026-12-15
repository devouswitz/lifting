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
        .padding(.horizontal, 16).padding(.vertical, 4)
        .background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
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

private let compareLimit = 6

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
            for item in Set(session.exercises.filter { $0.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup } }.map(\.exerciseID)) {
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

/// Several lifts on one chart, each in its slot's color. The legend switches each line on and off.
private struct CompareCard: View {
    @Environment(\.colorScheme) private var scheme
    static let measures: [Metric] = [.estimatedMax, .weight, .volume]
    /// The measures offered: `measures`, and the body weight ratio once there are weigh-ins.
    let measures: [Metric]
    let lifts: [ComparedLift]
    /// The lifts in the menu, A to Z.
    let choices: [Exercise]
    let tracks: [ProgressTrack]
    let unit: WeightUnit
    /// Six lifts are compared; another can be added once one is removed.
    let full: Bool
    @Binding var measure: Metric
    @Binding var range: ProgressRange
    let setCompared: (UUID, Bool) -> Void
    let toggleShown: (UUID) -> Void
    let showOne: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) { liftsMenu; Spacer(minLength: 0); measureMenu }
                VStack(alignment: .leading, spacing: 8) { liftsMenu; measureMenu }
            }
            ProgressLineChart(tracks: tracks, metric: measure, unit: unit, height: 270, showsLegend: false, labelsLineEnds: true, emptyText: emptyText)
            legend
            RangeMenu(range: $range)
        }
        .card(padding: 16)
    }

    private var emptyText: String {
        if lifts.isEmpty { return "No lifts chosen." }
        return lifts.contains(where: \.on) ? "No logged values in this range." : "No lifts shown."
    }

    private var liftsMenu: some View {
        let compared = Set(lifts.map(\.exercise.id))
        return Menu {
            Button("One Lift at a Time", systemImage: "chart.xyaxis.line", action: showOne)
                .accessibilityIdentifier("progress.oneLift")
            Section("Compare up to \(compareLimit) lifts") {
                ForEach(choices) { lift in
                    Toggle(lift.name, isOn: Binding(get: { compared.contains(lift.id) }, set: { setCompared(lift.id, $0) }))
                        .disabled(full && !compared.contains(lift.id))
                        #if os(iOS)
                        .menuActionDismissBehavior(.disabled)
                        #endif
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lifts.isEmpty ? "Choose lifts" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
                    .font(.title3.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1).contentTransition(.numericText())
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
        }
        .compactMenu()
        .accessibilityLabel("Compared lifts")
        .accessibilityValue(lifts.isEmpty ? "None" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
        .accessibilityIdentifier("progress.lifts")
    }

    private var measureMenu: some View {
        Menu { Picker("Measure", selection: $measure) { ForEach(measures) { Text($0.title).tag($0) } } } label: {
            HStack(spacing: 4) {
                Text(measure == .estimatedMax ? "Est. 1RM" : measure.title)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.subheadline).foregroundStyle(Color.secondary).fixedSize()
        }
        .compactMenu()
        .accessibilityLabel("Measure").accessibilityValue(measure.title).accessibilityIdentifier("progress.measure")
    }

    /// The legend doubles as the switch for each compared lift.
    private var legend: some View {
        let showsLightDays = tracks.contains { track in track.points.contains { track.light.contains($0.id) } }
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 2) {
            ForEach(lifts, id: \.exercise.id) { lift in
                let color = progressColor(lift.slot, scheme: scheme)
                Button { toggleShown(lift.exercise.id) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(lift.on ? color : .clear).overlay(Circle().strokeBorder(lift.on ? color : Color.secondary.opacity(0.6), lineWidth: 1.5)).frame(width: 9, height: 9)
                        Text(lift.exercise.name).font(.footnote).foregroundStyle(lift.on ? Color.primary : Color.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lift.exercise.name).accessibilityValue(lift.on ? "Shown" : "Hidden").accessibilityHint("Shows or hides this lift on the chart")
            }
            if showsLightDays {
                HStack(spacing: 7) {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("Light day").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

/// One lift at a time: its latest value, the change over the range, and its chart.
private struct LiftCard: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let lift: Exercise
    /// The lifts in the menu, A to Z.
    let lifts: [Exercise]
    let history: ProgressHistory
    let unit: WeightUnit
    let programID: UUID?
    @Binding var liftID: UUID
    @Binding var measure: Metric
    @Binding var range: ProgressRange
    /// Switches the card to several lifts on one chart; nil on the lift's own screen.
    var compare: (() -> Void)? = nil
    /// One day's plan of the lift; nil is all of them.
    var variantID: UUID? = nil
    /// The lift over all programs, which decides its best, as History's records do.
    var allTime: LiftSeries? = nil
    /// On the lift's own screen the title is the lift, so the card has no lift menu and no Details.
    var standalone = false
    /// The goal sheet, from a hold on the figure or the chart.
    @State private var goalRequest: GoalRequest?

    var body: some View {
        let series = history.series(lift.id, variantID: variantID, metric: measure)
        let points = series.points(since: range.since)
        VStack(alignment: .leading, spacing: 16) {
            if standalone {
                figureRow(series)
                figures(series, points: points).padding(.top, -12)
            } else {
                liftMenu
                VStack(alignment: .leading, spacing: 4) {
                    // The measure's name sits beside the figure it names; tapping the figure moves to the next measure.
                    figureRow(series)
                    figures(series, points: points)
                }
            }
            // One chart for every lift, plan, measure, and range, so Charts moves its marks from one to the next.
            LiftChart(lift: lift, series: series, points: points, allTimeBest: allTimeBest(series), range: range, unit: unit,
                      sessions: history.data(for: lift.id).sessions, variantID: variantID, goal: lift.goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil })
                .longPress(goalAction, teaches: .goal, perform: requestGoal)
            HStack(spacing: 8) {
                RangeMenu(range: $range)
                Spacer(minLength: 8)
                if !standalone { details }
            }
        }
        .card(padding: 16)
        .sheet(item: $goalRequest) { LiftGoalSheet(request: $0).environmentObject(store) }
    }

    private var goalAction: String { lift.goal == nil ? "Set Goal" : "Edit Goal" }
    /// Opens the goal sheet on the goal's measure, or on the card's when there is none.
    private func requestGoal() { goalRequest = GoalRequest(id: lift.id, measure: lift.goal?.metric ?? measure) }

    /// The change over the range, and under it the lift's goal.
    private func figures(_ series: LiftSeries, points: [ProgressPoint]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            summary(series, points: points).contentTransition(.numericText())
            if let goal = lift.goal, let metric = goal.metric { goalLine(goal, metric: metric) }
        }
        .font(.subheadline)
    }

    /// "Goal 315 lb · 20 lb to go" from the best across all programs, or "reached" once it is met. A goal on another
    /// measure than the card's starts with that measure's name.
    private func goalLine(_ goal: LiftGoal, metric: Metric) -> some View {
        let target = goal.shown(in: unit)
        let name = metric == measure ? "Goal" : "\(metric == .estimatedMax ? "Est. 1RM" : metric.title) goal"
        let best = goalBest(ProgressHistory.current(store.data).series(lift.id, metric: metric))
        return GoalLine(title: "\(name) \(measureText(target, metric: metric, unit: unit))",
                        progress: best.map { GoalProgress(goal: target, best: $0, lowerIsBetter: metric.lowerIsBetter) },
                        left: { measureFigure($0, metric: metric) == "0" ? nil : measureText($0, metric: metric, unit: unit) })
            .accessibilityIdentifier("progress.goal")
    }

    private var liftMenu: some View {
        Menu {
            if let compare {
                Button("Compare Lifts", systemImage: "chart.line.uptrend.xyaxis", action: compare)
                    .accessibilityIdentifier("progress.compare")
                Divider()
            }
            Picker("Lift", selection: $liftID.animatedSet()) { ForEach(lifts) { Text($0.name).tag($0.id) } }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lift.name).font(.title3.weight(.semibold)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
        }
        .compactMenu()
        .accessibilityLabel("Lift").accessibilityValue(lift.name).accessibilityIdentifier("progress.lift")
    }

    /// The figure with its measure's menu beside it. At accessibility text sizes the menu goes under the figure, so
    /// the figure has the card's width.
    private func figureRow(_ series: LiftSeries) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return layout {
            latest(series).longPress(goalAction, teaches: .goal, perform: requestGoal)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
            measureMenu
        }
    }

    @ViewBuilder private var measureMenu: some View {
        let measures = history.measures(for: lift)
        let label = HStack(spacing: 4) {
            Text(measure == .estimatedMax ? "Est. 1RM" : measure.title)
            if measures.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)) }
        }
        // Under the figure at accessibility sizes, a long name wraps rather than running past the card.
        .font(.subheadline).foregroundStyle(Color.secondary).fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
        if measures.count > 1 {
            Menu { Picker("Measure", selection: $measure.animatedSet()) { ForEach(measures) { Text($0.title).tag($0) } } } label: { label }
                .compactMenu()
                .accessibilityLabel("Measure").accessibilityValue(measure.title).accessibilityIdentifier("progress.measure")
        } else {
            label
        }
    }

    /// The latest regular session's value: "234 lb", "12 reps". With more than one measure to show, a tap moves to
    /// the next one; the measure menu beside it names the measure and chooses one directly.
    @ViewBuilder private func latest(_ series: LiftSeries) -> some View {
        let measures = history.measures(for: lift)
        let value = series.latest.map { measureText($0.value, metric: measure, unit: unit) } ?? "None"
        let figure = HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let latest = series.latest {
                Text(measureFigure(latest.value, metric: measure)).font(.figure(34)).foregroundStyle(Color.primary).contentTransition(.numericText())
                Text(measureUnit(latest.value, metric: measure, unit: unit)).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            } else {
                Text("–").font(.figure(34)).foregroundStyle(.secondary)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.6)
        if measures.count > 1 {
            Button {
                let index = measures.firstIndex(of: measure) ?? -1
                withAnimation(.snappy) { measure = measures[(index + 1) % measures.count] }
            } label: {
                // At least 44 points to tap, taking no extra room.
                figure.padding(.vertical, 4).contentShape(Rectangle()).padding(.vertical, -4)
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: measure) { _, _ in store.data.settings.haptics }
            .accessibilityLabel("Latest \(measure.title)").accessibilityValue(value)
            .accessibilityHint("Shows the next measure").accessibilityIdentifier("progress.latest")
        } else {
            figure.accessibilityElement(children: .ignore)
                .accessibilityLabel("Latest \(measure.title)").accessibilityValue(value)
        }
    }

    /// The change over the range, "+12 lb in 3 months", then "· best ever" when the latest is the best.
    private func summary(_ series: LiftSeries, points: [ProgressPoint]) -> Text {
        let first = points.first { !series.light.contains($0.id) }?.date
        let phrase = rangePhrase(range, from: first)
        let lead: Text
        if let change = TrainingData.change(points, light: series.light) {
            if let text = changeText(change, metric: measure, unit: unit) {
                lead = Text("\(text) \(phrase)").foregroundStyle(isUp(change, metric: measure) ? palette.completed : Color.secondary)
            } else {
                lead = Text("No change \(phrase)").foregroundStyle(Color.secondary)
            }
        } else if points.isEmpty {
            // The lift's own last workout, which the measure may have no value for.
            let last = variantID == nil ? history.latestSession(lift.id) : history.data(for: lift.id).liftSessions(exerciseID: lift.id, variantID: variantID).last
            lead = Text(last.map { "Last trained \(shortDate($0.date))" } ?? "").foregroundStyle(Color.secondary)
        } else {
            lead = Text(points.count == 1 ? "One session \(phrase)" : "Too few sessions to compare").foregroundStyle(Color.secondary)
        }
        guard let best = allTimeBest(series) else { return lead }
        if best.id == series.latest?.id { return Text("\(lead)\(Text(" · best ever").foregroundStyle(palette.best))") }
        return Text("\(lead)\(Text(" · best \(measureText(best.value, metric: measure, unit: unit))").foregroundStyle(palette.best))")
    }

    /// The best across all programs when the card has them, as History's records judge it.
    private func allTimeBest(_ series: LiftSeries) -> ProgressPoint? { (allTime ?? series).best }

    private var details: some View {
        NavigationLink { ExerciseProgress(exerciseID: lift.id, programID: programID) } label: {
            HStack(spacing: 3) {
                Text("Details")
                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.medium)).foregroundStyle(palette.action)
            .frame(minHeight: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("progress.details")
    }
}

/// A lift's measure over the range: a line through its regular sessions with a light fill under it, light days
/// as hollow points off the line, and its all-time best as a dot in the Best color. Tapping or sliding shows a
/// session's sets.
private struct LiftChart: View {
    @Environment(\.palette) private var palette
    let lift: Exercise
    let series: LiftSeries
    /// The range's points, oldest first.
    let points: [ProgressPoint]
    /// The best that `LiftCard` names, drawn in the Best color when it is one of `points`.
    let allTimeBest: ProgressPoint?
    let range: ProgressRange
    let unit: WeightUnit
    /// The lift's sessions in scope, for a selected session's sets.
    let sessions: [Session]
    /// The plan charted, whose sets a selected session lists; nil is all of them.
    let variantID: UUID?
    /// The lift's goal in this measure, as shown.
    var goal: Double? = nil
    @State private var selectedDate: Date?
    private static let height: CGFloat = 200

    private var regular: [ProgressPoint] { points.filter { !series.light.contains($0.id) } }
    private var light: [ProgressPoint] { points.filter { series.light.contains($0.id) } }
    /// The all-time best, when it falls in the range.
    private var best: ProgressPoint? { allTimeBest.flatMap { best in points.contains { $0.id == best.id } ? best : nil } }
    private var selected: ProgressPoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
    /// The axis's length, which picks its date labels: the range, or across all of history the drawn axis, which
    /// runs on to today however long ago the lift was last trained.
    private var span: TimeInterval {
        range == .all ? dateDomain.upperBound.timeIntervalSince(dateDomain.lowerBound) : Double(range.rawValue) * 86_400
    }
    private var dateDomain: ClosedRange<Date> {
        let end = max(Date.now, points.last?.date ?? .now)
        let start = range == .all ? points.first?.date ?? end : range.since
        let padding = max(end.timeIntervalSince(start) * 0.03, 43_200)
        return start.addingTimeInterval(-padding)...end.addingTimeInterval(padding)
    }
    private var valueDomain: ClosedRange<Double> {
        // The goal is in range too, so its line shows however far off it is.
        let values = points.map(\.value) + [goal].compactMap { $0 }
        let low = values.min() ?? 0, high = values.max() ?? 1
        // At least a pound, kilogram, or rep of room either side; a body weight ratio moves in hundredths.
        let padding = max((high - low) * 0.2, max(abs(high) * 0.05, series.metric == .bodyWeightRatio ? 0.05 : 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...(high + padding)
    }

    var body: some View {
        Group {
            if points.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.xyaxis.line").font(.title)
                    Text("No logged values in this range.").font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: Self.height)
            } else {
                chart
            }
        }
        // A selection belongs to the lift and range it was made in.
        .onChange(of: [lift.id] + points.map(\.id)) { _, _ in selectedDate = nil }
    }

    private var chart: some View {
        let domain = valueDomain
        let selection = selected
        return Chart {
            if let goal { goalRule(goal, label: measureFigure(goal, metric: series.metric), color: palette.best, in: domain) }
            ForEach(regular) { point in
                area(point, base: domain.lowerBound)
                line(point)
            }
            ForEach(light) { point in
                dot(point) { Circle().strokeBorder(palette.action, lineWidth: 1.5).background(Circle().fill(palette.card)).frame(width: 8, height: 8) }
            }
            // A single session has no line to sit on.
            if regular.count == 1, let only = regular.first {
                dot(only) { Circle().fill(palette.action).frame(width: 8, height: 8) }
            }
            if let best {
                dot(best) { Circle().fill(palette.best).frame(width: 7, height: 7).padding(2).background(Circle().fill(palette.card)) }
            }
            if let selection {
                RuleMark(x: .value("Date", selection.date))
                    .foregroundStyle(Color.secondary.opacity(0.4))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                dot(selection) { Circle().fill(palette.action).frame(width: 10, height: 10).padding(2).background(Circle().fill(palette.card)) }
                    // Below a point in the top half and above one in the bottom half, so it never covers the point.
                    .annotation(position: selection.value > (domain.lowerBound + domain.upperBound) / 2 ? .bottom : .top, spacing: 8,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) { readout(selection) }
            }
        }
        .chartXScale(domain: dateDomain)
        .chartYScale(domain: domain)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisValueLabel(format: axisDateFormat(span: span))
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let value = mark.as(Double.self) { Text(axisText(value)) } }
            }
        }
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: Self.height)
        .accessibilityLabel("\(lift.name), \(series.metric.title) by date")
        .accessibilityIdentifier("progress.chart")
    }

    private func area(_ point: ProgressPoint, base: Double) -> some ChartContent {
        AreaMark(x: .value("Date", point.date), yStart: .value("Base", base), yEnd: .value(series.metric.title, point.value))
            // Monotone, so the curve never rises past a session that was actually lifted.
            .interpolationMethod(.monotone)
            .foregroundStyle(LinearGradient(colors: [palette.action.opacity(0.2), palette.action.opacity(0.02)], startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }

    private func line(_ point: ProgressPoint) -> some ChartContent {
        LineMark(x: .value("Date", point.date), y: .value(series.metric.title, point.value))
            .interpolationMethod(.monotone)
            .foregroundStyle(palette.action)
            .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
    }

    private func dot<Symbol: View>(_ point: ProgressPoint, @ViewBuilder symbol: () -> Symbol) -> some ChartContent {
        PointMark(x: .value("Date", point.date), y: .value(series.metric.title, point.value)).symbol(symbol: symbol)
    }

    /// The session's value, date, and sets: "238 lb", "Nov 20", "225 × 5, 5, 5".
    private func readout(_ point: ProgressPoint) -> some View {
        // The sets logged as the lift's type now, the ones the point was drawn from (`TrainingData.measuredMode`).
        let items = sessions.first { $0.id == point.id }?.exercises.filter { item in
            item.logs(lift.id, variantID: variantID, as: lift.mode) && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
        } ?? []
        return VStack(alignment: .leading, spacing: 2) {
            Text(measureText(point.value, metric: series.metric, unit: unit)).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(series.light.contains(point.id) ? "\(shortDate(point.date)) · light day" : shortDate(point.date)).font(.caption).foregroundStyle(.secondary)
            ForEach(items) { item in Text(setsText(item, unit: unit)).font(.caption).monospacedDigit() }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(palette.field, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("progress.selection")
    }

    private func axisText(_ value: Double) -> String { axisFigure(value, metric: series.metric) }
}

/// Volume reads in thousands on an axis: "12k".
private func axisFigure(_ value: Double, metric: Metric) -> String {
    if metric == .bodyWeightRatio { return number(value, decimals: 2) }
    guard metric == .volume, abs(value) >= 1000 else { return number(value) }
    return "\(number(value / 1000, decimals: abs(value) >= 10_000 ? 0 : 1))k"
}

/// One lift's values for one measure: a point per workout across all its tracks, oldest first, in the app's unit.
struct LiftSeries {
    let metric: Metric
    let points: [ProgressPoint]
    /// Deloads and light days: drawn off the line, and left out of the latest value, the best, and the change.
    let light: Set<UUID>
    /// The latest regular session.
    let latest: ProgressPoint?
    /// The best regular session, once there are two to compare.
    let best: ProgressPoint?

    init(metric: Metric, points: [ProgressPoint], light: Set<UUID>) {
        self.metric = metric; self.points = points; self.light = light
        let regular = points.filter { !light.contains($0.id) }
        latest = regular.last
        best = regular.count >= 2 ? TrainingData.bestPoint(regular) : nil
    }

    func points(since: Date) -> [ProgressPoint] { points.filter { $0.date >= since } }
}

/// A measure's figure: estimates whole, weights as on the keypad, volume grouped by thousands, reps as logged.
private func measureFigure(_ value: Double, metric: Metric) -> String {
    switch metric {
    case .weight: return weightNumber(value)
    case .estimatedMax: return number(value, decimals: 0)
    case .bodyWeightRatio: return number(value, decimals: 2)
    case .volume: return grouped(value)
    case .topReps: return repsText(value)
    default: return number(value)
    }
}

private func measureUnit(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .topReps ? (value == 1 ? "rep" : "reps") : metric == .bodyWeightRatio ? "× body weight" : unit.rawValue
}

/// "234 lb", "12,400 lb", "12 reps", "1.42×".
private func measureText(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .bodyWeightRatio ? "\(measureFigure(value, metric: metric))×" : "\(measureFigure(value, metric: metric)) \(measureUnit(value, metric: metric, unit: unit))"
}

/// "+12 lb", "−2.5 kg", "+2 reps"; nil when the change rounds to nothing.
private func changeText(_ change: Double, metric: Metric, unit: WeightUnit) -> String? {
    guard measureFigure(abs(change), metric: metric) != "0" else { return nil }
    return "\(change > 0 ? "+" : "−")\(measureText(abs(change), metric: metric, unit: unit))"
}

/// Up once rounded as it is shown.
private func isUp(_ change: Double, metric: Metric) -> Bool { change > 0 && measureFigure(change, metric: metric) != "0" }

/// "in 3 months", or across all of history "since Mar 2024".
private func rangePhrase(_ range: ProgressRange, from first: Date?) -> String {
    switch range {
    case .month: return "in a month"
    case .quarter: return "in 3 months"
    case .year: return "in a year"
    case .all: return first.map { "since \($0.formatted(.dateTime.month(.abbreviated).year()))" } ?? "so far"
    }
}

/// "Dec 3", with the year when it is not this year: "Dec 3, 2025".
private func shortDate(_ date: Date) -> String {
    Calendar.current.isDate(date, equalTo: .now, toGranularity: .year)
        ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
}

// MARK: Goals

/// A lift whose goal is being set, and the measure its sheet opens on: the goal's, or the chart's.
struct GoalRequest: Identifiable {
    let id: UUID
    let measure: Metric
}

/// The best so far toward a goal: of the regular sessions, or of every session when all were light.
private func goalBest(_ series: LiftSeries) -> Double? {
    let regular = series.points.filter { !series.light.contains($0.id) }
    let values = (regular.isEmpty ? series.points : regular).map(\.value)
    return series.metric.lowerIsBetter ? values.min() : values.max()
}

/// A goal across a chart: a dashed line with its figure above the trailing end, or below it near the top.
func goalRule(_ value: Double, label: String, color: Color, in domain: ClosedRange<Double>) -> some ChartContent {
    let high = value > domain.lowerBound + (domain.upperBound - domain.lowerBound) * 0.85
    return RuleMark(y: .value("Goal", value))
        .foregroundStyle(color.opacity(0.85))
        .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        .annotation(position: high ? .bottom : .top, alignment: .trailing, spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .accessibilityLabel("Goal").accessibilityValue(label)
}

/// A lift's one goal: its measure, its value on the keypad in the lifter's unit, and Remove Goal.
private struct LiftGoalSheet: View {
    @EnvironmentObject private var store: AppStore
    let request: GoalRequest
    @State private var measure: Metric
    init(request: GoalRequest) {
        self.request = request
        _measure = State(initialValue: request.measure)
    }

    private var exercise: Exercise? { store.data.exercise(request.id) }
    private var unit: WeightUnit { store.data.unit(for: request.id) }
    /// The measures the lift's card offers, with the goal's and the one the sheet opened on.
    private var measures: [Metric] {
        guard let exercise else { return [measure] }
        var offered = ProgressHistory.current(store.data).measures(for: exercise)
        for kept in [exercise.goal?.metric, request.measure].compactMap({ $0 }) where !offered.contains(kept) { offered.append(kept) }
        return offered
    }

    var body: some View {
        let goal = exercise?.goal
        let shown = goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil }
        GoalSheet(title: exercise?.name ?? "Goal", hasGoal: goal != nil, remove: { _ = store.perform { try $0.setGoal(nil, exerciseID: request.id) } }) {
            Picker("Measure", selection: $measure) { ForEach(measures) { Text($0.title).tag($0) } }
                .accessibilityIdentifier("goal.measure")
            GoalValueRow(value: shown.map { measureText($0, metric: measure, unit: unit) }, edit: edit)
        }
    }

    /// The goal in the chosen measure. Clearing it takes the goal away only when the goal is in that measure.
    private func edit() -> NumericEdit {
        let store = self.store, measure = self.measure, unit = self.unit, id = request.id
        let current = exercise?.goal.flatMap { $0.metric == measure ? $0.shown(in: unit) : nil }
        // Assistance on a bodyweight lift is a negative load.
        let signed = measure == .weight && exercise?.mode == .bodyweight
        let step: Double, maximum: Double
        switch measure {
        case .volume: step = unit == .kg ? 250 : 500; maximum = 1_000_000
        case .topReps: step = 1; maximum = 10_000
        case .bodyWeightRatio: step = 0.05; maximum = 100
        default: step = unit == .kg ? 2.5 : 5; maximum = 10_000
        }
        // The step keys start from the best so far, on the step.
        let best = goalBest(ProgressHistory.current(store.data).series(id, metric: measure)).map { ($0 / step).rounded() * step }
        return NumericEdit(title: "Goal", context: exercise?.name, value: current, base: best, step: step, maximum: maximum,
                           integer: measure == .topReps, format: signed ? .signed : .number) { value in
            let goal = value.map { LiftGoal(metric: measure, shown: $0, unit: unit) }
            guard goal != nil || store.data.exercise(id)?.goal?.metric == measure else { return true }
            return withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.setGoal(goal, exerciseID: id) } }
        }
    }
}

/// A goal under the figures it is judged on: "Goal 315 lb · 20 lb to go", or "reached" once the best so far is at it
/// or past it.
struct GoalLine: View {
    @Environment(\.palette) private var palette
    /// "Goal 315 lb", "Est. 1RM goal 315 lb".
    let title: String
    /// Nil before there is anything to judge it on.
    let progress: GoalProgress?
    /// What is left as shown, "20 lb"; nil when it rounds to nothing, which reads as reached, as the figures round.
    let left: (Double) -> String?
    var body: some View {
        let lead = Text(title).foregroundStyle(palette.best)
        let text: Text
        if case .remaining(let value)? = progress, let shown = left(value) {
            text = Text("\(lead)\(Text(" · \(shown) to go").foregroundStyle(Color.secondary))")
        } else if progress != nil {
            text = Text("\(lead)\(Text(" · reached").foregroundStyle(palette.completed))")
        } else {
            text = lead
        }
        return text.contentTransition(.numericText())
    }
}

/// A goal's sheet: what sets it, Remove Goal while there is one, and Done.
struct GoalSheet<Content: View>: View {
    let title: String
    let hasGoal: Bool
    let remove: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        NavigationStack {
            ThemedForm {
                Section { content }
                if hasGoal {
                    Section {
                        Button("Remove Goal", role: .destructive) { withAnimation(.snappy(duration: 0.35)) { remove() } }
                            .accessibilityIdentifier("goal.remove")
                    }
                }
            }
            .formStyle(.grouped).navigationTitle(title).inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("goal.done") } }
        }
        .presentationDetents([.medium, .large])
    }
}

/// A goal's value in a form row; a tap opens the keypad.
struct GoalValueRow: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    /// "315 lb"; nil is none.
    let value: String?
    let edit: () -> NumericEdit
    @State private var editing: NumericEdit?
    var body: some View {
        Button { editing = edit() } label: {
            LabeledContent("Goal") {
                Text(value ?? "None").monospacedDigit().foregroundStyle(value == nil ? Color.secondary : palette.best).contentTransition(.numericText())
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("goal.value")
        .sheet(item: $editing) { NumberEditor(edit: $0).environmentObject(store) }
    }
}

struct ExerciseProgress: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    let exerciseID: UUID
    let programID: UUID?
    /// The plan picked, kept even while it has no workouts here; what is charted is `ProgressHistory.shownPlan`.
    @State private var selectedVariant: UUID?
    @State private var metric = Metric.weight
    /// A cardio exercise's range. A lift shares the Progress card's measure and range, so its chart here is the
    /// card's chart.
    @AppStorage("progress.detailRange") private var cardioRange = ProgressRange.all
    private var liftMeasures = LiftMeasures()
    @AppStorage("progress.liftRange") private var liftRange = ProgressRange.quarter
    /// Results lists only the workouts with a note. Kept until it is changed, for every lift.
    @AppStorage("progress.detail.notesOnly") private var notesOnly = false
    @State private var variantEditor: Variant?
    @State private var editingExercise = false
    @State private var initialized = false

    init(exerciseID: UUID, initialVariantID: UUID? = nil, programID: UUID? = nil) {
        self.exerciseID = exerciseID; self.programID = programID
        _selectedVariant = State(initialValue: initialVariantID)
    }

    /// The plan, and a cardio exercise's measure, last picked here, so the screen opens the way it was left. A lift's
    /// measure is the Progress card's (`LiftMeasures`).
    private var metricKey: String { "progress.detail.metric.\(exerciseID.uuidString)" }
    private var trackKey: String { "progress.detail.track.\(exerciseID.uuidString)" }
    private var chosenMetric: Binding<Metric> {
        Binding(get: { metric }, set: { metric = $0; UserDefaults.standard.set($0.rawValue, forKey: metricKey) })
    }
    /// The picker's selection: the plan charted, or nil for all. A pick is remembered for this lift.
    private func chosenTrack(_ shown: UUID?) -> Binding<UUID?> {
        Binding(get: { shown }, set: { selectedVariant = $0; UserDefaults.standard.set($0?.uuidString, forKey: trackKey) })
    }

    private var exercise: Exercise? { store.data.exercise(exerciseID) }
    private var isLift: Bool { exercise.map { $0.mode != .cardio } ?? false }
    private var range: ProgressRange { isLift ? liftRange : cardioRange }
    private var variants: [Variant] { store.data.variants.filter { $0.exerciseID == exerciseID } }
    /// History over every program, which records and bests are judged on, as History's are.
    private var allPrograms: ProgressHistory { ProgressHistory.current(store.data) }

    private var unit: WeightUnit { store.data.unit(for: exerciseID) }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let plans = history.pickerPlans(exerciseID: exerciseID)
        let plan = history.shownPlan(selectedVariant, exerciseID: exerciseID)
        let logged = resultSessions(history, plan: plan)
        let noted = logged.filter { hasNote($0, plan: plan) }
        let sessions = notesOnly ? noted : logged
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isLift, let exercise {
                    liftCard(exercise, history: history, plans: plans, plan: plan)
                    records(exercise)
                } else {
                let tracks = history.tracks(exerciseID: exerciseID, variantID: plan, metric: metric, range: range)
                VStack(alignment: .leading, spacing: 16) {
                    if !plans.isEmpty {
                        trackPicker(plans, shown: plan)
                    }
                    HStack {
                        Picker("Metric", selection: chosenMetric.animatedSet()) {
                            ForEach(ProgressHistory.metrics(for: exercise?.mode ?? .strength)) { Text(metricTitle($0)).tag($0) }
                        }
                        .labelsHidden().pickerStyle(.menu).accessibilityIdentifier("progress.metric")
                        Spacer()
                        Text(progressUnit(metric, weightUnit: unit)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    RangeMenu(range: $cardioRange)
                    ProgressLineChart(tracks: tracks, metric: metric, unit: unit, height: 260, barMetrics: [.volume, .duration, .distance])
                    if !tracks.isEmpty {
                        Divider()
                        ProgressStatistics(tracks: tracks, metric: metric)
                    }
                }
                .card()
                }

                repRecords(plan: plan)
                cardioBests(history, plan: plan)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SectionTitle(title: "Results")
                    // Shown when a workout in the range has a note, or to switch the filter back off.
                    if !noted.isEmpty || notesOnly { notesChip }
                }
                LazyVStack(alignment: .leading, spacing: 16) {
                    if sessions.isEmpty { EmptyState(symbol: notesOnly ? "note.text" : "clock", text: notesOnly ? "No notes in this range." : "No logged sets in this range.", compact: true) }
                    ForEach(sessions) { session in
                        NavigationLink { SessionDetail(sessionID: session.id) } label: {
                            resultRow(session, history: history, plan: plan, namesPlans: !plans.isEmpty)
                        }
                        .buttonStyle(.plain)
                        if session.id != sessions.last?.id { Divider() }
                    }
                }
                .card()
            }
            .padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }
        .background(palette.background)
        .navigationTitle(exercise?.name ?? "Progress")
        .inlineTitle()
        .onAppear {
            guard !initialized else { return }
            initialized = true
            // A track opened from History wins; otherwise the one last picked for this lift.
            if selectedVariant == nil { selectedVariant = UserDefaults.standard.string(forKey: trackKey).flatMap(UUID.init(uuidString:)) }
            // A cardio exercise's measure: the one last picked, otherwise the first with values. A lift charts the card's.
            guard let exercise, exercise.mode == .cardio else { return }
            if let saved = UserDefaults.standard.string(forKey: metricKey).flatMap(Metric.init(rawValue:)), ProgressHistory.metrics(for: .cardio).contains(saved) {
                metric = saved
            } else {
                metric = history.preferredCardioMetric(for: exercise, variantID: history.shownPlan(selectedVariant, exerciseID: exerciseID))
            }
        }
        .toolbar {
            Menu {
                Button { editingExercise = true } label: { Label("Edit Exercise", systemImage: "pencil") }
                if exercise?.hiddenFromProgress == true { Button("Show in Progress", systemImage: "eye") { store.setHiddenFromProgress(exerciseID, false) } }
                else { Button("Hide from Progress", systemImage: "eye.slash") { store.setHiddenFromProgress(exerciseID, true) } }
                if !variants.isEmpty {
                    Menu("Plans") {
                        ForEach(variants) { variant in
                            Button(history.trackLabel(variant.id, fallback: variant.label)) { variantEditor = variant }
                        }
                    }
                }
            } label: { Image(systemName: "ellipsis") }
            .compactMenu()
            .accessibilityLabel("Exercise options")
        }
        .sheet(isPresented: $editingExercise) {
            ExerciseEditor(initialExercise: exercise) { value in
                store.perform { data in data.updateExercise(value) }
            }
            .sheetSize()
        }
        .sheet(item: $variantEditor) { SavedExerciseEditor(variantID: $0.id).environmentObject(store).sheetSize() }
    }

    /// The Progress card for this lift, without its lift menu, over the chosen day's plan.
    @ViewBuilder private func liftCard(_ lift: Exercise, history: ProgressHistory, plans: [ProgressPlan], plan: UUID?) -> some View {
        let measure = liftMeasures.measure(for: lift, in: history)
        VStack(alignment: .leading, spacing: 12) {
            if !plans.isEmpty { trackPicker(plans, shown: plan) }
            LiftCard(lift: lift, lifts: [], history: history, unit: unit, programID: programID, liftID: .constant(lift.id),
                     measure: Binding(get: { measure }, set: { liftMeasures.set($0, for: lift.id, in: store.data) }), range: $liftRange,
                     variantID: plan, allTime: allPrograms.series(lift.id, variantID: plan, metric: measure), standalone: true)
        }
    }

    /// The lift's bests, as History's records judge them; each opens the workout that set it.
    @ViewBuilder private func records(_ lift: Exercise) -> some View {
        let bests = allPrograms.liftBests(exerciseID)
        // The best estimated 1RM over body weight, once there is a weigh-in.
        let ratio = lift.mode == .strength ? allPrograms.series(exerciseID, metric: .bodyWeightRatio).points.max { $0.value < $1.value } : nil
        let rows: [(title: String, value: String, detail: String, sessionID: UUID)] = [
            bests.estimatedMax.map { ("Est. 1RM", measureText(unit.display($0.value), metric: .estimatedMax, unit: unit), setDetail($0), $0.sessionID) },
            ratio.map { ("Body weight ratio", measureText($0.value, metric: .bodyWeightRatio, unit: unit), ratioDetail($0), $0.id) },
            bests.weight.map { ($0.set?.mode == .bodyweight ? "Added weight" : "Top weight", "\(weightNumber(unit.display($0.value))) \(unit.rawValue)", setDetail($0), $0.sessionID) },
            bests.volume.map { ("Volume", "\(grouped(unit.display($0.value))) \(unit.rawValue)", "\($0.setCount) set\($0.setCount == 1 ? "" : "s") · \(shortDate($0.date))", $0.sessionID) },
            bests.reps.map { ("Most reps", repsText($0.value), setDetail($0), $0.sessionID) },
        ].compactMap { $0 }
        if !rows.isEmpty {
            SectionTitle(title: "Records")
            VStack(spacing: 0) {
                ForEach(rows, id: \.title) { row in
                    recordRow(row.title, value: row.value, detail: row.detail, sessionID: row.sessionID, best: row.title == "Est. 1RM")
                    if row.title != rows.last?.title { Divider() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
            .accessibilityIdentifier("progress.records")
        }
    }

    /// "At 182 lb · Nov 3": the body weight the ratio was taken at.
    private func ratioDetail(_ point: ProgressPoint) -> String {
        guard let session = store.data.sessions.first(where: { $0.id == point.id }), let body = store.data.ratioBodyWeight(session) else { return shortDate(point.date) }
        return "At \(number(unit.display(body))) \(unit.rawValue) · \(shortDate(point.date))"
    }

    /// The best's set as it was logged.
    private func setDetail(_ best: LiftBest) -> String {
        guard let set = best.set else { return shortDate(best.date) }
        return "\(setText(weight: set.weight, reps: set.reps, mode: set.mode, unit: unit)) · \(shortDate(best.date))"
    }

    private func recordRow(_ title: String, value: String, detail: String, sessionID: UUID, best: Bool = false) -> some View {
        NavigationLink { SessionDetail(sessionID: sessionID) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 8)
                Text(value).monospacedDigit().foregroundStyle(best ? palette.best : Color.primary).contentTransition(.numericText())
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 11).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The heaviest weight lifted for at least 1, 3, 5, 8, 10, and 12 reps, up to the most reps logged, across all
    /// programs as Records are; each opens its workout.
    @ViewBuilder private func repRecords(plan: UUID?) -> some View {
        let records = exercise?.mode == .strength ? allPrograms.data(for: exerciseID).repRecords(exerciseID: exerciseID, variantID: plan) : []
        if !records.isEmpty {
            SectionTitle(title: "Rep records")
            VStack(spacing: 0) {
                ForEach(records, id: \.reps) { record in
                    recordRow(record.reps == 1 ? "1 rep" : "\(record.reps) reps", value: "\(weightNumber(unit.display(record.weight))) \(unit.rawValue)",
                              detail: shortDate(record.date), sessionID: record.sessionID)
                    if record.reps != records.last?.reps { Divider() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        }
    }

    /// A cardio exercise's longest distance, longest time, and fastest pace, each with its session's date.
    @ViewBuilder private func cardioBests(_ history: ProgressHistory, plan: UUID?) -> some View {
        let efforts = exercise?.mode == .cardio ? history.data(for: exerciseID).cardioEfforts(exerciseID: exerciseID, variantID: plan) : []
        let bests: [(title: String, value: String, effort: CardioEffort)] = [
            efforts.filter { $0.meters > 0 }.max { $0.meters < $1.meters }.map { ("Longest", distanceText($0.meters), $0) },
            efforts.filter { $0.seconds > 0 }.max { $0.seconds < $1.seconds }.map { ("Longest time", clockText($0.seconds), $0) },
            efforts.filter { $0.pace != nil }.min { $0.pace! < $1.pace! }.map { ("Fastest pace", paceText($0.pace!), $0) },
        ].compactMap { $0 }
        if !bests.isEmpty {
            SectionTitle(title: "Bests")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(bests, id: \.title) { best in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(best.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Text(best.value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                        Text(best.effort.date.formatted(Calendar.current.isDate(best.effort.date, equalTo: .now, toGranularity: .year)
                                                        ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).year()))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    /// The day's plan charted, or all of them. A lift's plans are named in Plan Settings.
    @ViewBuilder private func trackPicker(_ plans: [ProgressPlan], shown: UUID?) -> some View {
        if plans.count <= 2 {
            Picker("Plan", selection: chosenTrack(shown).animatedSet()) {
                Text("All").tag(UUID?.none)
                ForEach(plans) { plan in Text(plan.label).tag(Optional(plan.id)) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("progress.track")
        } else {
            Picker("Plan", selection: chosenTrack(shown).animatedSet()) {
                Text("All plans").tag(UUID?.none)
                ForEach(plans) { plan in Text(plan.label).tag(Optional(plan.id)) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("progress.track")
        }
    }

    /// A workout with something written for this lift, or for the workout as a whole: what its row shows.
    private func hasNote(_ session: Session, plan: UUID?) -> Bool {
        func written(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return written(session.notes) || session.exercises.contains { item in
            item.exerciseID == exerciseID && (plan == nil || item.variantID == plan) && written(item.notes)
        }
    }

    /// Keeps Results to the workouts with a note. Filled in the Action color while it is on.
    private var notesChip: some View {
        Button { withAnimation(.snappy) { notesOnly.toggle() } } label: {
            Label("Notes", systemImage: "note.text").labelStyle(TightLabelStyle()).font(.subheadline.weight(.semibold))
                .foregroundStyle(notesOnly ? palette.on(.action) : Color.primary)
                .padding(.horizontal, 12).frame(minHeight: 30).background(notesOnly ? palette.action : palette.field, in: Capsule())
                // A 44-point hit area around the 30-point capsule, taking no extra room.
                .padding(.vertical, 7).contentShape(Rectangle()).padding(.vertical, -7)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Only workouts with a note").accessibilityAddTraits(notesOnly ? .isSelected : [])
        .accessibilityIdentifier("progress.notesOnly")
    }

    private func resultSessions(_ history: ProgressHistory, plan: UUID?) -> [Session] {
        history.data(for: exerciseID).sessions.filter { session in
            session.startedAt >= range.since && session.exercises.contains { item in
                item.exerciseID == exerciseID && (plan == nil || item.variantID == plan)
                    && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
            }
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    private func resultRow(_ session: Session, history: ProgressHistory, plan: UUID?, namesPlans: Bool) -> some View {
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if allPrograms.recordSessions(exerciseID).contains(session.id) { Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.best).accessibilityLabel("Record") }
                Text(session.startedAt, format: .dateTime.month(.abbreviated).day().year()).font(.headline)
                Spacer()
                Text(store.data.title(for: session)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            ForEach(session.exercises.filter { item in
                item.exerciseID == exerciseID && (plan == nil || item.variantID == plan)
                    && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
            }) { item in
                VStack(alignment: .leading, spacing: 5) {
                    if namesPlans { Text(history.trackLabel(item.variantID, fallback: item.label)).font(.caption.weight(.medium)).foregroundStyle(.secondary) }
                    Text(loggedExerciseSummary(item, unit: unit))
                        .font(.subheadline).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    if !item.notes.isEmpty { Text(item.notes).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            if !session.notes.isEmpty { Text(session.notes).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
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

/// A plan an exercise was logged with, named as its plan picker names it.
struct ProgressPlan: Identifiable {
    let id: UUID
    let label: String
}

struct ProgressTrack: Identifiable {
    let id: UUID
    let label: String
    let colorIndex: Int
    let points: [ProgressPoint]
    /// Deloads and light days: plotted, but off the line and out of the statistics.
    var light: Set<UUID> = []
    /// The points the statistics read. A range holding only light days reads those rather than zero.
    var regularPoints: [ProgressPoint] {
        let regular = points.filter { !light.contains($0.id) }
        return regular.isEmpty ? points : regular
    }
    var data: [ProgressChartDatum] {
        points.map { ProgressChartDatum(id: "\(id.uuidString)-\($0.id.uuidString)", sessionID: $0.id, trackID: id, date: $0.date, value: $0.value, light: light.contains($0.id)) }
    }
}

struct ProgressChartDatum: Identifiable {
    let id: String
    let sessionID: UUID
    let trackID: UUID
    let date: Date
    let value: Double
    let light: Bool
}

private struct ProgressLineChart: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let tracks: [ProgressTrack]
    let metric: Metric
    let unit: WeightUnit
    var height: CGFloat
    var showsLegend = true
    /// Labels each line's latest value at its end, for up to four lines.
    var labelsLineEnds = false
    /// Metrics drawn as bars: amounts per session (volume, time, distance) rather than levels that carry over.
    var barMetrics: Set<Metric> = []
    var emptyText = "No logged values in this range."
    @State private var selectedDate: Date?
    private var bars: Bool { barMetrics.contains(metric) }
    private var endLabels: Bool { labelsLineEnds && !bars && tracks.count <= 4 }

    private var data: [ProgressChartDatum] { tracks.flatMap(\.data) }
    private var selectedPoints: [ProgressChartDatum] {
        guard let selectedDate, let nearest = data.min(by: {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }) else { return [] }
        return data.filter { $0.sessionID == nearest.sessionID }
    }
    private var dateDomain: ClosedRange<Date> {
        let dates = data.map(\.date)
        let first = dates.min() ?? .now
        let last = dates.max() ?? first
        let padding = max(last.timeIntervalSince(first) * 0.025, 43_200)
        // Room after the last point for the end labels.
        let trailing = endLabels ? max(last.timeIntervalSince(first) * 0.14, 86_400 * 2) : padding
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(trailing)
    }
    private var valueDomain: ClosedRange<Double> {
        if metric == .rpe { return 0...10 }
        let values = data.map(\.value)
        if bars { return 0...max((values.max() ?? 1) * 1.1, 1) }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        // A body weight ratio moves in hundredths, so it takes its room in hundredths too.
        let ratio = metric == .bodyWeightRatio
        let padding = max((high - low) * 0.15, max(abs(high) * 0.05, ratio ? 0.05 : 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...(ratio ? high + padding : max(high + padding, 1))
    }
    private var domainLength: TimeInterval { dateDomain.upperBound.timeIntervalSince(dateDomain.lowerBound) }
    /// Times of day only when every point falls within one day; otherwise days, or months once past a year.
    private var sameDay: Bool {
        let dates = data.map(\.date)
        guard let first = dates.min(), let last = dates.max(), last > first else { return false }
        return last.timeIntervalSince(first) < 86_400
    }
    private var dateFormat: Date.FormatStyle {
        if sameDay { return .dateTime.hour().minute() }
        return axisDateFormat(span: domainLength)
    }
    /// A chart only a few days wide gets one mark a day, so no date is labelled twice.
    private var dateMarks: AxisMarkValues { !sameDay && domainLength < 6 * 86_400 ? .stride(by: .day) : .automatic(desiredCount: 4) }

    var body: some View {
        let plotted = data
        let selection = selectedPoints
        if plotted.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line").font(.largeTitle)
                Text(emptyText).font(.subheadline).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                plot(plotted, selection: selection)

                if showsLegend {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(tracks) { track in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(progressColor(track.colorIndex, scheme: scheme)).frame(width: 7, height: 7)
                                Text(track.label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if plotted.contains(where: \.light) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if bars { RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.35)).frame(width: 7, height: 9) }
                                else { Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 7, height: 7) }
                                Text("Light day").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let first = selection.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(first.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(selection) { point in
                            if let track = tracks.first(where: { $0.id == point.trackID }) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(progressColor(track.colorIndex, scheme: scheme)).frame(width: 7, height: 7)
                                    Text(point.light ? "\(track.label), light day" : track.label).font(.subheadline)
                                    Spacer()
                                    Text(progressValue(point.value, metric: metric, unit: unit)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(palette.field, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("progress.selection")
                }
            }
            // A selection belongs to the lines it was made on.
            .onChange(of: metric) { _, _ in selectedDate = nil }
            .onChange(of: tracks.map(\.id)) { _, _ in selectedDate = nil }
        }
    }

    private func plot(_ plotted: [ProgressChartDatum], selection: [ProgressChartDatum]) -> some View {
        let selectedIDs = Set(selection.map(\.id))
        let domain: [String] = tracks.map { $0.id.uuidString }
        let colors: [Color] = tracks.map { progressColor($0.colorIndex, scheme: scheme) }
        return Chart {
            ForEach(plotted) { point in
                if bars {
                    barMark(point)
                } else {
                    if !point.light { lineMark(point) }
                    pointMark(point, selected: selectedIDs.contains(point.id))
                }
            }
            if let point = selection.first { selectionRule(point.date) }
        }
        .chartForegroundStyleScale(domain: domain, range: colors)
        .chartLegend(.hidden)
        .chartXScale(domain: dateDomain)
        .chartYScale(domain: metric.lowerIsBetter ? [valueDomain.upperBound, valueDomain.lowerBound] : [valueDomain.lowerBound, valueDomain.upperBound])
        .chartXAxis {
            AxisMarks(values: dateMarks) {
                AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                AxisTick().foregroundStyle(.secondary.opacity(0.4))
                AxisValueLabel(format: dateFormat)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.1))
                AxisValueLabel { if let value = mark.as(Double.self) { Text(metric == .pace ? clockText(value) : metric == .volume ? axisFigure(value, metric: metric) : number(value, decimals: metric == .bodyWeightRatio ? 2 : 1)) } }
            }
        }
        .chartYAxisLabel(progressUnit(metric, weightUnit: unit), position: .topLeading)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ChartScrub(proxy: proxy, geometry: geometry, date: $selectedDate)
            }
            if endLabels {
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let origin = geometry[frame].origin
                        ZStack(alignment: .topLeading) {
                            ForEach(lineEnds(proxy), id: \.id) { end in
                                Text([.weight, .volume, .estimatedMax].contains(metric) ? measureFigure(end.value, metric: metric) : number(end.value, decimals: metric == .bodyWeightRatio ? 2 : 1)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).fixedSize().contentTransition(.numericText())
                                    .offset(x: origin.x + end.x + 7, y: origin.y + end.y - 7)
                            }
                        }
                    }
                }.allowsHitTesting(false)
            }
        }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: height)
        .accessibilityLabel("\(metricTitle(metric)) by date")
    }

    /// Each line's latest regular point in plot coordinates, nudged apart so the labels never overlap.
    private func lineEnds(_ proxy: ChartProxy) -> [(id: String, value: Double, x: CGFloat, y: CGFloat)] {
        var ends = tracks.compactMap { track -> (id: String, value: Double, x: CGFloat, y: CGFloat)? in
            guard let last = track.data.last(where: { !$0.light }), let x = proxy.position(forX: last.date), let y = proxy.position(forY: last.value) else { return nil }
            return (last.id, last.value, x, y)
        }.sorted { $0.y < $1.y }
        for index in ends.indices.dropFirst() where ends[index].y - ends[index - 1].y < 14 { ends[index].y = ends[index - 1].y + 14 }
        return ends
    }

    private func lineMark(_ point: ProgressChartDatum) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Series", point.trackID.uuidString)
        return LineMark(x: date, y: value, series: track)
            .foregroundStyle(by: track)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.linear)
    }

    private func pointMark(_ point: ProgressChartDatum, selected: Bool) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Series", point.trackID.uuidString)
        let size: CGFloat = selected ? 60 : 22
        return PointMark(x: date, y: value)
            .foregroundStyle(by: track)
            .symbol {
                // A light day is a hollow ring, a regular session a filled dot, both in the track's color.
                let diameter: CGFloat = selected ? 9 : 6
                let color = progressColor(tracks.first { $0.id == point.trackID }?.colorIndex ?? 0, scheme: scheme)
                if point.light {
                    Circle().strokeBorder(color, lineWidth: 1.5).background(Circle().fill(palette.card)).frame(width: diameter + 2, height: diameter + 2)
                } else {
                    Circle().fill(color).frame(width: diameter, height: diameter)
                }
            }
            .symbolSize(size)
    }

    private func barMark(_ point: ProgressChartDatum) -> some ChartContent {
        BarMark(x: .value("Date", point.date, unit: .day), y: .value(metric.title, point.value), width: .fixed(tracks.count > 1 ? 6 : 10))
            .foregroundStyle(by: .value("Series", point.trackID.uuidString))
            .opacity(point.light ? 0.35 : 1)
            .cornerRadius(3)
    }

    private func selectionRule(_ date: Date) -> some ChartContent {
        let value: PlottableValue<Date> = .value("Selected date", date)
        return RuleMark(x: value)
            .foregroundStyle(Color.secondary.opacity(0.35))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }
}

private struct ProgressStatistics: View {
    @Environment(\.palette) private var palette
    let tracks: [ProgressTrack]
    let metric: Metric

    var body: some View {
        if tracks.count == 1, let track = tracks.first {
            HStack(alignment: .top, spacing: 12) {
                stat("Latest", value: track.regularPoints.last?.value ?? 0)
                stat(metric == .rpe ? "Peak" : "Best", value: best(track), color: palette.best)
                stat("Change", value: change(track), signed: true)
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Plan")
                    Text("Latest")
                    Text(metric == .rpe ? "Peak" : "Best")
                    Text("Change")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(tracks) { track in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(track.label).font(.caption.weight(.medium))
                        Text(format(track.regularPoints.last?.value ?? 0))
                        Text(format(best(track))).foregroundStyle(palette.best)
                        Text(format(change(track), signed: true))
                    }
                    .font(.subheadline).monospacedDigit().contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Light days are left out, so a deload is never the latest result or the change.
    private func change(_ track: ProgressTrack) -> Double { (track.regularPoints.last?.value ?? 0) - (track.regularPoints.first?.value ?? 0) }
    private func best(_ track: ProgressTrack) -> Double {
        let values = track.regularPoints.map(\.value)
        return (metric.lowerIsBetter ? values.min() : values.max()) ?? 0
    }
    /// Pace reads as m:ss, a faster change shown with a minus sign.
    private func format(_ value: Double, signed: Bool = false) -> String {
        guard metric == .pace else {
            let decimals = metric == .weight ? NumericEntry.decimalPlaces(for: value) : metric == .distance ? 2 : 1
            return signed && value > 0 ? "+\(number(value, decimals: decimals))" : number(value, decimals: decimals)
        }
        let text = clockText(abs(value))
        return signed ? (value > 0 ? "+\(text)" : value < 0 ? "−\(text)" : text) : text
    }
    private func stat(_ title: String, value: Double, signed: Bool = false, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(format(value, signed: signed)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color).contentTransition(.numericText())
                .minimumScaleFactor(0.75).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// History as Progress reads it: the logged exercises and their tracks under one program filter.
/// Built once per change to history and reused. An active workout changes none of what it is made from,
/// so logging a set with Progress on screen recomputes nothing.
@MainActor final class ProgressHistory {
    private struct Descriptor {
        let id: UUID
        let exercise: Exercise
        let label: String
    }
    let data: TrainingData
    let exercises: [Exercise]
    /// Each exercise's plans logged as its type now, in track order: by plan name, then id.
    private let descriptors: [UUID: [Descriptor]]
    /// Each plan's name in a picker, numbered when an exercise has two plans of one name (`trackLabel`).
    private let trackLabels: [UUID: String]
    /// Each exercise's own sessions, so its charts and records never scan the rest of history.
    private let scoped: [UUID: TrainingData]
    /// Each plan's own sessions, so an exercise with many plans charts each without scanning the others.
    private let scopedPlans: [UUID: TrainingData]
    // Results are kept, so an unchanged screen is handed the same values and redraws nothing.
    private var trackCache: [TrackKey: [ProgressTrack]] = [:]
    private var seriesCache: [SeriesKey: LiftSeries] = [:]
    private var measureCache: [UUID: [Metric]] = [:]
    private var liftSessionCache: [UUID: [LiftSession]] = [:]
    private var measuredSessionCache: [UUID: [LiftSession]] = [:]
    private var recentCache: [Exercise]?
    private var lightCache: [LightKey: Set<UUID>] = [:]
    private var liftRecordCache: [UUID: [LiftRecord]] = [:]
    private var liftBestsCache: [UUID: LiftBests] = [:]
    private var creditCache: [MuscleCredit]?
    private var effortCache: [UUID: [CardioEffort]] = [:]
    private var cardioCache: [CardioKey: [VolumeBucket]] = [:]
    private var musclePeriodCache: [MusclePeriodKey: [MusclePeriod]] = [:]
    private struct TrackKey: Hashable {
        var exerciseID: UUID?, variantID: UUID?
        /// The compared lifts, as "slot id" pairs.
        var lifts: [String] = []
        let metric: Metric, range: ProgressRange
    }
    private struct SeriesKey: Hashable { let exerciseID: UUID, variantID: UUID?, metric: Metric }
    private struct LightKey: Hashable { let exerciseID: UUID, variantID: UUID?, estimates: Bool }
    private struct CardioKey: Hashable { let since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool }
    private struct MusclePeriodKey: Hashable { let since: Date, monthly: Bool, calendar: Calendar }

    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], variants: [Variant], programs: [TrainingProgram], unit: WeightUnit, distance: DistanceUnit
        /// How drop and MYO mini-sets count toward muscles.
        let clusterSets: ClusterCount?
        /// The body weight ratio divides by weigh-ins, including ones logged after every workout.
        let bodyWeights: [BodyWeightEntry]
        /// Ranges run back from today, so a new day starts fresh.
        let day: Date
    }
    private struct Scope: Hashable {
        let programID: UUID?, includeHidden: Bool
    }
    private static var cache: (source: Source, histories: [Scope: ProgressHistory], programs: [RecordedProgram]?)?

    /// Starts the cache over once anything Progress reads has changed.
    private static func refreshCache(for data: TrainingData) {
        let source = Source(sessions: data.sessions, exercises: data.exercises, variants: data.variants, programs: data.programs, unit: data.settings.unit,
                            distance: DistanceDisplay.unit, clusterSets: data.settings.clusterSets, bodyWeights: data.bodyWeights, day: Calendar.current.startOfDay(for: .now))
        if cache?.source != source { cache = (source, [:], nil) }
    }

    /// The programs with workouts in history (`TrainingData.recordedPrograms`). Listing them sorts every workout, so
    /// it is done once per change to history, not each time the program filter is read.
    static func recordedPrograms(_ data: TrainingData) -> [RecordedProgram] {
        refreshCache(for: data)
        if let programs = cache?.programs { return programs }
        let programs = data.recordedPrograms
        cache?.programs = programs
        return programs
    }

    /// The Exercises view leaves out exercises hidden from Progress; an exercise's own screen, Muscles, and Cardio
    /// include them.
    static func current(_ data: TrainingData, programID: UUID? = nil, includeHidden: Bool = true) -> ProgressHistory {
        refreshCache(for: data)
        let scope = Scope(programID: programID, includeHidden: includeHidden)
        if let history = cache?.histories[scope] { return history }
        let history = ProgressHistory(data: data, programID: programID, includeHidden: includeHidden)
        cache?.histories[scope] = history
        return history
    }

    private init(data: TrainingData, programID: UUID?, includeHidden: Bool) {
        var data = data
        if !includeHidden {
            let hidden = Set(data.exercises.filter { $0.hiddenFromProgress == true }.map(\.id))
            if !hidden.isEmpty { data.sessions = data.sessions.map { session in var copy = session; copy.exercises.removeAll { hidden.contains($0.exerciseID) }; return copy } }
        }
        data.sessions = data.sessions(inProgram: programID)
        self.data = data
        let measuredModes = Dictionary(data.exercises.map { ($0.id, data.measuredMode(of: $0.id)) }, uniquingKeysWith: { first, _ in first })
        var loggedIDs: Set<UUID> = []
        // Each plan's latest exercise logged as its lift's type now. A plan's measures read only those sets, so a plan
        // logged only as an earlier type has no chart and is left out.
        var measuredPlans: [UUID: SessionExercise] = [:]
        var sessions: [UUID: [Session]] = [:], planSessions: [UUID: [Session]] = [:]
        for session in data.sessions {
            for id in Set(session.exercises.map(\.exerciseID)) { sessions[id, default: []].append(session) }
            for id in Set(session.exercises.map(\.variantID)) { planSessions[id, default: []].append(session) }
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil && $0.plan.kind != .warmup }) {
                loggedIDs.insert(item.exerciseID)
                if item.logs(item.exerciseID, as: measuredModes[item.exerciseID] ?? nil) { measuredPlans[item.variantID] = item }
            }
        }
        scoped = sessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        scopedPlans = planSessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        exercises = data.exercises.filter { loggedIDs.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let logged = measuredPlans.values.compactMap { item -> Descriptor? in
            guard let exercise = data.exercise(item.exerciseID) else { return nil }
            return Descriptor(id: item.variantID, exercise: exercise, label: data.variant(item.variantID)?.label ?? item.label)
        }
        descriptors = Dictionary(grouping: logged, by: \.exercise.id).mapValues { plans in
            plans.sorted { $0.label != $1.label ? $0.label.localizedStandardCompare($1.label) == .orderedAscending : $0.id.uuidString < $1.id.uuidString }
        }
        var labels: [UUID: String] = [:]
        for plans in descriptors.values {
            for namesakes in Dictionary(grouping: plans, by: \.label).values {
                for (index, descriptor) in namesakes.enumerated() {
                    labels[descriptor.id] = namesakes.count > 1 ? "\(descriptor.label) (\(index + 1))" : descriptor.label
                }
            }
        }
        trackLabels = labels
    }

    /// Logged strength and bodyweight exercises, A to Z.
    var lifts: [Exercise] { exercises.filter { $0.mode != .cardio } }

    /// Logged strength and bodyweight exercises, the most recently trained first. Lifts from one workout keep its
    /// order, so the first of them is the day's main lift rather than its last accessory.
    var recentLifts: [Exercise] {
        if let recentCache { return recentCache }
        let order = Dictionary(uniqueKeysWithValues: lifts.map { lift -> (UUID, (date: Date, position: Int)) in
            guard let latest = latestSession(lift.id) else { return (lift.id, (.distantPast, 0)) }
            let position = data(for: lift.id).sessions.first { $0.id == latest.id }?.exercises.firstIndex { $0.exerciseID == lift.id } ?? 0
            return (lift.id, (latest.date, position))
        })
        let recent = lifts.sorted { a, b in
            guard let left = order[a.id], let right = order[b.id] else { return false }
            return left.date != right.date ? left.date > right.date : left.position < right.position
        }
        recentCache = recent
        return recent
    }

    /// A lift's workouts in scope, oldest first, whatever type each was logged as (`TrainingData.liftSessions`), so
    /// the lift list and Last trained keep the workouts from before a type change.
    func liftSessions(_ exerciseID: UUID) -> [LiftSession] {
        if let cached = liftSessionCache[exerciseID] { return cached }
        let sessions = data(for: exerciseID).liftSessions(exerciseID: exerciseID)
        liftSessionCache[exerciseID] = sessions
        return sessions
    }

    /// A lift's latest workout in scope.
    func latestSession(_ exerciseID: UUID) -> LiftSession? { liftSessions(exerciseID).last }

    /// A lift's workouts in scope as its measures read them: only the sets logged as its type now
    /// (`TrainingData.measuredMode`).
    func measuredSessions(_ exerciseID: UUID) -> [LiftSession] {
        if let cached = measuredSessionCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        let sessions = own.liftSessions(exerciseID: exerciseID, mode: own.measuredMode(of: exerciseID))
        measuredSessionCache[exerciseID] = sessions
        return sessions
    }

    /// The library with only the sessions that include an exercise, or one plan of it.
    func data(for exerciseID: UUID, variantID: UUID? = nil) -> TrainingData {
        if let variantID, let found = scopedPlans[variantID] { return found }
        if variantID == nil, let found = scoped[exerciseID] { return found }
        var empty = data; empty.sessions = []
        return empty
    }

    static func metrics(for mode: ExerciseMode) -> [Metric] {
        mode == .cardio ? [.duration, .distance, .pace, .rpe] : [.weight, .volume, .estimatedMax, .reps, .duration, .distance, .rpe]
    }

    func trackLabel(_ id: UUID, fallback: String) -> String { trackLabels[id] ?? fallback }

    /// What an exercise's plan picker offers, in track order, whatever is charted; empty when there is no picker.
    func pickerPlans(exerciseID: UUID) -> [ProgressPlan] {
        pickable(exerciseID).map { ProgressPlan(id: $0.id, label: trackLabel($0.id, fallback: $0.label)) }
    }

    /// The plan an exercise's screen charts: the one picked while the picker offers it, otherwise nil for all.
    func shownPlan(_ picked: UUID?, exerciseID: UUID) -> UUID? {
        pickable(exerciseID).contains { $0.id == picked } ? picked : nil
    }

    /// An exercise's plans when it has more than one. One plan is the whole exercise here, so it gets no picker
    /// and is never a filter: a filter would also narrow the bests drawn from every program.
    private func pickable(_ exerciseID: UUID) -> [Descriptor] {
        let plans = descriptors[exerciseID, default: []]
        return plans.count > 1 ? plans : []
    }

    /// An exercise's tracks with values in a measure: one per plan, or the given plan's alone.
    func tracks(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, range: ProgressRange = .all) -> [ProgressTrack] {
        let key = TrackKey(exerciseID: exerciseID, variantID: variantID, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        // Colors start from the first slot in track order, so a plan keeps its color when it is charted alone.
        let tracks = descriptors[exerciseID, default: []].enumerated().compactMap { index, descriptor -> ProgressTrack? in
            guard variantID == nil || descriptor.id == variantID,
                  Self.metrics(for: descriptor.exercise.mode).contains(metric) else { return nil }
            let points = points(exerciseID: exerciseID, variantID: descriptor.id, metric: metric, since: range.since, unit: data.unit(for: exerciseID))
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: descriptor.id, label: trackLabel(descriptor.id, fallback: descriptor.label), colorIndex: index,
                                 points: points, light: lightSessions(exerciseID: exerciseID, variantID: descriptor.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// The compare chart's lines: one for each compared lift that is switched on, across all its tracks, colored
    /// by its slot.
    func liftTracks(_ lifts: [ComparedLift], metric: Metric, range: ProgressRange) -> [ProgressTrack] {
        let shown = lifts.filter(\.on)
        let key = TrackKey(lifts: shown.map { "\($0.slot) \($0.exercise.id)" }, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        let tracks = shown.compactMap { lift -> ProgressTrack? in
            let points = points(exerciseID: lift.exercise.id, metric: metric, since: range.since, unit: data.settings.unit)
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: lift.exercise.id, label: lift.exercise.name,
                                 colorIndex: lift.slot, points: points, light: lightSessions(exerciseID: lift.exercise.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// A lift's values for one measure: a point per workout across all its tracks, in the app's unit.
    func series(_ exerciseID: UUID, variantID: UUID? = nil, metric: Metric) -> LiftSeries {
        let key = SeriesKey(exerciseID: exerciseID, variantID: variantID, metric: metric)
        if let cached = seriesCache[key] { return cached }
        let series = LiftSeries(metric: metric, points: points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: .distantPast, unit: data.unit(for: exerciseID)),
                                light: lightSessions(exerciseID: exerciseID, variantID: variantID, metric: metric))
        seriesCache[key] = series
        return series
    }

    /// The measures a lift's card offers, those it has values for: estimated 1RM, top weight, and volume, and for a
    /// bodyweight lift most reps in a set. A lift with none of them offers most reps. Found without building the
    /// series, so a row builds only the one it shows.
    func measures(for lift: Exercise) -> [Metric] {
        if let cached = measureCache[lift.id] { return cached }
        let offered: [Metric] = lift.mode == .bodyweight ? [.estimatedMax, .weight, .volume, .topReps] : [.estimatedMax, .weight, .volume, .bodyWeightRatio]
        let found = data(for: lift.id).loggedMetrics(exerciseID: lift.id)
        let logged = offered.filter(found.contains)
        let measures = logged.isEmpty ? [Metric.topReps] : logged
        measureCache[lift.id] = measures
        return measures
    }

    /// The measure the lift's workouts carry (`TrainingData.defaultMeasure`): estimated 1RM, or top weight for a
    /// lift trained above 12 reps, or most reps in a set for a bodyweight lift done without added weight.
    func defaultMeasure(for lift: Exercise) -> Metric {
        TrainingData.defaultMeasure(measuredSessions(lift.id), mode: lift.mode, measures: measures(for: lift))
    }

    /// An exercise's points, across all its tracks or for one, in the unit shown.
    private func points(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, since: Date, unit: WeightUnit) -> [ProgressPoint] {
        data(for: exerciseID, variantID: variantID).points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: since).map { point in
            var shown = point
            shown.value = displayed(point.value, metric: metric, unit: unit)
            return shown
        }.filter { $0.value.isFinite }
    }

    /// Judged on the whole history, so the first session in a short range is compared with the ones before it.
    /// Estimated 1RM reads its own estimates, so a higher-rep day at a lighter weight is not light; the rest
    /// follow the top set's weight.
    private func lightSessions(exerciseID: UUID, variantID: UUID? = nil, metric: Metric) -> Set<UUID> {
        guard data.exercise(exerciseID)?.mode == .strength else { return [] }
        let estimates = metric == .estimatedMax || metric == .bodyWeightRatio
        let key = LightKey(exerciseID: exerciseID, variantID: variantID, estimates: estimates)
        if let cached = lightCache[key] { return cached }
        let own = data(for: exerciseID, variantID: variantID)
        let light = estimates
            ? TrainingData.lightSessions(values: own.points(exerciseID: exerciseID, variantID: variantID, metric: .estimatedMax).map { ($0.id, $0.date, $0.value) })
            : TrainingData.lightSessions(own.topSets(exerciseID: exerciseID, variantID: variantID))
        lightCache[key] = light
        return light
    }

    /// A cardio exercise's first measure with values: distance, then time, then RPE.
    func preferredCardioMetric(for exercise: Exercise, variantID: UUID?) -> Metric {
        [Metric.distance, .duration, .rpe].first { !tracks(exerciseID: exercise.id, variantID: variantID, metric: $0).isEmpty } ?? .duration
    }

    /// A lift's records across all its tracks (`TrainingData.liftRecords`), the ones a workout's summary lists.
    func liftRecords(_ exerciseID: UUID) -> [LiftRecord] {
        if let cached = liftRecordCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        // History still shows a record earned before the exercise changed
        // type. Judge bar weights and bodyweight loads separately.
        let modes = Set(own.sessions.lazy.flatMap(\.exercises).filter { $0.exerciseID == exerciseID && $0.mode != .cardio }.map(\.mode))
        let records = modes.flatMap { mode in
            TrainingData.liftRecords(own.liftSessions(exerciseID: exerciseID, mode: mode), exerciseID: exerciseID, mode: mode)
        }.sorted { $0.date < $1.date }
        liftRecordCache[exerciseID] = records
        return records
    }

    /// The workouts that set a record for the lift, the same ones History stars.
    func recordSessions(_ exerciseID: UUID) -> Set<UUID> { Set(liftRecords(exerciseID).map(\.sessionID)) }

    /// The lift's all-time bests (`TrainingData.liftBests`), of the sets logged as its type now.
    func liftBests(_ exerciseID: UUID) -> LiftBests {
        if let cached = liftBestsCache[exerciseID] { return cached }
        let mode = data(for: exerciseID).measuredMode(of: exerciseID) ?? .strength
        let bests = mode == .cardio ? LiftBests() : TrainingData.liftBests(measuredSessions(exerciseID), mode: mode)
        liftBestsCache[exerciseID] = bests
        return bests
    }

    // MARK: Muscles and cardio

    /// Sets and volume credited to muscles, oldest first.
    var credits: [MuscleCredit] {
        if let creditCache { return creditCache }
        let credits = data.muscleCredits()
        creditCache = credits
        return credits
    }

    /// Each week's or month's sets and volume by muscle from `since` to now. Grouping reads every credit in the
    /// range, so a range is grouped once, and sliding along the Muscles chart groups nothing again.
    func musclePeriods(since: Date, monthly: Bool) -> [MusclePeriod] {
        let key = MusclePeriodKey(since: since, monthly: monthly, calendar: .current)
        if let cached = musclePeriodCache[key] { return cached }
        let periods = credits.periods(since: since, until: .now, monthly: monthly, calendar: key.calendar)
        musclePeriodCache[key] = periods
        return periods
    }

    /// A cardio exercise's sessions in scope, oldest first.
    func cardioEfforts(_ exerciseID: UUID) -> [CardioEffort] {
        if let cached = effortCache[exerciseID] { return cached }
        let efforts = data(for: exerciseID).cardioEfforts(exerciseID: exerciseID)
        effortCache[exerciseID] = efforts
        return efforts
    }

    /// A cardio exercise's chart color: its place among the cardio exercises logged in scope, A to Z, so an
    /// exercise added to the library never repaints the others.
    func cardioColor(_ exerciseID: UUID) -> Int? {
        exercises.filter { $0.mode == .cardio && !cardioEfforts($0.id).isEmpty }.firstIndex { $0.id == exerciseID }
    }

    func cardioBuckets(since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool) -> [VolumeBucket] {
        let key = CardioKey(since: since, exerciseID: exerciseID, distance: distance, monthly: monthly)
        if let cached = cardioCache[key] { return cached }
        let buckets = data.cardioBuckets(since: since, exerciseID: exerciseID, distance: distance, monthly: monthly)
        cardioCache[key] = buckets
        return buckets
    }
}

/// Six chart colors in a fixed order, checked to stay distinct for color-blind readers in light and dark mode.
/// A line keeps its color by slot, so hiding one lift never repaints another.
func progressColor(_ index: Int, scheme: ColorScheme) -> Color {
    let light: [UInt] = [0x2A78D6, 0xEB6834, 0x1BAF7A, 0xEDA100, 0xE87BA4, 0x6250D6]
    let dark: [UInt] = [0x3987E5, 0xD95926, 0x199E70, 0xC98500, 0xD55181, 0x9085E9]
    return Color(hex: (scheme == .dark ? dark : light)[index % light.count])
}

/// A metric's name in the menus: "Top weight", "Reps".
private func metricTitle(_ metric: Metric) -> String { metric == .reps ? "Reps" : metric.title }

private func progressUnit(_ metric: Metric, weightUnit: WeightUnit) -> String {
    switch metric {
    case .weight, .volume, .estimatedMax: return weightUnit.rawValue
    case .reps, .topReps: return "reps"
    case .duration: return "min"
    case .distance: return DistanceDisplay.unit.rawValue
    case .pace: return "min/\(DistanceDisplay.unit.rawValue)"
    case .rpe: return "RPE"
    case .bodyWeightRatio: return "× body weight"
    }
}

private func progressValue(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    // Weights, volume and estimates read as One Lift at a Time shows them: "12,400 lb", "235 lb".
    if metric == .weight || metric == .volume || metric == .estimatedMax { return measureText(value, metric: metric, unit: unit) }
    return metric == .pace ? "\(clockText(value)) /\(DistanceDisplay.unit.rawValue)"
        : metric == .bodyWeightRatio ? "\(number(value, decimals: 2))×" : "\(metric == .reps || metric == .topReps ? repsText(value) : number(value)) \(progressUnit(metric, weightUnit: unit))"
}

/// A core point value in the units shown: weights in the weight unit, distance in the distance unit,
/// pace in seconds per distance unit.
private func displayed(_ value: Double, metric: Metric, unit: WeightUnit) -> Double {
    switch metric {
    case .weight, .volume, .estimatedMax: return unit.display(value)
    case .distance: return DistanceDisplay.value(value * 1000)
    case .pace: return value * DistanceDisplay.unit.meters / 1000
    default: return value
    }
}

/// A week or a month as the Muscles and Cardio charts name it: "This week so far", "Week of Nov 22", or "November 2026".
func periodCaption(start: Date, inProgress: Bool, monthly: Bool) -> String {
    if inProgress { return monthly ? "This month so far" : "This week so far" }
    return monthly ? start.formatted(.dateTime.month(.wide).year()) : "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"
}

/// Date labels on a chart: days, or months with the year once the span passes a year, so "Mar 2025" never
/// reads as a day.
func axisDateFormat(span: TimeInterval) -> Date.FormatStyle {
    span > 366 * 86_400 ? .dateTime.month(.abbreviated).year() : .dateTime.month(.abbreviated).day()
}

/// The date axis under a chart with a bar a week or a month, given each bar's start. A month's bar spans the month,
/// so its label goes under the middle of the bar rather than at the month's start, where Swift Charts puts a date.
/// Up to four months are each labelled; past that, every second, third and so on.
@AxisContentBuilder func periodAxis(_ starts: [Date], monthly: Bool) -> some AxisContent {
    let span = (starts.last ?? .now).timeIntervalSince(starts.first ?? .now)
    if monthly {
        let step = max(1, (starts.count + 3) / 4)
        let middles = stride(from: 0, to: starts.count, by: step)
            .compactMap { Calendar.current.dateInterval(of: .month, for: starts[$0]) }
            .map { $0.start + $0.duration / 2 }
        AxisMarks(values: middles) { AxisValueLabel(format: span <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span), anchor: .top) }
    } else {
        AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: axisDateFormat(span: span)) }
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
