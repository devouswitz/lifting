import SwiftUI
import Charts
import LiftingCore

struct ProgressMetricPicker: View {
    @Binding var metric: Metric
    let metrics: [Metric]
    var body: some View {
        Picker("Metric", selection: $metric) { ForEach(metrics) { Text($0.title).tag($0) } }
            .labelsHidden()
            .pickerStyle(.menu)
            .accessibilityIdentifier("progress.metric")
    }
}

/// How lifts share the Chart layout's y-axis: each as its change from its first session in the range, or as
/// recorded.
enum ChartScale: String, CaseIterable, Identifiable {
    case change, actual
    var id: String { rawValue }
    var title: String { self == .change ? "Change %" : "Actual" }
}

/// A metric's unit read aloud.
private func spokenUnit(_ metric: Metric, unit: WeightUnit) -> String {
    switch metric {
    case .weight, .volume, .estimatedMax: return unit == .lb ? "pounds" : "kilograms"
    case .reps, .topReps: return "reps"
    case .duration: return "minutes"
    case .distance: return DistanceDisplay.unit == .km ? "kilometers" : "miles"
    case .pace: return "per \(DistanceDisplay.unit == .km ? "kilometer" : "mile")"
    case .rpe: return "RPE"
    }
}

struct ProgressLineChart: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.palette) private var palette
    let tracks: [ProgressTrack]
    let metric: Metric
    let unit: WeightUnit
    var height: CGFloat
    var showsLegend = true
    /// Labels each line's latest value at its end, for up to four lines.
    var labelsLineEnds = false
    /// Metrics drawn as bars: amounts per session (volume, total reps, time, distance) rather than levels that
    /// carry over.
    var barMetrics: Set<Metric> = []
    var scale = ChartScale.actual
    /// The best value in all history, drawn as a rule the y-axis always includes.
    var best: Double? = nil
    /// The sets behind a selected session, shown under its values.
    var sets: ((UUID) -> String?)? = nil
    /// What the chart is called aloud, such as "Estimated 1RM for Bench press".
    var title: String? = nil
    var emptyText = "No logged values in this range."
    /// Shown under the chart while no session is selected; a selection's readout takes its place.
    var footer: AnyView? = nil
    @State private var selectedDate: Date?
    private var bars: Bool { barMetrics.contains(metric) }
    private var endLabels: Bool { labelsLineEnds && !bars && tracks.count <= 4 }
    private var percent: Bool { scale == .change && !bars }

    /// Points as drawn. In Change % each track is measured against its first regular point in the range, light
    /// days against the same base.
    private var data: [ProgressChartDatum] {
        guard percent else { return tracks.flatMap(\.data) }
        return tracks.flatMap { track -> [ProgressChartDatum] in
            guard let base = track.regularPoints.first?.value, base != 0 else { return [] }
            return track.data.map { var shown = $0; shown.value = ($0.raw - base) / abs(base) * 100; return shown }
        }
    }
    private func selection(_ data: [ProgressChartDatum]) -> [ProgressChartDatum] {
        guard let selectedDate, let nearest = data.min(by: {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }) else { return [] }
        return data.filter { $0.sessionID == nearest.sessionID }
    }
    private func dateDomain(_ data: [ProgressChartDatum]) -> ClosedRange<Date> {
        let dates = data.map(\.date)
        let first = dates.min() ?? .now
        let last = dates.max() ?? first
        let padding = max(last.timeIntervalSince(first) * 0.025, 43_200)
        // Room after the last point for the end labels.
        let trailing = endLabels ? max(last.timeIntervalSince(first) * 0.14, 86_400 * 2) : padding
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(trailing)
    }
    private func valueDomain(_ data: [ProgressChartDatum]) -> ClosedRange<Double> {
        if metric == .rpe { return 0...10 }
        var values = data.map(\.value)
        if let best, !percent { values.append(best) }
        if percent { values.append(0) }
        if bars { return 0...max((values.max() ?? 1) * 1.1, 1) }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        let padding = max((high - low) * 0.15, max(abs(high) * 0.05, 1))
        // Assisted bodyweight loads, and falls in Change %, go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...max(high + padding, 1)
    }

    var body: some View {
        let plotted = data
        let selected = selection(plotted)
        if plotted.isEmpty {
            EmptyState(symbol: "chart.xyaxis.line", text: emptyText, compact: true).frame(minHeight: height * 0.6)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                plot(plotted, selection: selected)
                if showsLegend {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)], alignment: .leading, spacing: 8) {
                        ForEach(tracks) { track in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Circle().fill(progressColor(track.colorIndex, scheme: scheme)).frame(width: 7, height: 7)
                                Text(track.label).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if plotted.contains(where: \.light) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if bars { RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.35)).frame(width: 7, height: 9) }
                                else { Circle().strokeBorder(Color.secondary, lineWidth: 1.5).frame(width: 7, height: 7) }
                                Text(bars ? "Light day" : "Light day, off the line").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let footer {
                    ZStack(alignment: .topLeading) {
                        footer.opacity(selected.isEmpty ? 1 : 0).accessibilityHidden(!selected.isEmpty).allowsHitTesting(selected.isEmpty)
                        if let first = selected.first { selectionPanel(first, selected) }
                    }
                } else if let first = selected.first { selectionPanel(first, selected) }
            }
            // A selection belongs to the lines it was made on.
            .onChange(of: tracks.map(\.id)) { _, _ in selectedDate = nil }
            .onChange(of: metric) { _, _ in selectedDate = nil }
            .onChange(of: scale) { _, _ in selectedDate = nil }
            .onChange(of: plotted.first?.date) { _, _ in selectedDate = nil }
        }
    }

    private func selectionPanel(_ first: ProgressChartDatum, _ selected: [ProgressChartDatum]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(first.date, format: .dateTime.month(.abbreviated).day().year())
                .font(.caption).foregroundStyle(.secondary)
            ForEach(selected) { point in
                if let track = tracks.first(where: { $0.id == point.trackID }) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle().fill(progressColor(track.colorIndex, scheme: scheme)).frame(width: 7, height: 7)
                        Text(point.light ? "\(track.label), light day" : track.label).font(.subheadline)
                        Spacer()
                        Text(percent ? "\(progressValue(point.raw, metric: metric, unit: unit)) · \(percentText(point.value / 100))" : progressValue(point.raw, metric: metric, unit: unit))
                            .font(.subheadline.weight(.semibold)).monospacedDigit()
                    }
                }
            }
            if let text = sets?(first.sessionID) {
                Text(text).font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(palette.field, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("progress.selection")
    }

    private func plot(_ plotted: [ProgressChartDatum], selection: [ProgressChartDatum]) -> some View {
        let selectedIDs = Set(selection.map(\.id))
        let domain: [String] = tracks.map { $0.id.uuidString }
        let colors: [Color] = tracks.map { progressColor($0.colorIndex, scheme: scheme) }
        let dates = dateDomain(plotted), values = valueDomain(plotted)
        let span = dates.upperBound.timeIntervalSince(dates.lowerBound)
        // Times of day only when every point falls within one day.
        let times = plotted.map(\.date)
        let sameDay = (times.max().flatMap { last in times.min().map { last > $0 && last.timeIntervalSince($0) < 86_400 } }) ?? false
        let format: Date.FormatStyle = sameDay ? .dateTime.hour().minute() : axisDateFormat(span: span)
        // A chart only a few days wide gets one mark a day, so no date is labelled twice.
        let marks: AxisMarkValues = !sameDay && span < 6 * 86_400 ? .stride(by: .day) : .automatic(desiredCount: 4)
        let barWidth: CGFloat = plotted.count > 60 ? 3 : plotted.count > 30 || tracks.count > 1 ? 6 : 10
        return Chart {
            if percent { RuleMark(y: .value("No change", 0)).foregroundStyle(Color.secondary.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1)) }
            if let best, !percent { bestRule(best) }
            ForEach(plotted) { point in
                if bars {
                    BarMark(x: .value("Date", point.date, unit: .day), y: .value(metric.title, point.value), width: .fixed(barWidth))
                        .foregroundStyle(by: .value("Track", point.trackID.uuidString))
                        .opacity(point.light ? 0.35 : 1)
                        .cornerRadius(3)
                } else {
                    if !point.light { lineMark(point) }
                    pointMark(point, selected: selectedIDs.contains(point.id))
                }
            }
            if let point = selection.first { selectionRule(point.date) }
        }
        .chartForegroundStyleScale(domain: domain, range: colors)
        .chartLegend(.hidden)
        .chartXScale(domain: dates)
        .chartYScale(domain: metric.lowerIsBetter ? [values.upperBound, values.lowerBound] : [values.lowerBound, values.upperBound])
        .chartXAxis {
            AxisMarks(values: marks) {
                AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                AxisTick().foregroundStyle(.secondary.opacity(0.4))
                AxisValueLabel(format: format)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.1))
                AxisValueLabel {
                    if let value = mark.as(Double.self) {
                        Text(percent ? (value > 0 ? "+\(number(value, decimals: 0))" : value < 0 ? "−\(number(abs(value), decimals: 0))" : "0") : progressNumber(value, metric: metric))
                    }
                }
            }
        }
        .chartYAxisLabel(percent ? "%" : progressUnit(metric, weightUnit: unit), position: .topLeading)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ChartScrub(proxy: proxy, geometry: geometry, date: $selectedDate)
            }
            if endLabels {
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let origin = geometry[frame].origin
                        ZStack(alignment: .topLeading) {
                            ForEach(lineEnds(proxy, plotted), id: \.id) { end in
                                Text(percent ? percentText(end.value / 100) : progressNumber(end.value, metric: metric)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
                                    .offset(x: origin.x + end.x + 7, y: origin.y + end.y - 7)
                            }
                        }
                    }
                }.allowsHitTesting(false)
            }
        }
        .frame(height: height)
        .accessibilityLabel(title ?? "\(metric.title), \(percent ? "change " : "")by date\(tracks.count > 1 ? ", \(counted(tracks.count, "lift"))" : "")")
        .accessibilityValue(spokenSummary)
    }

    private func bestRule(_ best: Double) -> some ChartContent {
        RuleMark(y: .value("Best", best))
            .foregroundStyle(palette.best)
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [2, 3]))
            .annotation(position: .top, alignment: .trailing, spacing: 2) {
                Text("Best \(progressNumber(best, metric: metric))").font(.caption2).foregroundStyle(palette.best).monospacedDigit()
            }
    }

    private func lineMark(_ point: ProgressChartDatum) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Track", point.trackID.uuidString)
        return LineMark(x: date, y: value, series: track)
            .foregroundStyle(by: track)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.linear)
    }

    private func pointMark(_ point: ProgressChartDatum, selected: Bool) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Track", point.trackID.uuidString)
        let size: CGFloat = selected ? 60 : 22
        return PointMark(x: date, y: value)
            .foregroundStyle(by: track)
            .symbol {
                // A light day is a hollow ring, a regular session a filled dot, both in the track's color.
                let diameter: CGFloat = selected ? 9 : 6
                let color = progressColor(tracks.first { $0.id == point.trackID }?.colorIndex ?? 0, scheme: scheme)
                if point.light {
                    Circle().strokeBorder(color, lineWidth: 1.5).background(Circle().fill(palette.card)).frame(width: diameter + 2, height: diameter + 2)
                } else {
                    Circle().fill(color).frame(width: diameter, height: diameter)
                }
            }
            .symbolSize(size)
    }

    /// Each line's latest regular point in plot coordinates, nudged apart so the labels never overlap.
    private func lineEnds(_ proxy: ChartProxy, _ plotted: [ProgressChartDatum]) -> [(id: String, value: Double, x: CGFloat, y: CGFloat)] {
        var ends = tracks.compactMap { track -> (id: String, value: Double, x: CGFloat, y: CGFloat)? in
            guard let last = plotted.last(where: { $0.trackID == track.id && !$0.light }), let x = proxy.position(forX: last.date), let y = proxy.position(forY: last.value) else { return nil }
            return (last.id, last.value, x, y)
        }.sorted { $0.y < $1.y }
        for index in ends.indices.dropFirst() where ends[index].y - ends[index - 1].y < 14 { ends[index].y = ends[index - 1].y + 14 }
        return ends
    }

    private func selectionRule(_ date: Date) -> some ChartContent {
        let value: PlottableValue<Date> = .value("Selected date", date)
        return RuleMark(x: value)
            .foregroundStyle(Color.secondary.opacity(0.35))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }

    /// One line: its latest value, the best, and the change over the range. Several: each line's latest and change.
    private var spokenSummary: String {
        let word = spokenUnit(metric, unit: unit)
        func value(_ amount: Double) -> String { metric == .pace ? "\(clockText(amount)) \(word)" : "\(progressNumber(amount, metric: metric)) \(word)" }
        func change(_ track: ProgressTrack) -> String? {
            guard let first = track.regularPoints.first, let last = track.regularPoints.last, last.id != first.id else { return nil }
            let difference = last.value - first.value
            guard difference != 0 else { return "no change since \(first.date.formatted(.dateTime.month(.wide).day()))" }
            let share = first.value != 0 && !metric.lowerIsBetter ? ", \(number(abs(difference / first.value * 100), decimals: 0)) percent" : ""
            return "\(difference > 0 ? "up" : "down") \(value(abs(difference)))\(share), since \(first.date.formatted(.dateTime.month(.wide).day()))"
        }
        if tracks.count == 1, let track = tracks.first, let latest = track.regularPoints.last {
            var parts = ["Latest \(value(latest.value)) on \(latest.date.formatted(.dateTime.month(.wide).day()))."]
            if let best { parts.append("Best \(progressNumber(best, metric: metric)).") }
            if let change = change(track) { parts.append(change.prefix(1).uppercased() + change.dropFirst() + ".") }
            return parts.joined(separator: " ")
        }
        return tracks.compactMap { track in
            guard let latest = track.regularPoints.last else { return nil }
            return "\(track.label), \(value(latest.value))\(change(track).map { ", \($0)" } ?? "")."
        }.joined(separator: " ")
    }
}

