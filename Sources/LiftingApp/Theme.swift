import SwiftUI
import LiftingCore
#if os(iOS)
import UIKit
#endif

/// The app's haptics, each with one meaning: a tick for each step of a value, a light tap when a swipe shows its
/// actions or reaches the point where letting go acts, success for a logged set, and a warning only when something
/// is deleted or removed. Silent when Settings turns haptics off.
enum Haptic {
    case step, light, success, warning
    @MainActor func play() {
        #if os(iOS)
        guard AppStore.shared.data.settings.haptics else { return }
        switch self {
        case .step: UISelectionFeedbackGenerator().selectionChanged()
        case .light: UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .success: UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
        #endif
    }
}

private struct UndoOverSheet: ViewModifier {
    @EnvironmentObject private var store: AppStore
    func body(content: Content) -> some View {
        content.overlay(alignment: .bottom) {
            ZStack { if let step = store.undoStep { UndoPill(step: step).padding(.bottom, 12) } }.animation(.snappy, value: store.undoStep)
        }
    }
}

/// The change that can be taken back, as a pill above the bottom edge within reach of a thumb: what happened and
/// Undo, which the whole pill is, and a button that closes it, as a swipe down does.
struct UndoPill: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    let step: UndoStep
    var body: some View {
        HStack(spacing: 0) {
            Button { if store.undoStep == step { store.undo() } } label: {
                HStack(spacing: 10) {
                    Text(step.text).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
                    Label("Undo", systemImage: "arrow.uturn.backward").labelStyle(TightLabelStyle())
                        .font(.subheadline.weight(.semibold)).foregroundStyle(palette.action).fixedSize()
                }.padding(.leading, 18).frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Undo, \(step.text)").accessibilityIdentifier("notice.undo")
            Button(action: close) {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Dismiss undo").accessibilityIdentifier("notice.dismiss")
        }
        .floatingCapsule()
        .floatingShadow(dark: palette.dark)
        .swipeAway(to: .bottom, perform: close)
        .padding(.horizontal, 12).padding(.bottom, 8)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .slideTransition(from: .bottom)
        .id(step.id)
    }
    private func close() { if store.undoStep == step { store.undoStep = nil } }
}

/// Resolved color roles for the current appearance. Each role means one thing everywhere;
/// values come from Settings > Colors, falling back to tuned Apple system colors.
struct Palette: Equatable {
    var colors = ColorTheme()
    var dark = false
    /// Increase Contrast is on, so roles left at their defaults take the increased-contrast ones.
    var increased = false
    /// Custom set types, so badges and titles resolve wherever a set is drawn.
    var setTypes: [CustomSetType] = []
    func setType(_ plan: SetPlan) -> CustomSetType? { plan.customTypeID.flatMap { id in setTypes.first { $0.id == id } } }
    func title(_ plan: SetPlan) -> String { setType(plan).map(\.name) ?? plan.kind.title }
    /// Color for a set's badge: its custom type's color, else its built-in kind's role.
    func color(for plan: SetPlan) -> Color {
        if let type = setType(plan) { return type.color.flatMap(ColorTheme.parse).map { Color(hex: UInt($0)) } ?? technique }
        return kind(plan.kind)
    }
    func color(_ role: ColorRole) -> Color { Color(hex: UInt(colors.hex(role, dark: dark, increased: increased))) }
    var action: Color { color(.action) }
    var completed: Color { color(.completed) }
    var warmup: Color { color(.warmup) }
    var technique: Color { color(.technique) }
    var failure: Color { color(.failure) }
    var rest: Color { color(.rest) }
    var best: Color { color(.best) }
    var background: Color { color(.background) }
    var card: Color { color(.card) }
    var field: Color { color(.field) }
    /// Readable text on a filled role color.
    func on(_ role: ColorRole) -> Color {
        let hex = colors.hex(role, dark: dark, increased: increased)
        let r = Double((hex >> 16) & 255) / 255, g = Double((hex >> 8) & 255) / 255, b = Double(hex & 255) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.6 ? .black : .white
    }
    func kind(_ kind: SetKind) -> Color {
        switch kind { case .warmup: return warmup; case .working: return .secondary; case .failure: return failure; default: return technique }
    }
    /// The glyph on a settings tile filled with a role's color: white, as on the fixed system-colored tiles beside
    /// it, unless the role has been set to a color so light that white would vanish.
    func tileGlyph(_ role: ColorRole) -> Color {
        let hex = colors.hex(role, dark: dark, increased: increased)
        func linear(_ channel: UInt) -> Double {
            let value = Double(channel & 255) / 255
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(UInt(hex) >> 16) + 0.7152 * linear(UInt(hex) >> 8) + 0.0722 * linear(UInt(hex))
        return luminance > 0.7 ? .black : .white
    }
    /// Soft fill behind content that belongs to a role, such as a completed set row.
    func wash(_ role: ColorRole) -> Color { color(role).opacity(dark ? 0.17 : 0.13) }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette() }
extension EnvironmentValues {
    var palette: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
}
extension Color { init(hex: UInt) { self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) } }

extension Font {
    /// Tabular figures for weights, reps, and times. `size` is the size at the default text size; larger text
    /// settings scale it as they scale the text style of that size.
    static func figure(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        #if os(iOS)
        // A text style follows the screen's Dynamic Type setting directly.
        let styles: [CGFloat: Font.TextStyle] = [11: .caption2, 12: .caption, 13: .footnote, 15: .subheadline, 16: .callout, 17: .body, 20: .title3, 22: .title2, 28: .title, 34: .largeTitle]
        if let style = styles[size] { return .system(style, weight: weight).monospacedDigit() }
        // Sizes between styles scale with the nearest style.
        let nearest: [(CGFloat, UIFont.TextStyle)] = [(11, .caption2), (12, .caption1), (13, .footnote), (15, .subheadline), (16, .callout), (17, .body), (20, .title3), (22, .title2), (28, .title1), (34, .largeTitle)]
        let base = nearest.min { abs($0.0 - size) < abs($1.0 - size) }?.1 ?? .body
        return .system(size: UIFontMetrics(forTextStyle: base).scaledValue(for: size), weight: weight).monospacedDigit()
        #else
        return .system(size: size, weight: weight).monospacedDigit()
        #endif
    }
}

/// Corner radius matching the system's inset-grouped lists, so cards and lists read as one family.
var cardRadius: CGFloat {
    if #available(iOS 26.0, macOS 26.0, *) { return 24 }
    return 12
}

struct CardStyle: ViewModifier {
    @Environment(\.palette) var palette
    var padding: CGFloat = 12
    func body(content: Content) -> some View {
        content.padding(padding).background(palette.card, in: RoundedRectangle(cornerRadius: cardRadius, style: .continuous))
    }
}
extension View {
    func card(padding: CGFloat = 12) -> some View { modifier(CardStyle(padding: padding)) }
    /// Keep Finish, Create and Done within reach after a scroll on a short screen.
    @ViewBuilder func keepActionsVisible() -> some View {
        #if os(iOS) && compiler(>=6.4)
        if #available(iOS 27.0, *) {
            self.toolbarMinimizationBehavior(.never, for: .navigationBar)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder func inlineTitle() -> some View {
        #if os(iOS)
        self.navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
    /// Keeps the title for back menus and windows while the screen shows its own editable title.
    func titleInContent(_ title: String) -> some View {
        self.navigationTitle(title).inlineTitle()
            .contentMargins(.top, 0, for: .scrollContent)
            .toolbar { ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) } }
    }
    /// Keeps a scrolling page at a comfortable width on iPad and Mac, centered. No effect on iPhone.
    func readableWidth() -> some View { frame(maxWidth: 700).frame(maxWidth: .infinity) }
    /// Room under a form's last row for the shrunken tab bar (`tabBarRoom`).
    func tabBarClearance() -> some View { contentMargins(.bottom, tabBarRoom, for: .scrollContent) }
    /// The undo pill over a sheet, for a change made on it that has one.
    func undoOverSheet() -> some View { modifier(UndoOverSheet()) }
    func sheetSize() -> some View { self.frame(idealWidth: 480, idealHeight: 700).presentationDetents([.large]) }
}

/// From iOS 26.1 the tab bar shrinks to a button in the bottom corner as a page scrolls, and sits on whatever is
/// under it. This much room after a page's last row lets that row scroll clear of it.
let tabBarRoom: CGFloat = {
    #if os(iOS)
    if #available(iOS 26.1, *) { return 64 }
    #endif
    return 0
}()

/// Grouped form that uses the Background and Cards color roles.
struct ThemedForm<Content: View>: View {
    @Environment(\.palette) var palette
    @ViewBuilder var content: Content
    var body: some View {
        Form {
            Group { content }.listRowBackground(palette.card)
                #if os(macOS)
                .buttonStyle(.borderless)
                #endif
        }
        .scrollContentBackground(.hidden).background(palette.background)
        .storeErrorAlert()
    }
}

/// Settings-style row label: a colored icon tile and a title. Glyphs are white on every tile, so the column of
/// icons reads as one; a role set to a very light color gets a black glyph instead.
struct TileLabel: View {
    /// The tile's width and height.
    static let side: CGFloat = 28
    @Environment(\.palette) private var palette
    let title: String
    let symbol: String
    var color: Color = .gray
    var role: ColorRole? = nil
    var body: some View {
        Label {
            // Color.primary, not .primary: inside a Button the hierarchical style resolves to the tint.
            Text(title).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(role.map(palette.tileGlyph) ?? .white)
                .frame(width: Self.side, height: Self.side).background(role.map(palette.color) ?? color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
    }
}

/// An "Add ..." row inside the list it adds to, in the Action color.
struct AddRow: View {
    let title: String
    var symbol = "plus"
    let action: () -> Void
    @Environment(\.palette) var palette
    var body: some View {
        Button(action: action) { Label(title, systemImage: symbol).foregroundStyle(palette.action) }
    }
}

extension View {
    /// The primary action style: prominent glass on iOS 26 and later, a filled button before that.
    @ViewBuilder func primaryButtonStyle() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.borderedProminent) }
    }
    /// Floating glass capsule on iOS 26 and later, a material capsule before that.
    @ViewBuilder func floatingCapsule() -> some View {
        if #available(iOS 26.0, macOS 26.0, *) { self.glassEffect(.regular, in: Capsule()) }
        else { self.background(.regularMaterial, in: Capsule()).overlay(Capsule().strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)) }
    }
    /// The shadow under what floats over the page: a notice, the undo pill and the rest bar.
    func floatingShadow(dark: Bool) -> some View { shadow(color: .black.opacity(dark ? 0.5 : 0.12), radius: 16, y: 4) }
    /// Slides in from an edge as it fades in, and out the same way; with Reduce Motion on, it only fades.
    func slideTransition(from edge: Edge) -> some View { modifier(SlideTransition(edge: edge)) }
    /// Closes what floats over the page with a swipe toward the edge it came from.
    func swipeAway(to edge: VerticalEdge, perform close: @escaping () -> Void) -> some View { modifier(SwipeAway(edge: edge, close: close)) }
}

