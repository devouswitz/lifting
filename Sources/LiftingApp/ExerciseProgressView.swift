import SwiftUI
import Charts
import LiftingCore

struct ExerciseProgress: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let exerciseID: UUID
    let programID: UUID?
    @State private var selectedVariant: UUID?
    @State private var metric = Metric.estimatedMax
    @AppStorage("progress.detailRange") private var range = ProgressRange.all
    @State private var variantEditor: Variant?
    @State private var editingExercise = false
    @State private var initialized = false
    /// Results shown so far; a lift logged hundreds of times builds them a page at a time.
    @State private var resultLimit = 30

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
    private var unit: WeightUnit { store.data.settings.unit }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let mode = exercise?.mode ?? .strength
        let series = history.liftSeries(exerciseID)
        // A lift trained mostly above 12 reps charts its estimate from sets of up to 30.
        let highReps = mode != .cardio && series.basis == .highRep && metric == .estimatedMax
        let repCap = highReps ? 30 : 12
        let availableTracks = history.tracks(exerciseID: exerciseID, metric: metric, repCap: repCap)
        // A cardio exercise keeps the color it has in the Cardio view.
        let colorOffset = mode == .cardio ? history.cardioColor(exerciseID) ?? 0 : 0
        let tracks = history.tracks(exerciseID: exerciseID, variantID: selectedVariant, metric: metric, range: range, repCap: repCap).map { $0.colored(from: colorOffset) }
        let allTime = history.tracks(exerciseID: exerciseID, variantID: selectedVariant, metric: metric, repCap: repCap)
        let best = [.estimatedMax, .weight, .topReps].contains(metric) ? allTime.flatMap(\.regularPoints).map(\.value).max() : nil
        let sessions = resultSessions(history)
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    if availableTracks.count > 1 {
                        trackPicker(availableTracks)
                    }
                    HStack {
                        ProgressMetricPicker(metric: chosenMetric, metrics: ProgressHistory.metrics(for: mode))
                        Spacer()
                    }
                    ProgressRangePicker(range: $range)
                    // A selected session's readout takes the statistics' place, so nothing under the chart moves.
                    ProgressLineChart(tracks: tracks, metric: metric, unit: unit, height: 260, barMetrics: [.volume, .reps, .duration, .distance], best: best,
                                      sets: { selectionSets($0, history: history) }, title: "\(metric.title) for \(exercise?.name ?? "this exercise")",
                                      footer: tracks.isEmpty ? nil : AnyView(statistics(tracks: tracks, allTime: allTime, mode: mode, series: series)))
                    if highReps, !tracks.isEmpty { Text("From sets above 12 reps. Less exact.").font(.caption).foregroundStyle(.secondary) }
                    if mode == .bodyweight, !series.sessions.contains(where: { $0.sets.contains { $0.load != nil } }) {
                        NavigationLink { BodyWeightScreen() } label: {
                            HStack(spacing: 4) { Text("Log body weight to chart load."); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)) }
                                .font(.caption)
                        }.accessibilityIdentifier("progress.logBodyWeight")
                    }
                }
                .card()

                repRecords(history, series: series)
                cardioBests(history)

                SectionTitle(title: "Results")
                VStack(alignment: .leading, spacing: 16) {
                    if sessions.isEmpty { EmptyState(symbol: "clock", text: "No logged sets in this range.", compact: true) }
                    let shown = sessions.prefix(resultLimit)
                    ForEach(shown) { session in
                        NavigationLink { SessionDetail(sessionID: session.id) } label: {
                            resultRow(session, history: history, records: series.records.filter { $0.sessionID == session.id })
                        }
                        .buttonStyle(.plain)
                        if session.id != shown.last?.id { Divider() }
                    }
                    if sessions.count > resultLimit {
                        Divider()
                        Button("Show More (\(sessions.count - resultLimit))") { resultLimit += 30 }
                            .font(.subheadline).frame(maxWidth: .infinity, minHeight: 36)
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
                // The trend's own measure: estimated 1RM, or most reps for a lift with no known load.
                if exercise.mode == .cardio { metric = history.preferredMetric(for: exercise, variantID: selectedVariant, preferred: .distance) }
                else if series.basis == .highRep { metric = .estimatedMax }
                else { metric = history.preferredMetric(for: exercise, variantID: selectedVariant, preferred: series.basis == .reps ? .topReps : .estimatedMax) }
            }
            validateTrack()
        }
        .onChange(of: metric) { _, _ in validateTrack() }
        .onChange(of: range) { _, _ in resultLimit = 30 }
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

    private func statistics(tracks: [ProgressTrack], allTime: [ProgressTrack], mode: ExerciseMode, series: LiftSeries) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            ProgressStatistics(tracks: tracks, metric: metric, unit: unit, allTime: allTime)
            if mode == .strength, metric == .estimatedMax, let ratio = bodyWeightRatio(series) {
                Text("\(number(ratio, decimals: 2)) × body weight").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }
    }

    /// The heaviest weight lifted for at least 1, 3, 5, 8, 10, and 12 reps, up to the most reps logged, after the
    /// best estimated 1RM. A date in the last 30 days is in the Best color.
    @ViewBuilder private func repRecords(_ history: ProgressHistory, series: LiftSeries) -> some View {
        let records = exercise?.mode == .strength ? history.data(for: exerciseID).repRecords(exerciseID: exerciseID, variantID: selectedVariant) : []
        let sessions = selectedVariant == nil ? series.sessions : history.data(for: exerciseID).liftSessions(exerciseID: exerciseID, variantID: selectedVariant)
        let estimate = series.basis == .estimatedMax ? sessions.filter { $0.estimatedMax != nil }.max { $0.estimatedMax! < $1.estimatedMax! } : nil
        if !records.isEmpty || estimate != nil {
            SectionTitle(title: "Rep records")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                if let estimate, let value = estimate.estimatedMax {
                    tile("Est. 1RM", value: estimateText(value, unit: unit), date: estimate.date,
                         detail: estimate.estimatedMaxSet.map { liftSetText($0, mode: exercise?.mode ?? .strength, unit: unit) })
                }
                ForEach(records, id: \.reps) { record in
                    tile(record.reps == 1 ? "1 rep" : "\(record.reps) reps", value: "\(number(unit.display(record.weight))) \(unit.rawValue)", date: record.date)
                }
            }
        }
    }

    private func tile(_ title: String, value: String, date: Date, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            Text(value).font(.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            Text([shortDate(date), detail].compactMap { $0 }.joined(separator: " · "))
                .font(.caption2).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(date >= Date.now.addingTimeInterval(-30 * 86_400) ? palette.best : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The latest estimated 1RM over the 7-day average body weight at that workout, from a weigh-in in the
    /// 60 days before it, so one heavy morning does not move it.
    private func bodyWeightRatio(_ series: LiftSeries) -> Double? {
        guard series.basis == .estimatedMax, let point = series.latestPoint else { return nil }
        guard let average = BodyWeightHistory.current(store.data.bodyWeights).trend.last(where: { $0.date <= point.date && $0.date >= point.date.addingTimeInterval(-60 * 86_400) })?.average, average > 0 else { return nil }
        return point.value / average
    }

    /// The sets a selected session logged, for the chart's readout.
    private func selectionSets(_ sessionID: UUID, history: ProgressHistory) -> String? {
        guard let session = history.data(for: exerciseID).sessions.first(where: { $0.id == sessionID }) else { return nil }
        let items = session.exercises.filter { $0.exerciseID == exerciseID && (selectedVariant == nil || $0.variantID == selectedVariant) }
        let text = items.map { setsText($0, unit: unit) }.joined(separator: "\n")
        return text.isEmpty ? nil : text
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

    private func resultRow(_ session: Session, history: ProgressHistory, records: [LiftRecord]) -> some View {
        let severalTracks = history.tracks(exerciseID: exerciseID, metric: metric).count > 1
        let mode = exercise?.mode ?? .strength
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(session.startedAt, format: .dateTime.month(.abbreviated).day().year()).font(.headline)
                if !records.isEmpty {
                    Image(systemName: records.contains { $0.kind != .reps } ? "star.fill" : "star").font(.caption).foregroundStyle(palette.best)
                        .accessibilityLabel("Record")
                }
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
                    Text(setsText(item, unit: unit))
                        .font(.subheadline).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    if !item.notes.isEmpty { Text(item.notes).font(.subheadline).foregroundStyle(.secondary) }
                }
            }
            ForEach(records) { record in
                Text(recordText(record.kind, value: record.value, previous: record.previous, weight: record.set.weight, mode: mode, unit: unit))
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if !session.notes.isEmpty { Text(session.notes).font(.subheadline).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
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
            } footer: { Text("Hidden exercises are left out of Lifts, the chart, and records. Their history is kept and still counts in Muscles and Cardio.") }
        }
        .formStyle(.grouped).navigationTitle("Hidden Exercises").inlineTitle()
    }
}
