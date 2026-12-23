import SwiftUI
import LiftingCore

struct HistoryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @State private var search = ""
    /// The view chosen; searching shows the log without changing it.
    @AppStorage("history.mode") private var savedMode = HistoryMode.calendar
    private var mode: HistoryMode { search.isEmpty ? savedMode : .log }
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selectedDay: Date?

    var body: some View {
        let index = HistoryIndex.current(store.data)
        VStack(spacing: 0) {
            // Choosing Calendar during a search ends the search.
            Picker("History view", selection: Binding(get: { mode }, set: { value in withAnimation(.snappy(duration: 0.35)) { savedMode = value; if value != .log { search = "" } } })) {
                ForEach(HistoryMode.allCases) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14).readableWidth()
                .accessibilityIdentifier("history.mode")
            ScrollViewReader { scroll in ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if mode == .calendar {
                        // The hint shares the calendar's place in the lazy stack, so leaving it moves nothing else.
                        VStack(alignment: .leading, spacing: 20) {
                            GestureHintRow(hints: [.month], lifts: true)
                            HistoryCalendar(month: $month, selectedDay: $selectedDay, index: index, unit: store.data.settings.unit) {
                                if let selectedDay, let sessions = index.sessions(on: selectedDay) { daySessions(selectedDay, sessions, index: index).id("day") }
                            }
                        }
                    } else {
                        let months = index.months(matching: search)
                        if months.isEmpty {
                            EmptyState(symbol: "clock", text: store.data.sessions.isEmpty ? "No workouts logged." : "No matching workouts.")
                        } else {
                            ForEach(months) { month in
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(month.month, format: .dateTime.month(.wide).year()).font(.headline)
                                        Spacer()
                                        Text(counted(month.sessions.filter { $0.skipped != true }.count, "workout")).font(.caption).foregroundStyle(.secondary)
                                    }
                                    sessionList(month.sessions, index: index)
                                }
                            }
                        }
                    }
                }.padding(.horizontal, 16).padding(.bottom, 24 + tabBarRoom).readableWidth()
            }
            // Just far enough to bring in the day's workouts, under the days.
            .onChange(of: selectedDay) { _, day in
                guard day != nil else { return }
                Task { withAnimation(.snappy(duration: 0.35)) { scroll.scrollTo("day", anchor: .bottom) } }
            } }
        }
        .background(palette.background)
        .navigationTitle("History")
        .searchable(text: $search, prompt: "Search workouts")
        // A day left without workouts, because its last one was deleted or moved to another date, is no longer selected.
        .onChange(of: index.generation) {
            if let day = selectedDay, index.sessions(on: day) == nil { selectedDay = nil }
        }
    }

    /// The workouts on the day tapped in the calendar.
    private func daySessions(_ day: Date, _ sessions: [Session], index: HistoryIndex) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let thisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
            Text(day, format: thisYear ? .dateTime.weekday(.wide).month(.abbreviated).day() : .dateTime.weekday(.wide).month(.abbreviated).day().year()).font(.headline)
            // The calendar's card holds these rows, so they line up with its days.
            sessionRows(sessions, index: index).padding(.horizontal, -12)
        }
    }

    private func sessionList(_ sessions: [Session], index: HistoryIndex) -> some View {
        sessionRows(sessions, index: index).card(padding: 0)
    }
    private func sessionRows(_ sessions: [Session], index: HistoryIndex) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { position, session in
                NavigationLink { SessionDetail(sessionID: session.id) } label: {
                    HistoryWorkoutRow(session: session, title: index.title(session), settings: store.data.settings, counting: index.counting)
                }.buttonStyle(.plain).accessibilityIdentifier("history.workout.\(session.id)")
                if position < sessions.count - 1 { Divider().padding(.leading, 58) }
            }
        }
    }
}

