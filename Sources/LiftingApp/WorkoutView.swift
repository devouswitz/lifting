import SwiftUI
import LiftingCore
#if os(iOS)
import UIKit
#endif

struct WorkoutView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) var scheme
    @Environment(\.palette) var palette
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var lifted: LiftedRow?
    @State private var rows = RowFrames()
    @State private var adding = false
    /// When Finish was tapped, while the finish sheet is open: its duration and the saved workout's end, so the two
    /// agree. The sheet is handed it, since a time only the sheet reads would reach it stale.
    @State private var finishing: FinishTime?
    @State private var discard = false
    @State private var cancelling = false
    @State private var sessionNotes = false
    /// The weight keypad Enter Weight on the Lock Screen asked for.
    @State private var weightEntry: NumericEdit?
    /// Bumped to close every exercise card's sheet, so the keypad Enter Weight asked for can be shown.
    @State private var closeCardSheets = 0
    /// True while an exercise card has a sheet open.
    @State private var cardSheetOpen = false
    /// How far the screen has followed a pull on its top bar, and whether the pull is far enough to minimize.
    @State private var pull: CGFloat = 0
    @State private var pullReady = false
    /// True while the day's note at the top is a field.
    @State private var dayNoteEditing = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
            ScrollView {
                if let session = store.workoutSession {
                    LazyVStack(spacing: 12) {
                        WorkoutSummaryHeader(session: session)
                        if session.pausedAt != nil {
                            Button { withAnimation(.snappy(duration: 0.35)) { store.pauseWorkout(false) } } label: { Label("Resume Workout", systemImage: "play.fill") }.buttonStyle(AccentButtonStyle()).accessibilityIdentifier("workout.unpause")
                        }
                        // The day's own note, read from the day: it is not this workout's note. A tap or a hold edits it for the day.
                        if let dayID = session.routineID, let day = store.data.routine(dayID), !day.notes.isEmpty || dayNoteEditing {
                            PinnedNote(text: day.notes, editing: $dayNoteEditing, identifier: "workout.dayNote", name: "Day note",
                                       read: { [store] in store.data.routine(dayID)?.notes ?? "" }) { [store] value in
                                store.perform { data in if let r = data.routines.firstIndex(where: { $0.id == dayID }) { data.routines[r].notes = value } }
                            }.padding(.horizontal, 4)
                        }
                        if !session.exercises.isEmpty {
                            let lifts = session.exercises.contains { $0.mode != .cardio }
                            GestureHintRow(hints: GestureHint.workout(lifts: lifts, bar: session.exercises.contains { store.data.plateSet(for: $0.exerciseID) != nil }),
                                           lifts: lifts, workout: true)
                        }
                        ForEach(session.exercises) { exercise in WorkoutExerciseCard(exerciseID: exercise.id, reordering: reordering, closeSheets: closeCardSheets).id(exercise.id) }
                        Button { adding = true } label: { Label("Add Exercise", systemImage: "plus") }.buttonStyle(FieldButtonStyle()).padding(.top, 4)
                    }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24).readableWidth()
                    .reorderingStack("workout")
                }
            }.reorderingScroll().background(palette.background)
            .onPreferenceChange(CardSheetKey.self) { cardSheetOpen = $0 }
            // Under the top bar, so a notice never covers Finish.
            .modifier(NoticeBanner(undo: false))
            .scrollDismissesKeyboard(.interactively)
            .onChange(of: store.autoFocusRevision) { _, _ in
                guard let id = store.autoFocusedExerciseID else { return }
                if reduceMotion { reader.scrollTo(id, anchor: .top) }
                else { withAnimation(.smooth(duration: 0.35)) { reader.scrollTo(id, anchor: .top) } }
            }
            }
            .navigationTitle(store.workoutSession?.name ?? "Workout").inlineTitle()
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .cancellationAction) { minimizeButton }
                ToolbarItem(placement: .primaryAction) { workoutMenu }
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
                ToolbarItem(placement: .primaryAction) { finishButton }
                #endif
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    // The one undo, above the rest bar and within reach of a thumb.
                    UndoPill(workout: true)
                    RestBar().animation(.snappy, value: store.data.restDeadline).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    #if os(macOS)
                    HStack { minimizeButton; workoutMenu; Spacer(); finishButton }.padding(12).background(.bar)
                    #endif
                }
            }
            #if os(iOS)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }.fontWeight(.semibold)
                }
            }
            #endif
            .sheet(isPresented: $adding) { ExercisePicker(title: "Add Exercises", onAdd: { exercises in withAnimation(.snappy(duration: 0.35)) { store.perform { data in for exercise in exercises { try data.addExerciseToSession(exercise.id) } } } }).environmentObject(store).sheetSize() }
            .sheet(item: $weightEntry) { NumberEditor(edit: $0).environmentObject(store) }
            .task(id: store.weightRequest) {
                guard let request = store.weightRequest else { return }
                // A sheet already open in the workout closes first, since the keypad would not be shown over it.
                let covered = adding || sessionNotes || finishing != nil || cancelling || weightEntry != nil || cardSheetOpen
                adding = false; sessionNotes = false; finishing = nil; cancelling = false; weightEntry = nil
                if cardSheetOpen { closeCardSheets += 1 }
                // Let the workout screen finish coming up, or the sheet finish closing, before a keypad is put over it.
                do { try await Task.sleep(for: .milliseconds(covered ? 900 : 500)) } catch { return }
                store.perform { $0.setExerciseExpanded(request.exerciseID, expanded: true, focus: true) }
                store.autoFocusedExerciseID = request.exerciseID; store.autoFocusRevision += 1
                weightEntry = store.weightBeforeLogging(exerciseID: request.exerciseID, setID: request.setID)
                store.weightRequest = nil
            }
            .sheet(item: $finishing) { finishSheet(at: $0.date) }
            .alert("Discard this workout?", isPresented: $cancelling) {
                Button("Discard Workout", role: .destructive) { store.discard() }
                Button("Keep Workout", role: .cancel) {}
            }
            .sheet(isPresented: $sessionNotes) {
                NavigationStack {
                    ThemedForm {
                        Section("Name") { DeferredTextField(title: "Name", value: store.data.activeSession?.name ?? "", accepts: isValidName) { value in store.editActive { $0.name = value } } }
                        Section("Note") { DeferredTextField(title: "Workout note", value: store.data.activeSession?.notes ?? "", axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(5...12) }
                    }.formStyle(.grouped).navigationTitle("Workout").inlineTitle()
                        // Both fields save as they are typed; Done closes the sheet, as a swipe down does.
                        .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("workout.note.done") } }
                }.sheetSize()
            }
        }.tint(palette.action)
        #if os(iOS)
        .offset(y: pull)
        .overlay(alignment: .top) { pullStrip }
        // What a pull uncovers above the bar is the screen's own background.
        .presentationBackground(palette.background)
        #endif
        .modifier(ForgottenWorkoutPrompt())
        .storeErrorAlert()
        .onAppear {
            store.requestWorkoutAlerts()
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = store.data.settings.keepAwake
            #endif
        }
        .onDisappear {
            #if os(iOS)
            UIApplication.shared.isIdleTimerDisabled = false
            #endif
        }
    }
    private var reordering: Reordering {
        let exercises = store.data.activeSession?.exercises ?? []
        return Reordering(space: "workout", lifted: $lifted, rows: rows, linked: { id in
            guard let group = exercises.first(where: { $0.id == id })?.group, !group.isEmpty else { return [id] }
            return exercises.filter { $0.group == group }.map(\.id)
        }) { source, target, after in
            store.perform { $0.moveSessionExercise(source, relativeTo: target, after: after) }
        }
    }
    #if os(iOS)
    /// The top bar between its buttons. Pulled down, the screen follows the finger part of the way, ticks once the
    /// pull is far enough, and minimizes the workout when let go there; let go sooner, it springs back. The chevron
    /// does the same with a tap, for VoiceOver and gloves.
    private var pullStrip: some View {
        let far: CGFloat = 64
        return Color.clear.contentShape(Rectangle()).frame(height: 44)
            .padding(.leading, 64).padding(.trailing, 164)
            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    let down = max(0, value.translation.height)
                    pull = reduceMotion ? 0 : min(96, down * 0.45)
                    let ready = down >= far
                    if ready != pullReady {
                        pullReady = ready
                        if ready { Haptic.light.play() }
                    }
                }
                .onEnded { value in
                    pullReady = false
                    if value.translation.height >= far || value.predictedEndTranslation.height >= 240 { store.workoutPresented = false }
                    else { withAnimation(.snappy) { pull = 0 } }
                })
            .accessibilityHidden(true)
    }
    #endif
    private var minimizeButton: some View {
        Button { store.workoutPresented = false } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Minimize workout")
    }
    private var workoutMenu: some View {
        Menu {
            Button(store.data.activeSession?.pausedAt == nil ? "Pause Workout" : "Resume Workout", systemImage: store.data.activeSession?.pausedAt == nil ? "pause" : "play") { withAnimation(.snappy(duration: 0.35)) { store.pauseWorkout(store.data.activeSession?.pausedAt == nil) } }
            Button("Name and Note", systemImage: "note.text") { sessionNotes = true }.accessibilityIdentifier("workout.note")
            Button("Save All to Plan", systemImage: "square.and.arrow.down.on.square") {
                if store.perform({ try $0.saveSessionPlans() }) { store.announce("Saved \(store.data.activeSession?.name ?? "the workout") to the plan") }
            }.disabled(store.data.activeSession?.exercises.isEmpty != false).accessibilityIdentifier("workout.saveAll")
            Divider()
            // One row: it closes every card while any is open, and opens them all otherwise.
            if store.data.activeSession?.exercises.contains(where: { $0.collapsed != true }) != false {
                Button("Collapse All", systemImage: "chevron.up") { withAnimation(.snappy) { _ = store.perform { $0.setAllExercisesExpanded(false) } } }.accessibilityIdentifier("workout.collapseAll")
            } else {
                Button("Expand All", systemImage: "chevron.down") { withAnimation(.snappy) { _ = store.perform { $0.setAllExercisesExpanded(true) } } }.accessibilityIdentifier("workout.expandAll")
            }
            Divider()
            DestructiveMenuButton(title: "Discard Workout", systemImage: "trash") { cancelling = true }.accessibilityIdentifier("workout.cancel")
        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Workout options").accessibilityIdentifier("workout.options")
    }
    private var finishButton: some View {
        Button("Finish") { finishing = FinishTime(date: Date()) }.fontWeight(.semibold).primaryButtonStyle().accessibilityIdentifier("workout.finish")
    }
    func finishSheet(at finishedAt: Date) -> some View {
        NavigationStack {
            ThemedForm {
                if let session = store.workoutSession {
                    Section {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout())
                        layout {
                            MetricTile(value: "\(session.completedSets)", label: "Sets")
                            MetricTile(value: durationText(session.duration(at: finishedAt)), label: "Duration")
                            let total = WorkTotal(session, settings: store.data.settings)
                            MetricTile(value: total.value, label: total.caption)
                        }.padding(.vertical, 4)
                    } footer: {
                        if session.completedSets == 0 { Text("No sets logged.") }
                        else if session.completedSets < session.totalSets { Text(counted(session.totalSets - session.completedSets, "unchecked set")) }
                    }
                    Section("Name") { DeferredTextField(title: "Name", value: session.name, accepts: isValidName) { value in store.editActive { $0.name = value } }.accessibilityIdentifier("finish.name") }
                    Section("Workout note") { DeferredTextField(title: "Note", value: session.notes, axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(3...6) }
                    Section {
                        Button { store.finish(at: finishedAt); finishing = nil } label: { Text("Save Workout").frame(maxWidth: .infinity, minHeight: 26) }.buttonStyle(AccentButtonStyle()).disabled(session.completedSets == 0).accessibilityIdentifier("workout.save")
                            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    Section { Button("Discard Workout", role: .destructive) { discard = true }.frame(maxWidth: .infinity) }
                }
            }.formStyle(.grouped).navigationTitle("Finish Workout").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finishing = nil } }
            }
            .alert("Discard this workout?", isPresented: $discard) {
                Button("Discard Workout", role: .destructive) { finishing = nil; store.discard() }
                Button("Keep Workout", role: .cancel) {}
            }
        }.sheetSize()
    }
}

