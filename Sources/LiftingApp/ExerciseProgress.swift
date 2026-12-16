import SwiftUI
import LiftingCore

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
                    cardioCard(history, plans: plans, plan: plan)
                }

                repRecords(plan: plan)
                cardioBests(history, plan: plan)

                results(sessions, anyNoted: !noted.isEmpty, history: history, plan: plan, namesPlans: !plans.isEmpty)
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

    /// A cardio exercise's chart: its plan picker, its measure and range, and the figures under the line.
    private func cardioCard(_ history: ProgressHistory, plans: [ProgressPlan], plan: UUID?) -> some View {
        let tracks = history.tracks(exerciseID: exerciseID, variantID: plan, metric: metric, range: range)
        return VStack(alignment: .leading, spacing: 16) {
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

    /// Results: the workouts the exercise was logged in over the range, the newest first, each opening that workout.
    @ViewBuilder private func results(_ sessions: [Session], anyNoted: Bool, history: ProgressHistory, plan: UUID?, namesPlans: Bool) -> some View {
        let recordSessions = allPrograms.recordSessions(exerciseID)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            SectionTitle(title: "Results")
            // Shown when a workout in the range has a note, or to switch the filter back off.
            if anyNoted || notesOnly { notesChip }
        }
        LazyVStack(alignment: .leading, spacing: 16) {
            if sessions.isEmpty { EmptyState(symbol: notesOnly ? "note.text" : "clock", text: notesOnly ? "No notes in this range." : "No logged sets in this range.", compact: true) }
            ForEach(sessions) { session in
                NavigationLink { SessionDetail(sessionID: session.id) } label: {
                    resultRow(session, history: history, plan: plan, namesPlans: namesPlans, record: recordSessions.contains(session.id))
                }
                .buttonStyle(.plain)
                if session.id != sessions.last?.id { Divider() }
            }
        }
        .card()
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
            .padding(.horizontal, 16).padding(.vertical, 4).card(padding: 0)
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
            .padding(.horizontal, 16).padding(.vertical, 4).card(padding: 0)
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
        // Two plans fit side by side with All; more go in a menu.
        let segmented = plans.count <= 2
        let picker = Picker("Plan", selection: chosenTrack(shown).animatedSet()) {
            Text(segmented ? "All" : "All plans").tag(UUID?.none)
            ForEach(plans) { plan in Text(plan.label).tag(Optional(plan.id)) }
        }
        if segmented {
            picker.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("progress.track")
        } else {
            picker.pickerStyle(.menu).accessibilityIdentifier("progress.track")
        }
    }

    /// A workout with something written for this lift, or for the workout as a whole: what its row shows.
    private func hasNote(_ session: Session, plan: UUID?) -> Bool {
        func written(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return written(session.notes) || session.exercises.contains { $0.logs(exerciseID, variantID: plan) && written($0.notes) }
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
            session.startedAt >= range.since && session.exercises.contains { $0.logs(exerciseID, variantID: plan) && $0.hasLoggedWork(history.counting) }
        }
        .sorted { $0.startedAt > $1.startedAt }
    }

    private func resultRow(_ session: Session, history: ProgressHistory, plan: UUID?, namesPlans: Bool, record: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if record { Image(systemName: "star.fill").font(.caption).foregroundStyle(palette.best).accessibilityLabel("Record") }
                Text(session.startedAt, format: .dateTime.month(.abbreviated).day().year()).font(.headline)
                Spacer()
                Text(store.data.title(for: session)).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
            }
            ForEach(session.exercises.filter { $0.logs(exerciseID, variantID: plan) && $0.hasLoggedWork(history.counting) }) { item in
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
