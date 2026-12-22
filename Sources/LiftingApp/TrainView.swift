import SwiftUI
import LiftingCore

/// What to train today: the loaded program's next day, the rest of its days, and an empty workout.
struct TrainView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let program = store.data.activeProgram {
                    programRow(program)
                    WeekSummary()
                    if let next = program.nextDayID.flatMap(asChanged) {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack { SectionTitle(title: "Next workout"); Spacer(); GymMenu().padding(.vertical, -10) }
                            NextDayCard(day: next, program: program)
                        }
                    }
                    let later = laterDays(program)
                    if !later.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            SectionTitle(title: "Later in \(program.name)")
                            DayList(days: later, program: program)
                        }
                    }
                    if program.dayIDs.isEmpty {
                        NavigationLink { ProgramEditor(programID: program.id) } label: { Label("Add a Day to \(program.name)", systemImage: "plus") }.buttonStyle(FieldButtonStyle())
                    }
                } else {
                    noProgram
                }
                Button { store.emptyWorkout() } label: { Label("Start Empty Workout", systemImage: "plus") }
                    .buttonStyle(FieldButtonStyle()).disabled(store.data.activeSession != nil).accessibilityIdentifier("train.empty")
            }
            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24 + tabBarRoom).readableWidth()
        }
        .background(palette.background)
        .navigationTitle("Train")
        .navigationDestination(for: DayRoute.self) { RoutineEditor(routineID: $0.id, forNextWorkout: true) }
        .navigationDestination(for: SessionRoute.self) { SessionDetail(sessionID: $0.id) }
    }

    private func programRow(_ program: TrainingProgram) -> some View {
        NavigationLink { ProgramsView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 16, weight: .semibold)).foregroundStyle(palette.on(.action))
                    .frame(width: 34, height: 34).background(palette.action, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(program.name).font(.headline).foregroundStyle(.primary)
                    Text(counted(program.dayIDs.count, "day")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if !typeSize.isAccessibilitySize { Text("Programs").font(.subheadline).foregroundStyle(.secondary) }
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).card(padding: 12).accessibilityLabel("Programs, \(program.name), \(counted(program.dayIDs.count, "day"))").accessibilityIdentifier("train.program")
    }

    private var noProgram: some View {
        VStack(spacing: 14) {
            Image(systemName: "list.bullet.rectangle.portrait").font(.system(size: 34, weight: .medium)).foregroundStyle(.tertiary)
            Text("No program loaded").font(.headline)
            NavigationLink { ProgramsView() } label: { Text("Choose a Program").frame(maxWidth: 260) }.buttonStyle(AccentButtonStyle())
        }.frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    /// Days after the next one, in the order they come up.
    private func laterDays(_ program: TrainingProgram) -> [Routine] {
        store.data.upcomingDays(program.id).dropFirst().compactMap(asChanged)
    }
    /// The day with what was changed on it for its next workout.
    private func asChanged(_ id: UUID) -> Routine? { store.library(for: id).routine(id) }
}

