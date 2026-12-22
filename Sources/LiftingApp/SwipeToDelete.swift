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
/// Each action is a rounded tile a little apart from the row and the others. Past the point where letting go acts,
/// the action that will run grows over the others, which fold away, and its icon keeps to the row's edge.
struct SwipeToDelete<Content: View>: View {
    @Environment(\.palette) private var palette
    @Environment(\.scenePhase) private var scenePhase
    var deleteLabel = "Delete set"
    /// Delete slides in over the row's trailing side and the row stays put, so its name stays readable.
    var covers = false
    /// Called when a swipe shows the actions or acts, or VoiceOver runs one of them.
    var used: (() -> Void)? = nil
    /// Actions a swipe right reveals, each named on the strip.
    var leading: [SwipeAction] = []
    /// A swipe right carried on past the strip runs the first of `leading`.
    var leadingCommits = false
    /// False where a swipe must stop at Delete and wait for a tap, as on a logged set.
    var fullSwipe = true
    /// Given, each available swipe is hinted once at the edge of the row.
    var lesson: (() -> Void)? = nil
    /// Delete. A row without it only swipes right.
    var action: (() -> Void)? = nil
    @ViewBuilder let content: Content
    @State private var offset: CGFloat = 0
    @State private var origin: CGFloat = 0
    @State private var axis: Axis?
    @State private var width: CGFloat = 320
    /// True while the swipe is past the point where letting go acts.
    @State private var armed = false
    @State private var hint: Edge?
    /// A tile's width at rest, and so where the row rests with Delete showing.
    private let slot: CGFloat = 76
    /// The space between tiles, and between the tiles and the row.
    private let gap: CGFloat = 4
    /// How far a swipe left must go to delete outright.
    private var full: CGFloat { max(slot + 44, min(220, width * 0.65), -origin + 96) }
    private var leadingOpen: CGFloat { slot * CGFloat(leading.count) }
    /// A thumb's reach on any phone: with three actions the strip is nearly the row's width, so the point of no
    /// return never lies past about three quarters of the row.
    private var leadingFull: CGFloat { max(min(leadingOpen + 44, width * 0.72), min(220, width * 0.65), origin + 96) }

    var body: some View {
        content
            .disabled(axis == .horizontal || offset != 0)
            .overlay { if offset != 0 { Color.clear.contentShape(Rectangle()).onTapGesture { close() } } }
            // Swiped right, the row always moves, so its name is never covered.
            .offset(x: covers && offset < 0 ? 0 : offset)
            .background(alignment: .trailing) { if !covers { trailingStrip } }
            .background(alignment: .leading) { leadingStrip }
            .overlay(alignment: .trailing) { if covers { trailingStrip } }
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
            .overlay(alignment: .trailing) { if hint == .trailing { cue(left: true) } }
            .overlay(alignment: .leading) { if hint == .leading { cue(left: false) } }
            .background { GeometryReader { proxy in Color.clear.onAppear { width = proxy.size.width }.onChange(of: proxy.size.width) { width = $1 } } }
            // A swipe begins only toward a side with something on it, or to shut a side that is open.
            .modifier(HorizontalSwipe(begins: { rightward in rightward ? offset < 0 || !leading.isEmpty : offset > 0 || action != nil },
                                      changed: { _, translation in changed(translation) }, ended: ended, cancelled: cancel))
            .modifier(DeleteAccessibilityAction(label: deleteLabel, used: used, action: action))
            .modifier(SwipeAccessibilityActions(actions: leading, used: used))
            // A system alert over the app, such as the one asking to allow notifications on the first workout, makes the
            // scene inactive: the lesson waits for it, and one it interrupts is not counted and plays again.
            .task(id: lesson != nil && scenePhase == .active) { await teach() }
    }

    /// Delete. The strip is as wide as the swipe so far and keeps to the row's edge, so it follows the row out.
    /// Over a row that stays put it sits on the card's color.
    @ViewBuilder private var trailingStrip: some View {
        if offset < 0, action != nil {
            let reveal = -offset
            // Past the full-swipe point the icon keeps to the row's edge, showing what letting go will do.
            let all = fullSwipe && reveal >= full
            Button(role: .destructive, action: remove) {
                tile(.red, foreground: .white, symbol: "trash.fill", label: nil, width: max(0, reveal - gap), alignment: all ? .leading : .center)
            }.buttonStyle(.plain).accessibilityLabel(deleteLabel)
            .padding(.leading, gap)
            .frame(width: reveal, alignment: .trailing)
            .background(covers ? palette.card : .clear)
            .clipped()
            .allowsHitTesting(axis == nil && origin < 0)
            .animation(.snappy(duration: 0.22), value: all)
        }
    }

