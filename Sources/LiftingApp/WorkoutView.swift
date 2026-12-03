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
    @State private var finishing = false
    @State private var discard = false
    @State private var cancelling = false
    @State private var sessionNotes = false
    @State private var warmups = false
    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
            ScrollView {
                if let session = store.workoutSession {
                    LazyVStack(spacing: 12) {
                        WorkoutSummaryHeader(session: session)
                        if session.pausedAt != nil {
                            Button { store.pauseWorkout(false) } label: { Label("Resume Workout", systemImage: "play.fill") }.buttonStyle(AccentButtonStyle()).accessibilityIdentifier("workout.unpause")
                        }
                        if !session.exercises.isEmpty { GestureHintRow(hints: GestureHint.workout(lifts: session.exercises.contains { $0.mode != .cardio })) }
                        ForEach(session.exercises) { exercise in WorkoutExerciseCard(exerciseID: exercise.id, reordering: reordering).id(exercise.id) }
                        Button { adding = true } label: { Label("Add Exercise", systemImage: "plus") }.buttonStyle(FieldButtonStyle()).padding(.top, 4)
                    }.padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 24).readableWidth()
                    .reorderingStack("workout")
                }
            }.reorderingScroll().background(palette.background)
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
            .sheet(isPresented: $adding) { ExercisePicker(title: "Add Exercises", onAdd: { exercises in store.perform { data in for exercise in exercises { try data.addExerciseToSession(exercise.id) } } }).environmentObject(store).sheetSize() }
            .sheet(isPresented: $warmups) { WarmupsSheet().environmentObject(store).sheetSize() }
            .sheet(isPresented: $finishing) { finishSheet }
            .alert("Cancel this workout?", isPresented: $cancelling) {
                Button("Discard Workout", role: .destructive) { store.discard() }
                Button("Keep Workout", role: .cancel) {}
            } message: { Text("Logged sets in this workout will not be saved.") }
            .sheet(isPresented: $sessionNotes) {
                NavigationStack {
                    ThemedForm {
                        Section("Name") { WorkoutNameField(name: store.data.activeSession?.name ?? "") }
                        Section("Note") { WorkoutTextField("Workout note", text: store.data.activeSession?.notes ?? "", axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(5...12) }
                    }.formStyle(.grouped).navigationTitle("Workout").inlineTitle()
                }.sheetSize()
            }
        }.tint(palette.action)
        .modifier(NoticeBanner())
        .modifier(ForgottenWorkoutPrompt())
        .alert("Could not complete action", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) { Button("OK") { store.error = nil } } message: { Text(store.error ?? "") }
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
    private var minimizeButton: some View {
        Button { store.workoutPresented = false } label: { Image(systemName: "chevron.down") }.accessibilityLabel("Minimize workout")
    }
    private var workoutMenu: some View {
        Menu {
            Button(store.data.activeSession?.pausedAt == nil ? "Pause Workout" : "Resume Workout", systemImage: store.data.activeSession?.pausedAt == nil ? "pause" : "play") { store.pauseWorkout(store.data.activeSession?.pausedAt == nil) }
            Button("Name and Note", systemImage: "note.text") { sessionNotes = true }.accessibilityIdentifier("workout.note")
            Button("Warm-ups for Workout", systemImage: "flame") { warmups = true }
            Divider()
            Button("Collapse All", systemImage: "chevron.up") { store.perform { $0.setAllExercisesExpanded(false) } }.accessibilityIdentifier("workout.collapseAll")
            Button("Expand All", systemImage: "chevron.down") { store.perform { $0.setAllExercisesExpanded(true) } }.accessibilityIdentifier("workout.expandAll")
            Divider()
            Button("Cancel Workout", systemImage: "xmark", role: .destructive) { cancelling = true }.accessibilityIdentifier("workout.cancel")
        } label: { Image(systemName: "ellipsis") }.accessibilityLabel("Workout options").accessibilityIdentifier("workout.options")
    }
    private var finishButton: some View {
        Button("Finish") { finishing = true }.fontWeight(.semibold).primaryButtonStyle().accessibilityIdentifier("workout.finish")
    }
    var finishSheet: some View {
        NavigationStack {
            ThemedForm {
                if let session = store.workoutSession {
                    Section {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout())
                        layout {
                            MetricTile(value: "\(session.completedSets)", label: "Sets")
                            MetricTile(value: clockText(session.duration()), label: "Duration")
                            let total = WorkTotal(session, settings: store.data.settings)
                            MetricTile(value: total.value, label: total.caption)
                        }.padding(.vertical, 4)
                    } footer: {
                        if session.completedSets == 0 { Text("Log at least one set to save this workout.") }
                        else if session.completedSets < session.totalSets { Text("\(counted(session.totalSets - session.completedSets, "unchecked set")) will be saved as skipped.") }
                    }
                    Section("Name") { WorkoutNameField(name: session.name).accessibilityIdentifier("finish.name") }
                    Section("Workout note") { WorkoutTextField("Note", text: session.notes, axis: .vertical) { value in store.editActive { $0.notes = value } }.lineLimit(3...6) }
                    Section {
                        Button { store.finish(); finishing = false } label: { Text("Save Workout").frame(maxWidth: .infinity, minHeight: 26) }.buttonStyle(AccentButtonStyle()).disabled(session.completedSets == 0).accessibilityIdentifier("workout.save")
                            .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                    }
                    Section { Button("Discard Workout", role: .destructive) { discard = true }.frame(maxWidth: .infinity) }
                }
            }.formStyle(.grouped).navigationTitle("Finish Workout").inlineTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Back") { finishing = false } }
            }
            .alert("Discard this workout?", isPresented: $discard) {
                Button("Discard Workout", role: .destructive) { finishing = false; store.discard() }
                Button("Keep Workout", role: .cancel) {}
            } message: { Text("Logged sets in this workout will not be saved.") }
        }.sheetSize()
    }
}

