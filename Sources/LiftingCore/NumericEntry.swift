import Foundation

/// Dragging a keypad number or rest time steps from the value at touch-down.
/// A small return margin keeps a thumb hovering at a boundary from alternating between values.
public struct StepDrag: Equatable {
    public private(set) var steps = 0
    public init() {}

    public mutating func update(translation: Double) {
        let distance = abs(translation)
        let direction = translation < 0 ? -1 : 1
        // Keep the first step deliberate, then fit three steps in a comfortable thumb stroke.
        let travel = 20.0, first = 26.0, reversalMargin = 8.0
        func count(past threshold: Double) -> Int? {
            Int(exactly: max(0, 1 + ((distance - threshold) / travel).rounded(.down)))
        }
        guard let outward = count(past: first), let returning = count(past: first - reversalMargin) else { return }
        steps = direction * min(returning, max(outward, direction * steps))
    }
}

/// Input state for the quick keypad. Opening an existing value does not make it an explicit edit.
public struct NumericEntry: Equatable {
    public private(set) var text: String
    /// Reversing the sign twice should leave an inherited weight following the set above.
    public var changed: Bool { edited || signChanged }
    private var edited = false
    private var signChanged = false
    private var replacing = true
    /// The 0 the sign key put in an empty entry, which the sign key takes away again.
    private var zeroFromSign = false
    public let maximum: Double
    public let integer: Bool
    /// Allows a leading minus, for assisted bodyweight loads.
    public let signed: Bool
    /// The most digits typed after the decimal point. Nil takes any number.
    public let decimals: Int?

    public init(value: Double?, maximum: Double, integer: Bool, signed: Bool = false, decimals: Int? = nil) {
        text = value.map(Self.format) ?? ""
        self.maximum = maximum
        self.integer = integer
        self.signed = signed
        self.decimals = decimals
    }
    public var value: Double? { Double(text) }

    /// Number formats can put direction marks on either side of the minus.
    /// Keep the localized digits and strip only marks in the sign prefix.
    public static func editableText(_ formatted: String) -> String {
        func directionMark(_ c: Character) -> Bool { c == "\u{200E}" || c == "\u{200F}" || c == "\u{061C}" }
        let text = formatted.drop(while: directionMark)
        guard text.first == "−" || text.first == "-" else { return String(text) }
        return "-" + text.dropFirst().drop(while: directionMark)
    }

