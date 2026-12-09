import SwiftUI

/// An app icon drawn from its style, at any size, as the Home Screen shows it.
struct AppIconArtwork: View {
    let style: AppIconStyle
    let size: CGFloat
    var body: some View {
        let ground: AnyShapeStyle = style.groundBottom.map { bottom in
            AnyShapeStyle(LinearGradient(colors: [Color(hex: UInt(style.ground)), Color(hex: UInt(bottom))], startPoint: .top, endPoint: .bottom))
        } ?? AnyShapeStyle(Color(hex: UInt(style.ground)))
        Canvas { context, canvas in
            context.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            // SwiftUI turns clockwise for a positive angle; the art turns counterclockwise.
            context.rotate(by: .degrees(-BarbellArt.tilt))
            context.scaleBy(x: canvas.width / 1024, y: canvas.height / 1024)
            for rect in BarbellArt.rects {
                let path = Path(roundedRect: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height), cornerRadius: BarbellArt.cornerRadius)
                context.fill(path, with: .color(Color(hex: UInt(rect.outer ? style.outerPlates ?? style.bar : style.bar))))
            }
        }
        .frame(width: size, height: size)
        .background(ground)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous))
        .accessibilityHidden(true)
    }
}

#if os(iOS)
/// Settings > App Icon: the barbell in every color. A tap sets the Home Screen icon, which iOS keeps.
struct AppIconPicker: View {
    @Environment(\.palette) private var palette
    /// The alternate icon in use; nil is the app's own.
    @Binding var current: String?
    var body: some View {
        ThemedForm {
            Section {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 74), spacing: 10, alignment: .top)], spacing: 16) {
                    ForEach(AppIconStyle.all) { style in
                        let chosen = style.alternateName == current
                        Button { choose(style) } label: {
                            VStack(spacing: 6) {
                                AppIconArtwork(style: style, size: 60)
                                    .padding(4)
                                    .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous).strokeBorder(chosen ? palette.color(.action) : .clear, lineWidth: 3))
                                Text(style.title).font(.caption).foregroundStyle(chosen ? Color.primary : Color.secondary)
                                    .multilineTextAlignment(.center).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                            }.frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(style.title)
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                        .accessibilityIdentifier("appIcon.\(style.id)")
                    }
                }
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("App Icon").inlineTitle()
    }

    private func choose(_ style: AppIconStyle) {
        guard style.alternateName != current, UIApplication.shared.supportsAlternateIcons else { return }
        UIApplication.shared.setAlternateIconName(style.alternateName) { error in
            guard error == nil else { return }
            Task { @MainActor in withAnimation(.snappy(duration: 0.25)) { current = style.alternateName } }
        }
    }
}
#endif