/// Follows the finger toward the edge, and closes when let go far enough along or moving fast enough; let go sooner,
/// it springs back. A drag that starts on it moves nothing else: not the buttons it holds, nor the list under it.
private struct SwipeAway: ViewModifier {
    let edge: VerticalEdge
    let close: () -> Void
    @State private var pull: CGFloat = 0
    func body(content: Content) -> some View {
        let held = content.contentShape(Capsule()).offset(y: pull * direction)
        #if os(iOS)
        held.gesture(OwnPan(changed: { pull = max(0, $0.height * direction) }, ended: ended, cancelled: springBack))
        #else
        held.highPriorityGesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { pull = max(0, $0.translation.height * direction) }
            .onEnded { ended($0.translation, $0.velocity) })
        #endif
    }
    /// Let go to close, it leaves from where it is.
    private func ended(_ translation: CGSize, _ velocity: CGSize) {
        let distance = translation.height * direction
        if distance > abs(translation.width), distance >= 24 || velocity.height * direction >= 300 { close() } else { springBack() }
    }
    private func springBack() { withAnimation(.snappy) { pull = 0 } }
    private var direction: CGFloat { edge == .top ? -1 : 1 }
}

private struct SlideTransition: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let edge: Edge
    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity))
    }
}

/// Heading above grouped content on scrolling screens, matching grouped-list section headers.
struct SectionTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.title3.weight(.bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).padding(.top, 8)
    }
}