/// Elapsed time, volume, and set progress for the active workout. It stays one row at every text size, its text
/// stopping at the largest standard size, so the sets keep the screen.
struct WorkoutSummaryHeader: View {
    @EnvironmentObject var store: AppStore
    @ScaledMetric(relativeTo: .body) private var valueSize: CGFloat = 17
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 0) {
                TimelineView(.periodic(from: .now, by: 1)) { context in stat("Duration", clockText(session.duration(at: context.date))) }
                let total = WorkTotal(session, settings: store.data.settings)
                stat(total.title, total.value, note: total.note)
                stat("Sets", "\(session.completedSets) of \(session.totalSets)")
            }
            CapsuleProgress(value: session.totalSets == 0 ? 0 : Double(session.completedSets) / Double(session.totalSets))
        }.padding(.horizontal, 4).padding(.bottom, 4).dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }
    func stat(_ title: String, _ value: String, note: String? = nil) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.system(size: min(valueSize, 28), weight: .semibold).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8).contentTransition(.numericText())
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8) }
        }.frame(maxWidth: .infinity).multilineTextAlignment(.center).accessibilityElement(children: .combine)
    }
}

/// Icon and title with tighter spacing than the default label style.
struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 5) { configuration.icon.imageScale(.small); configuration.title } }
}

