import SwiftUI
import Charts
import LiftingCore

/// Training by muscle, in sets or in volume a week: a ring of each area's share, weeks or months as
/// bars stacked by area, and the areas with their muscles under them. Sets and Volume share the one layout; the
/// switch changes the unit. Every figure a week is `weeklyAverage`, and picking a week on the chart turns every
/// figure into that week's own.
struct MuscleAnalyticsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let programID: UUID?
    let since: Date
    /// The range in days; 0 is all of history.
    let days: Int
    /// Opens a lift's own Progress screen.
    var openLift: (UUID) -> Void = { _ in }
    // The measure, the secondary-muscle switch, what the chart is narrowed to, and the folds are kept on the device.
    @AppStorage("muscles.volume") private var volume = false
    @AppStorage("muscles.secondary") private var secondary = false
    /// The muscle or area the chart shows alone (`MuscleSelection.saved`); empty is every muscle.
    @AnimatedStorage("muscles.muscle") private var chosen: String
    /// Areas folded to their own row.
    @AnimatedStorage("muscles.folded") private var folds: String
    /// Settings > Weekly Muscle Targets: a band for each muscle's target behind its sets or its volume.
    @AppStorage("muscles.targets") private var showsTargets = false
    /// A date inside the week or month picked on the chart. It stays picked until a tap on the chart or the
    /// headline clears it.
    @State private var selectedDate: Date?
    /// The lifts behind a held row, as a sheet.
    @State private var lifts: MuscleLifts?
    /// The lift tapped in that sheet, opened once the sheet has gone.
    @State private var liftToOpen: UUID?
    /// The muscle whose area is being changed, from a swipe on its row.
    @State private var moving: MovingMuscle?
    /// Where that muscle, or one added from an area's hold, goes once its sheet has gone.
    @State private var destination: MovingMuscle?
    /// The muscle being renamed, from the same swipe, and the name typed for it.
    @State private var renaming: String?
    @State private var newName = ""
    /// Whether the first muscle row is on screen: under the ring and the chart it often starts below the fold, and its
    /// swipe is shown only where it can be seen.
    @State private var firstOnScreen = false

    private var unit: WeightUnit { store.data.settings.unit }
    private var history: ProgressHistory { ProgressHistory.current(store.data, programID: programID) }
    private var measure: MuscleMeasure { volume ? .volume : .sets(includeSecondary: secondary) }
    /// Which area each muscle is counted in, with the lifter's moves.
    private var placement: MuscleAreas { store.data.settings.muscleAreaMap }
    /// Months for a year or all of history, weeks otherwise.
    private var monthly: Bool { days == 0 || days > 120 }
    /// An amount as it is shown: volume in the app's unit, sets as they are.
    private func shown(_ value: Double) -> Double { volume ? unit.display(value) : value }

    var body: some View {
        let board = board()
        let first = board.muscles.isEmpty ? nil : firstMuscle(board)
        VStack(alignment: .leading, spacing: 16) {
            Picker("Measure", selection: $volume.animation(.smooth(duration: 0.3))) { Text("Sets").tag(false); Text("Volume").tag(true) }
                .pickerStyle(.segmented).labelsHidden().accessibilityIdentifier("muscles.measure")
            if !volume { Toggle("Include secondary muscles (½ set)", isOn: $secondary.animation(.smooth(duration: 0.3))).font(.subheadline) }
            if board.muscles.isEmpty {
                if volume { EmptyState(symbol: "scalemass", text: "No weight and reps logged in this range.", compact: true) }
                else { EmptyState(symbol: "figure.strengthtraining.traditional", text: "No strength sets logged in this range.", compact: true) }
            } else {
                headline(board)
                if board.charted { chart(board) }
                areaTree(board, first: first)
            }
        }
        // The hold is on every row; the swipe only on a muscle row, so not while every area is folded.
        .preference(key: GestureHintsKey.self, value: board.muscles.isEmpty ? [] : first == nil ? [.target] : [.target, .muscleSwipe])
        .onChange(of: since) { _, _ in selectedDate = nil }
        .onChange(of: $chosen.saved) { $chosen.catchUp() }
        .onChange(of: $folds.saved) { $folds.catchUp() }
        .sheet(item: $moving, onDismiss: {
            // Start the row animation and present Undo outside the sheet's dismissal
            // transaction. On a compact tab bar that transaction can hide the overlay.
            guard let moveTo = destination else { return }
            destination = nil
            move(moveTo.name, to: moveTo.area)
        }) { muscle in
            MuscleMoveSheet(muscle: muscle, color: areaColor) { area in
                destination = MovingMuscle(name: muscle.name, area: area)
            }
        }
        .alert("Rename \(renaming ?? "")", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName).accessibilityIdentifier("muscles.rename.field")
            Button("Rename") {
                guard let muscle = renaming else { return }
                // Let the alert start closing before publishing the row and its undo together.
                Task { @MainActor [newName] in rename(muscle, to: newName) }
            }.accessibilityIdentifier("muscles.rename.save")
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $lifts, onDismiss: {
            if let added = destination {
                // An added muscle lands in its new area in view, with Undo, once the sheet has gone.
                destination = nil
                if $folds.names.contains(added.area) { $folds.toggle(added.area) }
                move(added.name, to: added.area)
            }
            guard let id = liftToOpen else { return }
            liftToOpen = nil
            openLift(id)
        }) { list in
            MuscleLiftsSheet(list: list, color: areaColor, open: { liftToOpen = $0 }) { name in
                if let area = list.area { destination = MovingMuscle(name: name, area: area) }
            }
            .environmentObject(store)
        }
    }

    /// Lists the lifts behind a muscle or an area over what the figures cover: the picked period, else the
    /// complete periods the averages are of. Each lift's figure is worked out as the rows' are, so they add up to
    /// the row that was held.
    private func showLifts(_ selection: MuscleSelection, board: Board) {
        let span = board.picked.map { [board.periods[$0]] } ?? board.periods.averaged
        guard let first = span.first, let last = span.last else { return }
        let weeks = span.reduce(0) { $0 + $1.weeks }, rate = isRate(board), measure = self.measure
        let rows = history.credits.lifts(in: selection, since: first.start, until: last.end, measure: measure, areas: placement).map { lift in
            MuscleLifts.Lift(id: lift.exerciseID, name: liftName(lift.exerciseID), figure: amount(shown(lift.amount.value(measure)) / weeks, rate: rate))
        }
        // An area that is one muscle of its own name sets that muscle's target, so the row has one target, not two.
        var owner = selection
        if case .area(let name) = selection, board.alone.contains(name) { owner = .muscle(name) }
        var area: String?
        if case .area(let name) = selection { area = name }
        lifts = MuscleLifts(id: selection.saved, title: selection.name, target: owner, area: area, volume: volume,
                            period: pickedPeriod(board), lifts: rows)
    }

    /// A lift's name now, or as it was logged when it is no longer in the library.
    private func liftName(_ id: UUID) -> String {
        store.data.exercise(id)?.name ?? history.data.sessions.lazy.flatMap(\.exercises).first { $0.exerciseID == id }?.name ?? "Exercise"
    }

    // MARK: What is drawn

    private struct Row: Identifiable { let name: String; let value: Double; let previous: Double?; var id: String { name } }
    /// One series' part of one period's bar.
    private struct Segment: Identifiable { let id: Int; let period: Int; let start: Date; let inProgress: Bool; let series: String; let value: Double }

    /// Everything the screen draws, worked out once a pass, in the units shown.
    private struct Board {
        let periods: [MusclePeriod]
        /// The picked week or month's place in `periods`.
        let picked: Int?
        /// The muscle or area the chart is narrowed to, when this range has any of it.
        let selection: MuscleSelection?
        /// Muscles and areas in list order, each with its average a week and the period before. The order is by
        /// the averages, so rows stay put while a finger moves along the chart.
        let muscles: [Row]
        let areas: [Row]
        /// Each muscle's figure now: the picked period's own, else its average.
        let current: [String: Double]
        /// The amount the longest bar in the list stands for.
        let scale: Double
        /// The chart's series, bottom to top: every area, the largest first. With a selection, only its area has bars.
        let parts: [String]
        /// Each period's amount a week for each of `parts`, period by period.
        let segments: [Segment]
        /// Whether any period has anything to draw.
        let charted: Bool
        /// Each listed muscle's area, read from its name once.
        let areaOf: [String: String]
        /// Weekly targets by muscle when they are switched on, in the measure shown: sets, or volume in the app's unit.
        let targets: [String: MuscleTarget]
        /// Areas that are one muscle of their own name: no row under them, and that muscle's target is theirs.
        let alone: Set<String>
        /// Weekly targets by area, as `targets` are: an area's own, or the muscle's for one in `alone`.
        let areaTargets: [String: MuscleTarget]
        /// The amount the longest area bar stands for. An area adds up its muscles, so its bars have a scale of their own.
        let areaScale: Double
        func holds(_ selection: MuscleSelection?, _ muscle: String) -> Bool {
            switch selection {
            case nil: return true
            case .muscle(let name): return name == muscle
            case .area(let name): return areaOf[muscle] == name
            }
        }
        func value(_ selection: MuscleSelection?) -> Double {
            current.reduce(0) { $0 + (holds(selection, $1.key) ? $1.value : 0) }
        }
    }

    private func board() -> Board {
        let credits = history.credits, measure = self.measure
        let periods = history.musclePeriods(since: since, monthly: monthly)
        let average = periods.weeklyAverage(measure)
        // The same length of time before the first week charted. All of history has nothing before it.
        let before = periods.first.flatMap { credits.weeklyBefore($0.start, days: days, measure: measure) }
        // A muscle trained before but not in this range stays listed, at zero, against its earlier figure.
        var names = Set((before ?? [:]).filter { $0.value > 0 }.keys)
        var peak = 0.0
        for period in periods {
            for (name, amount) in period.muscles where amount.value(measure) > 0 {
                names.insert(name)
                peak = max(peak, shown(amount.value(measure) / period.weeks))
            }
        }
        let muscles = names.map { name in Row(name: name, value: shown(average[name] ?? 0), previous: before.map { shown($0[name] ?? 0) }) }.sorted(by: rowOrder)
        let placement = self.placement
        let areaOf = Dictionary(uniqueKeysWithValues: names.map { ($0, placement.area(of: $0)) })
        let areas = Dictionary(grouping: muscles) { areaOf[$0.name] ?? "Other" }.map { name, members in
            Row(name: name, value: members.reduce(0) { $0 + $1.value }, previous: before == nil ? nil : members.reduce(0) { $0 + ($1.previous ?? 0) })
        }.sorted(by: rowOrder)
        let picked = periods.isEmpty ? nil : selectedDate.map { date in periods.lastIndex { $0.start <= date } ?? 0 }
        // A muscle chosen in another range that has nothing here would leave the chart empty with no way back.
        let selection = MuscleSelection(saved: chosen).flatMap { choice in names.contains { choice.contains($0, in: placement) } ? choice : nil }
        let parts = areas.map(\.name)
        var current: [String: Double] = [:]
        for row in muscles { current[row.name] = picked.map { shown(periods[$0].weekly(measure, muscle: row.name)) } ?? row.value }
        let alone = Set(Dictionary(grouping: names) { areaOf[$0] ?? "Other" }.filter { $0.value == [$0.key] }.keys)
        let (targets, areaTargets) = targets(for: names, areas: areas, alone: alone)
        // Averages fill the list's width. With a period picked the scale is the largest any period reaches, so the
        // bars keep one scale from week to week. A target band is drawn to the same scale, so it has to fit.
        let scale = max(picked == nil ? muscles.map(\.value).max() ?? 0 : peak, targets.values.map(\.high).max() ?? 0)
        // Area bars are scaled the same way among the areas.
        let areaScale = max(picked == nil ? areas.map(\.value).max() ?? 0 : areaPeak(periods, areaOf: areaOf), areaTargets.values.map(\.high).max() ?? 0)
        return Board(periods: periods, picked: picked, selection: selection, muscles: muscles, areas: areas, current: current,
                     scale: max(scale, 0.0001), parts: parts, segments: segments(periods, parts: parts, areaOf: areaOf, selection: selection),
                     charted: peak > 0, areaOf: areaOf, targets: targets, alone: alone, areaTargets: areaTargets, areaScale: max(areaScale, 0.0001))
    }

    /// Each period's amount a week for each area. Every area is a series in every pass, so a change of selection moves
    /// bars rather than redrawing them: the areas left out fall to nothing and the chosen one, or the one muscle inside
    /// its area, rises in its color.
    private func segments(_ periods: [MusclePeriod], parts: [String], areaOf: [String: String], selection: MuscleSelection?) -> [Segment] {
        let measure = self.measure, placement = self.placement
        var segments: [Segment] = []
        for (index, period) in periods.enumerated() {
            for (slot, part) in parts.enumerated() {
                let total = period.muscles.reduce(0.0) { sum, entry in
                    areaOf[entry.key] == part && (selection?.contains(entry.key, in: placement) ?? true) ? sum + entry.value.value(measure) : sum
                }
                segments.append(Segment(id: index * parts.count + slot, period: index, start: period.start, inProgress: period.inProgress, series: part, value: shown(total / period.weeks)))
            }
        }
        return segments
    }

    /// Weekly targets by muscle and by area in the measure shown, or none while targets are switched off. An area in
    /// `alone` takes its muscle's.
    private func targets(for names: Set<String>, areas: [Row], alone: Set<String>) -> (muscles: [String: MuscleTarget], areas: [String: MuscleTarget]) {
        guard showsTargets else { return ([:], [:]) }
        let settings = store.data.settings, unit = self.unit
        var targets: [String: MuscleTarget] = [:], areaTargets: [String: MuscleTarget] = [:]
        for name in names { targets[name] = volume ? settings.muscleVolumeTarget(for: name)?.shown(in: unit) : settings.muscleTarget(for: name) }
        for area in areas {
            areaTargets[area.name] = alone.contains(area.name) ? targets[area.name]
                : volume ? settings.areaVolumeTarget(for: area.name)?.shown(in: unit) : settings.areaTarget(for: area.name)
        }
        return (targets, areaTargets)
    }

    /// The most a week any area reaches in any one period, in the units shown.
    private func areaPeak(_ periods: [MusclePeriod], areaOf: [String: String]) -> Double {
        let measure = self.measure
        var peak = 0.0
        for period in periods {
            var sums: [String: Double] = [:]
            for (name, amount) in period.muscles { sums[areaOf[name] ?? "Other", default: 0] += amount.value(measure) }
            peak = max(peak, shown((sums.values.max() ?? 0) / period.weeks))
        }
        return peak
    }

    /// The most a week first; a muscle at zero sorts by its earlier figure.
    private func rowOrder(_ a: Row, _ b: Row) -> Bool {
        if a.value != b.value { return a.value > b.value }
        let left = a.previous ?? 0, right = b.previous ?? 0
        return left != right ? left > right : a.name < b.name
    }

    /// Whether the figures are a week's worth (an average, or a picked month over its weeks) or one week's own total.
    private func isRate(_ board: Board) -> Bool { board.picked == nil || monthly }

    /// "12.5 sets a week", "6 sets", "4.2k lb a week".
    private func amount(_ value: Double, rate: Bool) -> String {
        "\(figure(value)) \(unitName(value))" + (rate ? " a week" : "")
    }
    private func figure(_ value: Double) -> String { volume ? short(value) : number(value, decimals: 1) }
    private func unitName(_ value: Double) -> String { volume ? unit.rawValue : number(value, decimals: 1) == "1" ? "set" : "sets" }

    /// A row's figure, with the period before beside an average.
    private func detail(_ value: Double, previous: Double?, board: Board) -> String {
        amount(value, rate: isRate(board)) + (board.picked == nil ? previous.map { " · \(figure($0)) before" } ?? "" : "")
    }

    /// What the headline's figure is of: "Average", "Biceps · Week of Nov 22".
    private func caption(_ board: Board) -> String {
        [board.selection?.name, pickedPeriod(board)].compactMap { $0 }.joined(separator: " · ")
    }

    /// The week or month picked on the chart, or "Average".
    private func pickedPeriod(_ board: Board) -> String {
        guard let index = board.picked else { return "Average" }
        return periodCaption(start: board.periods[index].start, inProgress: board.periods[index].inProgress, monthly: monthly)
    }

    /// 48k, 4.8k, or 480: volume reads at a glance.
    private func short(_ value: Double) -> String {
        value >= 10_000 ? "\(number(value / 1000, decimals: 0))k" : value >= 1000 ? "\(number(value / 1000, decimals: 1))k" : number(value, decimals: 0)
    }

    private func areaColor(_ area: String) -> Color { MuscleGroups.color(of: area, scheme: scheme) }

    // MARK: Headline

    /// The figure the chart is of, in the ring: the average a week, or the picked period's own.
    /// A tap returns a picked period to the average; VoiceOver steps through the periods from here.
    private func headline(_ board: Board) -> some View {
        let value = board.value(board.selection), rate = isRate(board)
        return VStack(spacing: 6) {
            ring(board, value: value, rate: rate)
            Text(caption(board)).font(.caption).foregroundStyle(.secondary).contentTransition(.interpolate)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { selectedDate = nil }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption(board))
        .accessibilityValue(amount(value, rate: rate))
        .accessibilityAdjustableAction { direction in step(board, by: direction == .increment ? 1 : -1) }
        .accessibilityIdentifier("muscles.headline")
    }

    /// Moves the picked period one along; the average sits after the latest.
    private func step(_ board: Board, by offset: Int) {
        let count = board.periods.count
        let next = max(0, (board.picked ?? count) + offset)
        selectedDate = next < count ? board.periods[next].start : nil
    }

    /// Each area's share of the sets or the volume as a ring, the figure in the middle. With the chart narrowed, the other
    /// areas' slices fade. A tap on a slice shows that area alone, as a tap on its row does; a tap on the chosen
    /// slice shows every area again.
    private func ring(_ board: Board, value: Double, rate: Bool) -> some View {
        let slices = board.areas.map { Row(name: $0.name, value: board.value(.area($0.name)), previous: nil) }.filter { $0.value > 0 }
        return ZStack {
            // A week off has no slices; a faint ring holds its place.
            if slices.isEmpty { Circle().strokeBorder(Color.primary.opacity(0.06), lineWidth: 34).frame(width: 190, height: 190) }
            Chart(slices) { slice in
                SectorMark(angle: .value(volume ? "Volume" : "Sets", slice.value), innerRadius: .ratio(0.64), angularInset: 1.5)
                    .cornerRadius(3).foregroundStyle(areaColor(slice.name))
                    .opacity(board.selection.map { $0.area(in: placement) == slice.name } ?? true ? 1 : 0.3)
            }
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture(coordinateSpace: .local) { location in
                            guard let plot = proxy.plotFrame.map({ geometry[$0] }) else { return }
                            tapRing(at: location, in: plot, slices: slices, board: board)
                        }
                }
            }
            // Kept inside the ring's hole, about 120 points across, at every text size.
            VStack(spacing: 0) {
                Text(figure(value)).font(.figure(24)).monospacedDigit().contentTransition(.numericText(value: value))
                Text(unitName(value) + (rate ? " a week" : "")).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: 90)
            .allowsHitTesting(false)
        }
        .frame(height: 190).frame(maxWidth: .infinity)
    }

    /// Finds the slice under a tap from its angle, clockwise from the top as the ring is drawn. A tap in the middle
    /// returns a picked week to the average, as a tap anywhere else on the headline does.
    private func tapRing(at location: CGPoint, in plot: CGRect, slices: [Row], board: Board) {
        let dx = location.x - plot.midX, dy = location.y - plot.midY
        let radius = min(plot.width, plot.height) / 2, distance = (dx * dx + dy * dy).squareRoot()
        guard distance >= radius * 0.5, distance <= radius * 1.15 else { selectedDate = nil; return }
        let total = slices.reduce(0) { $0 + $1.value }
        guard total > 0 else { return }
        var angle = atan2(dx, -dy)
        if angle < 0 { angle += 2 * .pi }
        var reach = 0.0
        for slice in slices {
            reach += slice.value / total * 2 * .pi
            if angle <= reach {
                Haptic.step.play()
                choose(.area(slice.name), chosen: board.selection == .area(slice.name))
                return
            }
        }
    }

    // MARK: Chart

    /// A bar a week (a month for a year or more), each area's part in its color with the largest at the bottom,
    /// or the one muscle or area chosen in the list. A month's bar is its total over its weeks, so every bar and
    /// figure is a week's worth. The period in progress is lighter. Sliding across picks a period; a tap clears it.
    private func chart(_ board: Board) -> some View {
        let periods = board.periods
        let colors = board.parts.map(areaColor)
        // The chosen muscle's or area's target is a band behind its bars.
        var band: MuscleTarget?
        switch board.selection {
        case .muscle(let name)?: band = board.targets[name]
        case .area(let name)?: band = board.areaTargets[name]
        case nil: break
        }
        let bandColor = board.selection.map { areaColor($0.area(in: placement)) }
        return Chart {
            if let band, let color = bandColor {
                RectangleMark(yStart: .value("Target", band.low), yEnd: .value("Target", band.high)).foregroundStyle(color.opacity(bandStrength))
            }
            ForEach(board.segments) { segment in
                BarMark(x: .value(monthly ? "Month" : "Week", segment.start, unit: monthly ? .month : .weekOfYear),
                        y: .value(volume ? "Volume" : "Sets", segment.value))
                    .foregroundStyle(by: .value("Muscles", segment.series))
                    .opacity(barOpacity(inProgress: segment.inProgress, picked: board.picked.map { $0 == segment.period }))
                    .cornerRadius(board.selection == nil ? 1.5 : 3)
            }
        }
        .chartForegroundStyleScale(domain: board.parts, range: colors)
        .chartLegend(.hidden)
        .chartOverlay { proxy in GeometryReader { ChartScrub(proxy: proxy, geometry: $0, date: $selectedDate, tapClears: true) } }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.08))
                AxisValueLabel { if let amount = value.as(Double.self) { Text(figure(amount)) } }
            }
        }
        .chartXAxis { periodAxis(periods.map(\.start), monthly: monthly) }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: 200)
        .accessibilityLabel("\(volume ? "Volume" : "Sets") a week by \(monthly ? "month" : "week")\(board.selection.map { ", \($0.name)" } ?? "")")
        .accessibilityIdentifier("muscles.chart")
    }

    /// How strong a target band is: faint behind the bars it is read against.
    private var bandStrength: Double { scheme == .dark ? 0.22 : 0.16 }

    /// The picked period at full strength with the rest faded; with none picked, only the one in progress is lighter.
    private func barOpacity(inProgress: Bool, picked: Bool?) -> Double {
        if let picked { return picked ? 1 : 0.35 }
        return inProgress ? 0.45 : 1
    }

    // MARK: Areas and their muscles

    /// Lets a muscle's row travel from one area to another when it is moved.
    @Namespace private var rows

    /// Shows a muscle or an area alone in the chart; the one already showing goes back to every muscle.
    private func choose(_ selection: MuscleSelection, chosen isChosen: Bool) {
        $chosen.set(isChosen ? "" : selection.saved, animation: .smooth(duration: 0.35))
    }

    /// Puts a muscle in another area; the undo pill puts it back.
    private func move(_ muscle: String, to area: String) {
        let before = placement.area(of: muscle)
        guard area != before else { return }
        // Publish the change and its undo together as the sheet closes.
        withAnimation(.smooth(duration: 0.35)) {
            guard store.perform({ $0.moveMuscle(muscle, to: area) }) else { return }
            store.offerUndo("Moved \(muscle) to \(area)", workout: false) { [weak store] in
                store?.perform { $0.moveMuscle(muscle, to: before) } ?? false
            }
            Haptic.light.play()
        }
    }

    /// Gives a muscle another name on every exercise that names it; a name already in use merges the two. The undo pill
    /// puts back the exercises, areas, and targets as they were.
    private func rename(_ muscle: String, to name: String) {
        withAnimation(.smooth(duration: 0.35)) {
            var result: MuscleRename?
            guard store.perform({ result = $0.renameMuscle(muscle, to: name) }), let result else { return }
            // A chart narrowed to the muscle stays on it under its new name.
            let old = MuscleSelection.muscle(result.old).saved, new = MuscleSelection.muscle(result.new).saved
            let selected = chosen == old
            if selected { $chosen.set(new, animation: .smooth(duration: 0.35)) }
            let selection = $chosen
            store.offerUndo(result.merged ? "Merged \(result.old) into \(result.new)" : "Renamed \(result.old) to \(result.new)", workout: false) { [weak store] in
                guard store?.perform({ $0.undoRename(result) }) == true else { return false }
                if selected, selection.saved == new { selection.saved = old }
                return true
            }
            Haptic.light.play()
        }
    }

    /// Each area as a row with its color, and under it, indented, the muscles that make it up, each with a bar
    /// drawn to the list's one scale. A tap on a row shows it alone in the chart, a hold lists the lifts behind it
    /// and sets its weekly target, and the chevron folds an area's muscles away. An area that is one muscle of the
    /// same name has no row under it and stands for that muscle. Each row carries its share of the total.
    private func areaTree(_ board: Board, first: String?) -> some View {
        let total = board.value(nil)
        return VStack(spacing: 0) {
            ForEach(board.areas) { area in
                let members = board.muscles.filter { board.areaOf[$0.name] == area.name }
                let opens = !board.alone.contains(area.name)
                let open = opens && !$folds.names.contains(area.name)
                let tint = areaColor(area.name)
                areaRow(area, board: board, total: total, color: tint, opens: opens, open: open,
                        chosen: board.selection == .area(area.name) || (!opens && board.selection == .muscle(area.name)))
                if open {
                    VStack(spacing: 0) {
                        ForEach(members) { member in muscleRow(member, board: board, total: total, color: tint, first: member.name == first) }
                    }
                    .padding(.leading, 17).padding(.bottom, 8)
                    .transition(reduceMotion ? AnyTransition.opacity : AnyTransition(Unfold()))
                }
                if area.id != board.areas.last?.id { Divider().padding(.horizontal, rowInset) }
            }
        }
        .clipped()
        // Rows are inset by what the list reaches past the card's content, so a chosen row's wash has room around its text.
        .padding(.horizontal, -rowInset)
        // A container, so each row keeps its own identifier.
        .accessibilityElement(children: .contain).accessibilityIdentifier("muscles.areas")
    }

    /// The first muscle row on screen, which shows its swipe once.
    private func firstMuscle(_ board: Board) -> String? {
        board.areas.lazy.filter { !board.alone.contains($0.name) && !$folds.names.contains($0.name) }
            .compactMap { area in board.muscles.first { board.areaOf[$0.name] == area.name }?.name }.first
    }

    private var rowInset: CGFloat { 8 }
    /// The chevron's column, which muscle rows leave clear so the shares line up.
    private var chevronWidth: CGFloat { 20 }

    private func share(_ value: Double, of total: Double) -> String {
        "\(number(total > 0 ? value / total * 100 : 0, decimals: 0))%"
    }

    private func areaRow(_ area: Row, board: Board, total: Double, color: Color, opens: Bool, open: Bool, chosen: Bool) -> some View {
        let value = board.value(.area(area.name)), share = share(value, of: total)
        let detail = detail(value, previous: area.previous, board: board)
        let target = board.areaTargets[area.name]
        return HStack(spacing: 4) {
            Button { choose(.area(area.name), chosen: chosen) } label: {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 8) {
                                Circle().fill(color).frame(width: 10, height: 10)
                                Text(area.name).font(.title3.weight(.semibold))
                            }
                            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().padding(.leading, 18)
                        }
                        Spacer()
                        Text(share).font(.title3.weight(.semibold)).monospacedDigit()
                    }
                    // Every area takes the band's height once targets show, so rows with and without one line up.
                    bar(value, target: target, scale: board.areaScale, color: color, banded: !board.areaTargets.isEmpty).padding(.leading, 18)
                }
                .padding(.vertical, 10).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(area.name)
            .accessibilityValue(spokenValue(share, detail: detail, target: target))
            .accessibilityHint(chosen ? "Shows every muscle in the chart" : "Shows only \(area.name) in the chart")
            .accessibilityAddTraits(chosen ? .isSelected : [])
            .accessibilityIdentifier("muscles.area.\(area.name)")
            .longPress("Show Lifts and Target", teaches: .target) { showLifts(.area(area.name), board: board) }
            if opens {
                Button { $folds.toggle(area.name) } label: {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: chevronWidth, height: 44)
                        .padding(.horizontal, (44 - chevronWidth) / 2).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // A 44-point target that takes only the chevron's column.
                .padding(.horizontal, -(44 - chevronWidth) / 2)
                .accessibilityLabel(open ? "Fold \(area.name)" : "Unfold \(area.name)")
                .accessibilityIdentifier("muscles.fold.\(area.name)")
            } else {
                Color.clear.frame(width: chevronWidth, height: 44).accessibilityHidden(true)
            }
        }
        .padding(.horizontal, rowInset)
        .background(chosen ? color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    /// A row's figure as a bar in its area's color drawn to `scale`, over its target as a faint band. `banded` gives the
    /// bar the band's height whether or not this row has one.
    private func bar(_ value: Double, target: MuscleTarget?, scale: Double, color: Color, banded: Bool) -> some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                if let target {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(color.opacity(bandStrength))
                        .frame(width: max(2, width * (target.high - target.low) / scale))
                        .offset(x: width * target.low / scale)
                }
                Capsule().fill(color.opacity(0.85)).frame(width: value > 0 ? max(4, width * min(1, value / scale)) : 0, height: 6)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: banded ? 14 : 6)
    }

    /// A row's value as VoiceOver reads it: its share, its figure, and its target when it has one.
    private func spokenValue(_ share: String, detail: String, target: MuscleTarget?) -> String {
        [share.replacingOccurrences(of: "%", with: " percent"), detail, target.map(spokenTarget)].compactMap { $0 }.joined(separator: ", ")
    }

    /// "target 10 to 20 sets a week" or "target 8000 to 12000 lb a week", as VoiceOver reads a row's target.
    private func spokenTarget(_ target: MuscleTarget) -> String {
        "target \(number(target.low)) to \(number(target.high)) \(volume ? unit.rawValue : "sets") a week"
    }

    /// A muscle under its area: name and figure, over a bar in the area's color drawn to the list's scale. A swipe
    /// right offers Move, which puts the muscle in another area, at the outer edge, so a long swipe opens it outright,
    /// and Rename inside it. The first muscle on screen shows that swipe once.
    private func muscleRow(_ row: Row, board: Board, total: Double, color: Color, first: Bool) -> some View {
        let move = SwipeAction(title: "Move \(row.name)", symbol: "folder", label: "Move") {
            moving = MovingMuscle(name: row.name, area: placement.area(of: row.name))
        }
        let rename = SwipeAction(title: "Rename \(row.name)", symbol: "pencil", label: "Rename") { newName = row.name; renaming = row.name }
        let teaches = first && firstOnScreen && !reduceMotion && !voiceOver && store.teachesSwipe(.muscleSwipe)
        return SwipeToDelete(used: { store.learn(.muscleSwipe) }, leading: [move, rename], leadingCommits: true,
                             lesson: teaches ? { store.learn(.muscleSwipe) } : nil) { muscleButton(row, board: board, total: total, color: color) }
            .matchedGeometryEffect(id: row.name, in: rows)
            .modifier(OnScreen { shown in if first { firstOnScreen = shown } })
    }

    private func muscleButton(_ row: Row, board: Board, total: Double, color: Color) -> some View {
        let value = board.current[row.name] ?? 0, share = share(value, of: total)
        let detail = detail(value, previous: row.previous, board: board)
        let chosen = board.selection == .muscle(row.name)
        let target = board.targets[row.name]
        let spoken = spokenValue(share, detail: detail, target: target)
        return Button { choose(.muscle(row.name), chosen: chosen) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(.subheadline)
                        Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 8)
                    Text(share).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                // Every row takes the band's height once targets show, so rows with and without one line up.
                bar(value, target: target, scale: board.scale, color: color, banded: !board.targets.isEmpty)
            }
            .padding(.vertical, 6).padding(.leading, rowInset).padding(.trailing, rowInset + chevronWidth + 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(chosen ? color.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(row.name)
        .accessibilityValue(spoken)
        .accessibilityHint(chosen ? "Shows every muscle in the chart" : "Shows only \(row.name) in the chart")
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("muscles.muscle.\(row.name)")
        .longPress("Show Lifts and Target", teaches: .target) { showLifts(.muscle(row.name), board: board) }
    }
}

