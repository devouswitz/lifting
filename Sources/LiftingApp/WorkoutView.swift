import SwiftUI
import LiftingCore
#if os(iOS)
import UIKit
#endif

struct WorkoutView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var lifted: LiftedRow?
    @State private var rows = RowFrames()
    @State private var adding = false
    /// When Finish was tapped, while the finish sheet is open: its duration and the saved workout's end, so the two
    /// agree. The sheet is handed it, since a time only the sheet reads would reach it stale.
    @State private var finishing: FinishTime?
    @State private var finishWeight: NumericEdit?
    @State private var discard = false
    @State private var savingDay = false
    @State private var cancelling = false
    @State private var sessionNotes = false
    @State private var addingGym = false
    @State private var summary = false
    /// The weight keypad Enter Weight on the Lock Screen asked for.
    @State private var weightEntry: NumericEdit?
    /// Bumped to close every exercise card's sheet, so the keypad Enter Weight asked for can be shown.
    @State private var closeCardSheets = 0
    /// True while an exercise card has a sheet open.
    @State private var cardSheetOpen = false
    /// A system-interrupted pull springs back just like one released short of the threshold.
    @GestureState(resetTransaction: Transaction(animation: .snappy)) private var pull: CGFloat = 0
    #if os(iOS)
    @State private var titleCenter: CGFloat = 22
    @State private var minimizeX: CGFloat?
    @State private var optionsX: CGFloat?
    #endif
    /// True while the day's note at the top is a field.
    @State private var dayNoteEditing = false
    @State private var cardNoteFocused = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
            ScrollView {
                if let session = store.workoutSession {
                    cards(session)
                }
            }.reorderingScroll().background(palette.background)
            .onPreferenceChange(CardSheetKey.self) { cardSheetOpen = $0 }
            .onPreferenceChange(CardNoteKey.self) { cardNoteFocused = $0 }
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
            .keepActionsVisible()
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .cancellationAction) {
                    minimizeButton
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: { minimizeX = $0 }
                }
                ToolbarItem(placement: .primaryAction) {
                    workoutMenu
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).midX } action: { optionsX = $0 }
                }
                if #available(iOS 26.0, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
                ToolbarItem(placement: .primaryAction) {
                    finishButton
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .global).midY
                        } action: { titleCenter = $0 }
                }
                #endif
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomBar
            }
            .sheet(isPresented: $adding) { ExercisePicker(title: "Add Exercises", onAdd: { exercises in withAnimation(.snappy(duration: 0.35)) { store.perform { try $0.addExercisesToSession(exercises.map(\.id)) } } }).environmentObject(store).sheetSize() }
            .sheet(item: $weightEntry) { NumberEditor(edit: $0) { self.weightEntry = $0 }.environmentObject(store) }
            .task(id: store.weightRequest) { await enterRequestedWeight() }
            .sheet(item: $finishing) { finishSheet(at: $0.date) }
            .modifier(NewGymAlert(isPresented: $addingGym, choose: true))
            .alert("Cancel this workout?", isPresented: $cancelling) {
                Button("Cancel Workout", role: .destructive) { Task { await store.discard() } }
                Button("Keep Workout", role: .cancel) {}
            }
            .sheet(isPresented: $summary) { PlanSummarySheet(source: .workout).sheetSize() }
            .sheet(isPresented: $sessionNotes) { nameAndNoteSheet }
        }.tint(palette.action)
        #if os(iOS)
        .offset(y: reduceMotion ? 0 : min(96, pull * 0.45))
        .overlay(alignment: .top) {
            // The toolbar can be hosted outside this stack. Compare both centers
            // in the window so the safe area isn't added a second time.
            GeometryReader { strip in
                let frame = strip.frame(in: .global)
                pullStrip
                    .padding(.leading, buttonClearance(minimizeX, in: frame, minimum: 64))
                    .padding(.trailing, buttonClearance(optionsX, in: frame, minimum: 164))
                    .offset(y: max(0, titleCenter - frame.midY))
            }.frame(height: 44)
        }
        // What a pull uncovers above the bar is the screen's own background.
        .presentationBackground(palette.background)
        #endif
        .modifier(ForgottenWorkoutPrompt())
        .allowsHitTesting(store.pendingSave == nil)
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
    /// The page that scrolls: the workout's totals, the day's note, a card for each exercise and Add Exercise.
    private func cards(_ session: Session) -> some View {
        LazyVStack(spacing: 12) {
            WorkoutSummaryHeader(session: session)
            if session.pausedAt != nil {
                Button { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.setWorkoutPaused(false) } } } label: { Label("Resume Workout", systemImage: "play.fill") }.buttonStyle(AccentButtonStyle()).accessibilityIdentifier("workout.unpause")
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
                GestureHintRow(hints: GestureHint.workout(lifts: lifts, moves: session.exercises.count > 1), lifts: lifts)
            }
            ForEach(session.exercises) { exercise in WorkoutExerciseCard(exerciseID: exercise.id, reordering: reordering, closeSheets: closeCardSheets).id(exercise.id) }
            Button { adding = true } label: { Label("Add Exercise", systemImage: "plus") }.buttonStyle(FieldButtonStyle()).padding(.top, 4)
        }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24).readableWidth()
        .reorderingStack("workout")
    }
    /// What sits over the foot of the workout: the undo pill, the rest bar and, while a note is typed, its Done.
    private var bottomBar: some View {
        VStack(spacing: 0) {
            // The one undo, above the rest bar and within reach of a thumb.
            ZStack {
                if let step = store.undoStep, step.onWorkoutScreen { UndoPill(step: step) }
            }.animation(.snappy, value: store.undoStep)
            RestBar().animation(.snappy, value: store.data.restDeadline).dynamicTypeSize(...DynamicTypeSize.accessibility1)
            #if os(iOS)
            // Keep Done with the inset as the keyboard slides. SwiftUI's keyboard
            // toolbar can receive a negative frame while a note gains focus.
            if dayNoteEditing || cardNoteFocused {
                HStack {
                    Spacer()
                    Button {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    } label: {
                        Text("Done").fontWeight(.semibold).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                }.padding(.horizontal, 16).background(.bar)
            }
            #elseif os(macOS)
            HStack { minimizeButton; workoutMenu; Spacer(); finishButton }.padding(12).background(.bar)
            #endif
        }
    }
    /// Opens the keypad for a weight the workout asked for before logging a set.
    private func enterRequestedWeight() async {
        guard let request = store.weightRequest else { return }
        // A sheet already open in the workout closes first, since the keypad would not be shown over it.
        let covered = adding || sessionNotes || summary || finishing != nil || cancelling || weightEntry != nil || cardSheetOpen
        adding = false; sessionNotes = false; summary = false; finishing = nil; cancelling = false; weightEntry = nil
        if cardSheetOpen { closeCardSheets += 1 }
        // Let the workout screen finish coming up, or the sheet finish closing, before a keypad is put over it.
        do { try await Task.sleep(for: .milliseconds(covered ? 900 : 500)) } catch { return }
        guard store.weightRequest == request else { return }
        store.perform { $0.setExerciseExpanded(request.exerciseID, expanded: true, focus: true) }
        store.focusExercise(request.exerciseID)
        weightEntry = store.entryBeforeLogging(exerciseID: request.exerciseID, setID: request.setID)
        store.weightRequest = nil
    }
    private var nameAndNoteSheet: some View {
        NavigationStack {
            ThemedForm {
                Section("Name") { DeferredTextField(title: "Name", value: store.data.activeSession?.name ?? "", accepts: isValidName) { value in store.editActive { $0.name = value } } }
                Section("Note") { DeferredTextField(title: "Workout note", value: store.data.activeSession?.notes ?? "", axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(5...12) }
            }.formStyle(.grouped).navigationTitle("Workout").inlineTitle()
                // Both fields save as they are typed; Done closes the sheet, as a swipe down does.
                .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("workout.note.done") } }
        }.sheetSize()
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
    /// Window controls can shift the chevron toward the title on iPad.
    /// Leave the button's full hit area free on either layout direction.
    private func buttonClearance(_ x: CGFloat?, in frame: CGRect, minimum: CGFloat) -> CGFloat {
        guard let x else { return minimum }
        return max(minimum, min(x - frame.minX, frame.maxX - x) + 28)
    }

    /// The top bar between its buttons. Pulled down, the screen follows the finger part of the way, ticks once the
    /// pull is far enough, and minimizes the workout when let go there; let go sooner, it springs back. The chevron
    /// does the same with a tap, for VoiceOver and gloves.
    private var pullStrip: some View {
        let far: CGFloat = 64
        return Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .updating($pull) { value, pull, _ in
                    let down = value.translation.height
                    pull = down > abs(value.translation.width) ? down : 0
                }
                .onEnded { value in
                    let down = value.translation.height
                    guard down > abs(value.translation.width), down >= far / 2 else { return }
                    if down >= far || value.predictedEndTranslation.height >= 240 { store.workoutPresented = false }
                })
            .onChange(of: pull >= far) { _, ready in if ready { Haptic.light.play() } }
            .accessibilityHidden(true)
    }
    #endif
    private var minimizeButton: some View {
        Button { store.workoutPresented = false } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Minimize workout")
    }
    private var workoutMenu: some View {
        Menu {
            Button(store.data.activeSession?.pausedAt == nil ? "Pause Workout" : "Resume Workout", systemImage: store.data.activeSession?.pausedAt == nil ? "pause" : "play") { withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.setWorkoutPaused($0.activeSession?.pausedAt == nil) } } }
            Button("Name and Note", systemImage: "note.text") { sessionNotes = true }.accessibilityIdentifier("workout.note")
            if let gym = store.data.currentGym {
                Menu { GymPicker { addingGym = true } } label: { Label(gym.name, systemImage: "building.2") }.accessibilityIdentifier("workout.gym")
            }
            Button("Sets and Volume", systemImage: "chart.bar.xaxis") { summary = true }
                .disabled(store.data.activeSession?.exercises.isEmpty != false).accessibilityIdentifier("workout.summary")
            // Saving needs the workout's day; an Empty Workout, or one whose day was deleted, has none.
            if store.data.activeSession?.routineID.flatMap({ store.data.routine($0) }) != nil {
                Button("Save All to Plan", systemImage: "square.and.arrow.down.on.square") {
                    if store.perform({ try $0.saveSessionPlans() }) { store.announce("Saved \(store.data.activeSession?.name ?? "the workout") to the plan") }
                }.disabled(store.data.activeSession?.exercises.isEmpty != false).accessibilityIdentifier("workout.saveAll")
            }
            Divider()
            // One row: it closes every card while any is open, and opens them all otherwise.
            if store.data.activeSession?.exercises.contains(where: { $0.collapsed != true }) != false {
                Button("Collapse All", systemImage: "chevron.up") { withAnimation(.snappy) { _ = store.perform { $0.setAllExercisesExpanded(false) } } }.accessibilityIdentifier("workout.collapseAll")
            } else {
                Button("Expand All", systemImage: "chevron.down") { withAnimation(.snappy) { _ = store.perform { $0.setAllExercisesExpanded(true) } } }.accessibilityIdentifier("workout.expandAll")
            }
            Divider()
            DestructiveMenuButton(title: "Cancel Workout", systemImage: "trash") { cancelling = true }.accessibilityIdentifier("workout.cancel")
        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Workout options").accessibilityIdentifier("workout.options")
    }
    private var finishButton: some View {
        Button("Finish") { savingDay = false; finishing = FinishTime(date: Date()) }.fontWeight(.semibold).primaryButtonStyle().accessibilityIdentifier("workout.finish")
    }
    func finishSheet(at finishedAt: Date) -> some View {
        NavigationStack {
            ThemedForm {
                if let active = store.workoutSession {
                    let session = active.includingTimedSets(at: finishedAt)
                    finishTotals(session, at: finishedAt)
                    ForEach(active.exercises) { finishWeightRow($0, at: finishedAt) }
                    Section("Name") { DeferredTextField(title: "Name", value: session.name, accepts: isValidName) { value in store.editActive { $0.name = value } }.accessibilityIdentifier("finish.name") }
                    Section("Workout note") { DeferredTextField(title: "Note", value: session.notes, axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(3...6) }
                    if store.data.workoutHasUnsavedExercises, let day = active.routineID.flatMap(store.data.routine) {
                        Section { Toggle("Save changes to \(day.name)", isOn: $savingDay).accessibilityIdentifier("finish.saveDay") }
                    }
                    Section { saveWorkoutButton(session, at: finishedAt) }
                    Section { Button("Cancel Workout", role: .destructive) { discard = true }.frame(maxWidth: .infinity) }
                }
            }.formStyle(.grouped).navigationTitle("Finish Workout").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { finishing = nil } }
            }
            .sheet(item: $finishWeight) { NumberEditor(edit: $0).environmentObject(store) }
            .alert("Cancel this workout?", isPresented: $discard) {
                Button("Cancel Workout", role: .destructive) {
                    Task { if await store.discard() { finishing = nil } }
                }
                Button("Keep Workout", role: .cancel) {}
            }
        }.sheetSize()
        .disabled(store.pendingSave != nil)
        .interactiveDismissDisabled(store.pendingSave != nil)
        .storeErrorAlert()
    }

    /// The workout's sets, duration and total as Finish will save them, and under them how many sets are unchecked.
    private func finishTotals(_ session: Session, at finishedAt: Date) -> some View {
        Section {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout())
            layout {
                MetricTile(value: setTotal(session.countedSets(store.data.counting)), label: "Sets")
                MetricTile(value: durationText(session.duration(at: finishedAt)), label: "Duration")
                let total = WorkTotal(running: session, data: store.data, at: finishedAt)
                MetricTile(value: total.value, label: total.caption)
            }.padding(.vertical, 4)
        } footer: {
            if session.completedSets == 0 { Text("No sets logged.") }
            else if session.completedSets < session.totalSets { Text(counted(session.totalSets - session.completedSets, "unchecked set")) }
        }
    }

    /// A timed lift still missing its load stays unchecked. Its row lets the lifter enter it here without restarting
    /// the timer or closing Finish.
    @ViewBuilder private func finishWeightRow(_ item: SessionExercise, at finishedAt: Date) -> some View {
        if let set = item.timedSet(at: finishedAt), item.requiresWeight(set) {
            let unit = store.data.unit(for: item.exerciseID)
            let value = set.weight.map { "\(weightNumber(unit.display($0))) \(unit.rawValue)" }
            Button {
                var weight = store.liveEdit(exerciseID: item.id, setID: set.id, field: .weight)
                weight?.next = nil
                weight?.previous = nil
                finishWeight = weight
            } label: {
                LabeledContent(item.name, value: value ?? "Weight (\(unit.rawValue))")
            }.accessibilityIdentifier("finish.weight.\(set.id)")
        }
    }

    /// Save Workout, showing a spinner in place of its title while the workout saves.
    private func saveWorkoutButton(_ session: Session, at finishedAt: Date) -> some View {
        Button {
            Task { if await store.finish(at: finishedAt, savingDayChanges: savingDay) { finishing = nil } }
        } label: {
            Text("Save Workout").frame(maxWidth: .infinity, minHeight: 26)
                .opacity(store.pendingSave == .finish ? 0 : 1)
                .overlay { if store.pendingSave == .finish { SwiftUI.ProgressView().tint(palette.on(.action)) } }
        }.buttonStyle(AccentButtonStyle()).disabled(session.completedSets == 0).accessibilityIdentifier("workout.save")
            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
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
                let total = WorkTotal(running: session, data: store.data)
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
    /// The rest that last ran out. Each rest has its own end, so each one vibrates.
    @State private var ended: Date?
    @State private var drag = StepDrag()
    @State private var dragDeadline: Date?
    /// The time and the buttons follow Dynamic Type; WorkoutView stops them at the first accessibility size.
    @ScaledMetric(relativeTo: .title2) private var timeSize: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var buttonHeight: CGFloat = 36
    var body: some View {
        if let deadline = store.data.restDeadline {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let step = store.data.settings.restAdjustment
                let dragged = dragDeadline == deadline ? Double(drag.steps * step) : 0
                let remaining = max(0, deadline.timeIntervalSince(context.date)) + dragged
                let over = remaining <= 0
                // Whether the rest itself has run out, whatever a drag is showing.
                let ran = deadline <= context.date
                let ink = over ? palette.on(.rest) : palette.rest
                // The ring measures the whole rest, from its start, so it keeps its scale across ±15 and a relaunch.
                let total = max(1, deadline.timeIntervalSince(store.restStart ?? context.date))
                HStack(spacing: buttonHeight > 44 ? 8 : 12) {
                    ZStack {
                        Circle().stroke(ink.opacity(0.25), lineWidth: 4)
                        Circle().trim(from: 0, to: over ? 1 : remaining / total).stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 30, height: 30).accessibilityHidden(true)
                    Text(over ? "Rest done" : clockText(remaining)).font(.system(size: timeSize, weight: .bold).monospacedDigit()).foregroundStyle(over ? palette.on(.rest) : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The drag takes the bar's height, not only the digits'.
                        .padding(.vertical, 10).contentShape(Rectangle()).padding(.vertical, -10)
                        .modifier(HorizontalSwipe(fromTouchDown: true, changed: { _, translation in
                            if dragDeadline == nil { dragDeadline = deadline }
                            guard dragDeadline == deadline else { return }
                            let old = drag.steps
                            drag.update(translation: translation.width)
                            if old != drag.steps { Haptic.step.play() }
                        }, ended: {
                            defer { resetDrag() }
                            guard dragDeadline == store.data.restDeadline else { return }
                            let change = Double(drag.steps * step)
                            // A rest that has run out has nothing to take away.
                            if change > 0 || (change < 0 && deadline > Date()) { store.adjustRest(change) }
                        }, cancelled: resetDrag))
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
                    capsuleButton(over ? "Done" : "Skip", ink: over ? palette.rest : palette.on(.rest), fill: over ? palette.on(.rest) : palette.rest, width: 56) { store.skipRest() }
                        .accessibilityIdentifier("rest.skip")
                }
                .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
                .background(over ? palette.rest : palette.card, in: Capsule())
                .floatingShadow(dark: palette.dark)
                .padding(.horizontal, 12).padding(.bottom, 8)
                .animation(.snappy, value: over)
                // Only a rest running out now vibrates, not one that ran out while the app was away; the alert covered that.
                .onChange(of: ran) { _, value in if value, Date().timeIntervalSince(deadline) < 2 { ended = deadline } }
            }
            .sensoryFeedback(.warning, trigger: ended) { _, new in new != nil && store.data.settings.haptics }
            .slideTransition(from: .bottom)
            .onDisappear(perform: resetDrag)
        }
    }
    private func resetDrag() {
        drag = StepDrag()
        dragDeadline = nil
    }
    private func stepText(_ seconds: Int) -> String { seconds % 60 == 0 ? "\(seconds / 60)m" : "\(seconds)" }
    /// A capsule drawn as before, with a hit area at least 44 points tall that takes no extra room.
    private func capsuleButton(_ title: String, ink: Color, fill: Color, width: CGFloat, action: @escaping () -> Void) -> some View {
        let margin = max(0, (44 - buttonHeight) / 2)
        return Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.65)
                .padding(.horizontal, 6).frame(minWidth: width, minHeight: buttonHeight)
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
    case keypad(NumericEdit), load(UUID), details(UUID), reps(UUID), plates(Double)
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
        case .plates(let weight): return "plates.\(weight)"
        }
    }
}