    /// The named actions a swipe right reveals, the first at the outer edge. Past the full-swipe point the first
    /// takes the whole strip and the others fold away under it.
    @ViewBuilder private var leadingStrip: some View {
        if offset > 0, !leading.isEmpty {
            let all = leadingCommits && offset >= leadingFull
            let count = CGFloat(leading.count)
            // The tiles share what the swipe has opened, so they grow with it; at rest each is a slot wide.
            let each = max(0, (offset - gap * count) / count)
            HStack(spacing: 0) {
                ForEach(Array(leading.enumerated()), id: \.offset) { index, item in
                    let width = all ? (index == 0 ? max(0, offset - gap) : 0) : each
                    Button { close(); item.run() } label: {
                        tile(item.neutral ? Color.gray : palette.color(item.role), foreground: item.neutral ? .white : palette.on(item.role),
                             symbol: item.symbol, label: item.label, width: width, alignment: all ? .trailing : .center)
                    }.buttonStyle(.plain).accessibilityLabel(item.title)
                    .padding(.trailing, width > 0 ? gap : 0)
                }
            }
            .frame(width: offset, alignment: .trailing).clipped()
            .allowsHitTesting(axis == nil && origin > 0)
            .animation(.snappy(duration: 0.22), value: all)
        }
    }

