import SwiftUI
import LiftingCore

/// What the Sets and Volume sheet covers: a program's days, opened at the top or at one of them; a day of its own;
/// or the workout in progress.
enum PlanSummarySource: Identifiable, Hashable {
    case program(UUID, at: UUID?)
    case day(UUID)
    case workout
    var id: Self { self }
}

/// Each day's sets per muscle, by area as Progress > Muscles lists them, and its volume at the weights a workout
/// started now would load (`TrainingData.plannedWork`). A program's days follow their total, in the program's order;
/// the workout in progress counts its sets done as logged and the rest as planned.
struct PlanSummarySheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The Muscles screen's switch, so both count a secondary muscle alike.
    @AppStorage("muscles.secondary") private var secondary = false
    /// Areas folded to their own row, each as its card's id and the area's name, joined by newlines; kept on the device.
    @AppStorage("planSummary.folded") private var foldedSaved = ""
    /// The same, as state, so a fold animates its rows rather than putting them in place.
    @State private var foldedNow = UserDefaults.standard.string(forKey: "planSummary.folded") ?? ""
    let source: PlanSummarySource
    /// The widest name in any card's first column, so every card's bars start at one edge.
    @State private var nameWidth: CGFloat = 0

    /// A day, the program's total, or the workout.
    private struct Card: Identifiable {
        let id: String
        /// Nil for the sheet's one card, which the sheet's title names.
        let title: String?
        /// The name its rows' identifiers carry: the day's name, "total", or "workout".
        let key: String
        let work: PlannedWork
        var isTotal: Bool { id == "total" }
    }

    private var unit: WeightUnit { store.data.settings.unit }

    private var cards: [Card] {
        let data = store.data
        switch source {
        case .program(let id, _):
            let days = data.plannedDays(program: id)
            var cards = days.map { Card(id: $0.id.uuidString, title: $0.name, key: $0.name, work: $0.work) }
            if days.count > 1 { cards.insert(Card(id: "total", title: "All Days", key: "total", work: days.reduce(PlannedWork()) { $0 + $1.work }), at: 0) }
            return cards
        case .day(let id):
            return data.plannedWork(day: id).map { [Card(id: id.uuidString, title: nil, key: data.routine(id)?.name ?? "day", work: $0)] } ?? []
        case .workout:
            return data.activeSession.map { [Card(id: "workout", title: nil, key: "workout", work: data.plannedWork(session: $0))] } ?? []
        }
    }

    private var title: String {
        switch source {
        case .program(let id, _): return store.data.program(id)?.name ?? "Program"
        case .day(let id): return store.data.routine(id)?.name ?? "Day"
        case .workout: return store.data.activeSession?.name ?? "Workout"
        }
    }

    var body: some View {
        let cards = self.cards
        let placement = store.data.settings.muscleAreaMap
        // A full line is a card's largest area, so each muscle's line is a part of its area's. Days share one scale, so
        // a line compares from day to day; the total has its own.
        let dayScale = cards.filter { !$0.isTotal }.flatMap { $0.work.areas(placement, includeSecondary: secondary) }.map(\.sets).max() ?? 1
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Include secondary muscles (½ set)", isOn: $secondary.animation(.smooth(duration: 0.3)))
                            .font(.subheadline).padding(.horizontal, 16).padding(.vertical, 12).card(padding: 0)
                            .accessibilityIdentifier("planSummary.secondary")
                        ForEach(cards) { card in
                            let areas = card.work.areas(placement, includeSecondary: secondary)
                            let scale = card.isTotal ? areas.map(\.sets).max() ?? 1 : dayScale
                            cardView(card, areas: areas, scale: max(scale, 0.0001)).id(card.id)
                        }
                    }
                    .padding(16).readableWidth()
                    .onPreferenceChange(NameWidthKey.self) { nameWidth = $0 }
                }
                .background(palette.background)
                .onAppear {
                    guard case .program(_, let day?) = source else { return }
                    proxy.scrollTo(day.uuidString, anchor: .top)
                }
            }
            .navigationTitle(title).inlineTitle()
            .toolbar { ToolbarItem(placement: .confirmationAction) { DoneButton().accessibilityIdentifier("planSummary.done") } }
        }
    }

    // MARK: A card

    private var folded: Set<String> { Set(foldedNow.split(separator: "\n").map(String.init)) }
    private func foldKey(_ card: Card, _ area: String) -> String { "\(card.id)|\(area)" }
    private func isOpen(_ card: Card, _ area: PlannedArea) -> Bool { !folded.contains(foldKey(card, area.name)) }
    private func toggleFold(_ card: Card, _ area: String) {
        var names = folded
        let key = foldKey(card, area)
        if names.contains(key) { names.remove(key) } else { names.insert(key) }
        let saved = names.sorted().joined(separator: "\n")
        withAnimation(.smooth(duration: 0.3)) { foldedNow = saved }
        foldedSaved = saved
    }
    /// The muscles' rows as they fold away under their area and come back from under it.
    private var rowTransition: AnyTransition { reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -10)) }

    private func cardView(_ card: Card, areas: [PlannedArea], scale: Double) -> some View {
        let sets = card.work.sets(includeSecondary: secondary)
        let figures = areas.isEmpty ? "No strength sets" : ([setsText(sets)] + [card.work.volume.map(volumeText)].compactMap { $0 }).joined(separator: " · ")
        // The sheet's one card leads with its figures; a day under its name has them in grey.
        let leads = card.title == nil && !areas.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                if let title = card.title { Text(title).font(.title3.weight(.semibold)) }
                Text(figures).font(leads ? .title3.weight(.semibold) : .subheadline)
                    .foregroundStyle(leads ? .primary : .secondary).monospacedDigit()
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card.title ?? title)
            .accessibilityValue(figures)
            .accessibilityIdentifier("planSummary.\(card.key)")
            if !areas.isEmpty {
                if typeSize.isAccessibilitySize { stacked(areas, card: card, scale: scale) } else { grid(areas, card: card, scale: scale) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card(padding: 16)
    }

    /// Name, bar, and sets on one line, the bars lined up in one column. Each area has a line of its own over its
    /// muscles' lines; one that opens into muscles folds them away with a tap. An area that is one muscle of its own name, such
    /// as Chest, is one row, as on the Muscles screen.
    private func grid(_ areas: [PlannedArea], card: Card, scale: Double) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(areas) { area in
                let color = areaColor(area.name)
                if area.isOneMuscle {
                    GridRow {
                        nameCell(areaName(area.name, color: color)).modifier(Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).\(area.name)"))
                        bar(area.sets, scale: scale, color: color)
                        figure(area.sets, strong: true)
                        Color.clear.frame(width: chevronWidth, height: 1).accessibilityHidden(true)
                    }
                } else {
                    let open = isOpen(card, area)
                    GridRow {
                        nameCell(areaName(area.name, color: color))
                            .modifier(Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).area.\(area.name)",
                                             fold: open ? "Folds its muscles" : "Shows its muscles") { toggleFold(card, area.name) })
                        bar(area.sets, scale: scale, color: color)
                            .contentShape(Rectangle()).onTapGesture { toggleFold(card, area.name) }
                        figure(area.sets, strong: true)
                            .contentShape(Rectangle()).onTapGesture { toggleFold(card, area.name) }
                        chevron(open: open, card: card, area: area.name)
                    }
                    if open {
                        ForEach(area.muscles) { muscle in
                            GridRow {
                                nameCell(Text(muscle.name).font(.subheadline).padding(.leading, 18))
                                    .modifier(Spoken(name: muscle.name, sets: muscle.sets, id: "planSummary.\(card.key).\(muscle.name)"))
                                bar(muscle.sets, scale: scale, color: color)
                                figure(muscle.sets, strong: false)
                            }
                            .transition(rowTransition)
                        }
                    }
                }
            }
        }
    }

    /// At the largest text sizes each row is its name and sets over a bar the width of the card.
    private func stacked(_ areas: [PlannedArea], card: Card, scale: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(areas) { area in
                let color = areaColor(area.name)
                let open = area.isOneMuscle || isOpen(card, area)
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            areaName(area.name, color: color)
                            Spacer(minLength: 8)
                            figure(area.sets, strong: true)
                            if !area.isOneMuscle {
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                    .rotationEffect(.degrees(open ? 90 : 0)).accessibilityHidden(true)
                            }
                        }
                        bar(area.sets, scale: scale, color: color).padding(.leading, 18)
                    }
                    .contentShape(Rectangle())
                    .modifier(area.isOneMuscle
                              ? Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).\(area.name)")
                              : Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).area.\(area.name)",
                                       fold: open ? "Folds its muscles" : "Shows its muscles") { toggleFold(card, area.name) })
                    if !area.isOneMuscle && open {
                        ForEach(area.muscles) { muscle in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(muscle.name).font(.subheadline)
                                    Spacer(minLength: 8)
                                    figure(muscle.sets, strong: false)
                                }
                                .modifier(Spoken(name: muscle.name, sets: muscle.sets, id: "planSummary.\(card.key).\(muscle.name)"))
                                bar(muscle.sets, scale: scale, color: color)
                            }
                            .padding(.leading, 18)
                            .transition(rowTransition)
                        }
                    }
                }
            }
        }
    }

    /// A name in the grid's first column, as wide as the widest in any card. Each name gives its own width, so the
    /// column narrows again when a wide name is folded away, secondary muscles are left out, or the text gets smaller.
    private func nameCell(_ name: some View) -> some View {
        name.background(GeometryReader { Color.clear.preference(key: NameWidthKey.self, value: $0.size.width) })
            .frame(minWidth: nameWidth, alignment: .leading)
    }

    private struct NameWidthKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
    }

    /// The chevron's column, which other rows leave clear.
    private var chevronWidth: CGFloat { 12 }

    /// Points right when the area is folded and down when it is open, as on the Muscles screen. Its 44-point target
    /// reaches over the figure beside it.
    private func chevron(open: Bool, card: Card, area: String) -> some View {
        Button { toggleFold(card, area) } label: {
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .rotationEffect(.degrees(open ? 90 : 0))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: chevronWidth, height: 20)
        .accessibilityLabel(open ? "Fold \(area)" : "Unfold \(area)")
        .accessibilityIdentifier("planSummary.\(card.key).fold.\(area)")
    }

    private func areaName(_ name: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(name).font(.subheadline.weight(.semibold))
        }
    }

    private func figure(_ sets: Double, strong: Bool) -> some View {
        Text(number(sets, decimals: 1)).font(strong ? .subheadline.weight(.semibold) : .subheadline).monospacedDigit()
            .foregroundStyle(strong ? .primary : .secondary)
            .gridColumnAlignment(.trailing).accessibilityHidden(true)
    }

    /// The Muscles screen's bar: a capsule in the area's color, drawn to the card's scale.
    private func bar(_ value: Double, scale: Double, color: Color) -> some View {
        GeometryReader { geometry in
            Capsule().fill(color.opacity(0.85))
                .frame(width: value > 0 ? max(4, geometry.size.width * min(1, value / scale)) : 0, height: 6)
                .frame(maxHeight: .infinity)
        }
        .frame(height: 6).frame(minWidth: 40)
        .accessibilityHidden(true)
    }

    /// One fixed color per area, as on the Muscles screen; Other is grey.
    private func areaColor(_ area: String) -> Color {
        MuscleGroups.areas.firstIndex(of: area).map { progressColor($0, scheme: scheme) } ?? Color.secondary.opacity(0.5)
    }

    private func setsText(_ sets: Double) -> String { "\(number(sets, decimals: 1)) \(number(sets, decimals: 1) == "1" ? "set" : "sets")" }
    private func volumeText(_ kilograms: Double) -> String { "\(grouped(unit.display(kilograms))) \(unit.rawValue)" }

    /// A row as VoiceOver reads it, "Chest, 7 sets", under an identifier the tests find it by. An area that folds is a
    /// button that does, and a tap on it folds or unfolds.
    private struct Spoken: ViewModifier {
        let name: String
        let sets: Double
        let id: String
        var fold: String? = nil
        var toggle: () -> Void = {}
        func body(content: Content) -> some View {
            let spoken = content.accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue("\(number(sets, decimals: 1)) \(number(sets, decimals: 1) == "1" ? "set" : "sets")")
                .accessibilityIdentifier(id)
            if let fold {
                spoken.contentShape(Rectangle()).onTapGesture(perform: toggle)
                    .accessibilityAddTraits(.isButton).accessibilityHint(fold).accessibilityAction(.default, toggle)
            } else {
                spoken
            }
        }
    }
}