/// Full-width secondary button on a field-colored background, used for Add Set and Add Exercise.
struct FieldButtonStyle: ButtonStyle {
    @Environment(\.palette) var palette
    @Environment(\.isEnabled) var enabled
    var role: ColorRole = .action
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(palette.color(role))
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(palette.field, in: Capsule())
            .opacity(enabled ? configuration.isPressed ? 0.6 : 1 : 0.4)
            // A 44-point hit area around the 40-point capsule, taking no extra room.
            .padding(.vertical, 2).contentShape(Rectangle()).padding(.vertical, -2)
    }
}

/// Thin capsule progress track.
struct CapsuleProgress: View {
    let value: Double
    @Environment(\.palette) var palette
    private let height: CGFloat = 4
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.field)
                Capsule().fill(palette.color(.completed)).frame(width: max(value > 0 ? height : 0, geo.size.width * min(1, max(0, value))))
            }
        }.frame(height: height).animation(.easeOut(duration: 0.25), value: value).accessibilityHidden(true)
    }
}

/// Small colored set badge: W1, 1, D1, A, M1, F, or a custom type's badge.
struct SetBadge: View {
    let text: String
    let plan: SetPlan
    /// Out of its exercise's superset or circuit: the purple link of a linked exercise, struck through, at the corner.
    var out = false
    @Environment(\.palette) var palette
    var body: some View {
        let plain = plan.kind == .working && plan.customTypeID == nil
        let color = palette.color(for: plan)
        Text(text).font(.footnote.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            .foregroundStyle(plain ? Color.primary : color)
            .frame(minWidth: 26, minHeight: 22).padding(.horizontal, plain ? 0 : 3)
            .background(plain ? Color.clear : color.opacity(palette.dark ? 0.2 : 0.13), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if out {
                    Image(systemName: "link").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.technique)
                        .overlay {
                            // The strike, with a gap of the card's color either side so it reads over the link.
                            ZStack {
                                Capsule().fill(palette.card).frame(width: 3.5, height: 14)
                                Capsule().fill(palette.technique).frame(width: 1.5, height: 14)
                            }.rotationEffect(.degrees(-45))
                        }
                        .padding(2).background(palette.card, in: Circle()).offset(x: 7, y: -7)
                        .transition(.scale.combined(with: .opacity)).accessibilityHidden(true)
                }
            }
            .animation(.snappy, value: out)
    }
}