/// The lifts behind a muscle or an area, as the sheet a held row opens.
private struct MuscleLifts: Identifiable {
    struct Lift: Identifiable { let id: UUID; let name: String; let figure: String }
    let id: String
    let title: String
    /// The muscle or area whose weekly target the sheet sets.
    let target: MuscleSelection
    /// The area held, which Add Muscle puts muscles in; nil for a muscle's hold.
    let area: String?
    /// Whether that target is of volume rather than sets, as the screen shows.
    let volume: Bool
    /// "Average", or the picked week or month.
    let period: String
    /// The most first.
    let lifts: [Lift]
}

/// A held muscle's or area's weekly target in the measure shown, sets or volume, then each lift with its sets or
/// volume, the most first. A tap on a lift opens its own Progress screen. An area's ends with Add Muscle, which
/// lists the muscles lifts name in other areas; the one tapped moves into this area.
private struct MuscleLiftsSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    /// Settings > Weekly Muscle Targets. Setting a target turns the bands on, so it shows.
    @AppStorage("muscles.targets") private var showsTargets = false
    let list: MuscleLifts
    let color: (String) -> Color
    private var unit: WeightUnit { store.data.settings.unit }
    let open: (UUID) -> Void
    let add: (String) -> Void
    var body: some View {
        NavigationStack {
            ThemedForm {
                if list.volume { volumeTargetSection(list.target) } else { targetSection(list.target) }
                Section(list.period) {
                    if list.lifts.isEmpty { Text("No lifts logged.").foregroundStyle(.secondary) }
                    ForEach(list.lifts) { lift in
                        Button { open(lift.id); dismiss() } label: {
                            HStack(spacing: 8) {
                                Text(lift.name).foregroundStyle(Color.primary)
                                Spacer(minLength: 8)
                                Text(lift.figure).foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityHint("Opens its progress")
                        .accessibilityIdentifier("muscles.lift.\(lift.name)")
                    }
                }
                if let area = list.area {
                    Section {
                        NavigationLink {
                            MuscleAddList(area: area, color: color) { name in
                                add(name)
                                dismiss()
                            }
                        } label: {
                            Label("Add Muscle", systemImage: "plus").foregroundStyle(.tint)
                        }
                        .accessibilityIdentifier("muscles.addMuscle")
                    }
                }
            }
            .formStyle(.grouped).navigationTitle(list.title).inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("muscles.lifts.done") } }
        }
        .presentationDetents([.medium, .large])
    }

    /// Low and High in sets a week. Both empty, or No Target, leaves the muscle or area without one. Only a main
    /// muscle has a default to go back to.
    private func targetSection(_ owner: MuscleSelection) -> some View {
        let settings = store.data.settings
        var target: MuscleTarget?, muscle: String?
        switch owner {
        case .muscle(let name): target = settings.muscleTarget(for: name); muscle = name
        case .area(let name): target = settings.areaTarget(for: name)
        }
        let standard = settings.defaultMuscleTarget
        let offersDefault = muscle.map { MuscleGroups.targeted.contains($0) && !standard.isNone && settings.hasOwnMuscleTarget($0) && target != standard } ?? false
        return Section("Weekly Set Target") {
            TargetRows(target: target, identifier: "muscles.target") { set($0, for: owner) }
            if target != nil {
                Button("No Target") { set(nil, for: owner) }.accessibilityIdentifier("muscles.target.none")
            }
            if let muscle, offersDefault {
                Button("Use Default, \(number(standard.low)) to \(number(standard.high))") {
                    withAnimation(.snappy(duration: 0.35)) { _ = store.perform { $0.settings.useDefaultMuscleTarget(for: muscle) } }
                }.accessibilityIdentifier("muscles.target.default")
            }
        }
    }

    /// Low and High in the app's weight unit a week, kept in kilograms. Volume has no default, so a muscle or an area
    /// has a volume target only once one is set here.
    private func volumeTargetSection(_ owner: MuscleSelection) -> some View {
        let settings = store.data.settings, unit = self.unit
        let target: MuscleTarget?
        switch owner {
        case .muscle(let name): target = settings.muscleVolumeTarget(for: name)
        case .area(let name): target = settings.areaVolumeTarget(for: name)
        }
        return Section("Weekly Volume Target") {
            TargetRows(target: target?.shown(in: unit), low: "Low (\(unit.rawValue))", high: "High (\(unit.rawValue))",
                       limit: unit.display(MuscleTarget.volumeLimit).rounded(.down), identifier: "muscles.target") { typed in
                setVolume(typed?.kilograms(from: unit, keeping: target), for: owner)
            }
            if target != nil {
                Button("No Target") { setVolume(nil, for: owner) }.accessibilityIdentifier("muscles.target.none")
            }
        }
    }

    private func set(_ target: MuscleTarget?, for owner: MuscleSelection) {
        save(target) { data in
            switch owner {
            case .muscle(let name): data.settings.setMuscleTarget(target, for: name)
            case .area(let name): data.settings.setAreaTarget(target, for: name)
            }
        }
    }

    private func setVolume(_ target: MuscleTarget?, for owner: MuscleSelection) {
        save(target) { data in
            switch owner {
            case .muscle(let name): data.settings.setMuscleVolumeTarget(target, for: name)
            case .area(let name): data.settings.setAreaVolumeTarget(target, for: name)
            }
        }
    }

    private func save(_ target: MuscleTarget?, _ change: (inout TrainingData) -> Void) {
        withAnimation(.snappy(duration: 0.35)) {
            let saved = store.perform(change)
            guard saved, target != nil else { return }
            showsTargets = true
        }
    }
}

