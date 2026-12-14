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
    /// The Muscles screen's switch, so both count a secondary muscle alike.
    @AppStorage("muscles.secondary") private var secondary = false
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
        // Days share one scale, so a muscle's bar compares from day to day; the total has its own.
        let dayScale = cards.filter { !$0.isTotal }.flatMap { $0.work.areas(placement, includeSecondary: secondary).flatMap(\.muscles) }.map(\.sets).max() ?? 1
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Include secondary muscles (½ set)", isOn: $secondary.animation(.smooth(duration: 0.3)))
                            .font(.subheadline).padding(.horizontal, 16).padding(.vertical, 12).card(padding: 0)
                            .accessibilityIdentifier("planSummary.secondary")
                        ForEach(cards) { card in
                            let areas = card.work.areas(placement, includeSecondary: secondary)
                            let scale = card.isTotal ? areas.flatMap(\.muscles).map(\.sets).max() ?? 1 : dayScale
                            cardView(card, areas: areas, scale: max(scale, 0.0001)).id(card.id)
                        }
                    }
                    .padding(16).readableWidth()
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

    /// Name, bar, and sets on one line, the bars lined up in one column. An area that is one muscle of its own name,
    /// such as Chest, is one row, as on the Muscles screen.
    private func grid(_ areas: [PlannedArea], card: Card, scale: Double) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
            ForEach(areas) { area in
                let color = areaColor(area.name)
                if area.isOneMuscle {
                    GridRow {
                        nameCell(areaName(area.name, color: color)).modifier(Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).\(area.name)"))
                        bar(area.sets, scale: scale, color: color)
                        figure(area.sets, strong: true)
                    }
                } else {
                    GridRow {
                        // Across the bar's column, so an area's name never pushes its muscles' bars along.
                        areaName(area.name, color: color)
                            .modifier(Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).area.\(area.name)"))
                            .gridCellColumns(2)
                        figure(area.sets, strong: true)
                    }
                    ForEach(area.muscles) { muscle in
                        GridRow {
                            nameCell(Text(muscle.name).font(.subheadline).padding(.leading, 18))
                                .modifier(Spoken(name: muscle.name, sets: muscle.sets, id: "planSummary.\(card.key).\(muscle.name)"))
                            bar(muscle.sets, scale: scale, color: color)
                            figure(muscle.sets, strong: false)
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
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline) {
                        areaName(area.name, color: color)
                        Spacer(minLength: 8)
                        figure(area.sets, strong: true)
                    }
                    .modifier(Spoken(name: area.name, sets: area.sets, id: "planSummary.\(card.key).\(area.isOneMuscle ? "" : "area.")\(area.name)"))
                    if area.isOneMuscle { bar(area.sets, scale: scale, color: color).padding(.leading, 18) }
                    else {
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
                        }
                    }
                }
            }
        }
    }

    /// A name in the grid's first column, as wide as the widest in any card.
    private func nameCell(_ name: some View) -> some View {
        name.frame(minWidth: nameWidth, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                if width > nameWidth + 0.5 { nameWidth = width }
            }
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

    /// A row as VoiceOver reads it, "Chest, 7 sets", under an identifier the tests find it by.
    private struct Spoken: ViewModifier {
        let name: String
        let sets: Double
        let id: String
        func body(content: Content) -> some View {
            content.accessibilityElement(children: .ignore)
                .accessibilityLabel(name)
                .accessibilityValue("\(number(sets, decimals: 1)) \(number(sets, decimals: 1) == "1" ? "set" : "sets")")
                .accessibilityIdentifier(id)
        }
    }
}
