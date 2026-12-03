import SwiftUI
import LiftingCore

struct HistoryView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    @State private var search = ""
    @AppStorage("history.mode") private var mode = HistoryMode.calendar
    @State private var month = Calendar.current.dateInterval(of: .month, for: .now)?.start ?? .now
    @State private var selectedDay: Date?
    /// Where each view was scrolled to, so switching between them returns to the same place in each.
    @State private var logPosition: String?
    @State private var calendarPosition: String?

    var body: some View {
        let index = HistoryIndex.current(store.data)
        // Each view has its own scroll view, so neither opens partway down because of the other; the picker
        // scrolls with the page, so only the title stays pinned.
        Group {
            if mode == .calendar { calendarPage(index) } else { logPage(index) }
        }
        .background(palette.background)
        .navigationTitle("History")
        .searchable(text: $search, prompt: "Search workouts")
        // Search results are a list, so searching shows the log.
        .onChange(of: search) { _, value in if !value.isEmpty { mode = .log } }
        .onAppear { selectToday(index) }
        .onChange(of: mode) { _, _ in selectToday(index) }
        // A day left without workouts, because its last one was deleted or moved to another date, is no longer selected.
        .onChange(of: index.generation) {
            if let day = selectedDay, index.sessions(on: day) == nil { selectedDay = nil }
        }
    }

    private var modePicker: some View {
        Picker("History view", selection: $mode) {
            ForEach(HistoryMode.allCases) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("history.mode").id("picker")
    }

    private func calendarPage(_ index: HistoryIndex) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                modePicker
                HistoryCalendar(month: $month, selectedDay: $selectedDay, index: index).id("calendar")
                // The tapped day's workouts sit right under the grid, above the comparison.
                if let selectedDay, let sessions = index.sessions(on: selectedDay) { daySessions(selectedDay, sessions).id("day") }
                HistoryComparisonCard(month: month, index: index, unit: store.data.settings.unit).id("comparison")
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24 + tabBarRoom).readableWidth()
        }
        .scrollPosition(id: $calendarPosition, anchor: .top)
    }

    private func logPage(_ index: HistoryIndex) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                modePicker
                let months = index.months(matching: search)
                if months.isEmpty {
                    EmptyState(symbol: "clock", text: store.data.sessions.isEmpty ? "No workouts logged." : "No matching workouts.").id("empty")
                } else {
                    ForEach(months) { month in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(month.month, format: .dateTime.month(.wide).year()).font(.headline)
                                Spacer()
                                Text(counted(month.sessions.filter { $0.skipped != true }.count, "workout")).font(.caption).foregroundStyle(.secondary)
                            }
                            sessionList(month.sessions, index: index)
                        }.id("month \(month.month.timeIntervalSince1970)")
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24 + tabBarRoom).readableWidth()
        }
        .scrollPosition(id: $logPosition, anchor: .top)
    }

    /// Opening the calendar on this month selects today when it has a workout, so its workouts show at once.
    private func selectToday(_ index: HistoryIndex) {
        let calendar = Calendar.current
        guard mode == .calendar, selectedDay == nil, calendar.isDate(month, equalTo: .now, toGranularity: .month),
              index.sessions(on: .now) != nil else { return }
        selectedDay = calendar.startOfDay(for: .now)
    }

    /// The workouts on the day tapped in the calendar.
    private func daySessions(_ day: Date, _ sessions: [Session]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let thisYear = Calendar.current.isDate(day, equalTo: .now, toGranularity: .year)
            Text(day, format: thisYear ? .dateTime.weekday(.wide).month(.abbreviated).day() : .dateTime.weekday(.wide).month(.abbreviated).day().year()).font(.headline)
            sessionList(sessions, index: HistoryIndex.current(store.data))
        }
    }

    private func sessionList(_ sessions: [Session], index: HistoryIndex) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(sessions.enumerated()), id: \.element.id) { position, session in
                NavigationLink { SessionDetail(sessionID: session.id) } label: {
                    HistoryWorkoutRow(session: session, title: index.title(session), settings: store.data.settings)
                }.buttonStyle(.plain).accessibilityIdentifier("history.workout.\(session.id)")
                if position < sessions.count - 1 { Divider().padding(.leading, 58) }
            }
        }.card(padding: 0)
    }
}