/// The rest timer above the bottom edge. When rest runs out it turns solid in the rest color, with one firm
/// vibration, and stays until Done, the next set, or a minute later (`AppStore.restDoneShown`).
/// Dragging across the time adds or takes away rest a step at a time, as − and + do, and is written once, when
/// the finger lifts.
struct RestBar: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @State private var total: Double = 1
    /// The rest that last ran out. Each rest has its own end, so each one vibrates.
    @State private var ended: Date?
    /// Seconds a drag across the time has added or taken so far.
    @State private var dragged: Double = 0
    /// The time and the buttons follow Dynamic Type; WorkoutView stops them at the first accessibility size.
    @ScaledMetric(relativeTo: .title2) private var timeSize: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var buttonHeight: CGFloat = 36
    var body: some View {
        if let deadline = store.data.restDeadline {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let remaining = max(0, deadline.timeIntervalSince(context.date)) + dragged
                let over = remaining <= 0
                // Whether the rest itself has run out, whatever a drag is showing.
                let ran = deadline <= context.date
                let step = store.data.settings.restAdjustment
                let ink = over ? palette.on(.rest) : palette.rest
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(ink.opacity(0.25), lineWidth: 4)
                        Circle().trim(from: 0, to: over ? 1 : total > 0 ? remaining / total : 0).stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 30, height: 30).accessibilityHidden(true)
                    Text(over ? "Rest done" : clockText(remaining)).font(.system(size: timeSize, weight: .bold).monospacedDigit()).foregroundStyle(over ? palette.on(.rest) : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The drag takes the bar's height, not only the digits'.
                        .padding(.vertical, 10).contentShape(Rectangle()).padding(.vertical, -10)
                        .modifier(HorizontalSwipe(changed: { _, translation in
                            let next = (translation.width / 24).rounded(.towardZero) * Double(step)
                            if next != dragged { dragged = next; Haptic.step.play() }
                        }, ended: {
                            let change = dragged
                            dragged = 0
                            // A rest that has run out has nothing to take away.
                            if change > 0 || (change < 0 && deadline > Date()) { store.adjustRest(change) }
                        }))
                        .accessibilityLabel(over ? "Rest complete" : "Rest, \(clockText(remaining)) left")
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment: store.adjustRest(Double(step))
                            case .decrement: if deadline > Date() { store.adjustRest(-Double(step)) }
                            @unknown default: break
                            }
                        }
                    Group {
                        // A rest that has run out has nothing to take away.
                        if !over { capsuleButton("−\(stepText(step))", ink: ink, fill: ink.opacity(palette.dark ? 0.2 : 0.12), width: 48) { store.adjustRest(-Double(step)) }.accessibilityLabel("Subtract \(step) seconds") }
                        capsuleButton("+\(stepText(step))", ink: ink, fill: ink.opacity(palette.dark || over ? 0.2 : 0.12), width: 48) { store.adjustRest(Double(step)) }.accessibilityLabel("Add \(step) seconds")
                    }.contextMenu { RestStepPicker() }
                    capsuleButton(over ? "Done" : "Skip", ink: over ? palette.rest : palette.on(.rest), fill: over ? palette.on(.rest) : palette.rest, width: 56, action: store.skipRest)
                        .accessibilityIdentifier("rest.skip")
                }
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
                .background(over ? palette.rest : palette.card, in: Capsule())
                .shadow(color: .black.opacity(palette.dark ? 0.5 : 0.12), radius: 16, y: 4)
                .padding(.horizontal, 12).padding(.bottom, 8)
                .animation(.snappy, value: over)
                // Only a rest running out now vibrates, not one that ran out while the app was away; the alert covered that.
                .onChange(of: ran) { _, value in if value, Date().timeIntervalSince(deadline) < 2 { ended = deadline } }
            }
            .sensoryFeedback(.warning, trigger: ended) { _, new in new != nil && store.data.settings.haptics }
            .task(id: deadline) {
                // After a relaunch the rest's start is the set that began it, as on the Lock Screen.
                let start = store.restStartedAt ?? store.data.activeSession?.exercises.flatMap(\.sets).compactMap(\.completedAt).max()
                total = max(1, deadline.timeIntervalSince(start ?? Date()))
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
    private func stepText(_ seconds: Int) -> String { seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds)" }
    /// A capsule drawn as before, with a hit area at least 44 points tall that takes no extra room.
    private func capsuleButton(_ title: String, ink: Color, fill: Color, width: CGFloat, action: @escaping () -> Void) -> some View {
        let margin = max(0, (44 - buttonHeight) / 2)
        return Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(ink).lineLimit(1)
                .padding(.horizontal, 8).frame(minWidth: width, minHeight: buttonHeight)
                .background(fill, in: Capsule())
                .padding(.vertical, margin).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.vertical, -margin)
    }
}