/// The card at the top of Train: this week's days as the History calendar draws them, or the week's volume
/// day by day. A trained day opens its workout. The heading is a menu that chooses between the two; whether the
/// card shows at all is a switch in Settings.
struct WeekSummary: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        let mode = store.data.settings.trainSummary ?? .days
        if mode != .off {
            let calendar = Calendar.current
            let unit = store.data.settings.unit
            let history = HistoryIndex.current(store.data)
            let start = calendar.dateInterval(of: .weekOfYear, for: .now)?.start ?? .now
            let days = (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
            // Each day's workouts, newest first.
            let daySessions = days.map { history.sessions(on: $0) ?? [] }
            let trained = daySessions.map { $0.filter { $0.skipped != true } }
            let volumes = trained.map { $0.reduce(0) { $0 + $1.volume(history.counting) } }
            let workouts = trained.reduce(0) { $0 + $1.count }
            let total = volumes.reduce(0, +), top = max(volumes.max() ?? 0, 1)
            VStack(alignment: .leading, spacing: 10) {
                // At accessibility text sizes the count goes under the heading, so the heading keeps one line.
                let header = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                header {
                    Menu {
                        Picker("This week shows", selection: Binding(get: { mode }, set: { value in withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.settings.trainSummary = value == .days ? nil : value } } })) {
                            ForEach([TrainSummary.days, .volume]) { Text($0.title).tag($0) }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text("This week").font(.title3.weight(.bold)).foregroundStyle(Color.primary)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }.compactMenu().accessibilityLabel("This week, showing \(mode.title)").accessibilityIdentifier("train.summary")
                    if !typeSize.isAccessibilitySize { Spacer() }
                    let trailing = mode == .volume ? (total > 0 ? "\(grouped(unit.display(total))) \(unit.rawValue)" : "") : (workouts == 0 ? "" : counted(workouts, "workout"))
                    Text(trailing).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().contentTransition(.numericText())
                }.padding(.horizontal, 4).padding(.top, 8)
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(days.enumerated()), id: \.element) { index, day in
                        // The day's latest workout, or a skipped day's record of the skip.
                        let session = trained[index].first
                        let skip = session == nil ? daySessions[index].first : nil
                        let today = calendar.isDateInToday(day)
                        let cell = VStack(spacing: 6) {
                            Text(day, format: .dateTime.weekday(.narrow)).font(.caption.weight(mode == .volume && today ? .bold : .regular))
                                .foregroundStyle(mode == .volume && today ? Color.primary : Color.secondary)
                            if mode == .volume {
                                // A day's bar against the week's heaviest day; a trained day with no lifting keeps a stub.
                                RoundedRectangle(cornerRadius: 4, style: .continuous).fill(session == nil ? palette.field : palette.completed)
                                    .frame(width: 20, height: session == nil ? 4 : max(4, 34 * volumes[index] / top))
                                    .frame(height: 34, alignment: .bottom)
                            } else { CalendarDay(date: day, trained: session != nil, skipped: skip != nil) }
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                        Group {
                            if let opened = session ?? skip { NavigationLink(value: SessionRoute(id: opened.id)) { cell }.buttonStyle(.plain) } else { cell }
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                        .accessibilityValue(skip != nil ? "Skipped" : session == nil ? "No workout" : mode == .volume ? "\(grouped(unit.display(volumes[index]))) \(unit.rawValue)" : "Workout logged")
                    }
                }.card(padding: 12).animation(.snappy, value: mode)
            }
        }
    }
}

/// A day opened from Train. A fixed ID, so an open day never turns into another when the next day changes,
/// and a value the Train path can clear when a workout ends.
struct DayRoute: Hashable { let id: UUID }
/// The workout just saved, shown on Train when it finishes.
struct SessionRoute: Hashable { let id: UUID }

/// The program's next day: the Start control, then its exercises with targets and working weights. A swipe left
/// shows Skip beside the card.
struct NextDayCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    let day: Routine
    let program: TrainingProgram
    /// The day in progress can't be skipped, as in the menu.
    private var canSkip: Bool { store.data.activeSession?.routineID != day.id }
    var body: some View {
        SkipReveal(enabled: canSkip, skip: skip) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    NavigationLink(value: DayRoute(id: day.id)) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(day.name).font(.title2.weight(.bold)).foregroundStyle(.primary)
                                if store.data.hasDayChanges(day.id) { Chip(title: "Changed", accent: true) }
                            }
                            if let index = program.dayIDs.firstIndex(of: day.id) {
                                Text(["Day \(index + 1) of \(program.dayIDs.count)", store.data.weekInProgress(programID: program.id).map(weekProgress), lastDone].compactMap { $0 }.joined(separator: " · ")).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(SkipAccessibilityAction(enabled: canSkip, skip: skip))
                    DayMenu(day: day, program: program, onTrain: true)
                }
                // Start sits under the title, as on the day's own screen, so it shows without scrolling.
                StartDayButton(day: day)
                if !day.slots.isEmpty { ExerciseTargets(day: day) }
            }.card(padding: 16)
        }
        // Skipping brings the following day into the card, which starts closed.
        .id(day.id)
    }
    /// Skips the day at once. The menu's Skip Workout asks first; here the swipe and the tap on Skip are the two
    /// steps. Either way the notice offers Undo (`AppStore.skipNext`).
    private func skip() {
        guard canSkip else { return }
        let programID = program.id
        // The card and the days under it move to the new order rather than switch.
        withAnimation(.snappy(duration: 0.35)) { _ = store.skipNext(in: programID) }
    }
    /// When this day was last trained: "Last done today", "3 days ago", or its date once it is two weeks back,
    /// with the year when it was another year.
    private var lastDone: String? {
        guard let date = HistoryIndex.current(store.data).lastTrained[day.id] else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: .now)).day ?? 0
        switch days {
        case ...0: return "Last done today"
        case 1: return "Last done yesterday"
        case 2..<14: return "Last done \(days) days ago"
        default:
            let thisYear = calendar.isDate(date, equalTo: .now, toGranularity: .year)
            return "Last done \(date.formatted(thisYear ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()))"
        }
    }
}