/// History worked out once per change to the workouts and reused: the sorted log, each day's workouts, titles,
/// search text, and the calendar's comparisons. A screen that redraws while a set is logged elsewhere reads
/// these instead of sorting and scanning every workout again.
@MainActor final class HistoryIndex {
    private struct Source: Equatable {
        let sessions: [Session], exercises: [Exercise], programs: [TrainingProgram], calendar: Calendar
    }
    private static var cache: (source: Source, index: HistoryIndex)?
    private static var generations = 0

    static func current(_ data: TrainingData) -> HistoryIndex {
        let source = Source(sessions: data.sessions, exercises: data.exercises, programs: data.programs, calendar: .current)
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
    /// When each day was last trained, by day ID.
    let lastTrained: [UUID: Date]
    private var allMonths: [HistoryMonth]?
    private var searchTexts: [String]?
    private var comparisons: [ComparisonKey: HistoryComparison] = [:]

    private init(_ data: TrainingData, calendar: Calendar, generation: Int) {
        self.data = data; self.calendar = calendar; self.generation = generation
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

    /// The log grouped by month, newest first, keeping only workouts whose title, notes, or exercises match.
    func months(matching search: String) -> [HistoryMonth] {
        if search.isEmpty {
            if allMonths == nil { allMonths = grouped(sorted) }
            return allMonths ?? []
        }
        if searchTexts == nil {
            searchTexts = sorted.map { session in
                "\(title(session)) \(session.notes) \(session.exercises.map { "\($0.name) \($0.label) \($0.notes)" }.joined(separator: " "))"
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
        let current = HistoryPeriodStats(interval: ranges.current, sessions: data.sessions, calendar: calendar, now: now)
        let previous = HistoryPeriodStats(interval: ranges.previous, sessions: data.sessions, calendar: calendar, now: now)
        func averages(_ interval: DateInterval, workouts: Int) -> [String: Double] {
            guard workouts > 0 else { return [:] }
            let rows = data.muscleSummary(since: interval.start, until: interval.end).filter { $0.volume > 0 }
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

/// One logged workout in the list: date, title, and totals. Exercises and sets are on its own screen.
private struct HistoryWorkoutRow: View {
    let session: Session
    let title: String
    let settings: LiftingCore.Settings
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
                    let total = WorkTotal(session, settings: settings)
                    let exercises = session.exercises.filter { $0.sets.contains { $0.completedAt != nil } }.count
                    Text([counted(exercises, "exercise"), counted(session.completedSets, "set"), durationText(session.duration()), total.empty ? nil : total.value, total.note, session.health?.activeKcal.map { "\(grouped($0)) kcal" }]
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
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let sessionID: UUID
    @State private var deleting = false
    @State private var editing = false
    @State private var removing: SessionExercise?
    private var session: Session? { store.data.sessions.first { $0.id == sessionID } }

    private func update(_ change: (inout Session) -> Void) {
        store.perform { data in
            if let index = data.sessions.firstIndex(where: { $0.id == sessionID }) { change(&data.sessions[index]) }
        }
    }

    var body: some View {
        Group {
            if let session {
                if editing { editForm(session) }
                else { workoutDetail(session) }
            } else { EmptyState(symbol: "clock", text: "Workout unavailable.") }
        }
        .navigationTitle(session.map { store.data.title(for: $0) } ?? "Workout").inlineTitle()
        // While editing, Done is the way out; a Back beside it would do the same thing.
        .navigationBarBackButtonHidden(editing)
        .toolbar { if session != nil { Button(editing ? "Done" : "Edit") { editing.toggle() }.fontWeight(editing ? .semibold : .regular).accessibilityIdentifier("history.edit") } }
        .alert("Delete this workout?", isPresented: $deleting) {
            Button("Delete Workout", role: .destructive) {
                store.deleteSession(sessionID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove \(removing?.name ?? "exercise") from this workout?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { if let removing { update { $0.removeExercise(removing.id) } }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("Its sets are deleted from History.") }
    }

    private func workoutDetail(_ session: Session) -> some View {
        // Records come from each lift's cached series, judged by the same rules as Progress.
        let history = ProgressHistory.current(store.data)
        let records = TrainingData.recordSets(TrainingData.liftOrder(session).flatMap { history.liftSeries($0).records.filter { $0.sessionID == session.id } }, in: session)
        let recordKinds = Dictionary(records.map { ($0.setID, $0.kind) }, uniquingKeysWith: { first, _ in first })
        let earlier = store.data.previousSession(before: session)
        // Totals are compared only with a workout of about the same size.
        let compared = earlier.flatMap { WorkoutSummaryText.comparable(session, with: $0) ? $0 : nil }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 16) {
                    Text(session.startedAt, format: .dateTime.weekday(.wide).month(.wide).day().year()).font(.subheadline).foregroundStyle(.secondary)
                    if session.skipped == true {
                        Label("Skipped", systemImage: "forward").font(.headline).foregroundStyle(.secondary)
                    } else {
                        HStack(alignment: .top, spacing: 16) {
                            detailMetric("Sets", value: "\(session.completedSets)", change: compared.map { delta(Double(session.completedSets - $0.completedSets)) })
                            detailMetric("Duration", value: durationText(session.duration()), change: compared.map { durationChange(session.duration() - $0.duration()) })
                            let total = WorkTotal(session, settings: store.data.settings)
                            detailMetric(total.caption, value: total.value, change: compared.flatMap { total.change(from: WorkTotal($0, settings: store.data.settings)) })
                        }
                        if let earlier {
                            let sameYear = Calendar.current.isDate(earlier.startedAt, equalTo: session.startedAt, toGranularity: .year)
                            let date = earlier.startedAt.formatted(sameYear ? .dateTime.weekday(.wide).month(.wide).day() : .dateTime.month(.wide).day().year())
                            // A much shorter workout names the one its exercises are compared with, and its size, instead.
                            Text(compared != nil ? "Compared with \(date)" : "Last time, \(date): \(counted(WorkoutSummaryText.workSets(earlier), "set"))")
                                .font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("history.compared")
                        }
                        if let text = WorkoutSummaryText.setsWithoutReps(session) { Text(text).font(.caption).foregroundStyle(.secondary) }
                        if let muscles = WorkoutSummaryText.setsByMuscle(session, data: store.data) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Sets by muscle").font(.caption).foregroundStyle(.secondary)
                                Text(muscles).font(.subheadline).monospacedDigit()
                            }.accessibilityElement(children: .combine).accessibilityIdentifier("history.setsByMuscle")
                        }
                        recordList(records)
                        if let health = session.health, health.hasData {
                            VStack(alignment: .leading, spacing: 6) {
                                Label { Text(healthSummary(health)).foregroundStyle(.secondary) } icon: { Image(systemName: "heart.fill").foregroundStyle(.pink) }
                                // Each Apple Health workout that counted, when there was more than one.
                                if let parts = health.parts, parts.count > 1 {
                                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                                        HStack {
                                            Text(part.activityName)
                                            Spacer()
                                            Text([durationText(part.duration), part.activeKcal.map { "\(number($0, decimals: 0)) kcal" }].compactMap { $0 }.joined(separator: " · ")).monospacedDigit()
                                        }.foregroundStyle(.secondary).padding(.leading, 28)
                                    }
                                }
                            }.font(.subheadline).accessibilityElement(children: .combine).accessibilityIdentifier("history.health")
                        }
                    }
                    planChanges(session)
                    if !session.notes.isEmpty { Text(session.notes).font(.subheadline).textSelection(.enabled) }
                }.frame(maxWidth: .infinity, alignment: .leading).card(padding: 16)
                ForEach(session.exercises) { exercise in
                    VStack(alignment: .leading, spacing: 13) {
                        NavigationLink { ExerciseProgress(exerciseID: exercise.exerciseID, initialVariantID: exercise.variantID, programID: session.programID) } label: {
                            HStack(alignment: .firstTextBaseline) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(exercise.name).font(.headline)
                                    if let label = trackLabel(exercise, in: session) { Text(label).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                                if records.contains(where: { $0.exerciseID == exercise.exerciseID }) {
                                    let heavy = records.contains { $0.exerciseID == exercise.exerciseID && $0.kind != .reps }
                                    Label("Record", systemImage: heavy ? "star.fill" : "star").labelStyle(TightLabelStyle()).font(.caption.weight(.medium)).foregroundStyle(palette.best)
                                }
                                Image(systemName: "chart.xyaxis.line").font(.subheadline).foregroundStyle(palette.action)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        // An exercise with nothing done is one line, not a table of empty sets.
                        if !exercise.sets.contains(where: { $0.completedAt != nil }) {
                            Text("Skipped").font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("history.skippedExercise")
                        } else {
                            if let earlier, exercise.mode != .cardio { LastTimeLine(item: exercise, earlier: earlier, unit: store.data.settings.unit) }
                            if let from = exercise.substitutedFrom { Label("Instead of \(from)", systemImage: "arrow.triangle.2.circlepath").font(.caption).foregroundStyle(.secondary) }
                            else if exercise.slotID == nil, session.routineID != nil { Label("Added to this workout", systemImage: "plus").font(.caption).foregroundStyle(.secondary) }
                            HistorySetTable(sets: exercise.sets, mode: exercise.mode, unit: store.data.settings.unit, records: recordKinds)
                        }
                        if !exercise.recurringNotes.isEmpty { Label(exercise.recurringNotes, systemImage: "pin.fill").font(.caption).foregroundStyle(.secondary) }
                        if !exercise.notes.isEmpty { Text(exercise.notes).font(.subheadline).textSelection(.enabled) }
                    }.card(padding: 16)
                }
                Button("Delete Workout", role: .destructive) { deleting = true }.font(.subheadline).frame(maxWidth: .infinity, minHeight: 44)
            }.padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }.background(palette.background)
    }

    /// The workout's records, with the set that made each and what it beat.
    @ViewBuilder private func recordList(_ records: [RecordSet]) -> some View {
        if !records.isEmpty {
            let unit = store.data.settings.unit
            VStack(alignment: .leading, spacing: 5) {
                Text(counted(records.count, "record")).font(.caption).foregroundStyle(.secondary)
                ForEach(records) { record in
                    let text = WorkoutSummaryText.record(record, unit: unit)
                    Label {
                        Text("\(text.set) \(Text("· \(text.kind)").foregroundStyle(.secondary))")
                    } icon: { Image(systemName: record.kind == .reps ? "star" : "star.fill").foregroundStyle(palette.best) }.font(.subheadline).monospacedDigit()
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
        [health.activeKcal.map { "\(grouped($0)) kcal" }, health.averageHeartRate.map { "\(number($0, decimals: 0)) bpm average" }, health.sourceName.isEmpty ? nil : health.sourceName]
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
        let unit = store.data.settings.unit
        return ThemedForm {
            Section {
                DatePicker("Date", selection: Binding(get: { self.session?.startedAt ?? .now }, set: { date in
                    update { $0.changeStart(to: date) }
                }))
                DurationRow(title: "Duration", seconds: Binding(get: { self.session?.duration() }, set: { value in
                    if let value { update { $0.changeDuration(to: value) } }
                }))
                DeferredTextField(title: "Name", value: session.name, accepts: isValidName) { value in update { $0.name = value } }
                DeferredTextField(title: "Workout note", value: session.notes, axis: .vertical) { value in update { $0.notes = value } }
            }
            ForEach(session.exercises) { exercise in
                Section {
                    ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                        NavigationLink {
                            LoggedSetEditor(set: Binding(get: { self.session?.exercises.first { $0.id == exercise.id }?.sets.first { $0.id == set.id } ?? set }, set: { newSet in
                                update { value in
                                    if let exerciseIndex = value.exercises.firstIndex(where: { $0.id == exercise.id }),
                                       let setIndex = value.exercises[exerciseIndex].sets.firstIndex(where: { $0.id == set.id }) {
                                        value.exercises[exerciseIndex].sets[setIndex] = newSet
                                    }
                                }
                            }), mode: exercise.mode, unit: unit, completedAt: session.endedAt ?? session.startedAt)
                        } label: { setRow(set, index: index, in: exercise) }
                        // The trash symbol in red, as set rows swipe elsewhere. Deleting an exercise's last set takes
                        // the exercise out of the workout.
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) { update { $0.removeSets([set.id], from: exercise.id) } } label: {
                                Label("Delete Set", systemImage: "trash.fill").labelStyle(.iconOnly)
                            }
                        }
                    }
                    AddRow(title: "Add Set") { update { _ = $0.addSet(to: exercise.id) } }
                    DeferredTextField(title: "Note for this exercise", value: exercise.notes, axis: .vertical) { value in
                        update { session in
                            if let index = session.exercises.firstIndex(where: { $0.id == exercise.id }) { session.exercises[index].notes = value }
                        }
                    }
                    Button("Remove Exercise", role: .destructive) { removing = exercise }
                } header: {
                    Text([exercise.name, trackLabel(exercise, in: session)].compactMap { $0 }.joined(separator: " · ")).textCase(nil)
                } footer: {
                    if !exercise.recurringNotes.isEmpty { Text(exercise.recurringNotes) }
                }
            }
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

    /// The plan an exercise was logged under, when it says more than the workout's own name does.
    private func trackLabel(_ exercise: SessionExercise, in session: Session) -> String? {
        let label = exercise.label
        guard !label.isEmpty, label != session.name, label != store.data.title(for: session).replacingOccurrences(of: " - ", with: " · "),
              !label.hasSuffix(" · \(session.name)") else { return nil }
        return label
    }

    /// A set as the read-only table shows it: done or not, its badge, and what was logged.
    private func setRow(_ set: LoggedSet, index: Int, in exercise: SessionExercise) -> some View {
        HStack(spacing: 8) {
            Image(systemName: set.completedAt == nil ? "minus" : "checkmark").font(.caption2.weight(.semibold))
                .foregroundStyle(set.completedAt == nil ? Color.secondary : palette.completed)
            SetBadge(text: setBadge(exercise.sets.map(\.plan), index: index, types: palette.setTypes), plan: set.plan)
            Text(setText(set, mode: exercise.mode, unit: store.data.settings.unit)).monospacedDigit()
        }
        .opacity(set.completedAt == nil ? 0.5 : 1)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(palette.title(set.plan)) set \(setBadge(exercise.sets.map(\.plan), index: index, types: palette.setTypes)), \(set.completedAt == nil ? "not completed" : "completed"), \(loggedSetSummary(set, mode: exercise.mode, unit: store.data.settings.unit))")
    }
}

private struct HistorySetTable: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let sets: [LoggedSet]
    let mode: ExerciseMode
    let unit: WeightUnit
    /// The sets that set a record, starred in their rows: filled for weight and estimated 1RM, outlined for reps.
    var records: [UUID: RecordKind] = [:]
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
                        Image(systemName: set.completedAt == nil ? "minus" : "checkmark").font(.caption2.weight(.semibold))
                            .foregroundStyle(set.completedAt == nil ? Color.secondary : palette.completed)
                        SetBadge(text: setBadge(sets.map(\.plan), index: index, types: palette.setTypes), plan: set.plan)
                        if let kind = records[set.id] { Image(systemName: kind == .reps ? "star" : "star.fill").font(.caption2).foregroundStyle(palette.best) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ForEach(columns) { column in
                        // A set completed without a count shows the dash, with the target it aimed at underneath.
                        if column == .reps, set.completedAt != nil, set.reps == nil, let target = untypedTarget(set.plan) {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("–")
                                Text(target).font(.caption2).foregroundStyle(.secondary)
                            }.frame(maxWidth: .infinity, alignment: .trailing)
                        } else {
                            Text(column.value(set, mode: mode, unit: unit) ?? "–").frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }.font(.subheadline).monospacedDigit().padding(.vertical, 6).opacity(set.completedAt == nil ? 0.5 : 1)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(palette.title(set.plan)) set \(setBadge(sets.map(\.plan), index: index, types: palette.setTypes)), \(set.completedAt == nil ? "not completed" : "completed"), \(loggedSetSummary(set, mode: mode, unit: unit))\(records[set.id] != nil ? ", record" : "")")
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
        case .reps: return set.reps.map(String.init) ?? untypedTarget(set.plan)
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
            Toggle("Completed", isOn: Binding(get: { set.completedAt != nil }, set: { set.completedAt = $0 ? completedAt : nil })).tint(palette.completed)
            if !cardio || set.weight != nil {
                NumberRow(mode == .bodyweight ? "Added Weight (+\(unit.rawValue))" : "Weight (\(unit.rawValue))", value: $set.weight, factor: unit.kilograms(1))
            }
            if !cardio || set.reps != nil {
                NumberRow("Reps", value: Binding(get: { set.reps.map(Double.init) }, set: { set.reps = $0.map(Int.init) }), integer: true)
            }
            if cardio || set.seconds != nil { DurationRow(title: "Time", seconds: $set.seconds) }
            if cardio || set.meters != nil {
                NumberRow("Distance (\(DistanceDisplay.unit.rawValue))", value: $set.meters, factor: DistanceDisplay.unit.meters)
            }
            NumberRow("RPE", value: $set.rpe)
        }.formStyle(.grouped).navigationTitle("Edit Set").inlineTitle()
    }
}
