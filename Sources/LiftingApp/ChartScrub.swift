import SwiftUI
import Charts

/// Picks a date on a chart: tap a point or slide sideways to scrub, and tap the selection again to clear it.
/// A vertical swipe that starts on the chart scrolls the page; Charts' own selection gestures held the touch
/// and the page wouldn't move.
struct ChartScrub: View {
    let proxy: ChartProxy
    let geometry: GeometryProxy
    @Binding var date: Date?
    /// A tap anywhere clears a picked date, for a chart whose pick changes the rest of its screen and so needs
    /// one plain way back.
    var tapClears = false

    var body: some View {
        let originX = proxy.plotFrame.map { geometry[$0].origin.x } ?? 0
        Rectangle().fill(.clear).contentShape(Rectangle())
            .onTapGesture { location in
                if tapClears, date != nil { date = nil; return }
                let x = location.x - originX
                if let current = date, let selected = proxy.position(forX: current), abs(selected - x) < 24 { date = nil; return }
                date = proxy.value(atX: x, as: Date.self)
            }
            .modifier(HorizontalSwipe(changed: { location, _ in date = proxy.value(atX: location.x - originX, as: Date.self) }, ended: {}))
    }
}
