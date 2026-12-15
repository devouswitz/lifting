import SwiftUI
import Charts
import LiftingCore

/// A plan an exercise was logged with, named as its plan picker names it.
struct ProgressPlan: Identifiable {
    let id: UUID
    let label: String
}

struct ProgressTrack: Identifiable {
    let id: UUID
    let label: String
    let colorIndex: Int
    let points: [ProgressPoint]
    /// Deloads and light days: plotted, but off the line and out of the statistics.
    var light: Set<UUID> = []
    /// The points the statistics read. A range holding only light days reads those rather than zero.
    var regularPoints: [ProgressPoint] {
        let regular = points.filter { !light.contains($0.id) }
        return regular.isEmpty ? points : regular
    }
    var data: [ProgressChartDatum] {
        points.map { ProgressChartDatum(id: "\(id.uuidString)-\($0.id.uuidString)", sessionID: $0.id, trackID: id, date: $0.date, value: $0.value, light: light.contains($0.id)) }
    }
}

struct ProgressChartDatum: Identifiable {
    let id: String
    let sessionID: UUID
    let trackID: UUID
    let date: Date
    let value: Double
    let light: Bool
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
    /// Metrics drawn as bars: amounts per session (volume, time, distance) rather than levels that carry over.
    var barMetrics: Set<Metric> = []
    var emptyText = "No logged values in this range."
    @State private var selectedDate: Date?
    private var bars: Bool { barMetrics.contains(metric) }
    private var endLabels: Bool { labelsLineEnds && !bars && tracks.count <= 4 }

    private var data: [ProgressChartDatum] { tracks.flatMap(\.data) }
    private var selectedPoints: [ProgressChartDatum] {
        guard let selectedDate, let nearest = data.min(by: {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }) else { return [] }
        return data.filter { $0.sessionID == nearest.sessionID }
    }
    private var dateDomain: ClosedRange<Date> {
        let dates = data.map(\.date)
        let first = dates.min() ?? .now
        let last = dates.max() ?? first
        let padding = max(last.timeIntervalSince(first) * 0.025, 43_200)
        // Room after the last point for the end labels.
        let trailing = endLabels ? max(last.timeIntervalSince(first) * 0.14, 86_400 * 2) : padding
        return first.addingTimeInterval(-padding)...last.addingTimeInterval(trailing)
    }
    private var valueDomain: ClosedRange<Double> {
        if metric == .rpe { return 0...10 }
        let values = data.map(\.value)
        if bars { return 0...max((values.max() ?? 1) * 1.1, 1) }
        let low = values.min() ?? 0
        let high = values.max() ?? 1
        // A body weight ratio moves in hundredths, so it takes its room in hundredths too.
        let ratio = metric == .bodyWeightRatio
        let padding = max((high - low) * 0.15, max(abs(high) * 0.05, ratio ? 0.05 : 1))
        // Assisted bodyweight loads go below zero.
        return (low < 0 ? low - padding : max(0, low - padding))...(ratio ? high + padding : max(high + padding, 1))
    }
    private var domainLength: TimeInterval { dateDomain.upperBound.timeIntervalSince(dateDomain.lowerBound) }
    /// Times of day only when every point falls within one day; otherwise days, or months once past a year.
    private var sameDay: Bool {
        let dates = data.map(\.date)
        guard let first = dates.min(), let last = dates.max(), last > first else { return false }
        return last.timeIntervalSince(first) < 86_400
    }
    private var dateFormat: Date.FormatStyle {
        if sameDay { return .dateTime.hour().minute() }
        return axisDateFormat(span: domainLength)
    }
    /// A chart only a few days wide gets one mark a day, so no date is labelled twice.
    private var dateMarks: AxisMarkValues { !sameDay && domainLength < 6 * 86_400 ? .stride(by: .day) : .automatic(desiredCount: 4) }