/// History worked out once per change to the workouts and reused: the sorted log, each day's workouts, titles,
/// search text, and the calendar's comparisons. A screen that redraws while a set is logged elsewhere reads
/// these instead of sorting and scanning every workout again.
@MainActor final class HistoryIndex {
    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], programs: [TrainingProgram], gyms: [Gym], counting: SetCounting, calendar: Calendar
    }
    private static var cache: (source: Source, index: HistoryIndex)?
    private static var generations = 0

    static func current(_ data: TrainingData) -> HistoryIndex {
        let source = Source(sessions: data.sessions, exercises: data.exercises, programs: data.programs, gyms: data.gyms, counting: data.counting, calendar: .current)
        if let cache, cache.source == source { return cache.index }
        generations += 1
        let index = HistoryIndex(data, calendar: source.calendar, generation: generations)
        cache = (source, index)
        return index
    }

    /// Changes whenever the workouts do.
    let generation: Int
    let calendar: Calendar
    private let data: TrainingData
    /// Newest first.
    let sorted: [Session]
    private let titles: [UUID: String]
    private let byDay: [Date: [Session]]
    /// Days with a workout, and how many.
    let workoutDays: [Date: Int]
    /// Days with only skipped workouts.
    let skippedDays: Set<Date>
    /// How the workouts' sets count.
    let counting: SetCounting
    /// When each day was last trained, by day ID.
    let lastTrained: [UUID: Date]
    private var allMonths: [HistoryMonth]?
    private var searchTexts: [String]?
    private var comparisons: [ComparisonKey: HistoryComparison] = [:]
    /// Every workout's muscle credits, built once for all the comparisons and sliced by date for each.
    private lazy var credits: [MuscleCredit] = data.muscleCredits()

    private init(_ data: TrainingData, calendar: Calendar, generation: Int) {
        self.data = data; self.calendar = calendar; self.generation = generation; counting = data.counting
        sorted = data.sessions.sorted { $0.startedAt > $1.startedAt }
        titles = Dictionary(data.sessions.map { ($0.id, data.title(for: $0)) }, uniquingKeysWith: { first, _ in first })
        byDay = Dictionary(grouping: sorted) { calendar.startOfDay(for: $0.startedAt) }
        var workoutDays: [Date: Int] = [:], skipped: Set<Date> = []
        for (day, sessions) in byDay {
            let trained = sessions.filter { $0.skipped != true }.count
            if trained > 0 { workoutDays[day] = trained } else { skipped.insert(day) }
        }
        self.workoutDays = workoutDays; skippedDays = skipped
        var last: [UUID: Date] = [:]
        for session in sorted where session.skipped != true {
            if let id = session.routineID, last[id] == nil { last[id] = session.startedAt }
        }
        lastTrained = last
    }

    func title(_ session: Session) -> String { titles[session.id] ?? session.name }
    /// The workouts on a day, newest first, or nil when there are none.
    func sessions(on day: Date) -> [Session]? { byDay[calendar.startOfDay(for: day)] }

    /// The log grouped by month, newest first, keeping only workouts whose title, notes, or exercises match: an
    /// exercise by its name, plan, note, the note pinned to its plan when it was logged, and its setup line.
    func months(matching search: String) -> [HistoryMonth] {
        if search.isEmpty {
            if allMonths == nil { allMonths = grouped(sorted) }
            return allMonths ?? []
        }
        if searchTexts == nil {
            let setups = Dictionary(data.exercises.compactMap { exercise in exercise.setup.map { (exercise.id, $0) } }, uniquingKeysWith: { first, _ in first })
            searchTexts = sorted.map { session in
                "\(title(session)) \(data.gym(of: session)?.name ?? "") \(session.notes) \(session.exercises.map { "\($0.name) \($0.label) \($0.notes) \($0.recurringNotes) \(setups[$0.exerciseID] ?? "")" }.joined(separator: " "))"
            }
        }
        let texts = searchTexts ?? []
        return grouped(sorted.indices.filter { texts[$0].localizedCaseInsensitiveContains(search) }.map { sorted[$0] })
    }
    private func grouped(_ sessions: [Session]) -> [HistoryMonth] {
        var result: [HistoryMonth] = []
        for session in sessions {
            let month = calendar.dateInterval(of: .month, for: session.startedAt)?.start ?? session.startedAt
            if result.last?.month == month { result[result.count - 1].sessions.append(session) } else { result.append(HistoryMonth(month: month, sessions: [session])) }
        }
        return result
    }

    private struct ComparisonKey: Hashable { let period: ComparisonPeriod, month: Date, today: Date }
    /// The calendar's comparison of a period with the one before, worked out once per day it is viewed.
    func comparison(_ period: ComparisonPeriod, month: Date, now: Date = Date()) -> HistoryComparison {
        let key = ComparisonKey(period: period, month: month, today: calendar.startOfDay(for: now))
        if let known = comparisons[key] { return known }
        let ranges = period.ranges(month: month, now: now, calendar: calendar)
        let (current, previous) = HistoryPeriodStats.compared(ranges, sessions: data.sessions, calendar: calendar, now: now, counting: counting)
        func averages(_ interval: DateInterval, workouts: Int) -> [String: Double] {
            guard workouts > 0 else { return [:] }
            let rows = credits.summary(since: interval.start, until: interval.end).filter { $0.volume > 0 }
            return Dictionary(rows.map { ($0.name, $0.volume / Double(workouts)) }, uniquingKeysWith: +)
        }
        let result = HistoryComparison(ranges: ranges, current: current, previous: previous,
                                       muscles: averages(ranges.current, workouts: current.workouts), previousMuscles: averages(ranges.previous, workouts: previous.workouts))
        comparisons[key] = result
        return result
    }
}