/// How much the rest timer's − and + buttons change it. Held on those buttons, and in Settings.
struct RestStepPicker: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    var tiled = false
    var body: some View {
        Picker(selection: Binding(get: { store.data.settings.restAdjustment }, set: { value in store.perform { $0.settings.restStep = value } })) {
            ForEach([5, 10, 15, 30, 60], id: \.self) { Text($0 < 60 ? "\($0) seconds" : "1 minute").tag($0) }
        } label: {
            if tiled { TileLabel(title: "Adjust Rest By", symbol: "plusminus", color: palette.rest) } else { Text("Adjust Rest By") }
        }
    }
}

/// Everything a live exercise card can present. One sheet at a time, owned by the card, so auto-collapse
/// waits while any of them is open and a row leaving the table never takes its keypad with it.
enum ExerciseSheet: Identifiable {
    case substitute, technique(Technique), savedPlan(UUID), link, warmups, rest, setup
    case keypad(NumericEdit), load(UUID), details(UUID), reps(UUID)
    var id: String {
        switch self {
        case .substitute: return "substitute"
        case .technique(let t): return "technique.\(t.rawValue)"
        case .savedPlan: return "saved"
        case .link: return "link"
        case .warmups: return "warmups"
        case .rest: return "rest"
        case .setup: return "setup"
        case .keypad(let edit): return "keypad.\(edit.id)"
        case .load(let id): return "load.\(id)"
        case .details(let id): return "details.\(id)"
        case .reps(let id): return "reps.\(id)"
        }
    }
}