struct ProgressStatistics: View {
    @Environment(\.palette) private var palette
    let tracks: [ProgressTrack]
    let metric: Metric
    let unit: WeightUnit
    /// The same tracks over all history, for the best and the sessions since it.
    var allTime: [ProgressTrack] = []

    var body: some View {
        if tracks.count == 1, let track = tracks.first {
            HStack(alignment: .top, spacing: 12) {
                stat("Latest", value: format(track.regularPoints.last?.value ?? 0))
                stat(metric == .rpe ? "Peak" : "Best", value: format(best(track)), color: palette.best)
                stat(percentChange(track).map { "Change, \($0)" } ?? "Change", value: track.regularPoints.count > 1 ? format(change(track), signed: true) : "–")
                if metric != .rpe, let since = sinceBest(track) { stat("Since best", value: since == 0 ? "Now" : "\(since)") }
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Track")
                    Text("Latest")
                    Text(metric == .rpe ? "Peak" : "Best")
                    Text("Change")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(tracks) { track in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(track.shortLabel).font(.caption.weight(.medium))
                        Text(format(track.regularPoints.last?.value ?? 0))
                        Text(format(best(track))).foregroundStyle(palette.best)
                        Text(changeText(track))
                    }
                    .font(.subheadline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func full(_ track: ProgressTrack) -> ProgressTrack { allTime.first { $0.id == track.id } ?? track }
    /// Light days are left out, so a deload is never the latest result or the change.
    private func change(_ track: ProgressTrack) -> Double { (track.regularPoints.last?.value ?? 0) - (track.regularPoints.first?.value ?? 0) }
    /// The change as a percentage, for levels (estimate, weight, most reps); amounts and pace have none.
    private func percentChange(_ track: ProgressTrack) -> String? {
        guard track.regularPoints.count > 1, [.estimatedMax, .weight, .topReps].contains(metric), let first = track.regularPoints.first?.value, first > 0 else { return nil }
        return percentText(change(track) / first)
    }
    /// "+15 lb · +8%" for levels; amounts and pace read as a plain difference with their unit.
    private func changeText(_ track: ProgressTrack) -> String {
        guard track.regularPoints.count > 1 else { return "–" }
        let difference = format(change(track), signed: true)
        return percentChange(track).map { "\(difference) · \($0)" } ?? difference
    }
    /// The best in all history; peak RPE stays within the range.
    private func best(_ track: ProgressTrack) -> Double {
        let values = (metric == .rpe ? track : full(track)).regularPoints.map(\.value)
        return (metric.lowerIsBetter ? values.min() : values.max()) ?? 0
    }
    private func sinceBest(_ track: ProgressTrack) -> Int? {
        let source = full(track)
        let points = source.points.map { LiftPoint(id: $0.id, date: $0.date, value: $0.value, light: source.light.contains($0.id)) }
        return TrainingData.sessionsSinceBest(points, lowerIsBetter: metric.lowerIsBetter)
    }
    /// A value with its unit ("216 lb", "12 reps", "5:24 /km"; RPE alone). Pace reads as m:ss, a faster change
    /// shown with a minus sign.
    private func format(_ value: Double, signed: Bool = false) -> String {
        let text = progressNumber(abs(value), metric: metric)
        // Below the precision shown, a change reads as none.
        let shown = text == "0" || text == "0:00" ? text : value < 0 ? "−" + text : signed ? "+" + text : text
        switch metric {
        case .rpe: return shown
        case .pace: return "\(shown) /\(DistanceDisplay.unit.rawValue)"
        default: return "\(shown) \(progressUnit(metric, weightUnit: unit))"
        }
    }
    private func stat(_ title: String, value: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