/// A weekly target's two ends as typed. The fields keep what is typed while what is saved stays in order, so
/// typing 14 into High never passes through 1 and drags Low down with it.
struct TargetRows: View {
    let target: MuscleTarget?
    var low = "Low", high = "High"
    /// The most either end can be: 100 sets, or a volume in the unit typed.
    var limit = MuscleTarget.setLimit
    /// Lines the rows up under the tiled row they belong to (`NumberRow.indented`).
    var indented = false
    let identifier: String
    let save: (MuscleTarget?) -> Void
    @State private var typedLow: Double?
    @State private var typedHigh: Double?
    var body: some View {
        Group {
            NumberRow(low, value: Binding(get: { typedLow }, set: { typedLow = $0; save(MuscleTarget(typedLow: $0, typedHigh: typedHigh, limit: limit)) }), integer: true, indented: indented)
                .accessibilityIdentifier("\(identifier).low")
            NumberRow(high, value: Binding(get: { typedHigh }, set: { typedHigh = $0; save(MuscleTarget(typedLow: typedLow, typedHigh: $0, limit: limit)) }), integer: true, indented: indented)
                .accessibilityIdentifier("\(identifier).high")
        }
        // A change from elsewhere (No Target, Use Default) shows here; the fields' own saves already match.
        .onChange(of: target, initial: true) { _, new in
            guard new != MuscleTarget(typedLow: typedLow, typedHigh: typedHigh, limit: limit) else { return }
            typedLow = new?.low; typedHigh = new?.high
        }
    }
}