struct WorkoutExerciseCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) var typeSize
    @ScaledMetric(relativeTo: .footnote) private var statusSize: CGFloat = 13
    @ScaledMetric(relativeTo: .title2) private var doneSize: CGFloat = 22
    let exerciseID: UUID
    let reordering: Reordering
    /// Bumped by the workout screen to close this card's sheet.
    var closeSheets = 0
    @State private var sheet: ExerciseSheet?
    @State private var noteFocused = false
    /// Bumped by a tap on today's note while the hold-to-pin layer covers it, to give the field the keyboard.
    @State private var noteFocus = 0
    /// True while the pinned line is a field.
    @State private var pinEditing = false
    @State private var rpeColumn = false
    /// The set being held and dragged to a new place, and where the warm-up rows and the work rows sit.
    @State private var liftedSet: LiftedRow?
    @State private var warmupRows = RowFrames()
    @State private var workRows = RowFrames()
    var item: SessionExercise? { store.workoutSession?.exercises.first { $0.id == exerciseID } }
    var body: some View {
        if let item {
            let exercises = store.workoutSession?.exercises ?? []
            // Skipped sets leave the count: three done and one skipped reads 3 of 3.
            let done = item.sets.filter { $0.completedAt != nil }.count, total = item.sets.filter { !$0.isSkipped }.count
            let passed = item.sets.count - total
            ExerciseCard(name: item.name, link: linkText, summary: compactSummary(item), expanded: item.collapsed != true,
                         toggle: {
                             let opening = item.collapsed == true
                             // An open card above closes as this one opens, which would lift this one's name under the top bar.
                             let above = opening && exercises.prefix { $0.id != exerciseID }.contains { $0.collapsed != true }
                             withAnimation(.snappy) { _ = store.perform { $0.setExerciseExpanded(exerciseID, expanded: opening, focus: opening) } }
                             if above { store.autoFocusedExerciseID = exerciseID; store.autoFocusRevision += 1 }
                         },
                         order: CardOrder(id: exerciseID, canMoveUp: exercises.first?.id != exerciseID, canMoveDown: exercises.last?.id != exerciseID, reordering: reordering) { offset in
                             store.perform { $0.moveSessionExercise(exerciseID, offset: offset) }
                         },
                         accessibilityValue: "\(item.collapsed == true ? "Collapsed" : "Expanded"), \(done) of \(total) sets" + (passed > 0 ? ", \(passed) skipped" : ""),
                         remove: { store.removeExercise(exerciseID) }, swap: logged ? nil : { sheet = .substitute },
                         linking: linking(item, above: exercises.prefix { $0.id != exerciseID }.last),
                         struck: item.isSkipped,
                         identifier: "workout.\(exerciseID)") {
                // Skipped whole, it shows the forward glyph a skipped set does; with anything logged, its check.
                if item.isSkipped { Image(systemName: "forward.fill").font(.system(size: min(statusSize, 20), weight: .semibold)).foregroundStyle(.secondary).transition(.scale.combined(with: .opacity)) }
                else if completed { Image(systemName: "checkmark.circle.fill").font(.system(size: min(doneSize, 30))).foregroundStyle(palette.completed).transition(.scale.combined(with: .opacity)) }
                else { Text("\(done) of \(total)").font(.system(size: min(statusSize, 20), weight: .medium).monospacedDigit()).foregroundStyle(.secondary).contentTransition(.numericText()) }
            } menu: { menuItems(item) } content: {
                ExerciseInfoRow(exerciseID: item.exerciseID, swap: { id in store.perform { try $0.substitute(sessionExerciseID: exerciseID, with: id, future: false) } }, swapDisabled: logged,
                                load: workingLoadSummary(item.sets.map(\.plan), weights: item.sets.map(\.weight), mode: item.mode, unit: store.data.unit(for: item.exerciseID)), rest: item.restSeconds,
                                warmupRest: item.sets.contains { $0.plan.kind == .warmup } ? item.warmupRestSeconds ?? store.data.settings.warmupRestDefault : nil,
                                editRest: { sheet = .keypad(.rest(item.restSeconds, context: item.name) { seconds in editItem { $0.restSeconds = seconds } }) },
                                editWarmupRest: {
                                    sheet = .keypad(.rest(item.warmupRestSeconds ?? store.data.settings.warmupRestDefault, title: "Rest After Warm-ups", context: item.name) { seconds in editItem { $0.warmupRestSeconds = seconds } })
                                }, restSettings: { sheet = .rest },
                                setup: store.data.exercise(item.exerciseID)?.setup, editSetup: { sheet = .setup })
                DeferredTextField(title: "Add a note", value: item.notes, axis: .vertical, focus: noteFocus, focusChanged: { noteFocused = $0 }) { [store, exerciseID] value in store.editExercise(exerciseID) { $0.notes = value } }
                    .font(.subheadline).lineLimit(1...5).foregroundStyle(.primary).padding(.bottom, 4).accessibilityIdentifier("workout.\(exerciseID).noteField")
                    // A written note that is not being typed in takes a hold, which pins it to this day's plan. A text
                    // field keeps holds for its own cursor, so a clear layer over it takes the hold and hands a tap on.
                    .overlay {
                        if !item.notes.isEmpty, !noteFocused {
                            Color.clear.contentShape(Rectangle()).onTapGesture { noteFocus += 1 }
                                .longPress("Pin Note", teaches: .note) { store.pinNote(exerciseID) }.accessibilityHidden(true)
                        }
                    }
                    .accessibilityAction(named: "Pin Note") { store.learn(.note); store.pinNote(exerciseID) }
                if let last = lastNote(item) {
                    // Last time's note on this day's plan: a tap copies it into today's note, a hold pins it. Its
                    // hit area is its own 30 points, so it never reaches over the pinned line under it.
                    Button { store.copyLastNote(exerciseID, last) } label: {
                        Label(last, systemImage: "clock.arrow.circlepath").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                        .longPress("Pin Note", teaches: .note) { store.pinNote(exerciseID, text: last) }
                        .accessibilityLabel("Last time's note: \(last)").accessibilityHint("Copies it into today's note")
                        .accessibilityIdentifier("workout.\(exerciseID).lastNote")
                }
                if let from = item.substitutedFrom { Label("Instead of \(from)", systemImage: "arrow.triangle.2.circlepath").font(.footnote).foregroundStyle(.secondary) }
                if !item.recurringNotes.isEmpty || pinEditing {
                    PinnedNote(text: item.recurringNotes, editing: $pinEditing, identifier: "workout.\(exerciseID).pinned",
                               read: { [store] in store.data.variant(item.variantID)?.notes ?? "" }, focusChanged: { noteFocused = $0 }) { [store] value in
                        store.perform { $0.setPinnedNote(value, variantID: item.variantID) }
                    }
                }
                if item.mode == .cardio || item.sets.contains(where: { $0.seconds != nil }) { CardioTimer(exerciseID: exerciseID) { sheet = .keypad($0) } }
                if !item.sets.isEmpty { setTable(item) }
                ExerciseActions(addTitle: item.mode == .cardio ? "Add Interval" : item.sets.last?.plan.kind == .myoMini ? "Add Mini-set" : "Add Set",
                                quickAdds: item.mode != .cardio, adder: adder(item), customize: { sheet = .technique($0) }, identifier: "workout.\(exerciseID)")
            }
            .task(id: autoCollapseReady) {
                guard autoCollapseReady else { return }
                do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
                withAnimation(.smooth(duration: 0.35)) { store.collapseCompleted(exerciseID) }
            }
            .sheet(item: $sheet) { sheetContent($0, item: item).environmentObject(store) }
            .onChange(of: closeSheets) { _, _ in sheet = nil }
            .preference(key: CardSheetKey.self, value: sheet != nil)
        }
    }
    /// Last time's note for this plan, unless today's note or the pinned note already says it.
    private func lastNote(_ item: SessionExercise) -> String? {
        guard let last = store.lastNote(variantID: item.variantID),
              !TrainingData.noteHolds(item.notes, last), !TrainingData.noteHolds(item.recurringNotes, last) else { return nil }
        return last
    }
    private func editItem(_ change: @escaping (inout SessionExercise) -> Void) -> Bool {
        store.perform { data in
            guard let index = data.activeSession?.exercises.firstIndex(where: { $0.id == exerciseID }) else { throw TrainingError.invalid("Exercise unavailable.") }
            change(&data.activeSession!.exercises[index])
        }
    }
    private var linkText: String? {
        guard let session = store.data.activeSession, let title = session.linkTitle(for: exerciseID) else { return nil }
        let partners = session.linkedExercises(for: exerciseID).filter { $0.id != exerciseID }.map(\.name).formatted(.list(type: .and))
        return "\(title) with \(partners)"
    }
    /// The header's swipe-right action beside Swap: Unlink for an exercise in a superset or circuit, else Link with
    /// the exercise above, when there is one. Rests and circuits are set from the menu's Superset / Circuit.
    private func linking(_ item: SessionExercise, above: SessionExercise?) -> SwipeAction? {
        if store.data.activeSession?.linkTitle(for: exerciseID) != nil {
            return SwipeAction(title: "Unlink \(item.name)", symbol: "link", label: "Unlink", role: .technique) { store.unlink(exerciseID) }
        }
        guard let above else { return nil }
        return SwipeAction(title: "Link \(item.name) with \(above.name)", symbol: "link", label: "Link", role: .technique) { store.linkToAbove(exerciseID) }
    }
    @ViewBuilder private func menuItems(_ item: SessionExercise) -> some View {
        // With every set logged there is nothing left to swap.
        Button("Swap Exercise", systemImage: "arrow.triangle.2.circlepath") { sheet = .substitute }.disabled(logged).accessibilityIdentifier("workout.\(item.id).substitute")
        Button("Superset / Circuit", systemImage: "link") { sheet = .link }
        Divider()
        // One row for warm-ups: the sheet opens on the warm-ups applied last, ready to apply.
        Button("Warm-ups…", systemImage: "flame") { sheet = .warmups }.disabled(item.mode == .cardio)
        Button("Plan Settings", systemImage: "slider.horizontal.3") { sheet = .savedPlan(item.variantID) }
        Button("Save to Plan", systemImage: "square.and.arrow.down") {
            if store.perform({ try $0.saveSessionPlan(exerciseID) }) { store.announce("Saved \(item.name) to the plan") }
        }
        Divider()
        DestructiveMenuButton(title: "Remove Exercise", systemImage: "trash") { store.removeExercise(exerciseID) }
    }
    private func adder(_ item: SessionExercise) -> SetAdder {
        SetAdder(set: { store.perform { try $0.addSessionSet(to: exerciseID) } }, warmup: addWarmup,
                 typed: { kind, id in store.perform { try $0.addTypedSet(to: exerciseID, kind: kind, customTypeID: id) } },
                 technique: { technique in
                     let plans = store.data.techniqueDefaults(for: item.exerciseID).plans(technique)
                     store.perform { try $0.applyTechnique(to: exerciseID, plans: plans, isDrop: technique == .drop, replaceRemaining: false, saveFuture: false) }
                 })
    }
    @ViewBuilder private func sheetContent(_ sheet: ExerciseSheet, item: SessionExercise) -> some View {
        let unit = store.data.unit(for: item.exerciseID)
        let set = { (id: UUID) in item.sets.first { $0.id == id } }
        switch sheet {
        case .substitute:
            // The exercise being replaced and the others already in the workout are left out.
            ExercisePicker(title: "Swap Exercise", similarMuscle: store.data.exercise(item.exerciseID)?.muscle,
                           excluded: Set(store.data.activeSession?.exercises.map(\.exerciseID) ?? []), substitution: true, onSubstitute: { exercise, future in
                store.perform { try $0.substitute(sessionExerciseID: exerciseID, with: exercise.id, future: future) }
            }).sheetSize()
        case .technique(let technique):
            TechniqueEditor(technique: technique, exerciseID: item.exerciseID, live: true) { plans, replace, future in
                store.perform { try $0.applyTechnique(to: exerciseID, plans: plans, isDrop: technique == .drop, replaceRemaining: replace, saveFuture: future) }
            }.sheetSize()
        case .savedPlan(let id): SavedExerciseEditor(variantID: id).sheetSize()
        case .link: LinkedExerciseEditor(exerciseID: exerciseID).sheetSize()
        case .warmups: WarmupsSheet(exerciseID: exerciseID).sheetSize()
        case .rest:
            RestSettingsEditor(name: item.name,
                               rest: Binding(get: { self.item?.restSeconds ?? 0 }, set: { value in _ = editItem { $0.restSeconds = value } }),
                               warmupRest: Binding(get: { self.item?.warmupRestSeconds }, set: { value in _ = editItem { $0.warmupRestSeconds = value } }),
                               failRest: Binding(get: { self.item?.failRestSeconds }, set: { value in _ = editItem { $0.failRestSeconds = value } }))
        case .setup: SetupEditor(exerciseID: item.exerciseID)
        case .keypad(let edit): NumberEditor(edit: edit)
        case .load(let id):
            if let plan = set(id)?.plan {
                LoadRuleEditor(plan: plan, unit: unit, suggestedWeight: set(id)?.weight, mode: item.mode) { plan in store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: id, plan: plan) } }
            }
        case .details(let id):
            if let plan = set(id)?.plan { LivePlanEditor(exerciseID: exerciseID, setID: id, initial: plan).sheetSize() }
        case .reps(let id):
            if let index = item.sets.firstIndex(where: { $0.id == id }) {
                let badge = setBadge(item.sets.map(\.plan), index: index, types: store.data.customSetTypes)
                RepValuesEditor(plan: item.sets[index].plan, context: "\(item.name), set \(badge)") { plan in store.perform { try $0.setRepTarget(plan, exerciseID: exerciseID, setID: id) } }
            }
        }
    }
    /// One column header for the exercise, then warm-ups and working sets under small group labels.
    func setTable(_ item: SessionExercise) -> some View {
        let columns = SetTableColumns(item: item, settings: store.data.settings, typeSize: typeSize)
        let warmups = Array(item.sets.enumerated()).filter { $0.element.plan.kind == .warmup }
        let work = Array(item.sets.enumerated()).filter { $0.element.plan.kind != .warmup }
        let unit = store.data.unit(for: item.exerciseID).rawValue
        // Row spacing matches the day editor's set table.
        return VStack(alignment: .leading, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 6) {
                    Text("Set").frame(width: 44)
                    // Tapping the heading fills every set still to do from last time.
                    let fills = item.sets.contains { $0.isPending && store.previousSet($0, in: item) != nil }
                    Button { store.fillFromPrevious(exerciseID) } label: {
                        Text("Previous").foregroundStyle(fills ? palette.action : Color.secondary).frame(width: 64).padding(.vertical, 14).contentShape(Rectangle())
                    }.buttonStyle(.plain).padding(.vertical, -14).disabled(!fills)
                        .accessibilityLabel("Fill all sets from Previous").accessibilityIdentifier("workout.\(exerciseID).fillPrevious")
                    if columns.weight { Text(item.mode == .bodyweight ? "+\(unit)" : unit).frame(maxWidth: .infinity) }
                    if columns.reps { Text("Reps").frame(maxWidth: .infinity) }
                    if columns.time { Text("Time").frame(maxWidth: .infinity) }
                    if columns.distance { Text(DistanceDisplay.unit.rawValue).frame(maxWidth: .infinity) }
                    if columns.rpe { Text("RPE").frame(maxWidth: columns.hasMeasurements ? 44 : .infinity) }
                    Color.clear.frame(width: 40, height: 1)
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 2)
                // Holding the column names chooses whether RPE shows on every exercise or only where a set has one.
                .contentShape(Rectangle())
                .longPress("RPE column", teaches: .columns) { rpeColumn = true }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("workout.\(exerciseID).columns")
                .confirmationDialog("RPE Column", isPresented: $rpeColumn, titleVisibility: .visible) {
                    let onlyWhenUsed = store.data.settings.rpeOnlyWhenUsed == true
                    Button(onlyWhenUsed ? "Always Show" : "Show Only When Used") {
                        withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.settings.rpeOnlyWhenUsed = onlyWhenUsed ? nil : true } }
                    }
                }
            }
            if !warmups.isEmpty {
                SetGroupLabel(title: "Warm-up", color: palette.warmup) { sheet = .warmups }
                ForEach(warmups, id: \.element.id) { index, set in row(set, index: index, among: warmups.map(\.element.id)) }
            }
            if !work.isEmpty {
                if !warmups.isEmpty { SetGroupLabel(title: item.mode == .cardio ? "Intervals" : "Working sets", color: .secondary).padding(.top, 6) }
                ForEach(work, id: \.element.id) { index, set in row(set, index: index, among: work.map(\.element.id)) }
            }
        }.reorderingStack("sets.\(exerciseID)")
    }
    /// A set row. Holding its number and dragging moves it among its group, as in a day; warm-ups and work each
    /// keep their own rows, so a set is only ever dropped among its own kind.
    private func row(_ set: LoggedSet, index: Int, among group: [UUID]) -> some View {
        let reordering = Reordering(space: "sets.\(exerciseID)", lifted: $liftedSet, rows: set.plan.kind == .warmup ? warmupRows : workRows) { source, target, after in
            store.perform { $0.moveSessionSet(exerciseID: exerciseID, setID: source, relativeTo: target, after: after) }
        }
        return LiveSetRow(exerciseID: exerciseID, setID: set.id, index: index,
                          reorder: (reordering, group.first != set.id, group.last != set.id)) { sheet = $0 }
            .reorderRow(set.id, reordering)
    }
    private func addWarmup() {
        store.perform { data in
            try data.addSessionSet(to: exerciseID, warmup: true)
            data.setExerciseExpanded(exerciseID, expanded: true, focus: true)
        }
    }
    /// Every set is done or skipped: the exercise gets its check and closes.
    var completed: Bool { item?.isSettled ?? false }
    /// Every set is logged, so there is nothing left to swap.
    var logged: Bool { guard let item else { return false }; return !item.sets.isEmpty && item.sets.allSatisfy { $0.completedAt != nil } }
    var autoCollapseReady: Bool {
        completed && item?.collapsed != true && item?.keepExpanded != true && sheet == nil && !noteFocused && store.data.settings.collapsesCompletedExercises
    }
    /// Collapsed summary in the standard prescription form, for example "3 × 8–10 · 65 lb".
    func compactSummary(_ item: SessionExercise) -> String {
        let main = Set(prescribedWork(item.sets.map(\.plan)).map(\.id))
        let work = item.sets.filter { main.contains($0.plan.id) }
        guard let first = work.first else { return counted(item.sets.count, "warm-up") }
        var parts: [String] = []
        if let target = first.plan.repTarget { parts.append("\(work.count) × \(displayTarget(target))") }
        else if let seconds = first.plan.seconds { parts.append(work.count > 1 ? "\(work.count) × \(clockText(seconds))" : clockText(seconds)) }
        else { parts.append(counted(work.count, "set")) }
        // The same working weight the open card shows.
        if let load = workingLoadSummary(item.sets.map(\.plan), weights: item.sets.map(\.weight), mode: item.mode, unit: store.data.unit(for: item.exerciseID)) { parts.append(load) }
        return parts.joined(separator: " · ")
    }
}

