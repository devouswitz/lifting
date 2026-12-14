import Foundation

/// The app's icon: one barbell in a choice of colors. The standard one is the app's own icon and the rest are
/// alternate icons in the asset catalog, chosen in Settings > App Icon. `scripts/icons` draws every one from this list.
struct AppIconStyle: Identifiable, Hashable {
    /// Ends the alternate icon's asset name, "AppIcon-Navy".
    let id: String
    let title: String
    let ground: UInt32
    /// A shaded ground runs from `ground` at the top to this at the bottom.
    var groundBottom: UInt32? = nil
    var bar: UInt32 = 0xFAF7F2
    /// The outer, smaller plates, when they differ from the bar.
    var outerPlates: UInt32? = nil

    /// The name `setAlternateIconName` takes; nil for the app's own icon.
    var alternateName: String? { id == Self.standard.id ? nil : "AppIcon-\(id)" }

    static let all: [AppIconStyle] = [
        AppIconStyle(id: "AppBlue", title: "App Blue", ground: 0x007AFF),
        AppIconStyle(id: "BlueShaded", title: "Blue, Shaded", ground: 0x2F8CFF, groundBottom: 0x0A5BD6),
        AppIconStyle(id: "DeepBlue", title: "Deep Blue", ground: 0x1E4FA3),
        AppIconStyle(id: "Navy", title: "Navy", ground: 0x1F3B63),
        AppIconStyle(id: "Midnight", title: "Midnight", ground: 0x121C33),
        AppIconStyle(id: "Charcoal", title: "Charcoal", ground: 0x24272C),
        AppIconStyle(id: "Black", title: "Black", ground: 0x0B0B0C),
        AppIconStyle(id: "Slate", title: "Slate", ground: 0x4A5568),
        AppIconStyle(id: "Red", title: "Red", ground: 0xC8312B),
        AppIconStyle(id: "Oxblood", title: "Oxblood", ground: 0x6E1E27),
        AppIconStyle(id: "Rust", title: "Rust", ground: 0xB8532A),
        AppIconStyle(id: "Orange", title: "Orange", ground: 0xE0661F),
        AppIconStyle(id: "Amber", title: "Amber", ground: 0xE3A21A, bar: 0x2A1E08),
        AppIconStyle(id: "Plum", title: "Plum", ground: 0x5A2A7A),
        AppIconStyle(id: "Indigo", title: "Indigo", ground: 0x3D3A9E),
        AppIconStyle(id: "Sand", title: "Sand", ground: 0xDCCFB4, bar: 0x24272C),
        // The app's icon as it first shipped.
        AppIconStyle(id: "OriginalGreen", title: "Original Green", ground: 0x22806F, bar: 0xFBF9F5),
        AppIconStyle(id: "Forest", title: "Forest", ground: 0x184328),
        AppIconStyle(id: "Olive", title: "Olive", ground: 0x6E7B2C),
        AppIconStyle(id: "Sage", title: "Sage", ground: 0xA3C293, bar: 0x1F3326),
        AppIconStyle(id: "CreamBlue", title: "Cream, Blue Bar", ground: 0xF4F0E6, bar: 0x007AFF),
        AppIconStyle(id: "BlackBlue", title: "Black, Blue Bar", ground: 0x0B0B0C, bar: 0x0A84FF),
        AppIconStyle(id: "BlackOrange", title: "Black, Orange Bar", ground: 0x0B0B0C, bar: 0xFF9F0A),
        AppIconStyle(id: "NavyOrange", title: "Navy, Orange Plates", ground: 0x1F3B63, outerPlates: 0xFF9F0A),
    ]
    /// The app's own icon. Found by id, so a color added to the list never changes it.
    static let standard = all.first { $0.id == "DeepBlue" }!
    /// The app's own icon on a dark Home Screen.
    static let standardDark = all.first { $0.id == "BlackBlue" }!

    static func named(_ alternateName: String?) -> AppIconStyle {
        all.first { $0.alternateName == alternateName } ?? standard
    }
}

/// The barbell in a 1024-point square: centered, turned 36 degrees counterclockwise, the bar and then each side's
/// plates, inner and outer.
enum BarbellArt {
    static let tilt = 36.0
    static let cornerRadius = 18.0
    static let rects: [(x: Double, y: Double, width: Double, height: Double, outer: Bool)] = [
        (-310, -24, 620, 48, false),
        (-270, -160, 70, 320, true), (-186, -220, 90, 440, false),
        (96, -220, 90, 440, false), (200, -160, 70, 320, true),
    ]
}
