import SwiftUI

/// How Progress > Cardio draws distance: the figures over the bars (Off), or a running track that holds them.
/// Chosen in Settings and kept on the device.
enum CardioTrackStyle: String, CaseIterable, Identifiable {
    case off, split, lap, lanes
    static let key = "cardio.track"
    static let standard = CardioTrackStyle.lap
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: return "Off"
        case .split: return "Split"
        case .lap: return "Lap"
        case .lanes: return "Lanes"
        }
    }
}

/// One cardio exercise on the track.
struct CardioTrackPart: Identifiable {
    let id: UUID
    let name: String
    let color: Color
    /// Its distance in the period the figure is of, in the unit shown.
    let value: Double
    /// Its own average a week or month.
    let average: Double
    /// The value as it reads: "5 mi".
    let figure: String
    /// The average as it reads: "4.1 mi a week".
    let averageFigure: String
}

/// A running track with the figures in its infield. Split lays each exercise's share round one lap, as the Muscles
/// ring does with areas: its share of the average week, or of the week picked on the chart. Lap lays each
/// exercise's distance in the week end to end against the average, so a full lap is an average week. Lanes gives
/// each exercise a lane that fills against its own average. Everything is drawn from the finish line at the end of
/// the bottom straight, counter-clockwise, as a race is run.
///
/// A tap on an exercise's part chooses it, a tap on the chosen one clears it, and a tap in the infield returns a
/// picked week to the latest.
struct CardioTrack<Middle: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let style: CardioTrackStyle
    /// In track order: the most distance over the range first, so parts keep their places while a week is picked.
    let parts: [CardioTrackPart]
    let chosen: UUID?
    /// The average a week or month of what the figure is of, which is one lap in Lap.
    let average: Double
    /// Whether a week or month is picked on the chart.
    let picked: Bool
    /// Whether there is more than one exercise to choose between.
    let choosable: Bool
    let choose: (UUID) -> Void
    let clear: () -> Void
    @ViewBuilder let middle: () -> Middle
    /// How much of the lap has been drawn in from the finish line, and then of a second lap.
    @State private var drawn = 0.0
    @State private var secondLap = 0.0

    /// What one exercise covers: a stretch of one lane, in laps from the finish line. Past one lap it carries on
    /// over the first, a shade deeper.
    private struct Piece: Identifiable {
        let part: CardioTrackPart
        let lane: Int
        let from: Double
        let to: Double
        let faded: Bool
        var id: UUID { part.id }
        var shown: Bool { to - from > 0.0005 }
    }

    /// Lanes shows at most three exercises, the chosen one always among them.
    private var laned: [CardioTrackPart] {
        let top = Array(parts.prefix(3))
        guard let chosen, !top.contains(where: { $0.id == chosen }), let part = parts.first(where: { $0.id == chosen }) else { return top }
        return Array(top.prefix(2)) + [part]
    }
    private var laneCount: Int { style == .lanes ? max(1, laned.count) : 1 }

    private var pieces: [Piece] {
        switch style {
        case .off: return []
        case .lanes:
            return laned.enumerated().map { lane, part in
                Piece(part: part, lane: lane, from: 0, to: min(2, laps(part.value, of: part.average)), faded: chosen != nil && chosen != part.id)
            }
        case .split, .lap:
            let amount = { (part: CardioTrackPart) in style == .split && !picked ? part.average : part.value }
            let total = parts.reduce(0) { $0 + amount($1) }
            let lap = style == .split ? total : average > 0 ? average : total
            var reach = 0.0
            return parts.map { part in
                let from = min(2, laps(reach, of: lap))
                reach += amount(part)
                let to = min(2, laps(reach, of: lap))
                guard style == .lap, let chosen else { return Piece(part: part, lane: 0, from: from, to: to, faded: chosen != nil && chosen != part.id) }
                // One exercise alone runs against its own average, from the line; the others close up where they began.
                return part.id == chosen ? Piece(part: part, lane: 0, from: 0, to: min(2, laps(part.value, of: average > 0 ? average : part.value)), faded: false)
                    : Piece(part: part, lane: 0, from: from, to: from, faded: false)
            }
        }
    }

    private func laps(_ value: Double, of lap: Double) -> Double {
        lap > 0 ? value / lap : value > 0 ? 1 : 0
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let band = min(32, size.height * 0.18)
            let track = TrackGeometry(size: size)
            let lane = band / CGFloat(laneCount)
            let pieces = self.pieces
            ZStack {
                surface(band: band)
                // The colors, drawn in from the finish line.
                ZStack {
                    ForEach(pieces) { piece in stroke(piece, lap: 0, band: band, lane: lane, length: track.length(inset: band / 2)) }
                }
                .mask { TrackLane(inset: band / 2, from: 0, to: drawn).stroke(style: StrokeStyle(lineWidth: band + 2)) }
                ZStack {
                    ForEach(pieces) { piece in stroke(piece, lap: 1, band: band, lane: lane, length: track.length(inset: band / 2)) }
                }
                .mask { TrackLane(inset: band / 2, from: 0, to: secondLap).stroke(style: StrokeStyle(lineWidth: band + 2)) }
                markings(band: band)
            }
            .accessibilityHidden(true)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in tap(location, track: track, band: band, lane: lane, pieces: pieces) }
            .overlay {
                // Larger text sizes shrink to stay inside the infield, clear of its rounded ends.
                let infield = size.height / 2 - band
                middle().multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: max(0, size.width - size.height + infield), maxHeight: max(0, 2 * infield - 8))
                    .accessibilityElement(children: .combine).accessibilityIdentifier("cardio.track.figure")
                    .allowsHitTesting(false)
            }
            .overlay { buttons(pieces, track: track, band: band, lane: lane) }
        }
        .aspectRatio(1.9, contentMode: .fit)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cardio.track")
        .onAppear(perform: drawIn)
    }

    /// The bare track: a faint surface in every lane.
    private func surface(band: CGFloat) -> some View {
        TrackLane(inset: band / 2, from: 0, to: 1).stroke(Color.primary.opacity(0.07), style: StrokeStyle(lineWidth: band, lineJoin: .round))
    }

    /// Lane lines and the finish line, in the card's color so they read on the surface and on the colors alike.
    private func markings(band: CGFloat) -> some View {
        // Split and Lap mark out four lanes on the one band; Lanes marks its own.
        let count = style == .lanes ? laneCount : 4
        let width = band / CGFloat(count)
        return ZStack {
            ForEach(1..<count, id: \.self) { index in
                TrackLane(inset: width * CGFloat(index), from: 0, to: 1).stroke(palette.card.opacity(0.9), style: StrokeStyle(lineWidth: 1, lineJoin: .round))
            }
            FinishLine(band: band).stroke(palette.card, style: StrokeStyle(lineWidth: 2.5))
        }
    }

    /// One piece's stretch on the given lap: the first, or the second over it.
    @ViewBuilder private func stroke(_ piece: Piece, lap: Int, band: CGFloat, lane: CGFloat, length: CGFloat) -> some View {
        let lap = Double(lap)
        // Split and Lap leave a small gap between neighbours, as the Muscles ring does.
        let gap = style == .lanes ? 0 : Double(1.2 / max(length, 1))
        let from = min(max(piece.from - lap, 0), 1), to = min(max(piece.to - lap, 0), 1)
        let start = from + (from > 0 ? gap : 0), end = max(start, to - gap)
        TrackLane(inset: center(of: piece.lane, band: band, lane: lane), from: start, to: end)
            .stroke(piece.part.color, style: StrokeStyle(lineWidth: style == .lanes ? lane : band, lineJoin: .round))
            .brightness(lap > 0 ? -0.18 : 0)
            .opacity(piece.faded ? 0.3 : 1)
    }

    /// How far a lane's middle lies in from the outer edge. The first lane is the inside one, as on a real track.
    private func center(of index: Int, band: CGFloat, lane: CGFloat) -> CGFloat {
        style == .lanes ? band - (CGFloat(index) + 0.5) * lane : band / 2
    }

    /// The exercise under a tap: in Lanes by the lane it falls in, otherwise by how far round the lap it is.
    private func tap(_ location: CGPoint, track: TrackGeometry, band: CGFloat, lane: CGFloat, pieces: [Piece]) {
        let depth = track.depth(location)
        if depth > band + 6 { clear(); return }
        guard choosable, depth >= -8 else { return }
        let hit: Piece?
        if style == .lanes {
            let index = min(max(Int((band - depth) / lane), 0), pieces.count - 1)
            hit = pieces.indices.contains(index) ? pieces[index] : nil
        } else {
            let round = track.fraction(location, inset: band / 2)
            // The second lap lies over the first, so it is found first.
            hit = pieces.first { $0.shown && $0.from <= round + 1 && round + 1 <= $0.to }
                ?? pieces.first { $0.shown && $0.from <= round && round <= $0.to }
        }
        guard let hit else { return }
        Haptic.step.play()
        choose(hit.part.id)
    }

    /// Each exercise on the track as a button for VoiceOver and UI tests, sitting on its own stretch of the track.
    /// A touch passes through to the track below, which finds the exercise from where it lands.
    private func buttons(_ pieces: [Piece], track: TrackGeometry, band: CGFloat, lane: CGFloat) -> some View {
        ZStack {
            ForEach(pieces.filter { style == .lanes || $0.shown }) { piece in
                let inset = center(of: piece.lane, band: band, lane: lane)
                // Lanes sit on the top straight; a stretch of the lap at its middle.
                let point = style == .lanes ? track.point(0.4, inset: inset) : track.point((piece.from + min(piece.to, piece.from + 1)) / 2, inset: inset)
                let isChosen = chosen == piece.part.id
                Color.clear
                    .frame(width: 44, height: style == .lanes ? lane : 44)
                    .position(point)
                    .accessibilityElement()
                    .accessibilityLabel("\(piece.part.name), \(style == .split && !picked ? piece.part.averageFigure : piece.part.figure)")
                    .accessibilityValue(style == .lanes ? "average \(piece.part.averageFigure)" : "")
                    .accessibilityAddTraits(choosable ? (isChosen ? [.isButton, .isSelected] : .isButton) : [])
                    .accessibilityHint(choosable ? (isChosen ? "Shows all cardio" : "Shows only \(piece.part.name)") : "")
                    .accessibilityAction { if choosable { choose(piece.part.id) } }
                    .accessibilityIdentifier("cardio.track.\(piece.part.name)")
                    .allowsHitTesting(false)
            }
        }
    }

    private func drawIn() {
        guard !reduceMotion else { drawn = 1; secondLap = 1; return }
        drawn = 0; secondLap = 0
        withAnimation(.easeInOut(duration: 0.9)) { drawn = 1 }
        withAnimation(.easeOut(duration: 0.6).delay(0.9)) { secondLap = 1 }
    }
}