/// Whether any exercise card in the workout has a sheet open.
private struct CardSheetKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

struct CardioTimer: View {
    @EnvironmentObject var store: AppStore
    let exerciseID: UUID
    /// Opens the weight keypad for a timed set of a weighted lift that has no weight, as its check would.
    let askWeight: (NumericEdit) -> Void
    var item: SessionExercise? { store.workoutSession?.exercises.first { $0.id == exerciseID } }
    var body: some View {
        if let item {
            HStack {
                TimelineView(.periodic(from: .now, by: 1)) { context in Text(clockText(item.timerElapsed + (item.timerStartedAt.map { context.date.timeIntervalSince($0) } ?? 0))).font(.title3.weight(.semibold)).monospacedDigit() }
                Spacer()
                Button(item.timerStartedAt == nil ? "Start timer" : "Pause") {
                    if item.timerStartedAt == nil, store.data.activeSession?.pausedAt != nil { store.pauseWorkout(false) }
                    store.editExercise(exerciseID) { e in if let start = e.timerStartedAt { e.timerElapsed += Date().timeIntervalSince(start); e.timerStartedAt = nil } else { e.timerStartedAt = Date() } }
                }.buttonStyle(.bordered).accessibilityIdentifier("workout.\(exerciseID).timerStart")
                if item.timerStartedAt != nil || item.timerElapsed > 0 {
                    Button("Log time") {
                        guard let set = item.sets.first(where: \.isPending) else { return }
                        let elapsed = item.timerElapsed + (item.timerStartedAt.map { Date().timeIntervalSince($0) } ?? 0)
                        store.editSet(exerciseID, set.id) { $0.seconds = elapsed }
                        store.editExercise(exerciseID) { $0.timerStartedAt = nil; $0.timerElapsed = 0 }
                        // The time is kept on the set; a weighted lift with no weight logs it once the weight is entered.
                        if let weight = store.weightBeforeLogging(exerciseID: exerciseID, setID: set.id) { askWeight(weight) }
                        else { store.toggle(exerciseID, set.id) }
                    }.buttonStyle(AccentButtonStyle()).accessibilityIdentifier("workout.\(exerciseID).timerLog")
                }
            }
        }
    }
}

/// The moment Finish was tapped, opening the finish sheet.
private struct FinishTime: Identifiable {
    let id = UUID()
    let date: Date
}