struct Chip: View {
    let title: String
    var accent = false
    @Environment(\.palette) var palette
    var body: some View {
        Text(title).font(.caption.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 3)
            .foregroundStyle(accent ? palette.action : .primary)
            .background(accent ? palette.wash(.action) : palette.field, in: Capsule())
    }
}

/// A capsule choice: filled in its role's wash and outlined when selected, plain on the card color otherwise.
struct ChipStyle: ButtonStyle {
    let selected: Bool
    var role: ColorRole = .action
    /// Inside a card, unselected chips take the field color so they stand off the card.
    var onCard = false
    @Environment(\.palette) var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(selected ? .semibold : .regular)).lineLimit(1)
            .foregroundStyle(selected ? palette.color(role) : Color.primary)
            .padding(.horizontal, 14).frame(minHeight: 36)
            .background(selected ? palette.wash(role) : onCard ? palette.field : palette.card, in: Capsule())
            .overlay { if selected { Capsule().strokeBorder(palette.color(role), lineWidth: 1.5) } }
            .opacity(configuration.isPressed ? 0.6 : 1).contentShape(Capsule())
    }
}

/// Lays out children in rows, wrapping to a new row when one is full.
struct FlowLayout: Layout {
    private let spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (frame, subview) in zip(arrange(width: bounds.width, subviews: subviews), subviews) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
    private func arrange(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: min(size.width, width), height: size.height)))
            x += size.width + spacing; rowHeight = max(rowHeight, size.height)
        }
        return frames
    }
}

/// Nothing to show yet: a symbol and one line, centered. Compact inside a card.
struct EmptyState: View {
    let symbol: String
    let text: String
    var compact = false
    var body: some View {
        VStack(spacing: 12) { Image(systemName: symbol).font(compact ? .title : .largeTitle); Text(text).font(compact ? .subheadline : .body).multilineTextAlignment(.center) }
            .foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, compact ? 28 : 64)
    }
}

struct MetricTile: View {
    let value: String
    let label: String
    var body: some View { VStack(alignment: .leading, spacing: 2) { Text(value).font(.figure(24)).lineLimit(1).minimumScaleFactor(0.7); Text(label).font(.caption).foregroundStyle(.secondary) }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine) }
}

struct AccentButtonStyle: ButtonStyle {
    @Environment(\.palette) var palette
    @Environment(\.isEnabled) var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).padding(.horizontal, 18).padding(.vertical, 14)
            .foregroundStyle(palette.on(.action))
            .background(palette.action.opacity(enabled ? 1 : 0.35), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.98 : 1).opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// A name can't be blank or longer than 200 characters.