/// A stadium in a rectangle: two straights joined by two half circles, the ends' radius half the height. A
/// distance round it is measured from the finish line at the end of the bottom straight, counter-clockwise.
struct TrackGeometry {
    let size: CGSize
    private var radius: CGFloat { size.height / 2 }
    private var straight: CGFloat { max(0, size.width - size.height) }
    private var left: CGFloat { radius }
    private var right: CGFloat { size.width - radius }

    /// One lap, at a depth in from the outer edge.
    func length(inset: CGFloat) -> CGFloat { 2 * straight + 2 * .pi * max(radius - inset, 0) }

    /// The point a fraction of a lap round, at a depth in from the outer edge.
    func point(_ fraction: Double, inset: CGFloat) -> CGPoint {
        let r = max(radius - inset, 0), bend = .pi * r
        var s = CGFloat(fraction - fraction.rounded(.down)) * length(inset: inset)
        if s < bend { let angle = .pi / 2 - s / max(r, 0.001); return CGPoint(x: right + r * cos(angle), y: radius + r * sin(angle)) }
        s -= bend
        if s < straight { return CGPoint(x: right - s, y: radius - r) }
        s -= straight
        if s < bend { let angle = -.pi / 2 - s / max(r, 0.001); return CGPoint(x: left + r * cos(angle), y: radius + r * sin(angle)) }
        s -= bend
        return CGPoint(x: left + min(s, straight), y: radius + r)
    }