/// Exercise rows with set × rep targets and working weight.
struct ExerciseTargets: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.dynamicTypeSize) private var typeSize
    let day: Routine
    /// Lines up the weights in a column, and grows with the text.
    @ScaledMetric(relativeTo: .subheadline) private var weightWidth = 64.0
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(day.slots.enumerated()), id: \.element.id) { index, slot in
                if let variant = store.library(for: day.id).variant(slot.variantID), let exercise = store.data.exercise(variant.exerciseID) {
                    let target = workTarget(prescribedWork(variant.sets)) ?? (store.data.restsThisWeek(variant.id) ? "No sets" : "")
                    let load = workingLoadSummary(variant.sets, weights: variant.resolvedWeights(plates: store.data.plateSet(for: exercise.id)), mode: exercise.mode, unit: store.data.unit(for: exercise.id)) ?? ""
                    // At the largest text sizes the figures go under the name, so neither is cut off.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(exercise.name).font(.body).lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                            groupLabel(slot)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if typeSize.isAccessibilitySize {
                            Text([target, load].filter { !$0.isEmpty }.joined(separator: " · ")).font(.figure(15, weight: .regular)).foregroundStyle(.secondary)
                        } else {
                            Text(target).font(.figure(15, weight: .regular)).foregroundStyle(.secondary)
                            Text(load).font(.figure(15)).frame(minWidth: weightWidth, alignment: .trailing)
                        }
                    }.padding(.vertical, 9)
                    if index < day.slots.count - 1 { Divider() }
                }
            }
        }
    }
    /// Names the superset or circuit an exercise is in.
    @ViewBuilder private func groupLabel(_ slot: RoutineSlot) -> some View {
        let group = slot.group.isEmpty ? 0 : day.slots.filter { $0.group == slot.group }.count
        if group > 1 {
            Label(group > 2 ? "Circuit" : "Superset", systemImage: "link").foregroundStyle(palette.technique).font(.caption.weight(.medium))
        }
    }
}

/// Start, Resume, or add exercises, depending on the day and any active workout. Resume shows only on the day in
/// progress; on any other day Start waits, disabled, until that workout ends. The Resume bar opens it from anywhere.
struct StartDayButton: View {
    @EnvironmentObject var store: AppStore
    let day: Routine
    @State private var adding = false
    var body: some View {
        if day.slots.isEmpty {
            Button { adding = true } label: { Label("Add Exercises", systemImage: "plus").frame(maxWidth: .infinity) }
                .buttonStyle(AccentButtonStyle())
                .sheet(isPresented: $adding) { ExercisePicker(title: "Add Exercises", onAdd: { exercises in withAnimation(.snappy(duration: 0.35)) { store.add(exercises, to: day.id, forNextWorkout: store.data.hasDayChanges(day.id)) } }).sheetSize() }
        } else if store.data.activeSession?.routineID == day.id {
            Button { store.workoutPresented = true } label: { Text("Resume Workout").frame(maxWidth: .infinity) }
                .buttonStyle(AccentButtonStyle()).accessibilityIdentifier("train.resume")
        } else {
            Button { store.start(day) } label: { Text("Start Workout").frame(maxWidth: .infinity) }.buttonStyle(AccentButtonStyle())
                .disabled(store.data.activeSession != nil).accessibilityIdentifier("train.start")
        }
    }
}

/// Grouped rows that open each day, each with the day's menu.
struct DayList: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    let days: [Routine]
    let program: TrainingProgram?
    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                HStack(spacing: 8) {
                    NavigationLink(value: DayRoute(id: day.id)) {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(day.name).font(.headline).foregroundStyle(.primary)
                                    if store.data.hasDayChanges(day.id) { Chip(title: "Changed", accent: true) }
                                }
                                Text(day.slots.isEmpty ? "No exercises" : day.slots.compactMap { store.library(for: day.id).variant($0.variantID).flatMap { store.data.exercise($0.exerciseID)?.name } }.joined(separator: ", "))
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .lineLimit(typeSize.isAccessibilitySize ? nil : 2).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }.padding(.vertical, 12).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("train.day.\(day.id)")
                    DayMenu(day: day, program: program, onTrain: true)
                }.padding(.leading, 16).padding(.trailing, 8)
                if index < days.count - 1 { Divider().padding(.leading, 16) }
            }
        }.card(padding: 0)
    }
}