    /// One action: a rounded tile in the action's color with its icon and name. Narrowing to nothing, it fades.
    private func tile(_ color: Color, foreground: Color, symbol: String, label: String?, width: CGFloat, alignment: Alignment) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
            if let label { Text(label).font(.system(size: 11, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 8)
        .frame(width: width, alignment: alignment)
        .frame(maxHeight: .infinity)
        .background(color, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .opacity(min(1, width / 28))
    }

    /// The first direction decides, so a scroll never nudges the row sideways.
    private func changed(_ translation: CGSize) {
        if axis == nil, let decided = dragAxis(translation) { axis = decided }
        guard axis == .horizontal else { return }
        hint = nil
        // A swipe back closes the open side. Overshooting must never run the opposite action.
        var raw = origin + translation.width
        if origin < 0 { raw = min(0, raw) }
        if origin > 0 { raw = max(0, raw) }
        // A side that will not act on a longer swipe gives a little past its strip and no more.
        let low = action == nil ? 0 : fullSwipe ? -width : -slot, high = leading.isEmpty ? 0 : leadingCommits ? width : leadingOpen
        let give: CGFloat = 0.2
        offset = raw < low ? low + (action == nil ? 0 : (raw - low) * give) : raw > high ? high + (leading.isEmpty ? 0 : (raw - high) * give) : raw
        let ready = (action != nil && fullSwipe && -offset >= full) || (leadingCommits && offset >= leadingFull)
        if ready != armed {
            armed = ready
            if ready { Haptic.light.play() }
        }
    }
    private func cancel() {
        guard axis != nil else { return }
        axis = nil
        armed = false
        withAnimation(.snappy) { offset = origin }
    }
    private func ended() {
        defer { axis = nil; armed = false }
        guard axis == .horizontal else { return }
        if offset < 0 {
            if action != nil, fullSwipe, -offset >= full { used?(); remove(); return }
            settle(offset < (origin < 0 ? origin + 38 : -38) ? -slot : 0)
        } else if offset > 0 {
            if leadingCommits, offset >= leadingFull, let first = leading.first { used?(); close(); first.run(); return }
            settle(offset > (origin > 0 ? origin - 38 : 38) ? leadingOpen : 0)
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
        guard let action else { return }
        Haptic.warning.play()
        withAnimation(.snappy) { action(); offset = 0; origin = 0 }
    }

    /// Only the cue moves, in the card's margin. Moving the row itself put Reps or even Delete
    /// under a finger already heading for Weight during the first workout.
    private func cue(left: Bool) -> some View {
        Image(systemName: left ? "chevron.compact.left" : "chevron.compact.right")
            .font(.body.weight(.semibold))
            .foregroundStyle(left ? Color.red : palette.action)
            .frame(width: 14)
            .offset(x: left ? 14 : -14)
            .transition(.offset(x: left ? 5 : -5).combined(with: .opacity))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func teach() async {
        guard let lesson, scenePhase == .active else { return }
        do {
            try await Task.sleep(for: .milliseconds(900))
            guard offset == 0, axis == nil, scenePhase == .active else { return }
            if action != nil {
                withAnimation(.snappy) { hint = .trailing }
                try await Task.sleep(for: .milliseconds(650))
                guard hint != nil else { return }
            }
            if !leading.isEmpty {
                withAnimation(.snappy) { hint = .leading }
                try await Task.sleep(for: .milliseconds(650))
                guard hint != nil else { return }
            }
            withAnimation(.snappy) { hint = nil }
            lesson()
        } catch {
            hint = nil
        }
    }
}

private struct DeleteAccessibilityAction: ViewModifier {
    let label: String
    let used: (() -> Void)?
    let action: (() -> Void)?
    func body(content: Content) -> some View {
        if let action { content.accessibilityAction(named: label) { used?(); action() } } else { content }
    }
}

private struct SwipeAccessibilityActions: ViewModifier {
    let actions: [SwipeAction]
    let used: (() -> Void)?
    func body(content: Content) -> some View {
        if actions.isEmpty { content } else {
            content.accessibilityActions { ForEach(Array(actions.enumerated()), id: \.offset) { _, action in Button(action.title) { used?(); action.run() } } }
        }
    }
}

/// The way a drag is going once it has moved half again as far along one axis as along the other; nil until then.
/// A row or card that slides sideways keeps the first answer, so a scroll never nudges it.
func dragAxis(_ translation: CGSize) -> Axis? {
    let x = abs(translation.width), y = abs(translation.height)
    return x > y * 1.5 ? .horizontal : y > x * 1.5 ? .vertical : nil
}

/// True for a touch that starts in the strip along the bottom of the window kept for the system's home flick, the
/// window's bottom safe-area inset: no sideways swipe begins there, so going home or to another app never skips,
/// duplicates, or deletes a set. A window with no inset, as on a phone with a Home button, has no strip.
func startsAtHomeEdge(y: CGFloat, windowHeight: CGFloat, bottomInset: CGFloat) -> Bool {
    bottomInset > 0 && y >= windowHeight - bottomInset
}

/// A sideways drag, reported as the finger's location and how far it has moved. On iOS it is a UIKit
/// pan that only begins when the finger moves more sideways than up or down, so a vertical swipe goes to the scroll
/// view untouched. SwiftUI's DragGesture ran alongside the scroll view and made swipes that started on a set row
/// or a chart stutter or stall.
struct HorizontalSwipe: ViewModifier {
    /// Whether a swipe to that side has anything to do. One that has not never begins, and a swipe right that
    /// starts at the screen's leading edge never does, so a pushed screen's back swipe is left alone. None begins
    /// from the home-flick strip at the bottom (`startsAtHomeEdge`).
    var begins: ((_ rightward: Bool) -> Bool)? = nil
    /// Stepping needs the whole stroke. Rows start moving only once the pan is recognized.
    var fromTouchDown = false
    let changed: (_ location: CGPoint, _ translation: CGSize) -> Void
    let ended: () -> Void
    var cancelled: () -> Void = {}
    func body(content: Content) -> some View {
        #if os(iOS)
        content.gesture(SidewaysPan(begins: begins, fromTouchDown: fromTouchDown, changed: changed, ended: ended, cancelled: cancelled))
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
/// UIKit resets translation when the pan begins. The movement it discards varies by
/// device and finger speed. Measure steps in the window, from the actual first touch.
private final class StepPan: UIPanGestureRecognizer {
    private var start: CGPoint?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if start == nil { start = touches.first?.location(in: nil) }
    }
    override func reset() {
        super.reset()
        start = nil
    }
    var movement: CGPoint {
        guard let start else { return translation(in: nil) }
        let current = location(in: nil)
        return CGPoint(x: current.x - start.x, y: current.y - start.y)
    }
}

private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let begins: ((Bool) -> Bool)?
    let fromTouchDown: Bool
    let changed: (CGPoint, CGSize) -> Void
    let ended: () -> Void
    let cancelled: () -> Void
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var begins: ((Bool) -> Bool)?
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            // Decide from the path since touch-down. A noisy velocity sample can steal a vertical scroll.
            let travel = pan.translation(in: nil)
            guard abs(travel.x) > abs(travel.y) * 1.5 else { return false }
            guard let begins else { return true }
            let rightward = travel.x > 0
            if rightward, pan.location(in: nil).x - travel.x < 28 { return false }
            return begins(rightward)
        }
        /// A touch that starts in the home-flick strip never reaches the pan.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard let window = touch.window else { return true }
            return !startsAtHomeEdge(y: touch.location(in: window).y, windowHeight: window.bounds.height, bottomInset: window.safeAreaInsets.bottom)
        }
        /// The scroll view decides after this pan does; both wait for the same movement, so scrolling isn't delayed.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = fromTouchDown ? StepPan() : UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        context.coordinator.begins = begins
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) { context.coordinator.begins = begins }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed, .ended:
            let translation = (recognizer as? StepPan)?.movement ?? recognizer.translation(in: recognizer.view)
            changed(context.converter.localLocation, CGSize(width: translation.x, height: translation.y))
            if recognizer.state == .ended { ended() }
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}

/// A drag that belongs to the view it starts on: a scroll view under or around that view waits for it to fail, so it
/// never scrolls along.
struct OwnPan: UIGestureRecognizerRepresentable {
    let changed: (_ translation: CGSize) -> Void
    let ended: (_ translation: CGSize, _ velocity: CGSize) -> Void
    let cancelled: () -> Void
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other.view is UIScrollView
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.maximumNumberOfTouches = 1
        recognizer.delegate = context.coordinator
        return recognizer
    }
    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let moved = recognizer.translation(in: nil), speed = recognizer.velocity(in: nil)
        let translation = CGSize(width: moved.x, height: moved.y)
        switch recognizer.state {
        case .began, .changed: changed(translation)
        case .ended: ended(translation, CGSize(width: speed.x, height: speed.y))
        case .cancelled, .failed: cancelled()
        default: break
        }
    }
}
#endif