/// Elapsed time, volume, and set progress for the active workout.
struct WorkoutSummaryHeader: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var valueSize: CGFloat = 17
    let session: Session
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
            layout {
                TimelineView(.periodic(from: .now, by: 1)) { context in stat("Duration", clockText(session.duration(at: context.date))) }
                let total = WorkTotal(session, settings: store.data.settings)
                stat(total.title, total.value, note: total.note)
                stat("Sets", "\(session.completedSets) of \(session.totalSets)")
            }
            CapsuleProgress(value: session.totalSets == 0 ? 0 : Double(session.completedSets) / Double(session.totalSets))
        }.padding(.horizontal, 4).padding(.bottom, 4)
    }
    func stat(_ title: String, _ value: String, note: String? = nil) -> some View {
        VStack(spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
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
/// vibration, and stays until skipped or the next set is logged.
struct RestBar: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @State private var total: Double = 1
    /// The rest that last ran out. Each rest has its own end, so each one vibrates.
    @State private var ended: Date?
    /// The time and the buttons follow Dynamic Type; WorkoutView stops them at the first accessibility size.
    @ScaledMetric(relativeTo: .title2) private var timeSize: CGFloat = 22
    @ScaledMetric(relativeTo: .subheadline) private var buttonHeight: CGFloat = 36
    var body: some View {
        if let deadline = store.data.restDeadline {
            TimelineView(.periodic(from: .now, by: 0.25)) { context in
                let remaining = deadline.timeIntervalSince(context.date)
                let over = remaining <= 0
                let ink = over ? palette.on(.rest) : palette.rest
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(ink.opacity(0.25), lineWidth: 4)
                        Circle().trim(from: 0, to: over ? 1 : total > 0 ? remaining / total : 0).stroke(ink, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 30, height: 30).accessibilityHidden(true)
                    Text(over ? "Rest done" : clockText(remaining)).font(.system(size: timeSize, weight: .bold).monospacedDigit()).foregroundStyle(over ? palette.on(.rest) : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, alignment: .leading).accessibilityLabel(over ? "Rest complete" : "Rest, \(clockText(remaining)) left")
                    let step = store.data.settings.restAdjustment
                    Group {
                        capsuleButton("−\(stepText(step))", ink: ink, fill: ink.opacity(palette.dark || over ? 0.2 : 0.12), width: 48) { store.adjustRest(-Double(step)) }.accessibilityLabel("Subtract \(step) seconds")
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
                .onChange(of: over) { _, value in if value, Date().timeIntervalSince(deadline) < 2 { ended = deadline } }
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
    case substitute, technique(Technique), savedPlan(UUID), plates, link, warmups, rest
    case keypad(NumericEdit), load(UUID), details(UUID), reps(UUID)
    var id: String {
        switch self {
        case .substitute: return "substitute"
        case .technique(let t): return "technique.\(t.rawValue)"
        case .savedPlan: return "saved"
        case .plates: return "plates"
        case .link: return "link"
        case .warmups: return "warmups"
        case .rest: return "rest"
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
    @State private var sheet: ExerciseSheet?
    @State private var noteFocused = false
    var item: SessionExercise? { store.workoutSession?.exercises.first { $0.id == exerciseID } }
    var body: some View {
        if let item {
            let exercises = store.workoutSession?.exercises ?? []
            let done = item.sets.filter { $0.completedAt != nil }.count
            ExerciseCard(name: item.name, link: linkText, summary: compactSummary(item), expanded: item.collapsed != true,
                         toggle: { withAnimation(.snappy) { _ = store.perform { $0.setExerciseExpanded(exerciseID, expanded: item.collapsed == true, focus: item.collapsed == true) } } },
                         order: CardOrder(id: exerciseID, canMoveUp: exercises.first?.id != exerciseID, canMoveDown: exercises.last?.id != exerciseID, reordering: reordering) { offset in
                             store.perform { $0.moveSessionExercise(exerciseID, offset: offset) }
                         },
                         accessibilityValue: "\(item.collapsed == true ? "Collapsed" : "Expanded"), \(done) of \(item.sets.count) sets",
                         remove: { store.removeExercise(exerciseID) }, swap: completed ? nil : { sheet = .substitute },
                         identifier: "workout.\(exerciseID)") {
                if completed { Image(systemName: "checkmark.circle.fill").font(.system(size: min(doneSize, 30))).foregroundStyle(palette.completed).transition(.scale.combined(with: .opacity)) }
                else { Text("\(done) of \(item.sets.count)").font(.system(size: min(statusSize, 20), weight: .medium).monospacedDigit()).foregroundStyle(.secondary).contentTransition(.numericText()) }
            } menu: { menuItems(item) } content: {
                ExerciseInfoRow(exerciseID: item.exerciseID, swap: { id in store.perform { try $0.substitute(sessionExerciseID: exerciseID, with: id, future: false) } }, swapDisabled: completed,
                                load: loadSummary(item.sets.filter { $0.plan.kind != .warmup }.map(\.weight), mode: item.mode, unit: store.data.settings.unit), rest: item.restSeconds,
                                warmupRest: item.sets.contains { $0.plan.kind == .warmup } ? item.warmupRestSeconds ?? store.data.settings.warmupRestDefault : nil,
                                editRest: { sheet = .keypad(.rest(item.restSeconds, context: item.name) { seconds in editItem { $0.restSeconds = seconds } }) },
                                editWarmupRest: {
                                    sheet = .keypad(.rest(item.warmupRestSeconds ?? store.data.settings.warmupRestDefault, title: "Rest After Warm-ups", context: item.name) { seconds in editItem { $0.warmupRestSeconds = seconds } })
                                }, restSettings: { sheet = .rest })
                WorkoutTextField("Add a note", text: item.notes, axis: .vertical, focusChanged: { noteFocused = $0 }) { [store, exerciseID] value in store.editExercise(exerciseID) { $0.notes = value } }
                    .font(.subheadline).lineLimit(1...5).foregroundStyle(.primary).padding(.bottom, 4).accessibilityIdentifier("workout.\(exerciseID).noteField")
                if let from = item.substitutedFrom { Label("Instead of \(from)", systemImage: "arrow.triangle.2.circlepath").font(.footnote).foregroundStyle(.secondary) }
                if !item.recurringNotes.isEmpty { Label(item.recurringNotes, systemImage: "pin.fill").font(.footnote).foregroundStyle(.secondary) }
                if item.mode == .cardio || item.sets.contains(where: { $0.seconds != nil }) { CardioTimer(exerciseID: exerciseID) }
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
        }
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
    @ViewBuilder private func menuItems(_ item: SessionExercise) -> some View {
        Button("Swap Exercise", systemImage: "arrow.triangle.2.circlepath") { sheet = .substitute }.accessibilityIdentifier("workout.\(item.id).substitute")
        Button("Superset / Circuit", systemImage: "link") { sheet = .link }
        Divider()
        if let last = store.data.settings.lastWarmups, item.mode != .cardio {
            RepeatWarmupsButton(last: last) { store.perform { try $0.applyWarmups(last.sets, toSessionExercises: [exerciseID]) } }
        }
        Button("Warm-ups…", systemImage: "flame") { sheet = .warmups }.disabled(item.mode == .cardio)
        Button("Edit Saved Prescription", systemImage: "slider.horizontal.3") { sheet = .savedPlan(item.variantID) }
        Button("Save Changes to Plan", systemImage: "square.and.arrow.down") {
            if store.perform({ try $0.saveSessionPlan(exerciseID) }) { store.announce("Saved \(item.name) to the plan") }
        }
        Button("Plate Calculator", systemImage: "circle.grid.2x1") { sheet = .plates }.disabled(item.mode != .strength)
        Divider()
        Button("Remove from Workout", systemImage: "trash", role: .destructive) { store.removeExercise(exerciseID) }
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
        let unit = store.data.settings.unit
        let set = { (id: UUID) in item.sets.first { $0.id == id } }
        switch sheet {
        case .substitute:
            ExercisePicker(title: "Swap Exercise", similarMuscle: store.data.exercise(item.exerciseID)?.muscle, substitution: true, onSubstitute: { exercise, future in
                store.perform { try $0.substitute(sessionExerciseID: exerciseID, with: exercise.id, future: future) }
            }).sheetSize()
        case .technique(let technique):
            TechniqueEditor(technique: technique, exerciseID: item.exerciseID, live: true) { plans, replace, future in
                store.perform { try $0.applyTechnique(to: exerciseID, plans: plans, isDrop: technique == .drop, replaceRemaining: replace, saveFuture: future) }
            }.sheetSize()
        case .savedPlan(let id): SavedExerciseEditor(variantID: id).sheetSize()
        case .plates: PlateView(initialWeight: unit.display(item.sets.last?.weight ?? 0)).sheetSize()
        case .link: LinkedExerciseEditor(exerciseID: exerciseID).sheetSize()
        case .warmups: WarmupsSheet(exerciseID: exerciseID).sheetSize()
        case .rest:
            RestSettingsEditor(name: item.name,
                               rest: Binding(get: { self.item?.restSeconds ?? 0 }, set: { value in _ = editItem { $0.restSeconds = value } }),
                               warmupRest: Binding(get: { self.item?.warmupRestSeconds }, set: { value in _ = editItem { $0.warmupRestSeconds = value } }),
                               failRest: Binding(get: { self.item?.failRestSeconds }, set: { value in _ = editItem { $0.failRestSeconds = value } }))
        case .keypad(let edit): NumberEditor(edit: edit)
        case .load(let id):
            if let plan = set(id)?.plan {
                LoadRuleEditor(plan: plan, unit: unit, suggestedWeight: set(id)?.weight, mode: item.mode) { plan in store.perform { try $0.replaceSetPlan(exerciseID: exerciseID, setID: id, plan: plan) } }
            }
        case .details(let id):
            if let plan = set(id)?.plan { LivePlanEditor(exerciseID: exerciseID, setID: id, initial: plan).sheetSize() }
        case .reps(let id):
            if let plan = set(id)?.plan {
                RepValuesEditor(plan: plan) { plan in store.perform { try $0.setRepTarget(plan, exerciseID: exerciseID, setID: id) } }
            }
        }
    }
    /// One column header for the exercise, then warm-ups and working sets under small group labels.
    func setTable(_ item: SessionExercise) -> some View {
        let columns = SetTableColumns(item: item)
        let warmups = Array(item.sets.enumerated()).filter { $0.element.plan.kind == .warmup }
        let work = Array(item.sets.enumerated()).filter { $0.element.plan.kind != .warmup }
        let unit = store.data.settings.unit.rawValue
        // Row spacing matches the day editor's set table.
        return VStack(alignment: .leading, spacing: 8) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: 6) {
                    Text("Set").frame(width: 44)
                    Text("Previous").frame(width: 64)
                    if columns.weight { Text(item.mode == .bodyweight ? "+\(unit)" : unit).frame(maxWidth: .infinity) }
                    if columns.reps { Text("Reps").frame(maxWidth: .infinity) }
                    if columns.time { Text("Time").frame(maxWidth: .infinity) }
                    if columns.distance { Text(DistanceDisplay.unit.rawValue).frame(maxWidth: .infinity) }
                    Text("RPE").frame(maxWidth: columns.hasMeasurements ? 44 : .infinity)
                    Color.clear.frame(width: 40, height: 1)
                }.font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.horizontal, 2)
            }
            if !warmups.isEmpty {
                SetGroupLabel(title: "Warm-up", color: palette.warmup) { sheet = .warmups }
                ForEach(warmups, id: \.element.id) { index, set in row(set, index: index) }
            }
            if !work.isEmpty {
                if !warmups.isEmpty { SetGroupLabel(title: item.mode == .cardio ? "Intervals" : "Working sets", color: .secondary).padding(.top, 6) }
                ForEach(work, id: \.element.id) { index, set in row(set, index: index) }
            }
        }
    }
    private func row(_ set: LoggedSet, index: Int) -> some View {
        LiveSetRow(exerciseID: exerciseID, setID: set.id, index: index) { sheet = $0 }
    }
    private func addWarmup() {
        store.perform { data in
            try data.addSessionSet(to: exerciseID, warmup: true)
            data.setExerciseExpanded(exerciseID, expanded: true, focus: true)
        }
    }
    var completed: Bool { guard let item else { return false }; return !item.sets.isEmpty && item.sets.allSatisfy { $0.completedAt != nil } }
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
        if let load = loadSummary([first.weight], mode: item.mode, unit: store.data.settings.unit) { parts.append(load) }
        return parts.joined(separator: " · ")
    }
}

struct CardioTimer: View {
    @EnvironmentObject var store: AppStore
    let exerciseID: UUID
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
                        guard let set = item.sets.first(where: { $0.completedAt == nil }) else { return }
                        let elapsed = item.timerElapsed + (item.timerStartedAt.map { Date().timeIntervalSince($0) } ?? 0)
                        store.editSet(exerciseID, set.id) { $0.seconds = elapsed }
                        store.toggle(exerciseID, set.id)
                        store.editExercise(exerciseID) { $0.timerStartedAt = nil; $0.timerElapsed = 0 }
                    }.buttonStyle(AccentButtonStyle()).accessibilityIdentifier("workout.\(exerciseID).timerLog")
                }
            }
        }
    }
}