/// A day's actions in one menu. On the day's own screen it holds all of them. On Train's cards it holds only
/// what belongs to today: Skip Workout on the next day, Start Workout and Make Next Workout on a later one.
struct DayMenu: View {
    @EnvironmentObject var store: AppStore
    let day: Routine
    let program: TrainingProgram?
    var onTrain = false
    var onDelete: (() -> Void)? = nil
    var onRename: (() -> Void)? = nil
    var onWarmups: (() -> Void)? = nil
    var onSummary: (() -> Void)? = nil
    @State private var export: CSVExportRequest?
    @State private var deleting = false
    @State private var skipping = false
    /// Position in the upcoming order, where 0 is the next workout.
    private var place: Int? { program.flatMap { store.data.upcomingDays($0.id).firstIndex(of: day.id) } }
    /// The day while it has changes for its next workout, so copies and exports of it are of the day as shown.
    private var changed: UUID? { store.data.hasDayChanges(day.id) ? day.id : nil }
    private var isNext: Bool { program?.id == store.data.activeProgramID && place == 0 }
    var body: some View {
        Menu {
            if !onTrain, changed != nil {
                Button("Discard Changes", systemImage: "arrow.uturn.backward", role: .destructive) { withAnimation(.snappy(duration: 0.35)) { store.discardDayChanges(day) } }
                Divider()
            }
            if let onRename { Button("Rename Day", systemImage: "pencil", action: onRename) }
            if let onWarmups { Button("Warm-ups for Day", systemImage: "flame", action: onWarmups).disabled(day.slots.isEmpty) }
            if let onSummary { Button("Sets and Volume", systemImage: "chart.bar.xaxis", action: onSummary).disabled(day.slots.isEmpty && program == nil) }
            if let program {
                if isNext {
                    Button("Skip Workout", systemImage: "forward") { skipping = true }.disabled(store.data.activeSession?.routineID == day.id)
                } else {
                    // A later day's row on Train has no Start button of its own.
                    if onTrain { Button("Start Workout", systemImage: "play") { store.start(day) }.disabled(store.data.activeSession != nil || day.slots.isEmpty) }
                    // Only the day's place in its program changes, as with Make Next in the program editor;
                    // Train keeps the program it shows.
                    Button("Make Next Workout", systemImage: "arrow.right.circle") { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { try $0.selectNextDay(day.id, in: program.id) } } }
                        .disabled(place == 0)
                }
            }
            if let owner = program?.id ?? (onTrain ? nil : day.id), let place = program == nil ? store.data.weekInProgress(dayID: day.id) : store.data.weekInProgress(programID: owner) {
                Menu {
                    Picker("Week", selection: Binding(get: { place.number - 1 }, set: { week in withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.setWeek(week, in: owner) } } })) {
                        ForEach(Array(store.data.weekTitles(in: owner).enumerated()), id: \.offset) { index, name in Text(name ?? "Week \(index + 1)").tag(index) }
                    }
                } label: { Label(weekProgress(place), systemImage: "calendar") }
            }
            // Copying, exporting and deleting a day are on the day's own screen.
            if !onTrain {
                if let program {
                    Divider()
                    Button("Duplicate Day", systemImage: "plus.square.on.square") { withAnimation(.snappy(duration: 0.35)) { _ = store.perform(forNextWorkout: changed) { _ = try $0.addDay(to: program.id, templateID: day.id, name: TrainingData.uniqueName(day.name + " copy", among: store.data.routines.map(\.name))) } } }
                    Button("Copy to Saved Days", systemImage: "square.and.arrow.down.on.square") {
                        if store.perform(forNextWorkout: changed, { _ = try $0.saveDayAsTemplate(day.id) }) { store.announce("Copied \(day.name) to Saved Days") }
                    }
                } else {
                    if !store.data.programs.isEmpty {
                        Menu { ForEach(store.data.programs) { target in Button(target.name) { if store.perform(forNextWorkout: changed, { _ = try $0.addDay(to: target.id, templateID: day.id) }) { store.announce("Added \(day.name) to \(target.name)") } } } } label: { Label("Add to Program", systemImage: "plus.rectangle.on.rectangle") }
                    }
                    Button("Duplicate Saved Day", systemImage: "plus.square.on.square") { withAnimation(.snappy(duration: 0.35)) { _ = store.perform(forNextWorkout: changed) { _ = try $0.saveDayAsTemplate(day.id, name: TrainingData.uniqueName(day.name + " copy", among: store.data.dayTemplates.map(\.name))) } } }
                }
                Button("Export CSV", systemImage: "square.and.arrow.up") { do { export = try .day(day.id, in: store.library(for: day.id)) } catch { store.error = error.localizedDescription } }
                Divider()
                Button(program == nil ? "Delete Saved Day" : "Delete Day", systemImage: "trash", role: .destructive) { deleting = true }
            }
        } label: { Image(systemName: "ellipsis").font(.body.weight(.semibold)).frame(width: 44, height: 44).contentShape(Rectangle()) }
        .compactMenu().fixedSize().foregroundStyle(.secondary).accessibilityLabel("Options for \(day.name)")
        .alert("Delete \(day.name)?", isPresented: $deleting) {
            Button("Delete", role: .destructive) { if withAnimation(.snappy(duration: 0.35), { store.perform { $0.removeDay(day.id) } }) { onDelete?() } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Skip \(day.name)?", isPresented: $skipping) {
            Button("Skip Workout") { if let program { withAnimation(.snappy(duration: 0.35)) { _ = store.skipNext(in: program.id) } } }
            Button("Cancel", role: .cancel) {}
        }
        .modifier(CSVExportModifier(request: $export))
    }
}

