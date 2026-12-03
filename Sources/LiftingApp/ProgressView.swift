import SwiftUI
import Charts
import LiftingCore

/// How the first Progress view is organized, set in Settings: by lift, on one chart, or a week at a time.
enum ProgressLayout: String, CaseIterable, Identifiable {
    case lifts, chart, week
    var id: String { rawValue }
    var title: String { self == .lifts ? "Lifts" : self == .chart ? "Chart" : "Week" }
}

struct ProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    @AppStorage("progress.layout") private var layout = ProgressLayout.lifts
    @AppStorage("progress.range") private var range = ProgressRange.quarter
    @AppStorage("progress.metric") private var metric = Metric.estimatedMax
    /// The program filter, kept across launches; a program no longer in history reads as All programs.
    @AppStorage("progress.program") private var savedProgramID = ""
    /// Up to six charted lifts. Each keeps its slot, and so its color, until it is removed.
    @AppStorage("progress.chartLifts") private var liftSlots = ""
    /// Charted lifts switched off from the legend.
    @AppStorage("progress.hiddenLifts") private var hiddenLifts = ""
    @AppStorage("progress.view") private var view = ProgressMode.exercises
    @AppStorage("progress.scale") private var scale = ChartScale.change
    @State private var choosingLifts = false

    private var selectedProgramID: UUID? {
        guard let id = UUID(uuidString: savedProgramID), store.data.recordedPrograms.contains(where: { $0.id == id }) else { return nil }
        return id
    }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: selectedProgramID, includeHidden: false)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    Picker("View", selection: $view) {
                        ForEach(ProgressMode.allCases) { mode in Text(mode == .exercises && layout == .week ? "Week" : mode.rawValue).tag(mode) }
                    }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("progress.view")
                    switch view {
                    case .exercises: exercises(history, toSearch: { scrollToSearch(proxy) })
                    case .muscles: MuscleAnalyticsView(programID: selectedProgramID).card()
                    case .cardio: CardioProgressView(programID: selectedProgramID, range: $range).card()
                    case .body: BodyWeightView(range: $range).card()
                    }
                }
                .padding(16).padding(.bottom, tabBarRoom).readableWidth()
            }
        }
        .background(palette.background)
        .navigationTitle("Progress")
        // A restore gives exercises new identities; start the chart from the defaults when none of its lifts remain.
        .onChange(of: history.lifts.map(\.id), initial: true) { _, _ in seedChartedLifts(history) }
        .toolbar {
            // Body weight has no program.
            if view != .body {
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

    /// Once the keyboard is up, the lift search field goes to the top of the page so its results show above
    /// the keyboard rather than behind it.
    private func scrollToSearch(_ proxy: ScrollViewProxy) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            withAnimation { proxy.scrollTo(LiftsCard.searchID, anchor: .top) }
        }
    }

    @ViewBuilder private func exercises(_ history: ProgressHistory, toSearch: @escaping () -> Void) -> some View {
        if history.lifts.isEmpty {
            let hidden = ProgressHistory.current(store.data, programID: selectedProgramID).exercises.filter { $0.hiddenFromProgress == true }
            VStack(alignment: .leading, spacing: 0) {
                EmptyState(symbol: "chart.xyaxis.line", text: history.exercises.isEmpty ? (selectedProgramID == nil ? "No lifts logged." : "No lifts logged in this program.") : "No lifts logged. Cardio is under Cardio.", compact: true)
                if !hidden.isEmpty { Divider(); HiddenExercisesRow(count: hidden.count, programID: selectedProgramID) }
            }.card(padding: 16)
        } else {
            switch layout {
            case .lifts:
                RecordsCard(history: history, programID: selectedProgramID)
                LiftsCard(history: history, programID: selectedProgramID, range: $range, onSearch: toSearch)
            case .week:
                WeekReview(programID: selectedProgramID)
            case .chart:
                chartCard(history)
                RecordsCard(history: history, programID: selectedProgramID)
                LiftsCard(history: history, programID: selectedProgramID, range: $range, onSearch: toSearch)
            }
        }
    }
}