struct HistoryMonth: Identifiable {
    let month: Date
    var sessions: [Session]
    var id: Date { month }
}

struct HistoryComparison {
    let ranges: (current: DateInterval, previous: DateInterval)
    let current: HistoryPeriodStats
    let previous: HistoryPeriodStats
    /// Average volume per workout for each primary muscle.
    let muscles: [String: Double]
    let previousMuscles: [String: Double]
}

enum HistoryMode: String, CaseIterable, Identifiable {
    case log = "Log", calendar = "Calendar"
    var id: String { rawValue }
}

/// A change in a time, as a clock: "+4:05", "−1:02:10", or "same".
func timeDelta(_ value: Double) -> String { abs(value) < 1 ? "same" : "\(value > 0 ? "+" : "−")\(clockText(abs(value)))" }

/// One logged workout in the list: date, title, and totals. Exercises and sets are on its own screen.
private struct HistoryWorkoutRow: View {
    let session: Session
    let title: String
    let settings: LiftingCore.Settings
    let counting: SetCounting
    @ScaledMetric(relativeTo: .title3) private var dateWidth = 30.0

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                Text(session.startedAt, format: .dateTime.day()).font(.title3.weight(.semibold)).monospacedDigit()
                Text(session.startedAt, format: .dateTime.weekday(.abbreviated)).font(.caption2).foregroundStyle(.secondary)
            }.lineLimit(1).minimumScaleFactor(0.7).frame(width: dateWidth)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundStyle(session.skipped == true ? .secondary : .primary)
                if session.skipped == true { Text("Skipped").font(.caption).foregroundStyle(.secondary) }
                else {
                    let total = WorkTotal(session, settings: settings, counting: counting)
                    let exercises = session.exercises.filter { $0.sets.contains { $0.completedAt != nil } }.count
                    Text([counted(exercises, "exercise"), countedSets(session.countedSets(counting)), clockText(session.duration()), total.listValue, total.note, session.health?.activeKcal.map { "\(grouped($0)) kcal" }]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    let changes = session.planChanges, changed = changes.added.count + changes.swapped.count + changes.removed.count
                    if changed > 0 { Label("\(counted(changed, "change")) from the plan", systemImage: "arrow.triangle.branch").font(.caption).foregroundStyle(.secondary) }
                    if !session.notes.isEmpty { Label(session.notes, systemImage: "note.text").font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).padding(.top, 5)
        }.padding(16).contentShape(Rectangle())
    }
}