    var body: some View {
        let plotted = data
        let selection = selectedPoints
        if plotted.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "chart.xyaxis.line").font(.largeTitle)
                Text(emptyText).font(.subheadline).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .frame(height: height)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                plot(plotted, selection: selection)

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
                                Text("Light day").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let first = selection.first {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(first.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                            .font(.caption).foregroundStyle(.secondary)
                        ForEach(selection) { point in
                            if let track = tracks.first(where: { $0.id == point.trackID }) {
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Circle().fill(progressColor(track.colorIndex, scheme: scheme)).frame(width: 7, height: 7)
                                    Text(point.light ? "\(track.label), light day" : track.label).font(.subheadline)
                                    Spacer()
                                    Text(progressValue(point.value, metric: metric, unit: unit)).font(.subheadline.weight(.semibold)).monospacedDigit()
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(palette.field, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityIdentifier("progress.selection")
                }
            }
            // A selection belongs to the lines it was made on.
            .onChange(of: metric) { _, _ in selectedDate = nil }
            .onChange(of: tracks.map(\.id)) { _, _ in selectedDate = nil }
        }
    }

    private func plot(_ plotted: [ProgressChartDatum], selection: [ProgressChartDatum]) -> some View {
        let selectedIDs = Set(selection.map(\.id))
        let domain: [String] = tracks.map { $0.id.uuidString }
        let colors: [Color] = tracks.map { progressColor($0.colorIndex, scheme: scheme) }
        return Chart {
            ForEach(plotted) { point in
                if bars {
                    barMark(point)
                } else {
                    if !point.light { lineMark(point) }
                    pointMark(point, selected: selectedIDs.contains(point.id))
                }
            }
            if let point = selection.first { selectionRule(point.date) }
        }
        .chartForegroundStyleScale(domain: domain, range: colors)
        .chartLegend(.hidden)
        .chartXScale(domain: dateDomain)
        .chartYScale(domain: metric.lowerIsBetter ? [valueDomain.upperBound, valueDomain.lowerBound] : [valueDomain.lowerBound, valueDomain.upperBound])
        .chartXAxis {
            AxisMarks(values: dateMarks) {
                AxisGridLine().foregroundStyle(.primary.opacity(0.06))
                AxisTick().foregroundStyle(.secondary.opacity(0.4))
                AxisValueLabel(format: dateFormat)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { mark in
                AxisGridLine().foregroundStyle(.primary.opacity(0.1))
                AxisValueLabel { if let value = mark.as(Double.self) { Text(metric == .pace ? clockText(value) : metric == .volume ? axisFigure(value, metric: metric) : number(value, decimals: metric == .bodyWeightRatio ? 2 : 1)) } }
            }
        }
        .chartYAxisLabel(progressUnit(metric, weightUnit: unit), position: .topLeading)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                ChartScrub(proxy: proxy, geometry: geometry, date: $selectedDate)
            }
            if endLabels {
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let origin = geometry[frame].origin
                        ZStack(alignment: .topLeading) {
                            ForEach(lineEnds(proxy), id: \.id) { end in
                                Text([.weight, .volume, .estimatedMax].contains(metric) ? measureFigure(end.value, metric: metric) : number(end.value, decimals: metric == .bodyWeightRatio ? 2 : 1)).font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary).fixedSize().contentTransition(.numericText())
                                    .offset(x: origin.x + end.x + 7, y: origin.y + end.y - 7)
                            }
                        }
                    }
                }.allowsHitTesting(false)
            }
        }
        // The height is fixed, so past the largest standard text size the axis labels would run into each other.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(height: height)
        .accessibilityLabel("\(metricTitle(metric)) by date")
    }

    /// Each line's latest regular point in plot coordinates, nudged apart so the labels never overlap.
    private func lineEnds(_ proxy: ChartProxy) -> [(id: String, value: Double, x: CGFloat, y: CGFloat)] {
        var ends = tracks.compactMap { track -> (id: String, value: Double, x: CGFloat, y: CGFloat)? in
            guard let last = track.data.last(where: { !$0.light }), let x = proxy.position(forX: last.date), let y = proxy.position(forY: last.value) else { return nil }
            return (last.id, last.value, x, y)
        }.sorted { $0.y < $1.y }
        for index in ends.indices.dropFirst() where ends[index].y - ends[index - 1].y < 14 { ends[index].y = ends[index - 1].y + 14 }
        return ends
    }

    private func lineMark(_ point: ProgressChartDatum) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Series", point.trackID.uuidString)
        return LineMark(x: date, y: value, series: track)
            .foregroundStyle(by: track)
            .lineStyle(StrokeStyle(lineWidth: 2))
            .interpolationMethod(.linear)
    }

    private func pointMark(_ point: ProgressChartDatum, selected: Bool) -> some ChartContent {
        let date: PlottableValue<Date> = .value("Date", point.date)
        let value: PlottableValue<Double> = .value(metric.title, point.value)
        let track: PlottableValue<String> = .value("Series", point.trackID.uuidString)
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

    private func barMark(_ point: ProgressChartDatum) -> some ChartContent {
        BarMark(x: .value("Date", point.date, unit: .day), y: .value(metric.title, point.value), width: .fixed(tracks.count > 1 ? 6 : 10))
            .foregroundStyle(by: .value("Series", point.trackID.uuidString))
            .opacity(point.light ? 0.35 : 1)
            .cornerRadius(3)
    }

    private func selectionRule(_ date: Date) -> some ChartContent {
        let value: PlottableValue<Date> = .value("Selected date", date)
        return RuleMark(x: value)
            .foregroundStyle(Color.secondary.opacity(0.35))
            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
    }
}