    /// How far a point lies in from the outer edge; past the band it is in the infield.
    func depth(_ p: CGPoint) -> CGFloat {
        if p.x >= left && p.x <= right { return min(p.y, size.height - p.y) }
        let center = CGPoint(x: p.x > right ? right : left, y: radius)
        return radius - hypot(p.x - center.x, p.y - center.y)
    }

    /// How far round the lap a point is, at a depth in from the outer edge.
    func fraction(_ p: CGPoint, inset: CGFloat) -> Double {
        let r = max(radius - inset, 0.001), bend = .pi * r
        let s: CGFloat
        if p.x >= left && p.x <= right {
            s = p.y < radius ? bend + (right - p.x) : 2 * bend + straight + (p.x - left)
        } else if p.x > right {
            s = (.pi / 2 - atan2(p.y - radius, p.x - right)) * r
        } else {
            var angle = atan2(p.y - radius, p.x - left)
            if angle > 0 { angle -= 2 * .pi }
            s = bend + straight + (-.pi / 2 - angle) * r
        }
        return Double(s / length(inset: inset))
    }
}

/// A stretch of one lane, from one fraction of a lap to another, drawn as a line along the lane's middle.
struct TrackLane: Shape {
    var inset: CGFloat
    var from: Double
    var to: Double
    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(from, to) }
        set { from = newValue.first; to = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard to - from > 0.0001 else { return path }
        let track = TrackGeometry(size: rect.size)
        // A point every two points along the lane, so a part's length on screen is its share of the lap.
        let steps = max(2, Int((Double(track.length(inset: inset)) * (to - from) / 2).rounded(.up)))
        path.move(to: track.point(from, inset: inset))
        for step in 1...steps { path.addLine(to: track.point(from + (to - from) * Double(step) / Double(steps), inset: inset)) }
        if to - from >= 0.9999 { path.closeSubpath() }
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// The finish line across every lane at the end of the bottom straight.
private struct FinishLine: Shape {
    let band: CGFloat
    func path(in rect: CGRect) -> Path {
        let track = TrackGeometry(size: rect.size)
        var path = Path()
        path.move(to: track.point(0, inset: 0))
        path.addLine(to: track.point(0, inset: band))
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