struct SessionDetail: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let sessionID: UUID
    @State private var deleting = false
    @State private var editing = false
    @State private var removing: SessionExercise?
    @State private var adding = false
    private var session: Session? { store.data.sessions.first { $0.id == sessionID } }

    private func update(_ change: (inout Session) -> Void) {
        store.perform { $0.editSavedSession(sessionID, change) }
    }

    var body: some View {
        Group {
            if let session {
                if editing { editForm(session) }
                else { workoutDetail(session) }
            } else { EmptyState(symbol: "clock", text: "Workout unavailable.") }
        }
        .navigationTitle(session.map { store.data.title(for: $0) } ?? "Workout").inlineTitle()
        .keepActionsVisible()
        .toolbar {
            if session != nil {
                Button(editing ? "Done" : "Edit") { withAnimation(.snappy(duration: 0.3)) { editing.toggle() } }
                    .fontWeight(editing ? .semibold : .regular).accessibilityIdentifier("history.edit")
            }
        }
        .disabled(store.pendingSave == .delete)
        // A workout deleted here or on another tab closes its page, wherever it is open.
        .onChange(of: session == nil, initial: true) { _, gone in if gone { dismiss() } }
        .alert("Delete this workout?", isPresented: $deleting) {
            Button("Delete Workout", role: .destructive) { Task { await store.deleteSession(sessionID) } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove \(removing?.name ?? "exercise") from this workout?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let removing { withAnimation(.snappy(duration: 0.35)) { update { $0.removeExercise(removing.id) } } }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        }
        // Each picked exercise comes in as one set of its plan, to edit from there.
        .sheet(isPresented: $adding) {
            ExercisePicker(title: "Add Exercises", onAdd: { exercises in
                withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.addExercises(exercises.map(\.id), toSaved: sessionID) } }
            }).environmentObject(store).sheetSize()
        }
    }

    private func workoutDetail(_ session: Session) -> some View {
        // Records come from each lift's cached history, judged as the workout judged them while lifting.
        let history = ProgressHistory.current(store.data)
        let records = TrainingData.recordSets(TrainingData.liftOrder(session).flatMap { history.liftRecords($0).filter { $0.sessionID == session.id } }, in: session)
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                summaryCard(session, records: records)
                ForEach(session.exercises) { exerciseCard($0, in: session, records: records) }
            }.padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }.background(palette.background)
    }

    /// The workout's date, its headline figures against the last time this day was done, its records, what Apple
    /// Health measured, how it departed from its plan, and its note.
    private func summaryCard(_ session: Session, records: [RecordSet]) -> some View {
        let earlier = store.data.previousSession(before: session)
        return VStack(alignment: .leading, spacing: 16) {
            Text([session.startedAt.formatted(.dateTime.weekday(.wide).month(.wide).day().year()), store.data.gym(of: session)?.name].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
            if session.skipped == true {
                Label("Skipped", systemImage: "forward").font(.headline).foregroundStyle(.secondary)
            } else {
                // At accessibility text sizes the figures stack, so none breaks across lines in a third of the width.
                let metrics = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                metrics {
                    let counting = store.data.counting
                    detailMetric("Sets", value: setTotal(session.countedSets(counting)), change: earlier.map { repsDelta(session.countedSets(counting) - $0.countedSets(counting)) })
                    detailMetric("Duration", value: clockText(session.duration()), change: earlier.map { timeDelta(session.duration() - $0.duration()) })
                    let total = WorkTotal(session, settings: store.data.settings, counting: counting)
                    detailMetric(total.caption, value: total.value, change: earlier.flatMap { total.change(from: WorkTotal($0, settings: store.data.settings, counting: counting)) })
                }
                if let earlier {
                    let sameYear = Calendar.current.isDate(earlier.startedAt, equalTo: session.startedAt, toGranularity: .year)
                    Text("Compared with \(earlier.startedAt.formatted(sameYear ? .dateTime.weekday(.wide).month(.wide).day() : .dateTime.month(.wide).day().year()))")
                        .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("history.compared")
                }
                recordList(records)
                if let health = session.health, health.hasData { healthLines(health) }
            }
            planChanges(session)
            if !session.notes.isEmpty { Text(session.notes).font(.subheadline).textSelection(.enabled) }
        }.frame(maxWidth: .infinity, alignment: .leading).card(padding: 16)
    }

    /// What Apple Health measured, and under it each Apple Health workout that counted, when there was more than one.
    private func healthLines(_ health: HealthLink) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label { Text(healthSummary(health)).foregroundStyle(.secondary) } icon: { Image(systemName: "heart.fill").foregroundStyle(.pink) }
            if let parts = health.parts, parts.count > 1 {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                    HStack {
                        Text(part.activityName)
                        Spacer()
                        Text([clockText(part.duration), part.activeKcal.map { "\(number($0, decimals: 0)) kcal" }].compactMap { $0 }.joined(separator: " · ")).monospacedDigit()
                    }.foregroundStyle(.secondary).padding(.leading, 28)
                }
            }
        }.font(.subheadline).accessibilityElement(children: .combine).accessibilityIdentifier("history.health")
    }

    /// One exercise as it was logged: its name, which opens its progress, its sets, and its notes.
    private func exerciseCard(_ exercise: SessionExercise, in session: Session, records: [RecordSet]) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            NavigationLink { ExerciseProgress(exerciseID: exercise.exerciseID, initialVariantID: exercise.variantID, programID: session.programID) } label: {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(exercise.name).font(.headline)
                        if let label = trackLabel(exercise, in: session) { Text(label).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if records.contains(where: { $0.exerciseID == exercise.exerciseID }) {
                        Label("Record", systemImage: "star.fill").labelStyle(TightLabelStyle()).font(.caption.weight(.medium)).foregroundStyle(palette.best)
                    }
                    Image(systemName: "chart.xyaxis.line").font(.subheadline).foregroundStyle(palette.action)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            HistorySetTable(sets: exercise.sets, mode: exercise.mode, unit: store.data.unit(for: exercise.exerciseID), records: Set(records.map(\.setID)))
            if !exercise.recurringNotes.isEmpty { Label(exercise.recurringNotes, systemImage: "pin.fill").font(.caption).foregroundStyle(.secondary) }
            if !exercise.notes.isEmpty { Text(exercise.notes).font(.subheadline).textSelection(.enabled) }
        }.card(padding: 16)
    }

    /// The lifts that set a best in this workout, with the set that did it and the best it beat.
    @ViewBuilder private func recordList(_ records: [RecordSet]) -> some View {
        if !records.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text(counted(records.count, "record")).font(.caption).foregroundStyle(.secondary)
                ForEach(records) { record in
                    // Each lift in its own unit.
                    let unit = store.data.unit(for: record.exerciseID)
                    Label {
                        Text("\(record.name) \(setText(weight: record.weight, reps: record.reps, mode: record.mode, unit: unit)) \(Text(recordBeatenText(record, unit: unit)).foregroundStyle(.secondary))")
                    } icon: { Image(systemName: "star.fill").foregroundStyle(palette.best) }.font(.subheadline).monospacedDigit()
                }
            }.accessibilityElement(children: .combine).accessibilityIdentifier("history.records")
        }
    }

    /// How the workout departed from its day: what was added, swapped, and taken out.
    @ViewBuilder private func planChanges(_ session: Session) -> some View {
        let changes = session.planChanges
        let lines: [(symbol: String, text: String)] = [
            changes.added.isEmpty ? nil : ("plus", "Added \(changes.added.formatted(.list(type: .and)))"),
            changes.swapped.isEmpty ? nil : ("arrow.triangle.2.circlepath", "Swapped \(changes.swapped.map { "\($0.from) for \($0.name)" }.formatted(.list(type: .and)))"),
            changes.removed.isEmpty ? nil : ("minus", "Left out \(changes.removed.formatted(.list(type: .and)))"),
        ].compactMap { $0 }
        if !lines.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("Changes from the plan").font(.caption).foregroundStyle(.secondary)
                ForEach(lines, id: \.text) { line in Label(line.text, systemImage: line.symbol).font(.subheadline) }
            }.accessibilityElement(children: .combine).accessibilityIdentifier("history.changes")
        }
    }

    /// For example "412 kcal · 128 bpm average · Apple Watch".
    private func healthSummary(_ health: HealthLink) -> String {
        [health.activeKcal.map { "\(number($0, decimals: 0)) kcal" }, health.averageHeartRate.map { "\(number($0, decimals: 0)) bpm average" }, health.sourceName.isEmpty ? nil : health.sourceName]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// A headline figure, with its change from the last time this day was done when there is one.
    private func detailMetric(_ title: String, value: String, change: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(title).font(.caption).foregroundStyle(.secondary)
            if let change { Text(change).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private func editForm(_ session: Session) -> some View {
        // A new date or duration keeps the workout's end at or before now: moving the start moves the end with it.
        let end = session.endedAt ?? session.startedAt
        return ThemedForm {
            Section {
                DatePicker("Date", selection: Binding(get: { self.session?.startedAt ?? .now }, set: { date in
                    update { $0.changeStart(to: date) }
                }), in: ...Date.now.addingTimeInterval(-end.timeIntervalSince(session.startedAt)))
                DurationRow(title: "Duration", seconds: Binding(get: { self.session?.duration() }, set: { value in
                    if let value { update { $0.changeDuration(to: value) } }
                }), maximum: min(86400, session.longestDuration()))
                if let gym = store.data.gym(of: session) {
                    Picker("Gym", selection: Binding(get: { gym.id }, set: { id in store.perform { $0.setGym(id, for: sessionID) } })) {
                        ForEach(store.data.gyms) { Text($0.name).tag($0.id) }
                    }.accessibilityIdentifier("history.gym")
                    if store.data.gyms.count > 1 {
                        Menu("Use \(gym.name) For") {
                            Button("This and Earlier Workouts") { store.perform { $0.setGym(gym.id, for: sessionID, spread: .earlier) } }
                            Button("This and Later Workouts") { store.perform { $0.setGym(gym.id, for: sessionID, spread: .later) } }
                        }.accessibilityIdentifier("history.gymSpread")
                    }
                }
                DeferredTextField(title: "Name", value: session.name, accepts: isValidName) { value in update { $0.name = value } }
                DeferredTextField(title: "Workout note", value: session.notes, axis: .vertical) { value in update { $0.notes = value } }
            }
            ForEach(session.exercises) { exerciseSection($0, in: session) }
            Section { AddRow(title: "Add Exercise") { adding = true }.accessibilityIdentifier("history.addExercise") }
            if let health = session.health {
                Section {
                    if health.unlinked == true {
                        Button("Match with Apple Health Again") { store.perform { $0.relinkHealth(sessionID) }; Task { await store.refreshHealth() } }
                    } else if health.hasData {
                        Button("Remove Apple Health Match", role: .destructive) { store.perform { $0.unlinkHealth(sessionID) } }
                    }
                } footer: { if health.hasData, health.unlinked != true { Text(healthSummary(health)) } }
            }
            Section { Button("Delete Workout", role: .destructive) { deleting = true } }
        }.formStyle(.grouped).tabBarClearance()
    }

    /// One exercise of the workout being edited: its sets, each opening its editor, and its note.
    @ViewBuilder private func exerciseSection(_ exercise: SessionExercise, in session: Session) -> some View {
        let unit = store.data.unit(for: exercise.exerciseID)
        Section {
            ForEach(exercise.sets) { set in
                NavigationLink {
                    LoggedSetEditor(set: Binding(get: { self.session?.exercises.first { $0.id == exercise.id }?.sets.first { $0.id == set.id } ?? set }, set: { newSet in
                        update { value in
                            if let exerciseIndex = value.exercises.firstIndex(where: { $0.id == exercise.id }),
                               let setIndex = value.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == set.id }) {
                                value.exercises[exerciseIndex].sets[setIndex] = newSet
                            }
                        }
                    }), mode: exercise.mode, unit: unit, completedAt: session.endedAt ?? session.startedAt)
                } label: { setRow(set, mode: exercise.mode, unit: unit) }
                .accessibilityIdentifier("history.set.\(set.id)")
            }.onDelete { offsets in
                // Deleting an exercise's last set takes the exercise out of the workout, so it asks first,
                // as Remove Exercise does.
                let ids = Set(offsets.map { exercise.sets[$0].id })
                if exercise.sets.allSatisfy({ ids.contains($0.id) }) { removing = exercise }
                else { store.deleteSavedSets(ids, from: exercise.id, in: sessionID) }
            }
            AddRow(title: "Add Set") { withAnimation(.snappy(duration: 0.35)) { update { _ = $0.addSet(to: exercise.id) } } }
            DeferredTextField(title: "Note for this exercise", value: exercise.notes, axis: .vertical) { value in
                update { session in
                    if let index = session.exercises.firstIndex(where: { $0.id == exercise.id }) { session.exercises[index].notes = value }
                }
            }
            Button("Remove Exercise", role: .destructive) { removing = exercise }
        } header: {
            HStack { Text(exercise.name); Spacer(); Text(exercise.label).textCase(nil) }
        } footer: {
            if !exercise.recurringNotes.isEmpty { Text(exercise.recurringNotes) }
        }
    }

    /// The plan an exercise was logged under, when it says more than the workout's own name does.
    private func trackLabel(_ exercise: SessionExercise, in session: Session) -> String? {
        let label = exercise.label
        guard !label.isEmpty, label != session.name, label != store.data.title(for: session).replacingOccurrences(of: " - ", with: " · "),
              !label.hasSuffix(" · \(session.name)") else { return nil }
        return label
    }

    private func setRow(_ set: LoggedSet, mode: ExerciseMode, unit: WeightUnit) -> some View {
        HStack(alignment: .top) {
            // A set not done reads as skipped: the forward glyph, and its values struck through.
            Image(systemName: set.completedAt == nil ? "forward.circle" : "checkmark.circle.fill")
                .foregroundStyle(set.completedAt == nil ? Color.secondary : palette.completed)
            VStack(alignment: .leading, spacing: 4) {
                Text(loggedSetSummary(set, mode: mode, unit: unit)).monospacedDigit()
                    .strikethrough(set.completedAt == nil).foregroundStyle(set.completedAt == nil ? .secondary : .primary)
                if set.plan.kind != .working || set.plan.customTypeID != nil { Text(palette.title(set.plan)).font(.caption).foregroundStyle(palette.color(for: set.plan)) }
            }
        }
    }
}

