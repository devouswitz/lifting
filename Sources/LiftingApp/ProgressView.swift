import SwiftUI
import Charts
import LiftingCore

struct ProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @State private var search = ""
    @FocusState private var searching: Bool
    @State private var detailLiftID: UUID?
    // Every choice here is kept on the device until it is changed.
    /// The range of Muscles, Cardio, and Body Weight.
    @AppStorage("progress.range") private var range = ProgressRange.all
    /// The program filter; a program no longer in history reads as All programs.
    @AppStorage("progress.program") private var savedProgramID = ""
    @AppStorage("progress.view") private var view = ProgressMode.exercises
    /// The lift in the Exercises card; one no longer listed reads as the most recently trained.
    @AppStorage("progress.lift") private var savedLiftID = ""
    /// Each lift's measure as "id=metric" pairs; a measure a lift no longer has reads as its default.
    @AppStorage("progress.liftMeasures") private var savedMeasures = ""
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

    private var selectedProgramID: UUID? {
        guard let id = UUID(uuidString: savedProgramID), store.data.recordedPrograms.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Picker("View", selection: $view) { ForEach(ProgressMode.allCases) { Text($0.title).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("progress.view")
                    if view == .exercises {
                        exercises(scroller)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            ProgressRangePicker(range: $range)
                            switch view {
                            case .weeks: TrainingWeeksView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                            case .muscles: MuscleAnalyticsView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                            case .cardio: CardioProgressView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                            default: BodyWeightView(since: range.since)
                            }
                        }
                        .card()
                    }
                }
                .padding(16).padding(.bottom, tabBarRoom).readableWidth()
            }
        }
        .background(palette.background)
        .navigationTitle("Progress")
        .navigationDestination(item: $detailLiftID) { ExerciseProgress(exerciseID: $0, programID: selectedProgramID) }
        .onChange(of: selectedProgramID) { _, _ in search = "" }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Program", selection: Binding(get: { selectedProgramID }, set: { savedProgramID = $0?.uuidString ?? "" })) {
                        Text("All programs").tag(UUID?.none)
                        ForEach(store.data.recordedPrograms) { program in Text(program.name).tag(Optional(program.id)) }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(selectedProgramID.flatMap { store.data.program($0)?.name } ?? store.data.recordedPrograms.first { $0.id == selectedProgramID }?.name ?? "All programs").lineLimit(1)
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
            Group {
                if comparing {
                    compareCard(history)
                } else {
                    LiftCard(lift: lift, lifts: history.lifts, history: history, unit: store.data.unit(for: lift.id), programID: selectedProgramID,
                             liftID: Binding(get: { lift.id }, set: { savedLiftID = $0.uuidString }),
                             measure: Binding(get: { measure(for: lift, in: history) }, set: { setMeasure($0, for: lift.id) }),
                             range: $liftRange, compare: { comparing = true },
                             allTime: allPrograms.series(lift.id, metric: measure(for: lift, in: history)))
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
                    .contextMenu {
                        Button("Show Details", systemImage: "chart.xyaxis.line") { detailLiftID = lift.id }
                        Button("Hide from Progress", systemImage: "eye.slash") { store.setHiddenFromProgress(lift.id, true) }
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
                Text(latestSet(lift, history: history, unit: unit)).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(change.map { changeText($0, metric: measure, unit: unit) ?? "same" } ?? "–")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(change.map { isUp($0, metric: measure) } == true ? palette.completed : Color.secondary)
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this lift in the chart")
    }

    /// The heaviest set of the lift's latest workout and its date, as entered: "190 × 8 · Dec 3", "BW × 12 · Dec 3".
    private func latestSet(_ lift: Exercise, history: ProgressHistory, unit: WeightUnit) -> String {
        guard let session = history.latestSession(lift.id) else { return "" }
        // Drop and MYO mini-sets are done fatigued; they are the top set only when nothing else has reps.
        let main = session.sets.filter { $0.kind != .drop && $0.kind != .myoMini }
        guard let top = (main.isEmpty ? session.sets : main).max(by: { outlifts(($1.weight ?? 0, $1.reps), ($0.weight ?? 0, $0.reps)) }) else {
            return shortDate(session.date)
        }
        let set = loadText(top.weight, mode: lift.mode, unit: unit).map { "\($0) × \(top.reps)" } ?? counted(top.reps, "rep")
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
        savedLiftID = lift.id.uuidString
        comparing = false
        searching = false
        withAnimation { scroller.scrollTo(Self.liftCard, anchor: .top) }
    }

    private var savedMeasureIDs: [UUID: Metric] {
        Dictionary(savedMeasures.split(separator: ",").compactMap { pair -> (UUID, Metric)? in
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), let metric = Metric(rawValue: String(parts[1])) else { return nil }
            return (id, metric)
        }, uniquingKeysWith: { _, last in last })
    }

    private func measure(for lift: Exercise, in history: ProgressHistory) -> Metric {
        if let saved = savedMeasureIDs[lift.id], history.measures(for: lift).contains(saved) { return saved }
        return history.defaultMeasure(for: lift)
    }

    private func setMeasure(_ metric: Metric, for id: UUID) {
        var measures = savedMeasureIDs.filter { store.data.exercise($0.key) != nil }
        measures[id] = metric
        savedMeasures = measures.map { "\($0.key.uuidString)=\($0.value.rawValue)" }.sorted().joined(separator: ",")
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
                           measure: Binding(get: { compareMeasure }, set: { savedCompareMeasure = $0 }), range: $liftRange,
                           setCompared: setCompared, toggleShown: toggleShown, showOne: { comparing = false })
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
        save(current, hidden: hidden)
    }

    private func toggleShown(_ id: UUID) {
        var hidden = hiddenIDs
        if hidden.contains(id) { hidden.remove(id) } else { hidden.insert(id) }
        save(slots, hidden: hidden)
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
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { RangeChips(range: $range) }
                FlowLayout(spacing: 8) { RangeChips(range: $range) }
            }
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
                        .menuActionDismissBehavior(.disabled)
                }
            }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lifts.isEmpty ? "Choose lifts" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
                    .font(.title3.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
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
                    }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lift.exercise.name).accessibilityValue(lift.on ? "Shown" : "Hidden").accessibilityHint("Shows or hides this lift on the chart")
            }
            if showsLightDays {
                HStack(spacing: 7) {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("Light day").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

/// 1M, 3M, 1Y, All as chips, shared by the one-lift and compare cards.
private struct RangeChips: View {
    @Binding var range: ProgressRange
    var body: some View {
        ForEach(ProgressRange.allCases) { choice in
            Button(choice.title) { range = choice }
                .buttonStyle(ChipStyle(selected: range == choice, onCard: true))
                .accessibilityLabel(choice.spokenTitle)
                .accessibilityAddTraits(range == choice ? .isSelected : [])
                .accessibilityIdentifier("progress.range.\(choice.title)")
        }
    }
}

/// One lift at a time: its latest value, the change over the range, and its chart.
private struct LiftCard: View {
    @Environment(\.palette) private var palette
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

    var body: some View {
        let series = history.series(lift.id, variantID: variantID, metric: measure)
        let points = series.points(since: range.since)
        VStack(alignment: .leading, spacing: 16) {
            if standalone {
                HStack(alignment: .firstTextBaseline, spacing: 12) { latest(series); Spacer(minLength: 0); measureMenu }
                summary(series, points: points).font(.subheadline).padding(.top, -12)
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 12) { liftMenu(lines: 1); Spacer(minLength: 0); measureMenu }
                    VStack(alignment: .leading, spacing: 8) { liftMenu(lines: nil); measureMenu }
                }
                VStack(alignment: .leading, spacing: 4) {
                    latest(series)
                    summary(series, points: points).font(.subheadline)
                }
            }
            LiftChart(lift: lift, series: series, points: points, range: range, unit: unit, sessions: history.data(for: lift.id).sessions)
                .id("\(lift.id)\(variantID?.uuidString ?? "")")
            if standalone {
                FlowLayout(spacing: 8) { rangeChips }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { rangeChips; Spacer(minLength: 8); details }
                    VStack(alignment: .leading, spacing: 12) { FlowLayout(spacing: 8) { rangeChips }; details }
                }
            }
        }
        .card(padding: 16)
    }

    private func liftMenu(lines: Int?) -> some View {
        Menu {
            if let compare {
                Button("Compare Lifts", systemImage: "chart.line.uptrend.xyaxis", action: compare)
                    .accessibilityIdentifier("progress.compare")
                Divider()
            }
            Picker("Lift", selection: $liftID) { ForEach(lifts) { Text($0.name).tag($0.id) } }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(lift.name).font(.title3.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(lines).multilineTextAlignment(.leading)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary)
            }
        }
        .compactMenu()
        .accessibilityLabel("Lift").accessibilityValue(lift.name).accessibilityIdentifier("progress.lift")
    }

    @ViewBuilder private var measureMenu: some View {
        let measures = history.measures(for: lift)
        let label = HStack(spacing: 4) {
            Text(measure == .estimatedMax ? "Est. 1RM" : measure.title)
            if measures.count > 1 { Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)) }
        }
        .font(.subheadline).foregroundStyle(Color.secondary).fixedSize()
        if measures.count > 1 {
            Menu { Picker("Measure", selection: $measure) { ForEach(measures) { Text($0.title).tag($0) } } } label: { label }
                .compactMenu()
                .accessibilityLabel("Measure").accessibilityValue(measure.title).accessibilityIdentifier("progress.measure")
        } else {
            label
        }
    }

    /// The latest regular session's value: "234 lb", "12 reps".
    @ViewBuilder private func latest(_ series: LiftSeries) -> some View {
        if let latest = series.latest {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(measureFigure(latest.value, metric: measure)).font(.figure(34)).foregroundStyle(Color.primary)
                Text(measureUnit(latest.value, metric: measure, unit: unit)).font(.title3.weight(.semibold)).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Latest \(measure.title)").accessibilityValue(measureText(latest.value, metric: measure, unit: unit))
        } else {
            Text("–").font(.figure(34)).foregroundStyle(.secondary)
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
            lead = Text(series.points.last.map { "Last trained \(shortDate($0.date))" } ?? "").foregroundStyle(Color.secondary)
        } else {
            lead = Text(points.count == 1 ? "One session \(phrase)" : "Too few sessions to compare").foregroundStyle(Color.secondary)
        }
        let record = allTime ?? series
        guard let best = record.best else { return lead }
        if best.id == series.latest?.id { return Text("\(lead)\(Text(" · best ever").foregroundStyle(palette.best))") }
        return Text("\(lead)\(Text(" · best \(measureText(best.value, metric: measure, unit: unit))").foregroundStyle(palette.best))")
    }

    private var rangeChips: some View { RangeChips(range: $range) }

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
    let range: ProgressRange
    let unit: WeightUnit
    /// The lift's sessions in scope, for a selected session's sets.
    let sessions: [Session]
    @State private var selectedDate: Date?
    private static let height: CGFloat = 200

    private var regular: [ProgressPoint] { points.filter { !series.light.contains($0.id) } }
    private var light: [ProgressPoint] { points.filter { series.light.contains($0.id) } }
    /// The all-time best, when it falls in the range.
    private var best: ProgressPoint? { series.best.flatMap { best in points.contains { $0.id == best.id } ? best : nil } }
    private var selected: ProgressPoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }
    /// The range itself, so a lift trained twice in three months is not stretched across the chart.
    private var span: TimeInterval {
        range == .all ? (points.last?.date ?? .now).timeIntervalSince(points.first?.date ?? .now) : Double(range.rawValue) * 86_400
    }
    private var dateDomain: ClosedRange<Date> {
        let end = max(Date.now, points.last?.date ?? .now)
        let start = range == .all ? points.first?.date ?? end : range.since
        let padding = max(end.timeIntervalSince(start) * 0.03, 43_200)
        return start.addingTimeInterval(-padding)...end.addingTimeInterval(padding)
    }
    private var valueDomain: ClosedRange<Double> {
        let values = points.map(\.value)
        let low = values.min() ?? 0, high = values.max() ?? 1
        let padding = max((high - low) * 0.2, max(abs(high) * 0.05, 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...(high + padding)
    }

    var body: some View {
        Group {
            if points.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "chart.xyaxis.line").font(.title)
                    Text("No sessions in this range.").font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity).frame(height: Self.height)
            } else {
                chart
            }
        }
        // A selection belongs to the range it was made in.
        .onChange(of: points.map(\.id)) { _, _ in selectedDate = nil }
    }

    private var chart: some View {
        let domain = valueDomain
        let selection = selected
        return Chart {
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
        .frame(height: Self.height)
        .accessibilityLabel("\(lift.name), \(series.metric.title) by date")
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
        let items = sessions.first { $0.id == point.id }?.exercises.filter { item in
            item.exerciseID == lift.id && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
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

    /// Volume reads in thousands on the axis: "12k".
    private func axisText(_ value: Double) -> String {
        if series.metric == .bodyWeightRatio { return number(value, decimals: 2) }
        guard series.metric == .volume, abs(value) >= 1000 else { return number(value) }
        return "\(number(value / 1000, decimals: abs(value) >= 10_000 ? 0 : 1))k"
    }
}

/// One lift's values for one measure: a point per workout across all its tracks, oldest first, in the lift's unit.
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

    var latestIsBest: Bool { best != nil && best?.id == latest?.id }
    func points(since: Date) -> [ProgressPoint] { points.filter { $0.date >= since } }
}

/// A measure's figure: estimates whole, weights to a tenth, volume grouped by thousands, reps whole.
private func measureFigure(_ value: Double, metric: Metric) -> String {
    switch metric {
    case .estimatedMax: return number(value, decimals: 0)
    case .bodyWeightRatio: return number(value, decimals: 2)
    case .volume: return grouped(value)
    case .topReps: return String(Int(value.rounded()))
    default: return number(value)
    }
}

private func measureUnit(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .topReps ? (Int(value.rounded()) == 1 ? "rep" : "reps") : metric == .bodyWeightRatio ? "× body weight" : unit.rawValue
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

struct ExerciseProgress: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let exerciseID: UUID
    let programID: UUID?
    @State private var selectedVariant: UUID?
    @State private var metric = Metric.weight
    /// A cardio exercise's range. A lift shares the Progress card's measure and range, so its chart here is the
    /// card's chart.
    @AppStorage("progress.detailRange") private var cardioRange = ProgressRange.all
    @AppStorage("progress.liftMeasures") private var savedMeasures = ""
    @AppStorage("progress.liftRange") private var liftRange = ProgressRange.quarter
    @State private var variantEditor: Variant?
    @State private var editingExercise = false
    @State private var initialized = false

    init(exerciseID: UUID, initialVariantID: UUID? = nil, programID: UUID? = nil) {
        self.exerciseID = exerciseID; self.programID = programID
        _selectedVariant = State(initialValue: initialVariantID)
    }

    /// The metric and track last picked for this lift, so its screen opens the way it was left.
    private var metricKey: String { "progress.detail.metric.\(exerciseID.uuidString)" }
    private var trackKey: String { "progress.detail.track.\(exerciseID.uuidString)" }
    private var chosenMetric: Binding<Metric> {
        Binding(get: { metric }, set: { metric = $0; UserDefaults.standard.set($0.rawValue, forKey: metricKey) })
    }
    private var chosenTrack: Binding<UUID?> {
        Binding(get: { selectedVariant }, set: { selectedVariant = $0; UserDefaults.standard.set($0?.uuidString, forKey: trackKey) })
    }

    private var exercise: Exercise? { store.data.exercise(exerciseID) }
    private var isLift: Bool { exercise.map { $0.mode != .cardio } ?? false }
    private var range: ProgressRange { isLift ? liftRange : cardioRange }
    private var variants: [Variant] { store.data.variants.filter { $0.exerciseID == exerciseID } }
    /// History over every program, which records and bests are judged on, as History's are.
    private var allPrograms: ProgressHistory { ProgressHistory.current(store.data) }

    /// The card's measure for this lift, kept with the Progress card's.
    private func liftMeasure(_ lift: Exercise, in history: ProgressHistory) -> Metric {
        let saved = Dictionary(savedMeasures.split(separator: ",").compactMap { pair -> (UUID, Metric)? in
            let parts = pair.split(separator: "=")
            guard parts.count == 2, let id = UUID(uuidString: String(parts[0])), let metric = Metric(rawValue: String(parts[1])) else { return nil }
            return (id, metric)
        }, uniquingKeysWith: { _, last in last })
        if let kept = saved[lift.id], history.measures(for: lift).contains(kept) { return kept }
        return history.defaultMeasure(for: lift)
    }
    private func setLiftMeasure(_ metric: Metric, for id: UUID) {
        var pairs = savedMeasures.split(separator: ",").map(String.init).filter { !$0.hasPrefix(id.uuidString) && store.data.exercise(UUID(uuidString: String($0.prefix(36))) ?? UUID()) != nil }
        pairs.append("\(id.uuidString)=\(metric.rawValue)")
        savedMeasures = pairs.sorted().joined(separator: ",")
    }
    /// One lift, so its own unit.
    private var unit: WeightUnit { store.data.unit(for: exerciseID) }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let availableTracks = history.tracks(exerciseID: exerciseID, metric: metric)
        let tracks = history.tracks(exerciseID: exerciseID, variantID: selectedVariant, metric: metric, range: range)
        let sessions = resultSessions(history)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if isLift, let exercise {
                    liftCard(exercise, history: history)
                    records(exercise)
                } else {
                VStack(alignment: .leading, spacing: 16) {
                    if availableTracks.count > 1 {
                        trackPicker(availableTracks)
                    }
                    HStack {
                        ProgressMetricPicker(metric: chosenMetric, metrics: ProgressHistory.metrics(for: exercise?.mode ?? .strength))
                        Spacer()
                        Text(progressUnit(metric, weightUnit: unit)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressRangePicker(range: $cardioRange)
                    ProgressLineChart(tracks: tracks, metric: metric, unit: unit, height: 260, barMetrics: [.volume, .duration, .distance])
                    if !tracks.isEmpty {
                        Divider()
                        ProgressStatistics(tracks: tracks, metric: metric, unit: unit)
                    }
                }
                .card()
                }

                repRecords(history)
                cardioBests(history)

                SectionTitle(title: "Results")
                LazyVStack(alignment: .leading, spacing: 16) {
                    if sessions.isEmpty { EmptyState(symbol: "clock", text: "No logged sets in this range.", compact: true) }
                    ForEach(sessions) { session in
                        NavigationLink { SessionDetail(sessionID: session.id) } label: {
                            resultRow(session, history: history)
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
            if let exercise, let saved = UserDefaults.standard.string(forKey: metricKey).flatMap(Metric.init(rawValue:)),
               ProgressHistory.metrics(for: exercise.mode).contains(saved) {
                metric = saved
            } else if let exercise {
                metric = history.preferredMetric(for: exercise, variantID: selectedVariant, preferred: exercise.mode == .cardio ? .distance : .weight)
            }
            validateTrack()
        }
        .onChange(of: metric) { _, _ in validateTrack() }
        .toolbar {
            Menu {
                Button { editingExercise = true } label: { Label("Edit Exercise", systemImage: "pencil") }
                if exercise?.hiddenFromProgress == true { Button("Show in Progress", systemImage: "eye") { store.setHiddenFromProgress(exerciseID, false) } }
                else { Button("Hide from Progress", systemImage: "eye.slash") { store.setHiddenFromProgress(exerciseID, true) } }
                if !variants.isEmpty {
                    Menu("Prescriptions") {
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
                store.perform { data in
                    if let index = data.exercises.firstIndex(where: { $0.id == value.id }) { data.exercises[index] = value }
                }
            }
            .sheetSize()
        }
        .sheet(item: $variantEditor) { SavedExerciseEditor(variantID: $0.id).environmentObject(store).sheetSize() }
    }

    /// The Progress card for this lift, without its lift menu, over the chosen day's plan.
    @ViewBuilder private func liftCard(_ lift: Exercise, history: ProgressHistory) -> some View {
        let measure = liftMeasure(lift, in: history)
        let tracks = history.tracks(exerciseID: exerciseID, metric: measure)
        let track = tracks.contains { $0.id == selectedVariant } ? selectedVariant : nil
        VStack(alignment: .leading, spacing: 12) {
            if tracks.count > 1 { trackPicker(tracks) }
            LiftCard(lift: lift, lifts: [], history: history, unit: unit, programID: programID, liftID: .constant(lift.id),
                     measure: Binding(get: { measure }, set: { setLiftMeasure($0, for: lift.id) }), range: $liftRange,
                     variantID: track, allTime: allPrograms.series(lift.id, variantID: track, metric: measure), standalone: true)
        }
    }

    /// The lift's bests, as History's records judge them; each opens the workout that set it.
    @ViewBuilder private func records(_ lift: Exercise) -> some View {
        let bests = allPrograms.liftBests(exerciseID)
        // The best estimated 1RM over body weight, once there is a weigh-in.
        let ratio = lift.mode == .strength ? allPrograms.series(exerciseID, metric: .bodyWeightRatio).points.max { $0.value < $1.value } : nil
        let rows: [(title: String, value: String, detail: String, sessionID: UUID)] = [
            bests.estimatedMax.map { ("Est. 1RM", measureText(unit.display($0.value), metric: .estimatedMax, unit: unit), setDetail($0, lift), $0.sessionID) },
            ratio.map { ("Body weight ratio", measureText($0.value, metric: .bodyWeightRatio, unit: unit), ratioDetail($0), $0.id) },
            bests.weight.map { (lift.mode == .bodyweight ? "Added weight" : "Top weight", "\(number(unit.display($0.value))) \(unit.rawValue)", setDetail($0, lift), $0.sessionID) },
            bests.volume.map { ("Volume", "\(grouped(unit.display($0.value))) \(unit.rawValue)", "\($0.setCount) set\($0.setCount == 1 ? "" : "s") · \(shortDate($0.date))", $0.sessionID) },
            bests.reps.map { ("Most reps", "\(Int($0.value))", setDetail($0, lift), $0.sessionID) },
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

    private func setDetail(_ best: LiftBest, _ lift: Exercise) -> String {
        guard let set = best.set else { return shortDate(best.date) }
        return "\(setText(weight: set.weight, reps: set.reps, mode: lift.mode, unit: unit)) · \(shortDate(best.date))"
    }

    private func recordRow(_ title: String, value: String, detail: String, sessionID: UUID, best: Bool = false) -> some View {
        NavigationLink { SessionDetail(sessionID: sessionID) } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).foregroundStyle(Color.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer(minLength: 8)
                Text(value).monospacedDigit().foregroundStyle(best ? palette.best : Color.primary)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, 11).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// The heaviest weight lifted for at least 1, 3, 5, 8, 10, and 12 reps, up to the most reps logged; each opens
    /// its workout.
    @ViewBuilder private func repRecords(_ history: ProgressHistory) -> some View {
        let records = exercise?.mode == .strength ? history.data(for: exerciseID).repRecords(exerciseID: exerciseID, variantID: selectedVariant) : []
        if !records.isEmpty {
            SectionTitle(title: "Rep records")
            VStack(spacing: 0) {
                ForEach(records, id: \.reps) { record in
                    recordRow(record.reps == 1 ? "1 rep" : "\(record.reps) reps", value: "\(number(unit.display(record.weight))) \(unit.rawValue)",
                              detail: shortDate(record.date), sessionID: record.sessionID)
                    if record.reps != records.last?.reps { Divider() }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
        }
    }

    /// A cardio exercise's longest distance, longest time, and fastest pace, each with its session's date.
    @ViewBuilder private func cardioBests(_ history: ProgressHistory) -> some View {
        let efforts = exercise?.mode == .cardio ? history.data(for: exerciseID).cardioEfforts(exerciseID: exerciseID, variantID: selectedVariant) : []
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

    @ViewBuilder private func trackPicker(_ tracks: [ProgressTrack]) -> some View {
        if tracks.count <= 2 {
            Picker("Track", selection: chosenTrack) {
                Text("All").tag(UUID?.none)
                ForEach(tracks) { track in Text(track.shortLabel).tag(Optional(track.id)) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("progress.track")
        } else {
            Picker("Track", selection: chosenTrack) {
                Text("All tracks").tag(UUID?.none)
                ForEach(tracks) { track in Text(track.shortLabel).tag(Optional(track.id)) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("progress.track")
        }
    }

    private func validateTrack() {
        guard let id = selectedVariant else { return }
        if ProgressHistory.current(store.data, programID: programID).tracks(exerciseID: exerciseID, variantID: id, metric: metric).isEmpty { selectedVariant = nil }
    }

    private func resultSessions(_ history: ProgressHistory) -> [Session] {
        history.data(for: exerciseID).sessions.filter { session in
            session.startedAt >= range.since && session.exercises.contains { item in
                item.exerciseID == exerciseID && (selectedVariant == nil || item.variantID == selectedVariant)
                    && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
            }
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    private func resultRow(_ session: Session, history: ProgressHistory) -> some View {
        let severalTracks = history.tracks(exerciseID: exerciseID, metric: metric).count > 1
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if allPrograms.recordSessions(exerciseID).contains(session.id) { Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.best).accessibilityLabel("Record") }
                Text(session.startedAt, format: .dateTime.month(.abbreviated).day().year()).font(.headline)
                Spacer()
                Text(store.data.title(for: session)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            ForEach(session.exercises.filter { item in
                item.exerciseID == exerciseID && (selectedVariant == nil || item.variantID == selectedVariant)
                    && item.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup }
            }) { item in
                VStack(alignment: .leading, spacing: 5) {
                    if severalTracks { Text(history.trackLabel(item.variantID, fallback: item.label)).font(.caption.weight(.medium)).foregroundStyle(.secondary) }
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
                        Button("Show") { store.setHiddenFromProgress(exercise.id, false) }.buttonStyle(.borderless).accessibilityLabel("Show \(exercise.name) in Progress")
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
    case exercises = "Exercises", weeks = "Weeks", muscles = "Muscles", cardio = "Cardio", body = "Body Weight"
    var id: Self { self }
    /// Five fit in one row with Body short; the stored value keeps its name, so a kept choice survives.
    var title: String { self == .body ? "Body" : rawValue }
}

private struct ProgressRangePicker: View {
    @Binding var range: ProgressRange
    var body: some View {
        Picker("Range", selection: $range) {
            ForEach(ProgressRange.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented).labelsHidden()
        .accessibilityIdentifier("progress.range")
    }
}

private struct ProgressMetricPicker: View {
    @Binding var metric: Metric
    let metrics: [Metric]
    var body: some View {
        Picker("Metric", selection: $metric) { ForEach(metrics) { Text(metricTitle($0)).tag($0) } }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("progress.metric")
    }
}

struct ProgressTrack: Identifiable {
    let id: UUID
    let exerciseID: UUID
    let label: String
    let shortLabel: String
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
        let padding = max((high - low) * 0.15, max(abs(high) * 0.05, 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...max(high + padding, 1)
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
                AxisValueLabel { if let value = mark.as(Double.self) { Text(metric == .pace ? clockText(value) : number(value, decimals: metric == .bodyWeightRatio ? 2 : 1)) } }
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
                                Text(number(end.value, decimals: metric == .estimatedMax ? 0 : metric == .bodyWeightRatio ? 2 : 1)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                                    .offset(x: origin.x + end.x + 7, y: origin.y + end.y - 7)
                            }
                        }
                    }
                }.allowsHitTesting(false)
            }
        }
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
        let track: PlottableValue<String> = .value("Track", point.trackID.uuidString)
        return LineMark(x: date, y: value, series: track)
            .foregroundStyle(by: track)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.linear)
    }

    private func pointMark(_ point: ProgressChartDatum, selected: Bool) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Track", point.trackID.uuidString)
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
            .foregroundStyle(by: .value("Track", point.trackID.uuidString))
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
    let unit: WeightUnit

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
                    Text("Track")
                    Text("Latest")
                    Text(metric == .rpe ? "Peak" : "Best")
                    Text("Change")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(tracks) { track in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(track.shortLabel).font(.caption.weight(.medium))
                        Text(format(track.regularPoints.last?.value ?? 0))
                        Text(format(best(track))).foregroundStyle(palette.best)
                        Text(format(change(track), signed: true))
                    }
                    .font(.subheadline).monospacedDigit()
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
            let decimals = metric == .distance ? 2 : 1
            return signed && value > 0 ? "+\(number(value, decimals: decimals))" : number(value, decimals: decimals)
        }
        let text = clockText(abs(value))
        return signed ? (value > 0 ? "+\(text)" : value < 0 ? "−\(text)" : text) : text
    }
    private func stat(_ title: String, value: Double, signed: Bool = false, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(format(value, signed: signed)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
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
    private let descriptors: [Descriptor]
    /// Each exercise's own sessions, so its charts and records never scan the rest of history.
    private let scoped: [UUID: TrainingData]
    // Results are kept, so an unchanged screen is handed the same values and redraws nothing.
    private var trackCache: [TrackKey: [ProgressTrack]] = [:]
    private var seriesCache: [SeriesKey: LiftSeries] = [:]
    private var latestCache: [UUID: LiftSession?] = [:]
    private var recentCache: [Exercise]?
    private var lightCache: [LightKey: Set<UUID>] = [:]
    private var liftRecordCache: [UUID: [LiftRecord]] = [:]
    private var liftBestsCache: [UUID: LiftBests] = [:]
    private var sessionRecordCache: [UUID: [RecordSet]] = [:]
    private var creditCache: [MuscleCredit]?
    private var effortCache: [UUID: [CardioEffort]] = [:]
    private var cardioCache: [CardioKey: [VolumeBucket]] = [:]
    private struct TrackKey: Hashable {
        var exerciseID: UUID?, variantID: UUID?
        /// The compared lifts, as "slot id" pairs.
        var lifts: [String] = []
        let metric: Metric, range: ProgressRange
    }
    private struct SeriesKey: Hashable { let exerciseID: UUID, variantID: UUID?, metric: Metric }
    private struct LightKey: Hashable { let exerciseID: UUID, variantID: UUID?, estimates: Bool }
    private struct CardioKey: Hashable { let since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool }

    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], variants: [Variant], programs: [TrainingProgram], unit: WeightUnit, distance: DistanceUnit
        /// The body weight ratio divides by weigh-ins, including ones logged after every workout.
        let bodyWeights: [BodyWeightEntry]
        /// Ranges run back from today, so a new day starts fresh.
        let day: Date
    }
    private struct Scope: Hashable {
        let programID: UUID?, includeHidden: Bool
    }
    private static var cache: (source: Source, histories: [Scope: ProgressHistory])?

    /// The Exercises view leaves out exercises hidden from Progress; an exercise's own screen, Muscles, and Cardio
    /// include them.
    static func current(_ data: TrainingData, programID: UUID? = nil, includeHidden: Bool = true) -> ProgressHistory {
        let source = Source(sessions: data.sessions, exercises: data.exercises, variants: data.variants, programs: data.programs, unit: data.settings.unit,
                            distance: DistanceDisplay.unit, bodyWeights: data.bodyWeights, day: Calendar.current.startOfDay(for: .now))
        if cache?.source != source { cache = (source, [:]) }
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
        var observed: [UUID: SessionExercise] = [:]
        var sessions: [UUID: [Session]] = [:]
        for session in data.sessions {
            for id in Set(session.exercises.map(\.exerciseID)) { sessions[id, default: []].append(session) }
            for item in session.exercises where item.sets.contains(where: { $0.completedAt != nil && $0.plan.kind != .warmup }) {
                observed[item.variantID] = item
            }
        }
        scoped = sessions.mapValues { list in var copy = data; copy.sessions = list; return copy }
        let loggedIDs = Set(observed.values.map(\.exerciseID))
        exercises = data.exercises.filter { loggedIDs.contains($0.id) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        descriptors = observed.values.compactMap { item in
            guard let exercise = data.exercise(item.exerciseID) else { return nil }
            return Descriptor(id: item.variantID, exercise: exercise, label: data.variant(item.variantID)?.label ?? item.label)
        }.sorted {
            if $0.exercise.name != $1.exercise.name { return $0.exercise.name.localizedStandardCompare($1.exercise.name) == .orderedAscending }
            if $0.label != $1.label { return $0.label.localizedStandardCompare($1.label) == .orderedAscending }
            return $0.id.uuidString < $1.id.uuidString
        }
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

    /// A lift's latest workout in scope (`TrainingData.liftSessions`).
    func latestSession(_ exerciseID: UUID) -> LiftSession? {
        if let cached = latestCache[exerciseID] { return cached }
        let latest = data(for: exerciseID).liftSessions(exerciseID: exerciseID).last
        latestCache[exerciseID] = .some(latest)
        return latest
    }

    /// The library with only the sessions that include an exercise.
    func data(for exerciseID: UUID) -> TrainingData {
        if let found = scoped[exerciseID] { return found }
        var empty = data; empty.sessions = []
        return empty
    }

    static func metrics(for mode: ExerciseMode) -> [Metric] {
        mode == .cardio ? [.duration, .distance, .pace, .rpe] : [.weight, .volume, .estimatedMax, .reps, .duration, .distance, .rpe]
    }

    func trackLabel(_ id: UUID, fallback: String) -> String {
        guard let descriptor = descriptors.first(where: { $0.id == id }) else { return fallback }
        let matches = descriptors.filter { $0.exercise.id == descriptor.exercise.id && $0.label == descriptor.label }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == id }) else { return descriptor.label }
        return "\(descriptor.label) (\(index + 1))"
    }

    func tracks(exerciseID: UUID? = nil, variantID: UUID? = nil, metric: Metric, range: ProgressRange = .all) -> [ProgressTrack] {
        let key = TrackKey(exerciseID: exerciseID, variantID: variantID, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        // Within one exercise, colors start from the first slot in track order.
        let scoped = exerciseID.map { id in descriptors.filter { $0.exercise.id == id } } ?? descriptors
        let tracks = scoped.enumerated().compactMap { index, descriptor -> ProgressTrack? in
            guard variantID == nil || descriptor.id == variantID,
                  Self.metrics(for: descriptor.exercise.mode).contains(metric) else { return nil }
            // One lift's tracks read in its own unit.
            let points = points(exerciseID: descriptor.exercise.id, variantID: descriptor.id, metric: metric, since: range.since,
                                unit: data.unit(for: descriptor.exercise.id))
            guard !points.isEmpty else { return nil }
            let shortLabel = trackLabel(descriptor.id, fallback: descriptor.label)
            let siblings = descriptors.filter { $0.exercise.id == descriptor.exercise.id }
            let label = exerciseID != nil ? shortLabel : siblings.count > 1 ? "\(descriptor.exercise.name) · \(shortLabel)" : descriptor.exercise.name
            return ProgressTrack(id: descriptor.id, exerciseID: descriptor.exercise.id, label: label, shortLabel: shortLabel, colorIndex: index, points: points,
                                 light: lightSessions(exerciseID: descriptor.exercise.id, variantID: descriptor.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// The compare chart's lines: one for each compared lift that is switched on, across all its tracks, colored
    /// by its slot. Lifts sharing one chart share the app's unit.
    func liftTracks(_ lifts: [ComparedLift], metric: Metric, range: ProgressRange) -> [ProgressTrack] {
        let shown = lifts.filter(\.on)
        let key = TrackKey(lifts: shown.map { "\($0.slot) \($0.exercise.id)" }, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        let tracks = shown.compactMap { lift -> ProgressTrack? in
            let points = points(exerciseID: lift.exercise.id, metric: metric, since: range.since, unit: data.settings.unit)
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: lift.exercise.id, exerciseID: lift.exercise.id, label: lift.exercise.name, shortLabel: lift.exercise.name,
                                 colorIndex: lift.slot, points: points, light: lightSessions(exerciseID: lift.exercise.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
    }

    /// A lift's values for one measure: a point per workout across all its tracks, in the lift's own unit.
    func series(_ exerciseID: UUID, variantID: UUID? = nil, metric: Metric) -> LiftSeries {
        let key = SeriesKey(exerciseID: exerciseID, variantID: variantID, metric: metric)
        if let cached = seriesCache[key] { return cached }
        let series = LiftSeries(metric: metric, points: points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: .distantPast, unit: data.unit(for: exerciseID)),
                                light: lightSessions(exerciseID: exerciseID, variantID: variantID, metric: metric))
        seriesCache[key] = series
        return series
    }

    /// The measures a lift's card offers, those it has values for: estimated 1RM, top weight, and volume, and for a
    /// bodyweight lift most reps in a set. A lift with none of them offers most reps.
    func measures(for lift: Exercise) -> [Metric] {
        let offered: [Metric] = lift.mode == .bodyweight ? [.estimatedMax, .weight, .volume, .topReps] : [.estimatedMax, .weight, .volume, .bodyWeightRatio]
        let logged = offered.filter { !series(lift.id, metric: $0).points.isEmpty }
        return logged.isEmpty ? [.topReps] : logged
    }

    /// Estimated 1RM, or most reps in a set for a bodyweight lift done without added weight.
    func defaultMeasure(for lift: Exercise) -> Metric {
        let measures = measures(for: lift)
        let preferred: Metric = lift.mode == .bodyweight && !measures.contains(.weight) ? .topReps : .estimatedMax
        return measures.contains(preferred) ? preferred : measures[0]
    }

    /// An exercise's points, across all its tracks or for one, in the unit shown.
    private func points(exerciseID: UUID, variantID: UUID? = nil, metric: Metric, since: Date, unit: WeightUnit) -> [ProgressPoint] {
        data(for: exerciseID).points(exerciseID: exerciseID, variantID: variantID, metric: metric, since: since).map { point in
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
        let own = data(for: exerciseID)
        let light = estimates
            ? TrainingData.lightSessions(values: own.points(exerciseID: exerciseID, variantID: variantID, metric: .estimatedMax).map { ($0.id, $0.date, $0.value) })
            : TrainingData.lightSessions(own.topSets(exerciseID: exerciseID, variantID: variantID))
        lightCache[key] = light
        return light
    }

    func preferredMetric(for exercise: Exercise, variantID: UUID? = nil, preferred: Metric) -> Metric {
        let choices: [Metric] = exercise.mode == .cardio ? [preferred, .distance, .duration, .rpe] : [preferred, .weight, .reps, .duration, .distance, .rpe]
        for choice in choices where Self.metrics(for: exercise.mode).contains(choice) {
            if !tracks(exerciseID: exercise.id, variantID: variantID, metric: choice).isEmpty { return choice }
        }
        return exercise.mode == .cardio ? .duration : .weight
    }

    /// A lift's records across all its tracks (`TrainingData.liftRecords`), the ones a workout's summary lists.
    func liftRecords(_ exerciseID: UUID) -> [LiftRecord] {
        if let cached = liftRecordCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        let mode = own.exercise(exerciseID)?.mode ?? own.sessions.lazy.flatMap(\.exercises).first { $0.exerciseID == exerciseID }?.mode ?? .strength
        let records = mode == .cardio ? [] : TrainingData.liftRecords(own.liftSessions(exerciseID: exerciseID), exerciseID: exerciseID, mode: mode)
        liftRecordCache[exerciseID] = records
        return records
    }

    /// The workouts that set a record for the lift, the same ones History stars.
    func recordSessions(_ exerciseID: UUID) -> Set<UUID> { Set(liftRecords(exerciseID).map(\.sessionID)) }

    /// A workout's records, as History lists them.
    func sessionRecords(_ session: Session) -> [RecordSet] {
        if let cached = sessionRecordCache[session.id] { return cached }
        let records = data.records(in: session)
        sessionRecordCache[session.id] = records
        return records
    }

    /// The lift's all-time bests (`TrainingData.liftBests`).
    func liftBests(_ exerciseID: UUID) -> LiftBests {
        if let cached = liftBestsCache[exerciseID] { return cached }
        let own = data(for: exerciseID)
        let mode = own.exercise(exerciseID)?.mode ?? .strength
        let bests = mode == .cardio ? LiftBests() : TrainingData.liftBests(own.liftSessions(exerciseID: exerciseID), mode: mode)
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
    case .weight, .volume, .estimatedMax: return metric == .volume ? "\(weightUnit.rawValue) × reps" : weightUnit.rawValue
    case .reps, .topReps: return "reps"
    case .duration: return "min"
    case .distance: return DistanceDisplay.unit.rawValue
    case .pace: return "min/\(DistanceDisplay.unit.rawValue)"
    case .rpe: return "RPE"
    case .bodyWeightRatio: return "× body weight"
    }
}

private func progressValue(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .pace ? "\(clockText(value)) /\(DistanceDisplay.unit.rawValue)"
        : metric == .bodyWeightRatio ? "\(number(value, decimals: 2))×" : "\(number(value)) \(progressUnit(metric, weightUnit: unit))"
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

/// Date labels on a chart: days, or months with the year once the span passes a year, so "Mar 2025" never
/// reads as a day.
func axisDateFormat(span: TimeInterval) -> Date.FormatStyle {
    span > 366 * 86_400 ? .dateTime.month(.abbreviated).year() : .dateTime.month(.abbreviated).day()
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
           last.weight == set.weight, last.reps == set.reps, last.seconds == set.seconds,
           last.meters == set.meters, last.rpe == set.rpe, last.plan.kind == set.plan.kind,
           (set.reps != nil || last.plan.repTarget == set.plan.repTarget) {
            groups[groups.count - 1].append(set)
        } else { groups.append([set]) }
    }
    return groups.map { group in
        guard let set = group.first else { return "" }
        var parts: [String] = []
        if let reps = set.reps { parts.append("\(group.count) × \(reps)") }
        else if let target = untypedTarget(set.plan) { parts.append("\(group.count) × \(target)") }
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

/// Workouts, sets, volume, or time trained: a bar per week (per month for All) with the average, the
/// period in progress shown but left out of it. Tapping or sliding on a bar shows that period.
/// One week at a time (a month for All): its four figures, the weeks around it as bars, then its records and its
/// workouts, each opening its own screen. The week in progress is shown until another is picked.
struct TrainingWeeksView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let programID: UUID?
    let since: Date
    /// The range in days; 0 is all of history.
    let days: Int
    enum Measure: String, CaseIterable, Identifiable {
        case workouts = "Workouts", sets = "Sets", volume = "Volume", time = "Time"
        var id: String { rawValue }
    }
    /// The figure the bars chart, picked by tapping its tile.
    @AppStorage("progress.weeksMeasure") private var measure = Measure.workouts
    @State private var selectedDate: Date?
    private var unit: WeightUnit { store.data.settings.unit }

    var body: some View {
        let monthly = days == 0
        let buckets = store.data.trainingBuckets(programID: programID, since: since, monthly: monthly)
        Group {
            if buckets.allSatisfy({ $0.workouts == 0 }) {
                EmptyState(symbol: "calendar", text: "No workouts in this range.", compact: true)
            } else {
                let selected = selectedDate.flatMap { date in buckets.lastIndex { $0.start <= date } } ?? buckets.count - 1
                let bucket = buckets[selected]
                let sessions = bucket.sessionIDs.compactMap { id in store.data.sessions.first { $0.id == id } }
                let history = ProgressHistory.current(store.data)
                let records = sessions.flatMap { session in history.sessionRecords(session).map { (session: session.id, record: $0) } }
                VStack(alignment: .leading, spacing: 16) {
                    header(buckets, selected: selected, monthly: monthly)
                    tiles(bucket)
                    chart(buckets, selected: selected, monthly: monthly)
                    workoutList(sessions, recordSessions: Set(records.map(\.session)), monthly: monthly)
                    if !records.isEmpty { recordList(latestPerLift(records.map(\.record))) }
                }
            }
        }
        .onChange(of: since) { _, _ in selectedDate = nil }
    }

    // MARK: Header

    /// "This week  Nov 29 – Dec 5", or a past week's dates, with arrows to the weeks either side.
    private func header(_ buckets: [TrainingBucket], selected: Int, monthly: Bool) -> some View {
        let current = selected == buckets.count - 1
        let dates = periodTitle(buckets[selected].start, monthly: monthly)
        return HStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(current ? (monthly ? "This month" : "This week") : dates).font(.headline)
                if current { Text(dates).font(.subheadline).foregroundStyle(.secondary) }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .accessibilityElement(children: .combine).accessibilityIdentifier("weeks.period")
            Spacer(minLength: 4)
            step("chevron.left", label: monthly ? "Previous month" : "Previous week", enabled: selected > 0) {
                selectedDate = buckets[selected - 1].start
            }
            step("chevron.right", label: monthly ? "Next month" : "Next week", enabled: !current) {
                selectedDate = selected + 1 == buckets.count - 1 ? nil : buckets[selected + 1].start
            }
        }
    }

    private func step(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.body.weight(.semibold)).frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(enabled ? palette.action : Color.secondary.opacity(0.35)).disabled(!enabled)
        .accessibilityLabel(label)
    }

    /// "Nov 22 – 28", "Nov 29 – Dec 5", with the year when it is not this year; a month is "November 2026".
    private func periodTitle(_ start: Date, monthly: Bool) -> String {
        if monthly { return start.formatted(.dateTime.month(.wide).year()) }
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 6, to: start) ?? start
        let sameMonth = calendar.isDate(start, equalTo: end, toGranularity: .month)
        let range = "\(start.formatted(.dateTime.month(.abbreviated).day())) – \(sameMonth ? end.formatted(.dateTime.day()) : end.formatted(.dateTime.month(.abbreviated).day()))"
        return calendar.isDate(end, equalTo: .now, toGranularity: .year) ? range : "\(range), \(end.formatted(.dateTime.year()))"
    }

    // MARK: Figures

    /// The week's four figures; the one tapped is the one the bars chart.
    private func tiles(_ bucket: TrainingBucket) -> some View {
        HStack(spacing: 8) {
            ForEach(Measure.allCases) { choice in
                let chosen = choice == measure
                Button { measure = choice } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(choice.rawValue).font(.caption).foregroundStyle(.secondary)
                        Text(figure(bucket, choice)).font(.figure(18)).foregroundStyle(Color.primary).monospacedDigit()
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8)
                    .background(chosen ? palette.wash(.action) : palette.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay { if chosen { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(palette.action, lineWidth: 1.5) } }
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(choice.rawValue).accessibilityValue(figure(bucket, choice))
                .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("weeks.\(choice.rawValue)")
            }
        }
    }

    private func value(_ bucket: TrainingBucket, _ choice: Measure) -> Double {
        switch choice {
        case .workouts: return Double(bucket.workouts)
        case .sets: return Double(bucket.sets)
        case .volume: return unit.display(bucket.volume)
        case .time: return bucket.seconds / 3600
        }
    }

    /// "5", "82", "78k lb", "6.2 h"; time with nothing timed is a dash.
    private func figure(_ bucket: TrainingBucket, _ choice: Measure) -> String {
        switch choice {
        case .workouts: return "\(bucket.workouts)"
        case .sets: return "\(bucket.sets)"
        case .volume: return "\(weekShort(unit.display(bucket.volume))) \(unit.rawValue)"
        case .time: return bucket.seconds > 0 ? "\(number(bucket.seconds / 3600, decimals: 1)) h" : "–"
        }
    }

    // MARK: Chart

    private func chart(_ buckets: [TrainingBucket], selected: Int, monthly: Bool) -> some View {
        let values = buckets.map { value($0, measure) }
        let span = (buckets.last?.start ?? .now).timeIntervalSince(buckets.first?.start ?? .now)
        return Chart {
            ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
                BarMark(x: .value(monthly ? "Month" : "Week", bucket.start, unit: monthly ? .month : .weekOfYear), y: .value(measure.rawValue, values[index]))
                    .foregroundStyle(progressColor(0, scheme: scheme)).opacity(index == selected ? 1 : 0.4).cornerRadius(3)
            }
        }
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let amount = mark.as(Double.self) { Text(axis(amount)) } }
            }
        }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: monthly && span <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span)) } }
        .frame(height: 180)
        .accessibilityLabel("\(measure.rawValue) by \(monthly ? "month" : "week")")
    }

    private func axis(_ value: Double) -> String {
        switch measure {
        case .volume: return weekShort(value)
        case .time: return "\(number(value, decimals: 1)) h"
        default: return number(value, decimals: 1)
        }
    }

    // MARK: Records and workouts

    /// One record per lift, the latest it set in the period, in the order the lifts were first trained.
    private func latestPerLift(_ records: [RecordSet]) -> [RecordSet] {
        var latest: [UUID: RecordSet] = [:], order: [UUID] = []
        for record in records {
            if latest[record.exerciseID] == nil { order.append(record.exerciseID) }
            latest[record.exerciseID] = record
        }
        return order.compactMap { latest[$0] }
    }

    /// The records set in the period, as History words them; each opens its lift.
    private func recordList(_ records: [RecordSet]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Records").font(.caption).foregroundStyle(.secondary).padding(.bottom, 2)
            ForEach(Array(records.enumerated()), id: \.offset) { index, record in
                if index > 0 { Divider() }
                let unit = store.data.unit(for: record.exerciseID)
                NavigationLink { ExerciseProgress(exerciseID: record.exerciseID, programID: programID) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.best)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.name).foregroundStyle(Color.primary)
                            Text(recordBeatenText(record, unit: unit)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Text(setText(weight: record.weight, reps: record.reps, mode: record.mode, unit: unit)).monospacedDigit().foregroundStyle(Color.primary)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("weeks.records")
    }

    /// The period's workouts, oldest first, each with its figure for the measure charted; a star marks one that set
    /// a record.
    private func workoutList(_ sessions: [Session], recordSessions: Set<UUID>, monthly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Workouts").font(.caption).foregroundStyle(.secondary).padding(.bottom, 2)
            if sessions.isEmpty {
                Text(monthly ? "No workouts this month." : "No workouts this week.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 10)
            }
            ForEach(Array(sessions.enumerated()), id: \.element.id) { index, session in
                if index > 0 { Divider() }
                NavigationLink { SessionDetail(sessionID: session.id) } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(session.name.isEmpty ? "Workout" : session.name).foregroundStyle(Color.primary).lineLimit(1)
                            Text(session.startedAt, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day()).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        if recordSessions.contains(session.id) { Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.best) }
                        Text(rowFigure(session)).monospacedDigit().foregroundStyle(Color.primary)
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .accessibilityIdentifier("weeks.workouts")
    }

    /// A workout's figure for the measure charted; sets when the bars count workouts. A workout with no lifting
    /// (a run) shows its time.
    private func rowFigure(_ session: Session) -> String {
        if session.workingSetCount == 0 && measure != .time { return session.trainedSeconds.map(durationText) ?? "–" }
        switch measure {
        case .workouts, .sets: return counted(session.workingSetCount, "set")
        case .volume: return "\(weekShort(unit.display(session.volume))) \(unit.rawValue)"
        case .time: return session.trainedSeconds.map(durationText) ?? "–"
        }
    }
}

/// 48k, 4.8k, or 480.
private func weekShort(_ value: Double) -> String {
    value >= 10_000 ? "\(number(value / 1000, decimals: 0))k" : value >= 1000 ? "\(number(value / 1000, decimals: 1))k" : number(value, decimals: 0)
}