func isValidName(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.count <= 200 }

/// What a note or name field shows against the saved value. Only what was typed since the field last saved or took
/// the saved value is saved, so a change made elsewhere while the field has the keyboard, such as last time's note
/// copied in or an undo, is never written back over by the text the field still showed.
struct TextDraft: Equatable {
    private(set) var text: String
    /// Typed and not saved yet.
    private(set) var typed = false
    /// Text this field saved, until its saved form comes back as the value.
    private var sent: String?
    init(_ value: String) { text = value }
    mutating func type(_ new: String) {
        guard new != text else { return }
        text = new; typed = true
    }
    /// `saved` was saved, by the field or by the store just before it changed the same value.
    mutating func markSaved(_ saved: String) {
        if text == saved { typed = false }
        sent = saved
    }
    /// The saved value is now `value`. With nothing typed and not saved, the field shows it, unless it is the field's
    /// own text coming back, perhaps without the spaces around a name, which leaves what is being typed alone. Typing
    /// not saved yet stays, and is what the field saves.
    mutating func savedChanged(to value: String) {
        let own = sent.map { value == $0 || value == $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? false
        sent = nil
        if !typed && !own { text = value }
    }
}

/// A text field for a saved note or name. Typing stays in the field and is saved after a short pause, when
/// editing ends, when the field leaves the screen, and when the app leaves the foreground, so a keystroke never
/// revalidates and saves the whole library. Text not saved yet is also held by the store, which saves it before
/// a workout ends: Save Workout can be tapped while the finish sheet's name is still being typed.
struct DeferredTextField: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var phase
    let title: String
    let value: String
    var axis: Axis = .horizontal
    /// Text that may be saved. Anything else is kept in the field while typing and replaced by the saved
    /// value when editing ends.
    var accepts: (String) -> Bool = { _ in true }
    /// Takes the keyboard as soon as it appears, for a line that turns into a field when held.
    var startsFocused = false
    /// Takes the keyboard each time this changes, for a tap that lands on something drawn over the field.
    var focus = 0
    var focusChanged: (Bool) -> Void = { _ in }
    let save: (String) -> Void
    @State private var draft = TextDraft("")
    @State private var pending: Task<Void, Never>?
    @State private var key = UUID().uuidString
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: Binding(get: { draft.text }, set: { draft.type($0) }), axis: axis).focused($focused)
            .onAppear {
                draft = TextDraft(value)
                if startsFocused { DispatchQueue.main.async { focused = true } }
            }
            .onChange(of: focus) { _, _ in focused = true }
            .onChange(of: draft.text) { _, _ in schedule() }
            // A change made elsewhere, such as a sync, an undo, or a note copied in, shows unless typing is waiting to be saved.
            .onChange(of: value) { _, saved in draft.savedChanged(to: saved) }
            .onChange(of: focused) { _, active in
                focusChanged(active)
                guard !active else { return }
                commit()
                if !accepts(draft.text) { draft = TextDraft(value) }
            }
            .onChange(of: phase) { _, now in
                guard now != .active else { return }
                commit()
                // The app's own flush may already have run; this save has to finish before suspension too.
                try? store.saver?.flush()
            }
            .onDisappear { commit() }
            .onSubmit { focused = false }
    }
    private func schedule() {
        pending?.cancel(); pending = nil
        guard draft.typed, accepts(draft.text) else { store.releaseText(key); return }
        let text = draft.text, held = $draft
        store.holdText(key) { [save] in save(text); held.wrappedValue.markSaved(text) }
        pending = Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled else { return }
            pending = nil
            store.releaseText(key)
            // The store may have saved it already, before a change of its own such as last time's note copied in.
            guard draft.typed, draft.text == text else { return }
            save(text); draft.markSaved(text)
        }
    }
    private func commit() {
        pending?.cancel(); pending = nil
        store.releaseText(key)
        if draft.typed, accepts(draft.text) { save(draft.text); draft.markSaved(draft.text) }
    }
}

