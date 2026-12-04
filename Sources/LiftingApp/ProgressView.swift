import SwiftUI
import Charts
import LiftingCore

struct ProgressView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    @State private var search = ""
    // Every choice here is kept on the device until it is changed.
    @AppStorage("progress.metric") private var savedMetric = Metric.weight
    @AppStorage("progress.range") private var range = ProgressRange.all
    /// The program filter; a program no longer in history reads as All programs.
    @AppStorage("progress.program") private var savedProgramID = ""
    /// Up to six charted lifts. Each keeps its slot, and so its color, until it is removed.
    @AppStorage("progress.chartLifts") private var liftSlots = ""
    /// Charted lifts switched off from the legend.
    @AppStorage("progress.hiddenLifts") private var hiddenLifts = ""
    @State private var initialized = false
    @AppStorage("progress.view") private var view = ProgressMode.exercises

    private var selectedProgramID: UUID? {
        guard let id = UUID(uuidString: savedProgramID), store.data.recordedPrograms.contains(where: { $0.id == id }) else { return nil }
        return id
    }
    /// The chart's metric; one kept from a metric this chart no longer offers reads as Top weight.
    private var metric: Metric {
        get { ProgressHistory.metrics(for: .strength).contains(savedMetric) ? savedMetric : .weight }
        nonmutating set { savedMetric = newValue }
    }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: selectedProgramID, includeHidden: false)
        let hidden = ProgressHistory.current(store.data, programID: selectedProgramID).exercises.filter { $0.hiddenFromProgress == true }
        let lifts = chartedLifts(history)
        let tracks = history.liftTracks(lifts, metric: metric, range: range)
        let records = history.records(preferredMetric: metric).filter {
            search.isEmpty || $0.exercise.name.localizedCaseInsensitiveContains(search)
        }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                Picker("View", selection: $view) { ForEach(ProgressMode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("progress.view")
                let unlogged = view == .exercises && history.exercises.isEmpty
                VStack(alignment: .leading, spacing: 14) {
                    if view == .exercises && !unlogged {
                        HStack {
                            liftMenu(lifts, history: history)
                            Spacer(minLength: 8)
                            ProgressMetricPicker(metric: Binding(get: { metric }, set: { metric = $0 }), metrics: ProgressHistory.metrics(for: .strength))
                        }
                    }
                    if !unlogged { ProgressRangePicker(range: $range) }
                    switch view {
                    case .exercises where unlogged:
                        EmptyState(symbol: "chart.xyaxis.line", text: selectedProgramID == nil ? "No lifts logged." : "No lifts logged in this program.", compact: true)
                    case .exercises:
                        ProgressLineChart(tracks: tracks, metric: metric, unit: store.data.settings.unit, height: 270, showsLegend: false, labelsLineEnds: true,
                                          emptyText: lifts.isEmpty ? "Choose lifts to chart from the menu above." : "Turn on a lift below to chart it.")
                        liftLegend(lifts, showsLightDays: tracks.contains { track in track.points.contains { track.light.contains($0.id) } })
                    case .muscles: MuscleAnalyticsView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                    case .cardio: CardioProgressView(programID: selectedProgramID, since: range.since, days: range.rawValue)
                    case .body: BodyWeightView(since: range.since)
                    }
                }
                .card()

                if view == .exercises, !unlogged || !hidden.isEmpty { SectionTitle(title: "Records").padding(.top, 4); VStack(alignment: .leading, spacing: 10) {
                    if !unlogged { recordSearch }
                    if records.isEmpty && !unlogged { EmptyState(symbol: "magnifyingglass", text: "No matching exercises.", compact: true) }
                    ForEach(records) { record in
                        NavigationLink { ExerciseProgress(exerciseID: record.exercise.id, programID: selectedProgramID) } label: {
                            ProgressRecordRow(record: record, unit: store.data.unit(for: record.exercise.id))
                        }
                        .buttonStyle(.plain)
                        .contextMenu { Button("Hide from Progress", systemImage: "eye.slash") { store.setHiddenFromProgress(record.exercise.id, true) } }
                        if record.id != records.last?.id { Divider() }
                    }
                    if !hidden.isEmpty {
                        if !records.isEmpty { Divider() }
                        NavigationLink { HiddenExercisesView(programID: selectedProgramID) } label: {
                            HStack {
                                Text("Hidden exercises").foregroundStyle(.primary)
                                Spacer()
                                Text("\(hidden.count)").foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                            }.padding(.vertical, 7).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityIdentifier("progress.hidden")
                    }
                }
                .card(padding: 16)
                }
            }
            .padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }
        .background(palette.background)
        .navigationTitle("Progress")
        // A restore gives exercises new identities; start the chart from the defaults when none of its lifts remain.
        .onChange(of: history.lifts.map(\.id), initial: true) { _, _ in chooseRecentLifts(history) }
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if history.tracks(metric: metric).isEmpty, let exercise = history.exercises.first {
                metric = history.preferredMetric(for: exercise, preferred: metric)
            }
        }
        .onChange(of: selectedProgramID) { _, _ in
            search = ""
            let scoped = ProgressHistory.current(store.data, programID: selectedProgramID, includeHidden: false)
            if scoped.tracks(metric: metric).isEmpty, let exercise = scoped.exercises.first { metric = scoped.preferredMetric(for: exercise, preferred: metric) }
        }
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

