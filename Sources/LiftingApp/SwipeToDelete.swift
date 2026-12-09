import SwiftUI
import LiftingCore

/// An action a swipe reveals beside a row.
struct SwipeAction {
    /// The action as VoiceOver names it, "Swap Bench press".
    let title: String
    let symbol: String
    /// The word under the icon. Every action a swipe right reveals has one, so nothing on that side is unnamed.
    var label: String? = nil
    var role: ColorRole = .action
    /// Drawn in grey, as Train's Skip is: skipping and restoring belong to no color role.
    var neutral = false
    let run: () -> Void
}

/// Swipe actions for rows that live inside cards rather than a List: set rows and exercise headers.
/// A swipe left reveals Delete, and swiping on past it deletes. A swipe right reveals the row's named actions.
struct SwipeToDelete<Content: View>: View {
    @Environment(\.palette) private var palette
    var deleteLabel = "Delete set"
    var secondary: SwipeAction? = nil
    /// Delete slides in over the row's trailing side and the row stays put, so its name stays readable.
    var covers = false
    /// Called when a swipe shows the actions or acts.
    var used: (() -> Void)? = nil
    /// Actions a swipe right reveals, each named on the strip.
    var leading: [SwipeAction] = []
    /// A swipe right carried on past the strip runs the first of `leading`.
    var leadingCommits = false
    /// False where a swipe must stop at Delete and wait for a tap, as on a logged set.
    var fullSwipe = true
    /// Given, the row slides open and shut once, to each side it has, to show its swipes are there, then calls this.
    var lesson: (() -> Void)? = nil
    let action: () -> Void
    @ViewBuilder let content: Content
    @State private var offset: CGFloat = 0
    @State private var origin: CGFloat = 0
    @State private var axis: Axis?
    @State private var width: CGFloat = 320
    /// True while the swipe is past the point where letting go acts.
    @State private var armed = false
    /// True while the lesson moves the row. The row still takes touches then.
    @State private var teaching = false
    private let slot: CGFloat = 76
    /// Where the row rests with its actions showing, and how far a swipe must go to act outright.
    private var open: CGFloat { secondary == nil ? slot : slot * 2 }
    private var full: CGFloat { max(open + 44, min(220, width * 0.6)) }
    private var leadingOpen: CGFloat { slot * CGFloat(leading.count) }
    /// A thumb's reach on any phone: with three actions the strip is nearly the row's width, so the point of no
    /// return never lies past about three quarters of the row.
    private var leadingFull: CGFloat { max(min(leadingOpen + 44, width * 0.72), min(220, width * 0.6)) }

    var body: some View {
        content
            .disabled(axis == .horizontal || (offset != 0 && !teaching))
            .overlay { if offset != 0, !teaching { Color.clear.contentShape(Rectangle()).onTapGesture { close() } } }
            // Swiped right, the row always moves, so its name is never covered.
            .offset(x: covers && offset < 0 ? 0 : offset)
            .background(alignment: .trailing) { if !covers { trailingStrip } }
            .background(alignment: .leading) { leadingStrip }
            .overlay(alignment: .trailing) { if covers { trailingStrip } }
            .clipShape(RoundedRectangle(cornerRadius: 9))
            .background { GeometryReader { proxy in Color.clear.onAppear { width = proxy.size.width }.onChange(of: proxy.size.width) { width = $1 } } }
            .modifier(HorizontalSwipe(begins: { rightward in !rightward || offset < 0 || !leading.isEmpty }, changed: { _, translation in changed(translation) }, ended: ended))
            .accessibilityAction(named: deleteLabel, action)
            .modifier(SwipeAccessibilityActions(actions: leading + (secondary.map { [$0] } ?? [])))
            .task(id: lesson != nil) { await teach() }
    }

    /// Delete, and the second action beside it when there is one. The strip is as wide as the swipe so far and
    /// keeps to the row's edge, so it follows the row out.
    @ViewBuilder private var trailingStrip: some View {
        if offset < 0 {
            let reveal = -offset
            // Past the full-swipe point Delete takes the whole strip, showing what letting go will do.
            let side = fullSwipe && reveal >= full ? 0 : min(slot, reveal / 2)
            HStack(spacing: 0) {
                if let secondary, side > 0 {
                    Button { close(); secondary.run() } label: { face(secondary, width: side) }.buttonStyle(.plain).accessibilityLabel(secondary.title)
                }
                Button(role: .destructive, action: remove) {
                    Image(systemName: "trash.fill").foregroundStyle(.white)
                        .frame(width: max(slot, reveal - (secondary == nil ? 0 : side))).frame(maxHeight: .infinity)
                        .background(Color.red)
                }.buttonStyle(.plain).accessibilityLabel(deleteLabel)
            }
            .frame(width: reveal, alignment: .leading).clipped()
            .animation(.snappy(duration: 0.2), value: armed)
        }
    }

    /// The named actions a swipe right reveals, the first at the outer edge. Past the full-swipe point the first
    /// takes the whole strip.
    @ViewBuilder private var leadingStrip: some View {
        if offset > 0, !leading.isEmpty {
            let all = leadingCommits && offset >= leadingFull
            HStack(spacing: 0) {
                ForEach(Array(leading.enumerated()), id: \.offset) { index, item in
                    let width = all ? (index == 0 ? offset : 0) : max(slot, offset / CGFloat(leading.count))
                    if width > 0 {
                        Button { close(); item.run() } label: { face(item, width: width) }.buttonStyle(.plain).accessibilityLabel(item.title)
                    }
                }
            }
            .frame(width: offset, alignment: .trailing).clipped()
            .animation(.snappy(duration: 0.2), value: armed)
        }
    }