/// VoiceOver's route to Skip, on the next day's title.
private struct SkipAccessibilityAction: ViewModifier {
    let enabled: Bool
    let skip: () -> Void
    func body(content: Content) -> some View {
        if enabled { content.accessibilityAction(named: "Skip Workout", skip) } else { content }
    }
}

/// A left swipe slides the card aside and shows a labelled Skip in the room it leaves; tapping Skip skips the day.
/// Swiping further only stretches: skipping moves the program on, so the swipe alone never does it. A tap on the
/// card, or a swipe back, closes it.
private struct SkipReveal<Content: View>: View {
    @EnvironmentObject private var store: AppStore
    let enabled: Bool
    let skip: () -> Void
    @ViewBuilder let content: Content
    @State private var offset: CGFloat = 0
    @State private var origin: CGFloat = 0
    @State private var axis: Axis?
    /// How far the card rests to the left with Skip showing, and the gap between the two.
    private let open: CGFloat = 96, gap: CGFloat = 8

    var body: some View {
        content
            // Not disabled: that would dim Start while the card moves.
            .allowsHitTesting(axis != .horizontal && offset == 0)
            .overlay { if offset < 0 { Color.clear.contentShape(Rectangle()).onTapGesture { close() } } }
            .offset(x: offset)
            // Behind the card and as tall as it, in the room the card leaves on its trailing side.
            .background(alignment: .trailing) {
                if offset < 0 {
                    Button { close(); skip() } label: {
                        // The label keeps its size as the strip widens, so it is never squeezed or cut short.
                        VStack(spacing: 6) {
                            Image(systemName: "forward.fill").font(.title3)
                            Text("Skip").font(.subheadline.weight(.semibold))
                        }
                        .fixedSize().foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.gray, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: max(0, -offset - gap)).clipped().opacity(min(1, Double(-offset / open)))
                    .accessibilityLabel("Skip Workout").accessibilityIdentifier("train.skip")
                }
            }
            .modifier(HorizontalSwipe(begins: { right in enabled && (!right || origin < 0) },
                                      changed: { _, translation in changed(translation) }, ended: ended, cancelled: {
                axis = nil
                withAnimation(.snappy) { offset = origin }
            }))
            .onChange(of: enabled) { _, canSkip in if !canSkip { axis = nil; close() } }
    }

    /// The first direction decides, so scrolling Train never nudges the card sideways.
    private func changed(_ translation: CGSize) {
        guard enabled else { return }
        if axis == nil, let decided = dragAxis(translation) { axis = decided }
        guard axis == .horizontal else { return }
        let target = min(0, origin + translation.width)
        // Past the resting point the card follows a quarter as far, so it reads as held rather than committing.
        offset = target < -open ? -open + (target + open) / 4 : target
    }
    private func ended() {
        defer { axis = nil }
        guard axis == .horizontal else { return }
        let opens = offset < -open / 2
        if opens && origin == 0 { Haptic.light.play() }
        withAnimation(.snappy) { offset = opens ? -open : 0; origin = offset }
    }
    private func close() { withAnimation(.snappy) { offset = 0; origin = 0 } }
}