extension ProgressView {
    private var recordSearch: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search logged exercises", text: $search).textFieldStyle(.plain).accessibilityIdentifier("progress.search")
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(palette.field, in: Capsule())
    }
}

// MARK: Charted lifts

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

    /// The charted lifts logged in the current program filter, in slot order.
    private func chartedLifts(_ history: ProgressHistory) -> [ChartedLift] {
        let hidden = hiddenIDs
        return slots.enumerated().compactMap { slot, id in
            guard let id, let exercise = history.exercises.first(where: { $0.id == id }) else { return nil }
            return ChartedLift(slot: slot, exercise: exercise, on: !hidden.contains(id))
        }
    }

    /// First visit, or after a restore left none of the charted lifts: the six lifts logged in the most sessions
    /// (the main lifts, not one day's accessories), the most recent first among equals, with four switched on.
    /// Slots the lifter emptied on purpose stay empty.
    private func chooseRecentLifts(_ history: ProgressHistory) {
        let ids = slots.compactMap { $0 }
        guard liftSlots.isEmpty || (!ids.isEmpty && !ids.contains(where: { store.data.exercise($0) != nil })) else { return }
        var count: [UUID: Int] = [:], last: [UUID: Date] = [:]
        for session in history.data.sessions {
            for item in Set(session.exercises.filter { $0.sets.contains { $0.completedAt != nil && $0.plan.kind != .warmup } }.map(\.exerciseID)) {
                count[item, default: 0] += 1
                last[item] = max(last[item] ?? .distantPast, session.startedAt)
            }
        }
        let chosen = history.exercises.filter { $0.mode != .cardio }.sorted {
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

    private func liftMenu(_ lifts: [ChartedLift], history: ProgressHistory) -> some View {
        let charted = Set(lifts.map(\.exercise.id))
        let full = slots.compactMap { $0 }.count >= Self.liftLimit
        return Menu {
            Section("Chart up to \(Self.liftLimit) lifts") {
                ForEach(history.exercises.filter { $0.mode != .cardio }) { exercise in
                    Toggle(exercise.name, isOn: Binding(get: { charted.contains(exercise.id) }, set: { setCharted(exercise.id, $0) }))
                        .disabled(full && !charted.contains(exercise.id))
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(lifts.isEmpty ? "Choose lifts" : "\(lifts.filter(\.on).count) of \(lifts.count) lifts").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
            }
        }
        .accessibilityLabel("Charted lifts").accessibilityIdentifier("progress.lifts")
    }

    /// The legend doubles as the switch for each charted lift.
    private func liftLegend(_ lifts: [ChartedLift], showsLightDays: Bool) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 2) {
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
                    Text("Light day, off the line").font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading).accessibilityElement(children: .combine)
            }
        }
    }
}