extension AppStore {
    /// Whether the changes the app makes to an older library by itself can run. A blocked library can't be saved. One
    /// waiting for device sync to recover it waits for that first, so a change is made to the reconciled library, not
    /// to an older copy whose records sync would then count as edited over newer ones from other devices.
    var libraryCanBeUpdated: Bool { !storageBlocked && data.needsSyncRecovery != true }

    /// Whether the library's catalog exercises are yet to take this build's muscles.
    var musclesNeedRefining: Bool {
        libraryCanBeUpdated && (data.settings.muscleRevision ?? 0) < TrainingData.currentMuscleRevision
    }

    /// Gives an older library's catalog exercises this build's muscles, once (`TrainingData.refineMuscles`). A lifter's
    /// own changes stay.
    func refineMusclesOnce() {
        guard musclesNeedRefining else { return }
        perform { $0.refineMuscles() }
    }

    /// Whether lifts have a unit of their own, given by build 27 or 28, here or synced in.
    var exerciseUnitsNeedClearing: Bool { libraryCanBeUpdated && data.exercises.contains { $0.unit != nil } }

    /// Gives lifts with a unit of their own the app's unit (`TrainingData.clearExerciseUnits`).
    func clearExerciseUnits() {
        guard exerciseUnitsNeedClearing else { return }
        perform { $0.clearExerciseUnits() }
    }
}

