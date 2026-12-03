import SwiftUI
import Charts
import LiftingCore

/// One muscle's weekly sets over time against its target, and the exercises behind them.
struct MuscleScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    let muscle: String
    let programID: UUID?
    @State private var window: MuscleWindow
    @State private var selectedDate: Date?

    init(muscle: String, programID: UUID?, window: MuscleWindow) {
        self.muscle = muscle; self.programID = programID
        _window = State(initialValue: window == .week ? .month : window)
    }

    /// One period's sets, in sets a week, split into direct and half-credit secondary sets.
    private struct Period: Identifiable {
        let start: Date
        let primary: Double
        let secondary: Double
        var total: Double { primary + secondary }
        var id: Date { start }
    }

    var body: some View {
        let history = ProgressHistory.current(store.data, programID: programID)
        let secondary = store.data.settings.countsSecondaryMuscles
        let target = store.data.settings.muscleTarget(for: muscle)
        let monthly = window.monthly
        let periods = history.muscleBuckets(muscle: muscle, since: window.since, monthly: monthly).map { bucket in
            // Months read in sets a week too, so the axis keeps one unit.
            let weeks = monthly ? Double(bucket.days) / 7 : 1
            return Period(start: bucket.start, primary: bucket.direct / weeks, secondary: secondary ? bucket.secondary * 0.5 / weeks : 0)
        }
        let complete = periods.count > 1 ? Array(periods.dropLast()) : periods
        let average = complete.isEmpty ? 0 : complete.reduce(0) { $0 + $1.total } / Double(complete.count)
        let selected = selectedDate.flatMap { date in periods.lastIndex { $0.start <= date } }
        let exercises = history.credits.exercises(for: muscle, since: window.since, until: .now.addingTimeInterval(1)).filter { secondary || $0.direct > 0 }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 14) {
                    Picker("Range", selection: $window) { ForEach(MuscleWindow.allCases.filter { $0 != .week }) { Text($0.title).tag($0) } }
                        .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("muscle.range")
                    if periods.allSatisfy({ $0.total == 0 }) {
                        EmptyState(symbol: "figure.strengthtraining.traditional", text: "No sets for \(muscle) in this range.", compact: true)
                    } else {
                        headline(periods: periods, complete: complete.count, average: average, selected: selected, target: target, monthly: monthly)
                        chart(periods, complete: complete.count, average: average, selected: selected, target: target, monthly: monthly)
                        FlowLayout(spacing: 16) {
                            legend("Primary") { RoundedRectangle(cornerRadius: 2).fill(progressColor(0, scheme: scheme)).frame(width: 14, height: 8) }
                            if secondary { legend("Secondary, ½") { RoundedRectangle(cornerRadius: 2).fill(progressColor(0, scheme: scheme).opacity(0.45)).frame(width: 14, height: 8) } }
                            if target != nil { legend("Target") { RoundedRectangle(cornerRadius: 2).fill(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08)).frame(width: 14, height: 10) } }
                            if periods.count > 1 { legend("Average") { Rectangle().fill(Color.secondary).frame(width: 14, height: 1) } }
                        }.accessibilityElement(children: .combine)
                    }
                    Divider()
                    NavigationLink { MuscleTargetEditor(muscle: muscle) } label: {
                        HStack {
                            Text("Target").foregroundStyle(.primary)
                            Spacer()
                            Text(targetText(target)).foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                        }.font(.subheadline).padding(.vertical, 4).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("muscle.target")
                }
                .card()

                if !exercises.isEmpty {
                    SectionTitle(title: "Exercises")
                    let weeks = trainedWeeks(history.credits.first?.date)
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(exercises, id: \.exerciseID) { entry in
                            NavigationLink { ExerciseProgress(exerciseID: entry.exerciseID, programID: programID) } label: {
                                HStack(spacing: 12) {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(history.exerciseName(entry.exerciseID)).font(.headline)
                                        Text(entry.direct > 0 ? "Primary" : "Secondary, ½").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text("\(number((Double(entry.direct) + (secondary ? Double(entry.secondary) / 2 : 0)) / weeks, decimals: 1)) a week")
                                        .font(.subheadline).monospacedDigit()
                                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                                }.padding(.vertical, 8).contentShape(Rectangle()).accessibilityElement(children: .combine)
                            }.buttonStyle(.plain)
                            if entry.exerciseID != exercises.last?.exerciseID { Divider() }
                        }
                    }.card(padding: 16)
                }
            }
            .padding(16).readableWidth()
        }
        .background(palette.background)
        .navigationTitle(muscle).inlineTitle()
        .onChange(of: window) { _, _ in selectedDate = nil }
    }

    /// The average, or the selected period's sets.
    private func headline(periods: [Period], complete: Int, average: Double, selected: Int?, target: MuscleTarget?, monthly: Bool) -> some View {
        let value = selected.map { periods[$0].total } ?? (periods.count > 1 ? average : periods.first?.total ?? 0)
        let caption: String
        if let selected {
            let start = periods[selected].start
            caption = selected == periods.count - 1 ? (monthly ? "This month so far" : "This week so far") : monthly ? start.formatted(.dateTime.month(.wide).year()) : "Week of \(shortDate(start))"
        } else {
            let span = periods.count > 1 ? "average of \(complete) full \(monthly ? (complete == 1 ? "month" : "months") : (complete == 1 ? "week" : "weeks"))" : nil
            caption = [target.map { "Target \(targetText($0))" }, span].compactMap { $0 }.joined(separator: " · ")
        }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(number(value, decimals: 1)).font(.title2.weight(.semibold)).monospacedDigit()
                Text("sets a week").font(.subheadline).foregroundStyle(.secondary)
            }
            if !caption.isEmpty { Text(caption).font(.caption).foregroundStyle(.secondary) }
        }.accessibilityElement(children: .combine)
    }

    private func chart(_ periods: [Period], complete: Int, average: Double, selected: Int?, target: MuscleTarget?, monthly: Bool) -> some View {
        let color = progressColor(0, scheme: scheme)
        let component: Calendar.Component = monthly ? .month : .weekOfYear
        let start = periods.first?.start ?? .now
        let end = periods.last.flatMap { Calendar.current.date(byAdding: component, value: 1, to: $0.start) } ?? .now
        let span = end.timeIntervalSince(start)
        let top = max(periods.map(\.total).max() ?? 0, target?.high ?? 0, average) * 1.1
        return Chart {
            if let target {
                RectangleMark(xStart: .value("Start", start), xEnd: .value("End", end), yStart: .value("Low", target.low), yEnd: .value("High", target.high))
                    .foregroundStyle(Color.primary.opacity(scheme == .dark ? 0.14 : 0.08))
            }
            ForEach(Array(periods.enumerated()), id: \.offset) { index, period in
                let opacity = selected == nil || selected == index ? 1.0 : 0.45
                BarMark(x: .value(monthly ? "Month" : "Week", period.start, unit: component), y: .value("Sets", period.primary))
                    .foregroundStyle(color).opacity(opacity)
                if period.secondary > 0 {
                    BarMark(x: .value(monthly ? "Month" : "Week", period.start, unit: component), y: .value("Sets", period.secondary))
                        .foregroundStyle(color.opacity(0.45)).opacity(opacity)
                }
            }
            if periods.count > 1 { RuleMark(y: .value("Average", average)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1)) }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: 0...max(top, 1))
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate) } }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let amount = value.as(Double.self) { Text(number(amount, decimals: 0)) } }
            }
        }
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: monthly && span <= 400 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span)) } }
        .frame(height: 200)
        .accessibilityLabel("Weekly sets for \(muscle)")
        .accessibilityValue(spoken(periods, complete: complete, average: average, target: target, monthly: monthly))
    }

    private func spoken(_ periods: [Period], complete: Int, average: Double, target: MuscleTarget?, monthly: Bool) -> String {
        let unit = monthly ? "month" : "week"
        var parts = ["Average \(number(average, decimals: 1)) a week over \(counted(complete, unit))."]
        if let target {
            parts.append("Target \(number(target.low)) to \(number(target.high)).")
            let full = periods.prefix(complete)
            let statuses = full.map { target.status($0.total) }
            parts.append("\(counted(statuses.filter { $0 == .within }.count, unit)) in range, \(statuses.filter { $0 == .under }.count) under, \(statuses.filter { $0 == .over }.count) over.")
        }
        return parts.joined(separator: " ")
    }

    private func trainedWeeks(_ first: Date?) -> Double {
        guard let first else { return 1 }
        return max(1, Date.now.timeIntervalSince(max(first, window.since)) / (7 * 86_400))
    }

    private func legend<Mark: View>(_ title: String, @ViewBuilder mark: () -> Mark) -> some View {
        HStack(spacing: 6) { mark(); Text(title) }.font(.caption).foregroundStyle(.secondary)
    }
}