/// A note pinned to a day's plan or to a day, in a workout: one grey line under a pin. A tap or a hold turns the
/// line into a field, in place; when the keyboard leaves, the undo pill offers the text it had before. The line
/// takes its own taps: one that found nothing here would go to the nearest button, last time's note above it. On a
/// plan's note, a tap on the pin unpins it.
struct PinnedNote: View {
    @EnvironmentObject private var store: AppStore
    let text: String
    /// True while the line is a field. The owner keeps showing it then, also once its text has been cleared.
    @Binding var editing: Bool
    var identifier = ""
    /// What the line is, for VoiceOver, the field, and the undo pill: "Pinned note" or "Day note".
    var name = "Pinned note"
    /// The saved text now, read when editing ends.
    let read: () -> String
    var focusChanged: (Bool) -> Void = { _ in }
    /// A tap on the pin turns the note back into today's note. Nil where there is no today's note to take it.
    var unpin: (() -> Void)? = nil
    let save: (String) -> Void
    @State private var original = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            pin
            if editing {
                DeferredTextField(title: name, value: text, axis: .vertical, startsFocused: true, focusChanged: { active in
                    focusChanged(active)
                    if !active { finish() }
                }, save: save).lineLimit(1...6)
            } else {
                Text(text).frame(maxWidth: .infinity, minHeight: 30, alignment: .leading).contentShape(Rectangle())
                    .onTapGesture(perform: edit)
                    .longPress("Edit \(name)", perform: edit)
                    .accessibilityLabel("\(name): \(text)").accessibilityAddTraits(.isButton).accessibilityIdentifier(identifier)
                    .accessibilityActions { if let unpin { Button("Unpin Note", action: unpin) } }
            }
        }.font(.footnote).foregroundStyle(.secondary)
            // A card closed over the field saves it; opened again, it shows the line.
            .onDisappear { if editing { editing = false } }
    }
    /// The pin takes a tap in a 44-point square that ends where the text begins, so the line keeps all of its own
    /// taps and its layout. The square reaches into the card's margin and the gaps above and below the line.
    @ViewBuilder private var pin: some View {
        let icon = Image(systemName: "pin.fill").font(.caption).accessibilityHidden(true)
        if let unpin, !editing {
            icon.overlay(alignment: .trailing) {
                Color.clear.frame(width: 44, height: 44).contentShape(Rectangle()).offset(x: 6).onTapGesture(perform: unpin)
            }
        } else { icon }
    }
    private func edit() { original = read(); withAnimation(.snappy(duration: 0.25)) { editing = true } }
    /// The field saves what is left in it as the keyboard goes, so the comparison waits for that.
    private func finish() {
        DispatchQueue.main.async {
            editing = false
            let before = original, after = read()
            guard after != before else { return }
            // An edit made elsewhere since, such as in the day editor, stays, and the undo puts nothing back.
            store.offerUndo("Edited \(name.lowercased())", workout: true) {
                if read() == after { save(before) }
                return true
            }
        }
    }
}

/// A screen's name shown as its large title. Tap it to rename; the name is saved without the spaces around it, as a
/// new one is.
struct EditableTitle: View {
    var name: String
    var onSave: (String) -> Void
    var body: some View {
        Section {
            DeferredTextField(title: "Name", value: name, accepts: isValidName) { onSave($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                .font(.largeTitle.bold()).submitLabel(.done)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                .accessibilityLabel("Name").accessibilityIdentifier("title.name")
        }
    }
}

/// Shows the store's error in one alert, from the screen in front. Every screen that can present one registers
/// as it appears; only the last to appear presents, so an error shows once and over any open sheet, never
/// again behind it once the sheet closes.
struct StoreErrorAlert: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Environment(\.isEnabled) private var enabled
    @State private var token = UUID()
    func body(content: Content) -> some View {
        // Read the message with the current screen's enabled state. The OS
        // captures whether alert buttons are enabled when it presents them.
        let message = enabled && store.errorPresenters.last == token ? store.error : nil
        content
            .onAppear { store.presentsErrors(token, true) }
            .onDisappear { store.presentsErrors(token, false) }
            .alert("Could not complete action", isPresented: Binding(get: { message != nil }, set: { shown in
                if !shown, store.error == message { store.error = nil }
            })) {
                Button("OK") {}
            } message: { Text(message ?? "") }
    }
}
extension View {
    func storeErrorAlert() -> some View { modifier(StoreErrorAlert()) }
}

extension View {
    @ViewBuilder func compactMenu() -> some View {
        #if os(macOS)
        self.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize(horizontal: true, vertical: false)
        #else
        self.menuIndicator(.hidden)
        #endif
    }
}