/// A menu's title with the choice chevron after it, kept on one line.
struct MenuLabel: View {
    let title: String
    var body: some View {
        HStack(spacing: 4) {
            Text(title).lineLimit(1)
            Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
        }.fixedSize()
    }
}

private enum ProgressMode: String, CaseIterable, Identifiable {
    case exercises = "Exercises", muscles = "Muscles", cardio = "Cardio", body = "Body Weight"
    var id: Self { self }
}

// MARK: Chart layout

struct ChartedLift {
    let slot: Int
    let exercise: Exercise
    let on: Bool
}

extension ProgressView {
    private static let liftLimit = 6
    private var slots: [UUID?] {
        var ids = liftSlots.split(separator: ",", omittingEmptySubsequences: false).map { UUID(uuidString: String($0)) }
        while ids.count < Self.liftLimit { ids.append(nil) }
        return Array(ids.prefix(Self.liftLimit))
    }
    private var hiddenIDs: Set<UUID> { Set(hiddenLifts.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }
    private func save(_ slots: [UUID?], hidden: Set<UUID>) {
        liftSlots = slots.map { $0?.uuidString ?? "" }.joined(separator: ",")
        hiddenLifts = hidden.filter { slots.contains($0) }.map(\.uuidString).joined(separator: ",")
    }

    @ViewBuilder private func chartCard(_ history: ProgressHistory) -> some View {
        let lifts = chartedLifts(history)
        let tracks = history.liftTracks(lifts.filter(\.on).map { ($0.slot, $0.exercise) }, metric: metric, range: range)
        // Lifts on their own scales share one axis as change from the start of the range.
        let scalable = [.weight, .estimatedMax, .volume].contains(metric) && lifts.filter(\.on).count > 1
        let liftsButton = Button { choosingLifts = true } label: {
            MenuLabel(title: lifts.isEmpty ? "Choose lifts" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts")
        }.accessibilityLabel("Charted lifts").accessibilityIdentifier("progress.lifts")
        let scaleMenu = Menu {
            Picker("Scale", selection: $scale) { ForEach(ChartScale.allCases) { Text($0.title).tag($0) } }
        } label: { MenuLabel(title: scale.title) }.accessibilityLabel("Scale").accessibilityValue(scale.title).accessibilityIdentifier("progress.scale")
        let metricMenu = Menu {
            Picker("Metric", selection: $metric) { ForEach([Metric.estimatedMax, .weight, .volume, .topReps, .reps]) { Text($0.title).tag($0) } }
        } label: { MenuLabel(title: metric.title) }.accessibilityLabel("Metric").accessibilityValue(metric.title).accessibilityIdentifier("progress.metric")
        VStack(alignment: .leading, spacing: 14) {
            // One row when the three fit on one line unbroken; otherwise the lifts get their own line.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) {
                    liftsButton
                    Spacer(minLength: 0)
                    if scalable { scaleMenu }
                    metricMenu
                }
                VStack(alignment: .leading, spacing: 10) {
                    liftsButton
                    HStack(spacing: 16) {
                        if scalable { scaleMenu }
                        metricMenu
                        Spacer(minLength: 0)
                    }
                }
            }
            ProgressRangePicker(range: $range)
            ProgressLineChart(tracks: tracks, metric: metric, unit: store.data.settings.unit, height: 270, showsLegend: false, labelsLineEnds: true,
                              scale: scalable ? scale : .actual,
                              emptyText: lifts.isEmpty ? "Choose lifts to chart from the menu above." : "Turn on a lift below to chart it.")
            liftLegend(lifts, highReps: metric == .estimatedMax && !(scalable && scale == .change) ? Set(tracks.filter(\.highReps).map(\.id)) : [],
                       showsLightDays: tracks.contains { track in track.points.contains { track.light.contains($0.id) } })
        }
        .card()
        .sheet(isPresented: $choosingLifts) {
            LiftPicker(lifts: history.lifts, charted: Set(lifts.map(\.exercise.id)), limit: Self.liftLimit) { id, charted in setCharted(id, charted) }
                .environment(\.palette, palette)
        }
    }

