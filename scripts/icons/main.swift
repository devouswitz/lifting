// Draws the app icon and every alternate icon from AppIconStyle into the asset catalog.
// Run from the repository: scripts/icons/make.sh
import AppKit

let catalog = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, 1])!
}

func draw(_ style: AppIconStyle, to url: URL) throws {
    let size = 1024
    let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    if let bottom = style.groundBottom {
        let gradient = CGGradient(colorsSpace: space, colors: [color(style.ground), color(bottom)] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: size), end: .zero, options: [])
    } else {
        context.setFillColor(color(style.ground)); context.fill(CGRect(x: 0, y: 0, width: size, height: size))
    }
    // Core Graphics turns counterclockwise for a positive angle, as the art is drawn.
    context.translateBy(x: 512, y: 512)
    context.rotate(by: BarbellArt.tilt * .pi / 180)
    for rect in BarbellArt.rects {
        context.setFillColor(color(rect.outer ? style.outerPlates ?? style.bar : style.bar))
        context.addPath(CGPath(roundedRect: CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height), cornerWidth: BarbellArt.cornerRadius, cornerHeight: BarbellArt.cornerRadius, transform: nil))
        context.fillPath()
    }
    try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!.write(to: url)
}

func iconSet(_ name: String, images: [(file: String, style: AppIconStyle, dark: Bool)]) throws {
    let folder = catalog.appendingPathComponent("\(name).appiconset")
    try? FileManager.default.removeItem(at: folder)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    var entries: [[String: Any]] = []
    for image in images {
        try draw(image.style, to: folder.appendingPathComponent(image.file))
        var entry: [String: Any] = ["filename": image.file, "idiom": "universal", "platform": "ios", "size": "1024x1024"]
        if image.dark { entry["appearances"] = [["appearance": "luminosity", "value": "dark"]] }
        entries.append(entry)
    }
    let contents: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
    try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("Contents.json"))
}

try iconSet("AppIcon", images: [("AppIcon.png", AppIconStyle.standard, false), ("AppIcon-Dark.png", AppIconStyle.standardDark, true)])
for style in AppIconStyle.all {
    guard let name = style.alternateName else { continue }
    try iconSet(name, images: [("\(name).png", style, false)])
}
print("Drew \(AppIconStyle.all.count) icons into \(catalog.path)")