/// An area's muscles unfolding: they slide down from under the area's row as they fade in, and fold back up under it.
/// They are clipped to their own place only while they move, so a muscle moved to another area still travels over the list.
private struct Unfold: Transition {
    func body(content: Content, phase: TransitionPhase) -> some View {
        content
            .visualEffect { effect, geometry in effect.offset(y: phase.isIdentity ? 0 : -geometry.size.height) }
            .opacity(phase.isIdentity ? 1 : 0)
            .clipShape(Reveal(moving: phase.isIdentity ? 0 : 1))
    }
}

/// Its own rectangle while `moving` is above zero, and unclipped once it is back at zero.
private struct Reveal: Shape {
    var moving: Double
    var animatableData: Double { get { moving } set { moving = newValue } }
    func path(in rect: CGRect) -> Path { Path(moving > 0.001 ? rect : rect.insetBy(dx: -10_000, dy: -10_000)) }
}

/// Reports whether a row is on screen in its scroll view.
private struct OnScreen: ViewModifier {
    let changed: (Bool) -> Void
    func body(content: Content) -> some View {
        #if os(iOS)
        content.onScrollVisibilityChange(threshold: 0.9, changed)
        #else
        content.onAppear { changed(true) }
        #endif
    }
}

/// A muscle and its current or selected area.
private struct MovingMuscle: Identifiable {
    let name: String
    let area: String
    var id: String { name }
}

