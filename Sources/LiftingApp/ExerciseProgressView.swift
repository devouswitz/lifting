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
    @State private var metric = Metric.weight
    @State private var range = ProgressRange.all
    @State private var variantEditor: Variant?
    @State private var editingExercise = false
    @State private var initialized = false

    init(exerciseID: UUID, initialVariantID: UUID? = nil, programID: UUID? = nil) {
        self.exerciseID = exerciseID; self.programID = programID
        _selectedVariant = State(initialValue: initialVariantID)
    }

    private var exercise: Exercise? { store.data.exercise(exerciseID) }
    private var variants: [Variant] { store.data.variants.filter { $0.exerciseID == exerciseID } }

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
                        ProgressMetricPicker(metric: $metric, metrics: ProgressHistory.metrics(for: exercise?.mode ?? .strength))
                        Spacer()
                        Text(progressUnit(metric, weightUnit: store.data.settings.unit)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    ProgressRangePicker(range: $range)
                    ProgressLineChart(tracks: tracks, metric: metric, unit: store.data.settings.unit, height: 260, barMetrics: [.volume, .duration, .distance])
                    if !tracks.isEmpty {
                        Divider()
                        ProgressStatistics(tracks: tracks, metric: metric, unit: store.data.settings.unit)
                    }
                }
                .card()

                repRecords(history)
                cardioBests(history)

                SectionTitle(title: "Results")
                VStack(alignment: .leading, spacing: 16) {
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
            .padding(16).readableWidth()
        }
        .background(palette.background)
        .navigationTitle(exercise?.name ?? "Progress")
        .inlineTitle()
        .onAppear {
            guard !initialized else { return }
            initialized = true
            if let exercise {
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
        let unit = store.data.settings.unit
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
            Picker("Track", selection: $selectedVariant) {
                Text("All").tag(UUID?.none)
                ForEach(tracks) { track in Text(track.shortLabel).tag(Optional(track.id)) }
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("progress.track")
        } else {
            Picker("Track", selection: $selectedVariant) {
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
                    Text(loggedExerciseSummary(item, unit: store.data.settings.unit))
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
