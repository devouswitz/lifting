import SwiftUI
import LiftingCore

/// The Week layout: one calendar week against the week before, by totals, muscles, records, and lifts.
struct WeekReview: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) private var palette
    let programID: UUID?
    /// Any date in the week shown. Opens on this week and is not remembered.
    @State private var week = Date.now
    private let calendar = Calendar.current

    var body: some View {
        let lifts = ProgressHistory.current(store.data, programID: programID, includeHidden: false)
        let all = ProgressHistory.current(store.data, programID: programID)
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: .now) ?? DateInterval(start: .now, duration: 7 * 86_400)
        let shown = calendar.dateInterval(of: .weekOfYear, for: week) ?? thisWeek
        let current = shown.start >= thisWeek.start
        // This week is compared with the same days of the week before; a finished week with the whole week before.
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: .now)) ?? .now
        let end = current ? min(shown.end, tomorrow) : shown.end
        let previousStart = calendar.date(byAdding: .day, value: -7, to: shown.start) ?? shown.start
        let elapsed = DateInterval(start: shown.start, end: end)
        let before = DateInterval(start: previousStart, end: previousStart.addingTimeInterval(end.timeIntervalSince(shown.start)))
        let first = all.data.sessions.filter { $0.skipped != true }.map(\.startedAt).min()
        let earliest = first.flatMap { calendar.dateInterval(of: .weekOfYear, for: $0)?.start } ?? thisWeek.start
        weekCard(all, shown: shown, current: current, elapsed: elapsed, before: before, earliest: earliest)
        musclesCard(all, shown: shown, current: current, previousStart: previousStart)
        recordsCard(lifts, shown: shown)
        liftsCard(lifts, shown: shown)
    }

    // MARK: Week

    private func weekCard(_ history: ProgressHistory, shown: DateInterval, current: Bool, elapsed: DateInterval, before: DateInterval, earliest: Date) -> some View {
        let stats = history.periodStats(elapsed), previous = history.periodStats(before)
        let unit = store.data.settings.unit
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { move(-1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .disabled(shown.start <= earliest).accessibilityLabel("Previous week").accessibilityIdentifier("week.previous")
                Spacer()
                Text(current ? "This week" : "Week of \(shortDate(shown.start))").font(.headline).accessibilityIdentifier("week.title")
                Spacer()
                Button { move(1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .disabled(current).accessibilityLabel("Next week").accessibilityIdentifier("week.next")
            }.buttonStyle(.plain)
            Text("\(rangeLabel(elapsed)) compared with \(rangeLabel(before))").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if stats.workouts == 0 && previous.workouts == 0 {
                Text("No workouts this week.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 14) {
                    GridRow {
                        statistic("Workouts", value: "\(stats.workouts)", change: delta(Double(stats.workouts - previous.workouts)))
                        statistic("Sets", value: "\(stats.sets)", change: delta(Double(stats.sets - previous.sets)))
                    }
                    GridRow {
                        statistic("Duration", value: clockText(stats.duration), change: timeDelta(stats.duration - previous.duration))
                        statistic("Volume (\(unit.rawValue))", value: grouped(unit.display(stats.volume)), change: delta(unit.display(stats.volume - previous.volume)))
                    }
                }
            }
        }
        .card(padding: 16)
        .accessibilityIdentifier("week.card")
    }

    /// The week's start up to, not including, the next week's.
    private func inWeek(_ date: Date, _ week: DateInterval) -> Bool { date >= week.start && date < week.end }

    private func move(_ weeks: Int) {
        week = calendar.date(byAdding: .weekOfYear, value: weeks, to: week) ?? week
    }

    /// "Nov 30 – Dec 3", with the year when it is not this one.
    private func rangeLabel(_ interval: DateInterval) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: interval.end) ?? interval.end
        let style = Date.IntervalFormatStyle().month(.abbreviated).day()
        return (interval.start..<max(last, interval.start)).formatted(calendar.isDate(last, equalTo: .now, toGranularity: .year) ? style : style.year())
    }

    private func statistic(_ title: String, value: String, change: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                Text(change).font(.caption.weight(.medium).monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue("\(value), \(change == "same" ? "same" : change.hasPrefix("−") ? "down \(change.dropFirst())" : "up \(change.dropFirst())")")
    }

    // MARK: Muscles

    private func musclesCard(_ history: ProgressHistory, shown: DateInterval, current: Bool, previousStart: Date) -> some View {
        let settings = store.data.settings
        func sets(_ start: Date, _ end: Date) -> [String: Double] {
            var result: [String: Double] = [:]
            for row in history.credits.summary(since: start, until: end) where row.setCount(includeSecondary: settings.countsSecondaryMuscles) > 0 {
                result[row.name] = row.setCount(includeSecondary: settings.countsSecondaryMuscles)
            }
            return result
        }
        let rows = MuscleRows.make(current: sets(shown.start, shown.end), previous: sets(previousStart, shown.start), settings: settings, history: history)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Muscles").font(.headline)
            Text(current ? "Sets so far this week" : "Sets this week").font(.caption).foregroundStyle(.secondary)
            VStack(spacing: 4) {
                ForEach(rows.rows) { row in
                    NavigationLink { MuscleScreen(muscle: row.name, programID: programID, window: .month) } label: {
                        MuscleBarRow(row: row, scale: rows.scale, spokenUnit: current ? "sets so far this week" : "sets this week", spokenPrevious: "the week before")
                    }.buttonStyle(.plain)
                }
            }
            MuscleLegend(current: "This week", previous: "Week before", target: rows.rows.contains { $0.target != nil })
        }
        .card(padding: 16)
    }

    // MARK: Records

    private func recordsCard(_ history: ProgressHistory, shown: DateInterval) -> some View {
        let records = history.recordFeed().filter { inWeek($0.date, shown) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("Records").font(.headline)
                Spacer()
                NavigationLink { RecordsScreen(programID: programID) } label: {
                    HStack(spacing: 4) { Text("All"); Image(systemName: "chevron.right").font(.caption2.weight(.semibold)) }.font(.subheadline)
                }
            }
            if records.isEmpty { Text("No records this week.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6) }
            else { RecordList(records: records, history: history, programID: programID) }
        }
        .card(padding: 16)
    }

    // MARK: Lifts

    private struct WeekLift: Identifiable {
        let series: LiftSeries
        let latest: LiftSession
        let difference: String
        var id: UUID { series.exercise.id }
    }

    /// Lifts trained in the week, in the order first trained, each against its session before.
    private func weekLifts(_ history: ProgressHistory, shown: DateInterval) -> [WeekLift] {
        let unit = store.data.settings.unit
        var order: [UUID] = []
        for session in history.data.sessions.filter({ inWeek($0.startedAt, shown) && $0.skipped != true }).sorted(by: { $0.startedAt < $1.startedAt }) {
            for item in session.exercises where item.mode != .cardio && !item.comparableSets.isEmpty && !order.contains(item.exerciseID) { order.append(item.exerciseID) }
        }
        return order.compactMap { id in
            let series = history.liftSeries(id)
            guard let index = series.sessions.lastIndex(where: { inWeek($0.date, shown) }) else { return nil }
            let latest = series.sessions[index]
            let sessions = history.data(for: id).sessions
            let item = sessions.first { $0.id == latest.id }?.exercises.first { $0.exerciseID == id }
            let earlier = index > 0 ? sessions.first { $0.id == series.sessions[index - 1].id } : nil
            let text: String
            if let item, let earlier, let before = TrainingData.sameLift(as: item, in: earlier) {
                text = TrainingData.difference(item, from: before).map { WorkoutSummaryText.difference($0, unit: unit) } ?? "–"
            } else { text = index == 0 ? "First time" : "–" }
            return WeekLift(series: series, latest: latest, difference: text)
        }
    }

    private func liftsCard(_ history: ProgressHistory, shown: DateInterval) -> some View {
        let unit = store.data.settings.unit
        let lifts = weekLifts(history, shown: shown)
        return VStack(alignment: .leading, spacing: 6) {
            Text("Lifts").font(.headline)
            if lifts.isEmpty { Text("No lifts this week.").font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6) }
            ForEach(lifts) { lift in
                NavigationLink { ExerciseProgress(exerciseID: lift.id, programID: programID) } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(lift.series.exercise.name).font(.headline).lineLimit(2)
                            Text([shortDate(lift.latest.date), lift.series.trendSet(lift.latest).map { liftSetText($0, mode: lift.series.exercise.mode, unit: unit) }].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 4) {
                            Text(lift.difference).font(.subheadline.weight(.semibold)).monospacedDigit()
                            if lift.series.basis == .estimatedMax, let estimate = lift.latest.estimatedMax {
                                Text("1RM \(estimateText(estimate, unit: unit))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                    }.padding(.vertical, 8).contentShape(Rectangle()).accessibilityElement(children: .combine)
                }.buttonStyle(.plain)
                Divider()
            }
            NavigationLink { LiftsScreen(programID: programID) } label: {
                HStack {
                    Text("All lifts").foregroundStyle(.primary)
                    Spacer()
                    Text("\(history.lifts.count)").foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary)
                }.padding(.vertical, 7).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("week.allLifts")
        }
        .card(padding: 16)
    }
}

/// Settings > Progress: how the first Progress view is laid out, and the muscle targets.
struct ProgressSettingsSection: View {
    @AppStorage("progress.layout") private var layout = ProgressLayout.lifts
    var body: some View {
        Section("Progress") {
            Picker(selection: $layout) {
                ForEach(ProgressLayout.allCases) { Text($0.title).tag($0) }
            } label: { TileLabel(title: "Progress Layout", symbol: "chart.xyaxis.line", color: .indigo) }
                .accessibilityIdentifier("settings.progressLayout")
            NavigationLink { MuscleTargetsView() } label: { TileLabel(title: "Muscle Targets", symbol: "target", color: .gray) }
                .accessibilityIdentifier("settings.muscleTargets")
        }
    }
}