/// The muscles lifts name in areas other than `area`, under the area each is in now and in its color. A tap moves
/// one into `area`.
private struct MuscleAddList: View {
    @EnvironmentObject private var store: AppStore
    let area: String
    let color: (String) -> Color
    let add: (String) -> Void
    var body: some View {
        let groups = store.data.muscles(outside: area)
        ThemedForm {
            if groups.isEmpty { Text("Every muscle your lifts name is in \(area).").foregroundStyle(.secondary) }
            ForEach(groups, id: \.area) { group in
                Section(group.area) {
                    ForEach(group.muscles, id: \.self) { muscle in
                        Button { add(muscle) } label: {
                            HStack(spacing: 10) {
                                Circle().fill(color(group.area)).frame(width: 10, height: 10)
                                Text(muscle).foregroundStyle(Color.primary)
                                Spacer(minLength: 8)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(muscle), in \(group.area)")
                        .accessibilityHint("Moves it to \(area)")
                        .accessibilityIdentifier("muscles.add.\(muscle)")
                    }
                }
            }
        }
        .formStyle(.grouped).navigationTitle("Add to \(area)").inlineTitle()
    }
}

/// The areas a muscle can be counted in, each in its color, the one it is in now checked. A tap moves it there.
private struct MuscleMoveSheet: View {
    @Environment(\.dismiss) private var dismiss
    let muscle: MovingMuscle
    let color: (String) -> Color
    let move: (String) -> Void
    var body: some View {
        NavigationStack {
            ThemedForm {
                Section {
                    ForEach(MuscleGroups.placements, id: \.self) { area in
                        Button {
                            move(area)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Circle().fill(color(area)).frame(width: 10, height: 10)
                                Text(area).foregroundStyle(Color.primary)
                                Spacer(minLength: 8)
                                if area == muscle.area { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(color(area)) }
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(area == muscle.area ? .isSelected : [])
                        .accessibilityIdentifier("muscles.moveTo.\(area)")
                    }
                }
            }
            .formStyle(.grouped).navigationTitle("Move \(muscle.name)").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("muscles.move.cancel") } }
        }
        .presentationDetents([.medium, .large])
    }
}

extension MuscleGroups {
    /// One fixed color per area, so Arms is the same color in the ring, the bars, and the lists in every range and
    /// on Sets and Volume; Other is grey.
    static func color(of area: String, scheme: ColorScheme) -> Color {
        areas.firstIndex(of: area).map { progressColor($0, scheme: scheme) } ?? Color.secondary.opacity(0.5)
    }
}

/// A choice kept on the device and mirrored in state, so a change made here animates every view that reads it: one
/// written to `@AppStorage` alone redraws them without animating. A change kept from elsewhere shows on `catchUp`.
@propertyWrapper struct AnimatedStorage: DynamicProperty {
    @AppStorage private var kept: String
    @State private var shown: String
    init(_ key: String) { _kept = AppStorage(wrappedValue: "", key); _shown = State(initialValue: UserDefaults.standard.string(forKey: key) ?? "") }
    var wrappedValue: String { shown }
    var projectedValue: Self { self }
    /// What is kept on the device; a write here alone shows on `catchUp`.
    var saved: String { get { kept } nonmutating set { kept = newValue } }
    func set(_ value: String, animation: Animation) { withAnimation(animation) { shown = value }; kept = value }
    func catchUp() { if kept != shown { shown = kept } }

    /// The value as a set of names, one per line, as folds are kept.
    var names: Set<String> { Set(shown.split(separator: "\n").map(String.init)) }
    /// Adds the name to the set, or takes it out, animated as a fold is.
    func toggle(_ name: String) {
        var names = self.names
        if names.contains(name) { names.remove(name) } else { names.insert(name) }
        set(names.sorted().joined(separator: "\n"), animation: .smooth(duration: 0.3))
    }
}