/// Weekly set targets: the default the main muscles use, and each muscle's own.
struct MuscleTargetsView: View {
    @EnvironmentObject var store: AppStore
    @State private var draft: MuscleTarget?

    /// Muscles in use: logged, assigned to an exercise, or targeted by default.
    static func muscles(history: ProgressHistory) -> [String] {
        var names = Set(MuscleGroups.targeted)
        for credit in history.credits { names.insert(credit.primary); names.formUnion(credit.secondary) }
        for exercise in history.data.exercises where exercise.mode != .cardio {
            names.insert(MuscleGroups.clean(exercise.muscle))
            names.formUnion((exercise.secondaryMuscles ?? []).map(MuscleGroups.clean))
        }
        names.remove("Cardio")
        return MuscleGroups.sorted(Array(names))
    }

    var body: some View {
        let settings = store.data.settings
        let target = draft ?? settings.defaultMuscleTarget
        ThemedForm {
            Section {
                NumberRow("At least", value: Binding(get: { target.low }, set: { draft = MuscleTarget(low: $0, high: target.high) }))
                NumberRow("At most", value: Binding(get: { target.high }, set: { draft = MuscleTarget(low: target.low, high: $0) }))
            } header: { Text("Default") } footer: {
                Text("Used for \(MuscleGroups.targeted.formatted(.list(type: .and))) unless a muscle has its own. 10 to 20 is a common estimate for muscle growth, not a rule.")
            }
            Section("Muscles") {
                ForEach(Self.muscles(history: ProgressHistory.current(store.data)), id: \.self) { muscle in
                    NavigationLink { MuscleTargetEditor(muscle: muscle) } label: {
                        HStack {
                            Text(muscle)
                            Spacer()
                            Text(label(muscle, settings: settings)).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
            }
        }
        .formStyle(.grouped).navigationTitle("Muscle Targets").inlineTitle()
        .onDisappear(perform: save)
    }

    private func label(_ muscle: String, settings: LiftingCore.Settings) -> String {
        if let own = settings.muscleTargets?[ExerciseCategory.key(muscle)] { return targetText(own) }
        return MuscleGroups.targeted.contains(muscle) ? "Default" : "None"
    }

    private func save() {
        guard let draft else { return }
        let target = MuscleTarget.ordered(draft)
        if target != store.data.settings.defaultMuscleTarget { store.perform { $0.settings.muscleTargetDefault = target == .standard ? nil : target } }
        self.draft = nil
    }
}

/// One muscle's target: its own range, the default, or none.
struct MuscleTargetEditor: View {
    @EnvironmentObject var store: AppStore
    let muscle: String
    private enum Choice: Equatable { case own(MuscleTarget), standard, off }
    @State private var choice: Choice?

    private var saved: Choice {
        guard let own = store.data.settings.muscleTargets?[ExerciseCategory.key(muscle)] else { return .standard }
        return own.isNone ? .off : .own(own)
    }
    private var targeted: Bool { MuscleGroups.targeted.contains(muscle) }

    var body: some View {
        let current = choice ?? saved
        let shown: MuscleTarget = {
            switch current {
            case .own(let target): return target
            case .standard, .off: return store.data.settings.defaultMuscleTarget
            }
        }()
        ThemedForm {
            Section {
                NumberRow("At least", value: Binding(get: { shown.low }, set: { choice = .own(MuscleTarget(low: $0, high: shown.high)) }))
                NumberRow("At most", value: Binding(get: { shown.high }, set: { choice = .own(MuscleTarget(low: shown.low, high: $0)) }))
            } header: { Text("Sets a week") } footer: { Text(footer(current)) }
            Section {
                if targeted { Button("Use Default") { choice = .standard }.disabled(current == .standard) }
                Button("No Target") { choice = .off }.disabled(current == .off || (!targeted && current == .standard))
            }
        }
        .formStyle(.grouped).navigationTitle(muscle).inlineTitle()
        .onDisappear(perform: save)
    }

    private func footer(_ choice: Choice) -> String {
        switch choice {
        case .own: return "\(muscle) uses its own target."
        case .standard: return targeted ? "\(muscle) uses the default." : "\(muscle) has no target."
        case .off: return "\(muscle) has no target."
        }
    }

    private func save() {
        guard let choice, choice != saved else { return }
        let key = ExerciseCategory.key(muscle)
        store.perform { data in
            var targets = data.settings.muscleTargets ?? [:]
            switch choice {
            case .own(let target): targets[key] = MuscleTarget.ordered(target)
            case .standard: targets[key] = nil
            // A muscle outside the default list has no target without an entry.
            case .off: targets[key] = MuscleGroups.targeted.contains(muscle) ? MuscleTarget.noTarget : nil
            }
            data.settings.muscleTargets = targets.isEmpty ? nil : targets
        }
        self.choice = nil
    }
}

extension MuscleTarget {
    /// Within 0 to 100, the smaller end first.
    static func ordered(_ target: MuscleTarget) -> MuscleTarget {
        let low = min(100, max(0, target.low)), high = min(100, max(0, target.high))
        return MuscleTarget(low: min(low, high), high: max(low, high))
    }
}