struct ProgressStatistics: View {
    @Environment(\.palette) private var palette
    let tracks: [ProgressTrack]
    let metric: Metric

    var body: some View {
        if tracks.count == 1, let track = tracks.first {
            HStack(alignment: .top, spacing: 12) {
                stat("Latest", value: track.regularPoints.last?.value ?? 0)
                stat(metric == .rpe ? "Peak" : "Best", value: best(track), color: palette.best)
                stat("Change", value: change(track), signed: true)
            }
        } else {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    Text("Plan")
                    Text("Latest")
                    Text(metric == .rpe ? "Peak" : "Best")
                    Text("Change")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(tracks) { track in
                    GridRow(alignment: .firstTextBaseline) {
                        Text(track.label).font(.caption.weight(.medium))
                        Text(format(track.regularPoints.last?.value ?? 0))
                        Text(format(best(track))).foregroundStyle(palette.best)
                        Text(format(change(track), signed: true))
                    }
                    .font(.subheadline).monospacedDigit().contentTransition(.numericText())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Light days are left out, so a deload is never the latest result or the change.
    private func change(_ track: ProgressTrack) -> Double { (track.regularPoints.last?.value ?? 0) - (track.regularPoints.first?.value ?? 0) }
    private func best(_ track: ProgressTrack) -> Double {
        let values = track.regularPoints.map(\.value)
        return (metric.lowerIsBetter ? values.min() : values.max()) ?? 0
    }
    /// Pace reads as m:ss, a faster change shown with a minus sign.
    private func format(_ value: Double, signed: Bool = false) -> String {
        guard metric == .pace else {
            let decimals = metric == .weight ? NumericEntry.decimalPlaces(for: value) : metric == .distance ? 2 : 1
            return signed && value > 0 ? "+\(number(value, decimals: decimals))" : number(value, decimals: decimals)
        }
        let text = clockText(abs(value))
        return signed ? (value > 0 ? "+\(text)" : value < 0 ? "−\(text)" : text) : text
    }
    private func stat(_ title: String, value: Double, signed: Bool = false, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(format(value, signed: signed)).font(.title3.weight(.semibold)).monospacedDigit().foregroundStyle(color).contentTransition(.numericText())
                .minimumScaleFactor(0.75).lineLimit(1)
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Six chart colors in a fixed order, checked to stay distinct for color-blind readers in light and dark mode.
/// A line keeps its color by slot, so hiding one lift never repaints another.
func progressColor(_ index: Int, scheme: ColorScheme) -> Color {
    let light: [UInt] = [0x2A78D6, 0xEB6834, 0x1BAF7A, 0xEDA100, 0xE87BA4, 0x6250D6]
    let dark: [UInt] = [0x3987E5, 0xD95926, 0x199E70, 0xC98500, 0xD55181, 0x9085E9]
    return Color(hex: (scheme == .dark ? dark : light)[index % light.count])
}

/// A metric's name in the menus: "Top weight", "Reps".
func metricTitle(_ metric: Metric) -> String { metric == .reps ? "Reps" : metric.title }

func progressUnit(_ metric: Metric, weightUnit: WeightUnit) -> String {
    switch metric {
    case .weight, .volume, .estimatedMax: return weightUnit.rawValue
    case .reps, .topReps: return "reps"
    case .duration: return "min"
    case .distance: return DistanceDisplay.unit.rawValue
    case .pace: return "min/\(DistanceDisplay.unit.rawValue)"
    case .rpe: return "RPE"
    case .bodyWeightRatio: return "× body weight"
    }
}

private func progressValue(_ value: Double, metric: Metric, unit: WeightUnit) -> String {
    // Weights, volume and estimates read as One Lift at a Time shows them: "12,400 lb", "235 lb".
    if metric == .weight || metric == .volume || metric == .estimatedMax { return measureText(value, metric: metric, unit: unit) }
    return metric == .pace ? "\(clockText(value)) /\(DistanceDisplay.unit.rawValue)"
        : metric == .bodyWeightRatio ? "\(number(value, decimals: 2))×" : "\(metric == .reps || metric == .topReps ? repsText(value) : number(value)) \(progressUnit(metric, weightUnit: unit))"
}

/// A core point value in the units shown: weights in the weight unit, distance in the distance unit,
/// pace in seconds per distance unit.
func displayed(_ value: Double, metric: Metric, unit: WeightUnit) -> Double {
    switch metric {
    case .weight, .volume, .estimatedMax: return unit.display(value)
    case .distance: return DistanceDisplay.value(value * 1000)
    case .pace: return value * DistanceDisplay.unit.meters / 1000
    default: return value
    }
}

/// A week or a month as the Muscles and Cardio charts name it: "This week so far", "Week of Nov 22", or "November 2026".
func periodCaption(start: Date, inProgress: Bool, monthly: Bool) -> String {
    if inProgress { return monthly ? "This month so far" : "This week so far" }
    return monthly ? start.formatted(.dateTime.month(.wide).year()) : "Week of \(start.formatted(.dateTime.month(.abbreviated).day()))"
}

/// Date labels on a chart: days, or months with the year once the span passes a year, so "Mar 2025" never
/// reads as a day.
func axisDateFormat(span: TimeInterval) -> Date.FormatStyle {
    span > 366 * 86_400 ? .dateTime.month(.abbreviated).year() : .dateTime.month(.abbreviated).day()
}

/// The date axis under a chart with a bar a week or a month, given each bar's start. A month's bar spans the month,
/// so its label goes under the middle of the bar rather than at the month's start, where Swift Charts puts a date.
/// Up to four months are each labelled; past that, every second, third and so on.
@AxisContentBuilder func periodAxis(_ starts: [Date], monthly: Bool) -> some AxisContent {
    let span = (starts.last ?? .now).timeIntervalSince(starts.first ?? .now)
    if monthly {
        let step = max(1, (starts.count + 3) / 4)
        let middles = stride(from: 0, to: starts.count, by: step)
            .compactMap { Calendar.current.dateInterval(of: .month, for: starts[$0]) }
            .map { $0.start + $0.duration / 2 }
        AxisMarks(values: middles) { AxisValueLabel(format: span <= 366 * 86_400 ? .dateTime.month(.abbreviated) : axisDateFormat(span: span), anchor: .top) }
    } else {
        AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: axisDateFormat(span: span)) }
    }
}