    private func face(_ item: SwipeAction, width: CGFloat) -> some View {
        VStack(spacing: 2) {
            Image(systemName: item.symbol).font(.system(size: 16, weight: .semibold))
            if let label = item.label { Text(label).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .foregroundStyle(item.neutral ? Color.white : palette.on(item.role)).padding(.horizontal, 4)
        .frame(width: width).frame(maxHeight: .infinity).background(item.neutral ? Color.gray : palette.color(item.role))
    }

    /// The first direction decides, so a scroll never nudges the row sideways.
    private func changed(_ translation: CGSize) {
        if axis == nil {
            let x = abs(translation.width), y = abs(translation.height)
            if x > y * 1.5 { axis = .horizontal }
            else if y > x * 1.5 { axis = .vertical }
        }
        guard axis == .horizontal else { return }
        teaching = false
        let raw = origin + translation.width
        // A side that will not act on a longer swipe gives a little past its strip and no more.
        let low = fullSwipe ? -width : -open, high = leading.isEmpty ? 0 : leadingCommits ? width : leadingOpen
        let give: CGFloat = 0.2
        offset = raw < low ? low + (raw - low) * give : raw > high ? high + (leading.isEmpty ? 0 : (raw - high) * give) : raw
        let ready = (fullSwipe && -offset >= full) || (leadingCommits && offset >= leadingFull)
        if ready != armed {
            armed = ready
            if ready { Haptic.light.play() }
        }
    }
    private func ended() {
        defer { axis = nil; armed = false }
        guard axis == .horizontal else { return }
        if offset < 0 {
            if fullSwipe, -offset >= full { used?(); remove(); return }
            settle(offset < -38 ? -open : 0)
        } else if offset > 0 {
            if leadingCommits, offset >= leadingFull, let first = leading.first { used?(); close(); first.run(); return }
            settle(offset > 38 ? leadingOpen : 0)
        } else { origin = 0 }
    }
    /// Comes to rest open or shut. Opening from shut is felt.
    private func settle(_ rest: CGFloat) {
        if rest != 0 {
            used?()
            if origin == 0 { Haptic.light.play() }
        }
        withAnimation(.snappy) { offset = rest; origin = rest }
    }

    private func close() { withAnimation(.snappy) { offset = 0; origin = 0 } }
    private func remove() {
        Haptic.warning.play()
        withAnimation(.snappy) { action(); offset = 0; origin = 0 }
    }

    /// Shows the swipes by motion: the row slides open to each side it has, far enough to read what is there, and
    /// shuts. A finger on the row ends it.
    private func teach() async {
        guard let lesson else { return }
        do {
            try await Task.sleep(for: .milliseconds(900))
            guard offset == 0, axis == nil else { return }
            teaching = true
            Haptic.light.play()
            withAnimation(.snappy(duration: 0.4)) { offset = -slot }
            try await Task.sleep(for: .milliseconds(800))
            if !leading.isEmpty, teaching {
                withAnimation(.snappy(duration: 0.5)) { offset = leadingOpen }
                try await Task.sleep(for: .milliseconds(900))
            }
            if teaching { close(); teaching = false }
            lesson()
        } catch {
            if teaching { teaching = false; offset = 0; origin = 0 }
        }
    }
}

private struct SwipeAccessibilityActions: ViewModifier {
    let actions: [SwipeAction]
    func body(content: Content) -> some View {
        if actions.isEmpty { content } else {
            content.accessibilityActions { ForEach(Array(actions.enumerated()), id: \.offset) { _, action in Button(action.title, action: action.run) } }
        }
    }
}

/// A sideways drag, reported as the finger's location and how far it has moved. On iOS 18 and later it is a UIKit
/// pan that only begins when the finger moves more sideways than up or down, so a vertical swipe goes to the scroll
/// view untouched. SwiftUI's DragGesture ran alongside the scroll view and made swipes that started on a set row
/// or a chart stutter or stall.
struct HorizontalSwipe: ViewModifier {
    /// Whether a swipe to that side has anything to do. One that has not never begins, and a swipe right that
    /// starts at the screen's leading edge never does, so a pushed screen's back swipe is left alone.
    var begins: ((_ rightward: Bool) -> Bool)? = nil
    let changed: (_ location: CGPoint, _ translation: CGSize) -> Void
    let ended: () -> Void
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18, *) { content.gesture(SidewaysPan(begins: begins, changed: changed, ended: ended)) } else { dragGesture(content) }
        #else
        dragGesture(content)
        #endif
    }
    private func dragGesture(_ content: Content) -> some View {
        content.simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { changed($0.location, $0.translation) }
            .onEnded { _ in ended() })
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let begins: ((Bool) -> Bool)?
    let changed: (CGPoint, CGSize) -> Void
    let ended: () -> Void
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var begins: ((Bool) -> Bool)?
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            guard abs(velocity.x) > abs(velocity.y) * 1.5 else { return false }
            guard let begins else { return true }
            let rightward = velocity.x > 0
            if rightward, pan.location(in: nil).x < 28 { return false }
            return begins(rightward)
        }
        /// The scroll view decides after this pan does; both wait for the same movement, so scrolling isn't delayed.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        context.coordinator.begins = begins
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed:
            let translation = recognizer.translation(in: recognizer.view)
            changed(context.converter.localLocation, CGSize(width: translation.x, height: translation.y))
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}
#endif