struct ExerciseProgress: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let exerciseID: UUID
    let programID: UUID?
    @State private var selectedVariant: UUID?
    @State private var metric = Metric.weight
    @AppStorage("progress.detailRange") private var range = ProgressRange.all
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
    private var variants: [Variant] { store.data.variants.filter { $0.exerciseID == exerciseID } }
    /// One lift, so its own unit.
    private var unit: WeightUnit { store.data.unit(for: exerciseID) }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let availableTracks = history.tracks(exerciseID: exerciseID, metric: metric)
        let tracks = history.tracks(exerciseID: exerciseID, variantID: selectedVariant, metric: metric, range: range)
        let sessions = resultSessions(history)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    if availableTracks.count > 1 {
                        trackPicker(availableTracks)
                    }
                    HStack {
                        ProgressMetricPicker(metric: chosenMetric, metrics: ProgressHistory.metrics(for: exercise?.mode ?? .strength))
                        Spacer()
                        Text(progressUnit(metric, weightUnit: unit)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressRangePicker(range: $range)
                    ProgressLineChart(tracks: tracks, metric: metric, unit: unit, height: 260, barMetrics: [.volume, .duration, .distance])
                    if !tracks.isEmpty {
                        Divider()
                        ProgressStatistics(tracks: tracks, metric: metric, unit: unit)
                    }
                }
                .card()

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

    /// The heaviest weight lifted for at least 1, 3, 5, 8, 10, and 12 reps, up to the most reps logged.
    @ViewBuilder private func repRecords(_ history: ProgressHistory) -> some View {
        let records = exercise?.mode == .strength ? history.data(for: exerciseID).repRecords(exerciseID: exerciseID, variantID: selectedVariant) : []
        if !records.isEmpty {
            SectionTitle(title: "Rep records")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(records, id: \.reps) { record in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.reps == 1 ? "1 rep" : "\(record.reps) reps").font(.caption).foregroundStyle(.secondary)
                        Text("\(number(unit.display(record.weight))) \(unit.rawValue)").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(record.date.formatted(Calendar.current.isDate(record.date, equalTo: .now, toGranularity: .year)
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

/// Exercises left out of the Progress overview, with a way to show each again.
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
            } footer: { Text("Hidden exercises are left out of the Progress chart and records. Their history is kept.") }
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
    /// From the start of the day, so a range holds whole days.
    var since: Date {
        self == .all ? .distantPast : Calendar.current.date(byAdding: .day, value: -rawValue, to: Calendar.current.startOfDay(for: .now)) ?? .distantPast
    }
}

private enum ProgressMode: String, CaseIterable, Identifiable {
    case exercises = "Exercises", muscles = "Muscles", cardio = "Cardio", body = "Body Weight"
    var id: Self { self }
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
                                Text(bars ? "Light day" : "Light day, off the line").font(.caption).foregroundStyle(.secondary)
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
                AxisValueLabel { if let value = mark.as(Double.self) { Text(metric == .pace ? clockText(value) : number(value)) } }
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
                                Text(number(end.value)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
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

    /// Each line's latest regular point in plot coordinates, nudged apart so the labels never overlap.
    private func lineEnds(_ proxy: ChartProxy) -> [(id: String, value: Double, x: CGFloat, y: CGFloat)] {
        var ends = tracks.compactMap { track -> (id: String, value: Double, x: CGFloat, y: CGFloat)? in
            guard let last = track.data.last(where: { !$0.light }), let x = proxy.position(forX: last.date), let y = proxy.position(forY: last.value) else { return nil }
            return (last.id, last.value, x, y)
        }.sorted { $0.y < $1.y }
        for index in ends.indices.dropFirst() where ends[index].y - ends[index - 1].y < 14 { ends[index].y = ends[index - 1].y + 14 }
        return ends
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

struct ProgressRecord: Identifiable {
    let exercise: Exercise
    let metric: Metric
    let tracks: [ProgressTrack]
    /// Each session's heaviest set, for lifts with logged weights.
    var tops: [TopSet] = []
    /// Each session's cardio, for cardio exercises.
    var efforts: [CardioEffort] = []
    var id: UUID { exercise.id }
    /// The heaviest set ever, more reps breaking a tie.
    var bestTop: TopSet? { tops.max { $0.weight == $1.weight ? $0.reps < $1.reps : $0.weight < $1.weight } }
    var latest: ProgressChartDatum? { tracks.flatMap(\.data).max { $0.date < $1.date } }
    var best: Double { tracks.flatMap(\.points).map(\.value).max() ?? 0 }
}

private struct ProgressRecordRow: View {
    @Environment(\.palette) private var palette
    let record: ProgressRecord
    let unit: WeightUnit
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                Text(record.exercise.name).font(.headline).foregroundStyle(.primary)
                if let latest = record.latest {
                    let track = record.tracks.first { $0.id == latest.trackID }
                    Text(record.tracks.count > 1 ? "\(track?.shortLabel ?? "") · \(latest.date.formatted(.dateTime.month(.abbreviated).day()))" : latest.date.formatted(.dateTime.month(.abbreviated).day()))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 5) {
                if let latest = record.tops.last, let best = record.bestTop {
                    // The latest top set, then either that it is the record or what the record is.
                    Text(setText(latest)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).monospacedDigit()
                    if best.weight > latest.weight || (best.weight == latest.weight && best.reps > latest.reps) {
                        Text("Best \(setText(best))").font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Label("Record", systemImage: "star.fill").labelStyle(TightLabelStyle()).font(.caption.weight(.medium)).foregroundStyle(palette.best)
                    }
                } else if let latest = record.efforts.last {
                    // The latest session's distance and time, then either that it is the longest or what the longest is.
                    let byDistance = record.efforts.contains { $0.meters > 0 }
                    let length: (CardioEffort) -> Double = { byDistance ? $0.meters : $0.seconds }
                    let longest = record.efforts.max { length($0) < length($1) } ?? latest
                    Text([latest.meters > 0 ? distanceText(latest.meters) : nil, latest.seconds > 0 ? clockText(latest.seconds) : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.primary).monospacedDigit()
                    if length(longest) > length(latest) {
                        Text("Longest \(byDistance ? distanceText(longest.meters) : clockText(longest.seconds))").font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Label("Longest", systemImage: "star.fill").labelStyle(TightLabelStyle()).font(.caption.weight(.medium)).foregroundStyle(palette.best)
                    }
                } else {
                    let latest = record.latest?.value ?? 0
                    Text(progressValue(latest, metric: record.metric, unit: unit)).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).monospacedDigit()
                    if record.best > latest {
                        Text("\(record.metric == .rpe ? "Peak" : "Best") \(progressValue(record.best, metric: record.metric, unit: unit))").font(.caption.weight(.medium)).foregroundStyle(.secondary).monospacedDigit()
                    } else if record.metric != .rpe {
                        Label("Record", systemImage: "star.fill").labelStyle(TightLabelStyle()).font(.caption.weight(.medium)).foregroundStyle(palette.best)
                    }
                }
            }
            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
    private func setText(_ set: TopSet) -> String { "\(number(unit.display(set.weight))) \(unit.rawValue) × \(set.reps)" }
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
    private var recordCache: [Metric: [ProgressRecord]] = [:]
    private var trackCache: [TrackKey: [ProgressTrack]] = [:]
    private var lightCache: [LightKey: Set<UUID>] = [:]
    private var liftRecordCache: [UUID: [LiftRecord]] = [:]
    private var creditCache: [MuscleCredit]?
    private var effortCache: [UUID: [CardioEffort]] = [:]
    private var cardioCache: [CardioKey: [VolumeBucket]] = [:]
    private struct TrackKey: Hashable {
        var exerciseID: UUID? = nil, variantID: UUID? = nil, lifts: [String] = []
        let metric: Metric, range: ProgressRange
    }
    private struct LightKey: Hashable { let exerciseID: UUID, variantID: UUID?, estimates: Bool }
    private struct CardioKey: Hashable { let since: Date, exerciseID: UUID?, distance: Bool, monthly: Bool }

    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], variants: [Variant], programs: [TrainingProgram], unit: WeightUnit, distance: DistanceUnit
        /// Ranges run back from today, so a new day starts fresh.
        let day: Date
    }
    private struct Scope: Hashable {
        let programID: UUID?, includeHidden: Bool
    }
    private static var cache: (source: Source, histories: [Scope: ProgressHistory])?

    /// The overview leaves out exercises hidden from Progress; an exercise's own screen, Muscles, and Cardio
    /// include them.
    static func current(_ data: TrainingData, programID: UUID? = nil, includeHidden: Bool = true) -> ProgressHistory {
        let source = Source(sessions: data.sessions, exercises: data.exercises, variants: data.variants, programs: data.programs, unit: data.settings.unit,
                            distance: DistanceDisplay.unit, day: Calendar.current.startOfDay(for: .now))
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

    /// The overview's lines: one for each charted lift that is switched on, across all its tracks, colored by its slot.
    func liftTracks(_ lifts: [ChartedLift], metric: Metric, range: ProgressRange) -> [ProgressTrack] {
        let shown = lifts.filter(\.on)
        let key = TrackKey(lifts: shown.map { "\($0.slot) \($0.exercise.id)" }, metric: metric, range: range)
        if let cached = trackCache[key] { return cached }
        let tracks = shown.compactMap { lift -> ProgressTrack? in
            // Lifts sharing one chart share the app's unit.
            let points = points(exerciseID: lift.exercise.id, metric: metric, since: range.since, unit: data.settings.unit)
            guard !points.isEmpty else { return nil }
            return ProgressTrack(id: lift.exercise.id, exerciseID: lift.exercise.id, label: lift.exercise.name, shortLabel: lift.exercise.name,
                                 colorIndex: lift.slot, points: points, light: lightSessions(exerciseID: lift.exercise.id, metric: metric))
        }
        trackCache[key] = tracks
        return tracks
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
        let key = LightKey(exerciseID: exerciseID, variantID: variantID, estimates: metric == .estimatedMax)
        if let cached = lightCache[key] { return cached }
        let own = data(for: exerciseID)
        let light = metric == .estimatedMax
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

    func records(preferredMetric: Metric) -> [ProgressRecord] {
        if let cached = recordCache[preferredMetric] { return cached }
        let records = exercises.map { exercise in
            // Cardio lists its distance (or time), whatever the lifts' metric.
            let metric = self.preferredMetric(for: exercise, preferred: exercise.mode == .cardio ? .distance : preferredMetric)
            let own = data(for: exercise.id)
            return ProgressRecord(exercise: exercise, metric: metric, tracks: tracks(exerciseID: exercise.id, metric: metric),
                                  tops: exercise.mode == .strength ? own.topSets(exerciseID: exercise.id) : [],
                                  efforts: exercise.mode == .cardio ? own.cardioEfforts(exerciseID: exercise.id) : [])
        }
        recordCache[preferredMetric] = records
        return records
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
    }
}

private func progressValue(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    metric == .pace ? "\(clockText(value)) /\(DistanceDisplay.unit.rawValue)" : "\(number(value)) \(progressUnit(metric, weightUnit: unit))"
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