    /// Native keyboards can supply localized decimal digits and separators. Leave anything else
    /// intact so a malformed paste is rejected as a whole instead of silently dropping characters.
    public static func normalized(_ input: String) -> String {
        String(editableText(input).map { character in
            switch character {
            case ",", "٫": return "."
            default:
                if !character.isASCII, character.unicodeScalars.count == 1,
                   character.unicodeScalars.first?.properties.numericType == .decimal,
                   let digit = character.wholeNumberValue { return Character(String(digit)) }
                return character
            }
        })
    }
    public var isValid: Bool {
        text.isEmpty || value.map { $0.isFinite && ((signed ? -maximum : 0)...maximum).contains($0) && (!integer || $0.rounded() == $0) } == true
    }
    public mutating func toggleSign() {
        guard signed else { return }
        if text.hasPrefix("-") {
            text = String(text.dropFirst())
            if zeroFromSign && text == "0" { text = "" }
            zeroFromSign = false
        } else {
            zeroFromSign = text.isEmpty
            text = "-" + (text.isEmpty ? "0" : text)
        }
        signChanged.toggle()
    }
    public mutating func select() { replacing = true }
    /// Clearing an empty field only counts as an edit if a value would otherwise be filled in.
    public mutating func clear(includingSuggestion: Bool = false) {
        guard includingSuggestion || !text.isEmpty else { return }
        text = ""; replacing = true; edited = true; zeroFromSign = false
    }
    public mutating func backspace() {
        guard !text.isEmpty else { return }
        text.removeLast()
        // A sign with no digits after it is no value.
        if text == "-" { text = "" }
        replacing = false; edited = true; zeroFromSign = false
    }
    public mutating func insert(_ input: String) {
        let input = Self.normalized(input)
        guard !input.isEmpty, input.allSatisfy({ "0123456789".contains($0) || (!integer && $0 == ".") }) else { return }
        let negative = signed && text.hasPrefix("-")
        var next = replacing ? "" : String(text.drop { $0 == "-" })
        next += input
        guard next.count <= 14, next.filter({ $0 == "." }).count <= 1 else { return }
        if let decimals, let point = next.firstIndex(of: "."), next[next.index(after: point)...].count > decimals { return }
        if next.first == "." { next = "0" + next }
        while next.count > 1, next.first == "0", next.dropFirst().first != "." { next.removeFirst() }
        text = (negative ? "-" : "") + next; replacing = false; edited = true; zeroFromSign = false
    }
    public mutating func set(_ value: Double) {
        text = Self.format(min(maximum, max(signed ? -maximum : 0, value)))
        replacing = true; edited = true; zeroFromSign = false
    }
    public mutating func adjust(by delta: Double, base: Double? = nil) {
        let current = value ?? base ?? 0
        let adjusted = min(maximum, max(signed ? -maximum : 0, current + delta))
        if adjusted != current { set(adjusted) }
    }
    /// Keep an exact fractional plate such as 0.625. A converted load like 43.09127515 opens as 43.09.
    public static func decimalPlaces(for value: Double) -> Int {
        abs(value * 1000 - (value * 1000).rounded()) < 0.000001 ? 3 : 2
    }
    private static func format(_ value: Double) -> String {
        String(format: "%.*f", locale: Locale(identifier: "en_US_POSIX"), decimalPlaces(for: value), value)
            .replacingOccurrences(of: "\\.?0+$", with: "", options: .regularExpression)
    }
}

/// Durations typed like a microwave timer: digits fill from the right, so 1, 3, 0 reads 1:30.
public struct DurationEntry: Equatable {
    public private(set) var digits: String
    public private(set) var changed = false
    private var replacing = true
    public let maximum: Double

    public init(seconds: Double?, maximum: Double = 86400) {
        self.maximum = maximum
        digits = seconds.map(Self.digits) ?? ""
    }
    /// Seconds, or nil when empty. Positions are hours, minutes, and seconds; 90 seconds may be typed as 1:30 or 0:90.
    public var seconds: Double? {
        guard !digits.isEmpty, let raw = Int(digits) else { return nil }
        return Double(raw / 10000 * 3600 + raw / 100 % 100 * 60 + raw % 100)
    }
    public var isValid: Bool { seconds.map { $0 <= maximum } ?? true }
    public var text: String {
        guard let raw = Int(digits.isEmpty ? "0" : digits) else { return "" }
        let hours = raw / 10000, minutes = raw / 100 % 100, seconds = raw % 100
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }
    public mutating func insert(_ input: String) {
        let input = NumericEntry.normalized(input)
        guard !input.isEmpty, input.allSatisfy({ "0123456789".contains($0) }) else { return }
        var next = (replacing ? "" : digits) + input
        while next.count > 1, next.first == "0" { next.removeFirst() }
        guard next.count <= 6 else { return }
        digits = next; replacing = false; changed = true
    }
    public mutating func backspace() {
        guard !digits.isEmpty else { return }
        digits.removeLast()
        replacing = false; changed = true
    }
    public mutating func clear() {
        guard !digits.isEmpty else { return }
        digits = ""; replacing = true; changed = true
    }
    public mutating func set(_ seconds: Double) { digits = Self.digits(min(maximum, max(0, seconds))); replacing = true; changed = true }
    public mutating func adjust(by delta: Double, base: Double? = nil) {
        let current = seconds ?? base ?? 0
        let adjusted = min(maximum, max(0, current + delta))
        if adjusted != current { set(adjusted) }
    }
    private static func digits(_ seconds: Double) -> String {
        let value = max(0, Int(seconds.rounded()))
        let hours = value / 3600, minutes = value % 3600 / 60, rest = value % 60
        let raw = hours * 10000 + minutes * 100 + rest
        return raw == 0 ? "0" : String(raw)
    }
}