    /// The charted lifts logged in the current program filter, in slot order.
    private func chartedLifts(_ history: ProgressHistory) -> [ChartedLift] {
        let hidden = hiddenIDs
        return slots.enumerated().compactMap { slot, id in
            guard let id, let exercise = history.lifts.first(where: { $0.id == id }) else { return nil }
            return ChartedLift(slot: slot, exercise: exercise, on: !hidden.contains(id))
        }
    }

    /// Fresh, or after a restore left none of the charted lifts: the six lifts logged in the most sessions
    /// (the main lifts, not one day's accessories), the most recent first among equals, with four switched on.
    /// Slots the lifter emptied on purpose stay empty.
    private func seedChartedLifts(_ history: ProgressHistory) {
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
        }.prefix(Self.liftLimit).map(\.id)
        guard !chosen.isEmpty else { return }
        save(chosen.map(Optional.some), hidden: Set(chosen.dropFirst(4)))
    }

    private func setCharted(_ id: UUID, _ charted: Bool) {
        var current = slots
        var hidden = hiddenIDs
        if charted {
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

    /// The legend doubles as the switch for each charted lift.
    private func liftLegend(_ lifts: [ChartedLift], highReps: Set<UUID>, showsLightDays: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 2) {
            ForEach(lifts, id: \.exercise.id) { lift in
                let color = progressColor(lift.slot, scheme: scheme)
                Button { toggleShown(lift.exercise.id) } label: {
                    HStack(spacing: 7) {
                        Circle().fill(lift.on ? color : .clear).overlay(Circle().strokeBorder(lift.on ? color : Color.secondary.opacity(0.6), lineWidth: 1.5)).frame(width: 9, height: 9)
                        Text(highReps.contains(lift.exercise.id) ? "\(lift.exercise.name) (high reps)" : lift.exercise.name).font(.footnote).foregroundStyle(lift.on ? Color.primary : Color.secondary).lineLimit(1)
                    }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(lift.exercise.name).accessibilityValue(lift.on ? "Shown" : "Hidden").accessibilityHint("Shows or hides this lift on the chart")
            }
            if showsLightDays {
                HStack(spacing: 7) {
                    Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 9, height: 9)
                    Text("Light day, off the line").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

/// Chooses the charted lifts from a searchable list, up to the limit.
private struct LiftPicker: View {
    @Environment(\.dismiss) private var dismiss
    let lifts: [Exercise]
    @State var charted: Set<UUID>
    let limit: Int
    let change: (UUID, Bool) -> Void
    @State private var search = ""

    var body: some View {
        let shown = lifts.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
        NavigationStack {
            ThemedForm {
                Section {
                    if shown.isEmpty { Text("No matching exercises.").foregroundStyle(.secondary) }
                    ForEach(shown) { exercise in
                        let on = charted.contains(exercise.id)
                        Button {
                            if on { charted.remove(exercise.id) } else { charted.insert(exercise.id) }
                            change(exercise.id, !on)
                        } label: {
                            HStack {
                                Text(exercise.name).foregroundStyle(Color.primary)
                                Spacer()
                                if on { Image(systemName: "checkmark").fontWeight(.semibold) }
                            }.contentShape(Rectangle())
                        }
                        .disabled(!on && charted.count >= limit)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                } footer: { Text("Chart up to \(limit) lifts.") }
            }
            .formStyle(.grouped)
            .searchable(text: $search, prompt: "Search lifts")
            .navigationTitle("Chart Lifts").inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Image(systemName: "checkmark") }.accessibilityLabel("Done") } }
        }
        .presentationDetents([.medium, .large])
    }
}