struct WorkoutExerciseCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.horizontalSizeClass) private var sizeClass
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
    /// The set table's width, which decides whether a set's cells fit side by side.
    @State private var tableWidth: CGFloat?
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
                             if above { store.focusExercise(exerciseID) }
                         },
                         order: CardOrder(id: exerciseID, canMoveUp: exercises.first?.id != exerciseID, canMoveDown: exercises.last?.id != exerciseID, reordering: reordering) { offset in
                             store.perform { $0.moveSessionExercise(exerciseID, offset: offset) }
                         },
                         accessibilityValue: "\(item.collapsed == true ? "Collapsed" : "Expanded"), \(done) of \(counted(total, "set"))" + (passed > 0 ? ", \(passed) skipped" : ""),
                         remove: { store.removeExercise(exerciseID) }, fullSwipeRemoval: done == 0,
                         swap: logged ? nil : { sheet = .substitute },
                         linking: linking(item, above: store.workoutSession?.exerciseAbove(exerciseID)),
                         struck: item.isSkipped,
                         identifier: "workout.\(exerciseID)") {
                // Skipped whole, it shows the forward glyph a skipped set does; with anything logged, its check.
                if item.isSkipped { Image(systemName: "forward.fill").font(.system(size: min(statusSize, 20), weight: .semibold)).foregroundStyle(.secondary).transition(.scale.combined(with: .opacity)) }
                else if completed { Image(systemName: "checkmark.circle.fill").font(.system(size: min(doneSize, 30))).foregroundStyle(palette.completed).transition(.scale.combined(with: .opacity)) }
                else { Text("\(done) of \(total)").font(.system(size: min(statusSize, 20), weight: .medium).monospacedDigit()).foregroundStyle(.secondary).contentTransition(.numericText()) }
            } menu: { menuItems(item) } content: {
                ExerciseInfoRow(exerciseID: item.exerciseID, swap: { id in store.substitute(exerciseID, with: id, future: false) }, swapDisabled: logged,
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
                        .slideTransition(from: .top)
                        .longPress("Pin Note", teaches: .note) { store.pinNote(exerciseID, text: last) }
                        .accessibilityLabel("Last time's note: \(last)").accessibilityHint("Copies it into today's note")
                        .accessibilityIdentifier("workout.\(exerciseID).lastNote")
                }
                if let from = item.substitutedFrom { Label("Instead of \(from)", systemImage: "arrow.triangle.2.circlepath").font(.footnote).foregroundStyle(.secondary) }
                if !item.recurringNotes.isEmpty || pinEditing {
                    PinnedNote(text: item.recurringNotes, editing: $pinEditing, identifier: "workout.\(exerciseID).pinned",
                               read: { [store] in store.data.variant(item.variantID)?.notes ?? "" }, focusChanged: { noteFocused = $0 },
                               unpin: { [store] in store.unpinNote(exerciseID) }) { [store] value in
                        store.perform { $0.setPinnedNote(value, variantID: item.variantID) }
                    }
                }
                if item.mode == .cardio || item.hasTimer || item.sets.contains(where: { $0.seconds != nil }) {
                    CardioTimer(exerciseID: exerciseID) { sheet = .keypad($0) }
                }
                if !item.sets.isEmpty { setTable(item) }
                ExerciseActions(addTitle: item.mode == .cardio ? "Add Interval" : item.sets.last?.plan.kind == .myoMini ? "Add Mini-set" : "Add Set",
                                quickAdds: item.mode != .cardio, adder: adder(item), customize: { sheet = .technique($0) }, identifier: "workout.\(exerciseID)",
                                choosesType: item.sets.last?.plan.kind != .myoMini)
            }
            .task(id: autoCollapseReady) {
                guard autoCollapseReady else { return }
                // Counted with the app in front: a set logged from the Lock Screen closes its card once the lifter is back.
                do { try await store.waitInFront(0.65) } catch { return }
                withAnimation(.smooth(duration: 0.35)) { store.collapseCompleted(exerciseID) }
            }
            .sheet(item: $sheet) { sheetContent($0, item: item).environmentObject(store) }
            .onChange(of: closeSheets) { _, _ in sheet = nil }
            .preference(key: CardSheetKey.self, value: sheet != nil)
            .preference(key: CardNoteKey.self, value: noteFocused)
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
        let partners = session.linkPartners(of: exerciseID).map(\.name).formatted(.list(type: .and))
        return "\(title) with \(partners)"
    }
    /// The header's swipe-right action beside Swap: Unlink for an exercise in a superset or circuit, else Link with
    /// the exercise above (`Session.exerciseAbove`), when there is one. Rests and circuits are set from the menu's
    /// Superset / Circuit.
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
        Button("Saved Plan", systemImage: "slider.horizontal.3") { sheet = .savedPlan(item.variantID) }
        if store.data.activeSession?.routineID.flatMap({ store.data.routine($0) }) != nil {
            Button("Save to Plan", systemImage: "square.and.arrow.down") {
                if store.perform({ try $0.saveSessionPlan(exerciseID) }) { store.announce("Saved \(item.name) to the plan") }
            }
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
                           excluded: Set(store.data.activeSession?.exercises.map(\.exerciseID) ?? []), substitution: true,
                           swapsForFuture: store.data.swapsForFuture(exerciseID), onSubstitute: { exercise, future in
                store.substitute(exerciseID, with: exercise.id, future: future)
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
        case .keypad(let edit): NumberEditor(edit: edit) { self.sheet = .keypad($0) }
        case .load(let id):
            if let plan = set(id)?.plan {
                LoadRuleEditor(plan: plan, unit: unit, suggestedWeight: set(id)?.weight, mode: item.mode) { plan in store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: id, plan: plan) } }
            }
        case .plates(let weight):
            NavigationStack { PlateCalculatorView(weight: weight).toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton() } } }.presentationDetents([.medium, .large])
        case .details(let id):
            if let plan = set(id)?.plan { LivePlanEditor(exerciseID: exerciseID, setID: id, initial: plan).sheetSize() }
        case .reps(let id):
            if let plan = set(id)?.plan { RepValuesEditor(plan: plan) { edited in store.perform { try $0.setRepTarget(edited, exerciseID: exerciseID, setID: id) } } }
        }
    }
    /// One column header for the exercise, then warm-ups and working sets under small group labels.
    func setTable(_ item: SessionExercise) -> some View {
        let columns = SetTableColumns(item: item, settings: store.data.settings, typeSize: typeSize, roomy: sizeClass == .regular, width: tableWidth)
        let warmups = Array(item.sets.enumerated()).filter { $0.element.plan.kind == .warmup }
        let work = Array(item.sets.enumerated()).filter { $0.element.plan.kind != .warmup }
        let unit = store.data.unit(for: item.exerciseID).rawValue
        // Row spacing matches the day editor's set table.
        return VStack(alignment: .leading, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 6) {
                    setHeading("Set", minWidth: columns.badgeWidth, maxWidth: columns.badgeWidth)
                    // Tapping the heading fills every set still to do from last time.
                    let fills = item.sets.contains { $0.isPending && store.previousSet($0, in: item) != nil }
                    Button { store.fillFromPrevious(exerciseID) } label: {
                        Text("Previous").foregroundStyle(fills ? palette.action : Color.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .frame(minWidth: 44, maxWidth: columns.wraps(at: typeSize) ? 104 : 64, minHeight: 44)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(!fills)
                        .accessibilityLabel("Fill all sets from Previous").accessibilityIdentifier("workout.\(exerciseID).fillPrevious")
                    if columns.wraps(at: typeSize) {
                        Spacer(minLength: 0)
                    } else {
                        if columns.weight { setHeading(item.mode == .bodyweight ? "+\(unit)" : unit, minWidth: SetTableColumns.minimumWeightWidth) }
                        if columns.reps { setHeading("Reps") }
                        if columns.time { setHeading("Time") }
                        if columns.distance { setHeading(DistanceDisplay.unit.rawValue) }
                        if columns.rpe { setHeading("RPE", maxWidth: columns.hasMeasurements ? 44 : .infinity) }
                        Color.clear.frame(width: 44, height: 1)
                    }
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 2)
                // The hold belongs to the header, not to each small label. Previous keeps its own tap.
                .contentShape(Rectangle())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("workout.\(exerciseID).columns")
                .longPress("RPE column", teaches: .columns) { rpeColumn = true }
                .confirmationDialog("RPE Column", isPresented: $rpeColumn, titleVisibility: .visible) {
                    let onlyWhenUsed = store.data.settings.rpeOnlyWhenUsed == true
                    Button(onlyWhenUsed ? "Always Show" : "Show Only When Used") {
                        withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.settings.rpeOnlyWhenUsed = onlyWhenUsed ? nil : true } }
                    }
                }
                // It takes 28 points, close to its rows; its 44-point targets reach 8 past that, to its neighbors' edges.
                .padding(.vertical, -8)
            }
            if !warmups.isEmpty {
                SetGroupLabel(title: "Warm-up", color: palette.warmup) { sheet = .warmups }
                ForEach(warmups, id: \.element.id) { index, set in row(set, index: index, columns: columns, among: warmups) }
            }
            if !work.isEmpty {
                if !warmups.isEmpty { SetGroupLabel(title: item.mode == .cardio ? "Intervals" : "Working sets", color: .secondary).padding(.top, 6) }
                ForEach(work, id: \.element.id) { index, set in row(set, index: index, columns: columns, among: work) }
            }
        }.reorderingStack("sets.\(exerciseID)")
        // Measured at the width the card gives the table, not at its rows' width: a row too wide for the card would
        // otherwise widen the table and keep its cells side by side.
        .frame(minWidth: 0, maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tableWidth = $0 }
    }
    private func setHeading(_ name: String, minWidth: CGFloat = 44, maxWidth: CGFloat = .infinity) -> some View {
        Text(name).frame(minWidth: minWidth, maxWidth: maxWidth, minHeight: 44)
            .contentShape(Rectangle()).accessibilityAddTraits(.isHeader)
    }
    /// A set row. Holding its number and dragging moves it among its group, as in a day; warm-ups and work each
    /// keep their own rows, so a set is only ever dropped among its own kind.
    private func row(_ set: LoggedSet, index: Int, columns: SetTableColumns, among group: [(offset: Int, element: LoggedSet)]) -> some View {
        let reordering = Reordering(space: "sets.\(exerciseID)", lifted: $liftedSet, rows: set.plan.kind == .warmup ? warmupRows : workRows) { source, target, after in
            store.perform { $0.moveSessionSet(exerciseID: exerciseID, setID: source, relativeTo: target, after: after) }
        }
        return LiveSetRow(exerciseID: exerciseID, setID: set.id, index: index, columns: columns,
                          reorder: (reordering, group.first?.offset != index, group.last?.offset != index)) { sheet = $0 }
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
        guard let target = workTarget(work.map(\.plan)) else { return warmupsOnly(item.sets.count) }
        var parts = [target]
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

private struct CardNoteKey: PreferenceKey {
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
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(clockText(item.timerDuration(at: context.date))).font(.title3.weight(.semibold)).monospacedDigit()
                }
                Spacer()
                Button(item.timerStartedAt != nil ? "Pause" : item.timerElapsed > 0 ? "Resume" : "Start timer") {
                    if item.timerStartedAt == nil, store.data.activeSession?.pausedAt != nil { store.perform { $0.setWorkoutPaused(false) } }
                    store.editExercise(exerciseID) { e in
                        if e.timerStartedAt == nil { e.timerStartedAt = Date() } else { e.pauseTimer(at: Date()) }
                    }
                }.buttonStyle(.bordered).accessibilityIdentifier("workout.\(exerciseID).timerStart")
                if item.hasTimer {
                    Button("Log time") {
                        if let weight = store.logTime(exerciseID) { askWeight(weight) }
                    }.buttonStyle(AccentButtonStyle()).disabled(!item.sets.contains(where: \.isPending))
                        .accessibilityIdentifier("workout.\(exerciseID).timerLog")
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