/// A text field in the workout that saves after a short pause in typing, when it loses focus, and when it goes
/// away, not on every keystroke, since each save validates and writes the whole library. Text not saved yet is
/// held by the store, which saves it before the workout ends or the app leaves the foreground.
struct WorkoutTextField: View {
    @EnvironmentObject private var store: AppStore
    let title: String
    /// The saved text.
    let text: String
    let axis: Axis
    /// Text that is not accepted, such as an empty name, is not saved and goes back to the saved text when editing ends.
    let accepts: (String) -> Bool
    let focusChanged: (Bool) -> Void
    let save: (String) -> Void
    @State private var draft: String
    @State private var key = UUID().uuidString
    @FocusState private var focused: Bool
    init(_ title: String, text: String, axis: Axis = .horizontal, accepts: @escaping (String) -> Bool = { _ in true },
         focusChanged: @escaping (Bool) -> Void = { _ in }, save: @escaping (String) -> Void) {
        self.title = title; self.text = text; self.axis = axis; self.accepts = accepts; self.focusChanged = focusChanged; self.save = save
        _draft = State(initialValue: text)
    }
    var body: some View {
        TextField(title, text: $draft, axis: axis).focused($focused)
            .onChange(of: draft) { _, value in
                if value != text, accepts(value) { store.holdText(key) { [save] in save(value) } } else { store.releaseText(key) }
            }
            .task(id: draft) {
                guard draft != text else { return }
                do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
                commit()
            }
            .onChange(of: focused) { _, active in
                focusChanged(active)
                if !active { commit(); if !accepts(draft) { draft = text } }
            }
            .onChange(of: text) { _, value in if !focused { draft = value } }
            .onSubmit { focused = false }
            .onDisappear { commit() }
    }
    private func commit() {
        store.releaseText(key)
        if draft != text, accepts(draft) { save(draft) }
    }
}

/// The workout's name: never saved empty or longer than 200 characters, like other names.
struct WorkoutNameField: View {
    @EnvironmentObject private var store: AppStore
    let name: String
    var body: some View {
        WorkoutTextField("Name", text: name, accepts: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.count <= 200 }) { [store] value in
            store.editActive { $0.name = value }
        }
    }
}