private struct HistorySetTable: View {
    @Environment(\.palette) private var palette
    let sets: [LoggedSet]
    let mode: ExerciseMode
    let unit: WeightUnit
    /// The sets that were a record when logged, starred in their rows.
    var records: Set<UUID> = []
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Room for the set badge and for each value column, growing with the text.
    @ScaledMetric(relativeTo: .subheadline) private var setWidth = 76.0
    @ScaledMetric(relativeTo: .subheadline) private var columnWidth = 66.0
    private var columns: [HistorySetColumn] { HistorySetColumn.allCases.filter { column in sets.contains { column.value($0, mode: mode, unit: unit) != nil } } }

    var body: some View {
        let columns = columns
        if columns.count > 3 || typeSize.isAccessibilitySize {
            ScrollView(.horizontal, showsIndicators: true) { table.frame(minWidth: setWidth + CGFloat(columns.count) * columnWidth) }
        } else { table }
    }

    private var table: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text("Set").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(columns) { column in Text(column.title(mode: mode, unit: unit)).frame(maxWidth: .infinity, alignment: .trailing) }
            }.font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
            Divider()
            ForEach(Array(sets.enumerated()), id: \.element.id) { index, set in
                HStack(spacing: 12) {
                    HStack(spacing: 4) {
                        // A set not done stays in its place, struck through, with the glyph skipped days use.
                        Image(systemName: set.completedAt == nil ? "forward.fill" : "checkmark").font(.caption2.weight(.semibold))
                            .foregroundStyle(set.completedAt == nil ? Color.secondary : palette.completed)
                        SetBadge(text: setBadge(sets.map(\.plan), index: index, types: palette.setTypes), plan: set.plan)
                        if records.contains(set.id) { Image(systemName: "star.fill").font(.caption2).foregroundStyle(palette.best) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(columns) { column in
                        Text(column.value(set, mode: mode, unit: unit) ?? "–").strikethrough(set.completedAt == nil)
                            .foregroundStyle(set.completedAt == nil ? .secondary : .primary).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }.font(.subheadline).monospacedDigit().padding(.vertical, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(palette.title(set.plan)) set \(setBadge(sets.map(\.plan), index: index, types: palette.setTypes)), \(set.completedAt == nil ? "skipped" : "completed"), \(loggedSetSummary(set, mode: mode, unit: unit))\(records.contains(set.id) ? ", record" : "")")
                if index < sets.count - 1 { Divider().opacity(0.5) }
            }
        }
    }
}

private enum HistorySetColumn: CaseIterable, Identifiable, Hashable {
    case weight, reps, time, distance, rpe
    var id: Self { self }
    func title(mode: ExerciseMode, unit: WeightUnit) -> String {
        switch self {
        case .weight: return mode == .bodyweight ? "+\(unit.rawValue)" : unit.rawValue
        case .reps: return "Reps"
        case .time: return "Time"
        case .distance: return DistanceDisplay.unit.rawValue
        case .rpe: return "RPE"
        }
    }
    func value(_ set: LoggedSet, mode: ExerciseMode, unit: WeightUnit) -> String? {
        switch self {
        case .weight: return set.weight == nil && mode == .bodyweight ? nil : loadText(set.weight, mode: mode, unit: unit)
        case .reps: return loggedRepsText(set)
        case .time: return set.seconds.map(clockText)
        case .distance: return set.meters.map { number(DistanceDisplay.value($0), decimals: 2) }
        case .rpe: return set.rpe.map { number($0) }
        }
    }
}

struct LoggedSetEditor: View {
    @Environment(\.palette) private var palette
    @Binding var set: LoggedSet
    let mode: ExerciseMode
    let unit: WeightUnit
    /// The time a set takes when it is marked complete here: the workout's, not now.
    let completedAt: Date
    var body: some View {
        // The fields the workout shows for this kind of exercise, plus any the set already has.
        let cardio = mode == .cardio
        ThemedForm {
            Picker("Type", selection: setTypeChoice($set.plan, types: palette.setTypes)) {
                ForEach(SetKind.allCases) { Text($0.title).tag(SetTypeChoice.kind($0)) }
                ForEach(palette.setTypes) { Text($0.name).tag(SetTypeChoice.custom($0.id)) }
            }
            // A set in a saved workout is done or skipped.
            Toggle("Completed", isOn: Binding(get: { set.completedAt != nil }, set: { set.completedAt = $0 ? completedAt : nil; set.skipped = $0 ? nil : true }))
            if !cardio || set.weight != nil {
                NumberRow(mode == .bodyweight ? "Added Weight (+\(unit.rawValue))" : "Weight (\(unit.rawValue))", value: $set.weight, factor: unit.kilograms(1), signed: mode == .bodyweight)
            }
            if !cardio || set.reps != nil {
                NumberRow("Reps", value: Binding(get: { set.repCount }, set: { set.repCount = $0 }))
            }
            if cardio || set.seconds != nil { DurationRow(title: "Time", seconds: $set.seconds) }
            if cardio || set.meters != nil {
                NumberRow("Distance (\(DistanceDisplay.unit.rawValue))", value: $set.meters, factor: DistanceDisplay.unit.meters)
            }
            NumberRow("RPE", value: $set.rpe, range: rpeScale)
        }.formStyle(.grouped).navigationTitle("Edit set").inlineTitle()
    }
}
