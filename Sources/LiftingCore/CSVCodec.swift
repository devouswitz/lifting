import Foundation

public enum CSVCodec {
    /// The most rows below the header an imported file may have. The sync copy holds each record as base64 inside
    /// JSON, about a third larger than the library: 70,000 Strong or Hevy sets in a 25 MB file make a sync copy
    /// under 90 MB, within the 100 MB other devices read. The 25 MB file limit alone would allow 300,000 short rows.
    public static let rowLimit = 70_000
    static let columnLimit = 128
    static let fieldByteLimit = 1_000_000
    static let fileByteLimit = 25_000_000

    /// Starts an exported file, so Excel opens it as UTF-8 rather than in the computer's older encoding.
    static let byteOrderMark = Data([0xEF, 0xBB, 0xBF])

    public static func parse(_ data: Data) throws -> [[String]] { try parse(data, headerOnly: false) }

    /// The first row alone, to choose how a file is read without reading all of it.
    public static func header(_ data: Data) throws -> [String] { try parse(data, headerOnly: true)[0] }

    /// UTF-8, or UTF-16 with a byte order mark. Excel's plain "Comma Separated Values" save is Windows Latin 1, or
    /// Mac Roman in Excel for Mac, so a file that is not UTF-8 is read as one of those.
    static func text(_ data: Data) -> String? {
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return String(data: data, encoding: .utf16) }
        if let text = String(data: data, encoding: .utf8) { return text }
        // Bytes 0x80 to 0x9F are accented letters such as é in Mac Roman. In Windows Latin 1 most are rare letters
        // and signs; these are its € … ‘ ’ “ ” • – — ™, which a Windows file may well have.
        let punctuation: Set<UInt8> = [0x80, 0x85, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x99]
        // Inside a lowercase word these are Mac Roman's ë ì î ï ñ ó ô and ’ far more often than Windows Latin 1's
        // quotes, dashes, ™ and Õ. Its apostrophe, 0x92, is left out: that sits inside words too.
        let insideWord: Set<UInt8> = [0x91, 0x93, 0x94, 0x95, 0x96, 0x97, 0x99, 0xD5]
        func lowercase(_ byte: UInt8) -> Bool { (0x61...0x7A).contains(byte) }
        let macRoman = data.contains { $0 >= 0x80 && $0 <= 0x9F && !punctuation.contains($0) }
            || zip(data, zip(data.dropFirst(), data.dropFirst(2))).contains { lowercase($0) && insideWord.contains($1.0) && lowercase($1.1) }
        return String(data: data, encoding: macRoman ? .macOSRoman : .windowsCP1252)
    }

    private static func parse(_ data: Data, headerOnly: Bool) throws -> [[String]] {
        guard data.count <= fileByteLimit else { throw TrainingError.invalid("CSV files must be under 25 MB.") }
        guard var text = text(data) else { throw TrainingError.invalid("This CSV isn't UTF-8 text. Save it as CSV UTF-8 and try again.") }
        if text.first == "\u{FEFF}" { text.removeFirst() }
        let header = text.prefix { $0 != "\n" && $0 != "\r\n" && $0 != "\r" }
        let separator: UInt8 = !header.contains(",") && header.contains(";") ? 59 : 44
        let bytes = Array(text.utf8)
        var rows: [[String]] = [], row: [String] = [], field: [UInt8] = []
        var quoted = false, closedQuote = false, i = 0
        func value() -> String { String(decoding: field, as: UTF8.self) }
        func finishRow() throws {
            row.append(value())
            guard row.contains(where: { !$0.isEmpty }) else { return }
            guard rows.count <= rowLimit else { throw TrainingError.invalid("The CSV has more than \(rowLimit.formatted()) rows.") }
            rows.append(row)
        }
        while i < bytes.count {
            let byte = bytes[i]
            if quoted {
                if byte == 34 {
                    if i + 1 < bytes.count && bytes[i + 1] == 34 { field.append(34); i += 1 }
                    else { quoted = false; closedQuote = true }
                } else { field.append(byte) }
            } else if byte == separator {
                row.append(value()); field.removeAll(keepingCapacity: true); closedQuote = false
            } else if byte == 10 || byte == 13 {
                if byte == 13, i + 1 < bytes.count, bytes[i + 1] == 10 { i += 1 }
                try finishRow()
                if headerOnly, !rows.isEmpty { return rows }
                field.removeAll(keepingCapacity: true); closedQuote = false
                row.removeAll(keepingCapacity: true)
            } else if byte == 34 {
                guard field.isEmpty && !closedQuote else { throw TrainingError.invalid("Invalid quote near CSV row \(rows.count + 1).") }
                quoted = true
            } else if closedQuote {
                guard byte == 32 || byte == 9 else { throw TrainingError.invalid("Unexpected text after a quote near CSV row \(rows.count + 1).") }
            } else { field.append(byte) }
            // A separator commits a column and starts one more, even at EOF.
            guard row.count < columnLimit, field.count <= fieldByteLimit else { throw TrainingError.invalid("The CSV has too many columns or oversized fields.") }
            i += 1
        }
        guard !quoted else { throw TrainingError.invalid("The CSV contains an unclosed quote.") }
        if !row.isEmpty || !field.isEmpty || closedQuote { try finishRow() }
        guard let first = rows.first, !first.isEmpty, rows.allSatisfy({ $0.count == first.count }) else { throw TrainingError.invalid("CSV rows must have the same number of columns as the header.") }
        // A spreadsheet saves empty columns past the data with blank headers. Those are left out; a blank header
        // over values is named by its place, so every column has a name of its own.
        func blank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespaces).isEmpty }
        guard first.contains(where: blank) else { return rows }
        let keep = first.indices.filter { i in !blank(first[i]) || rows.dropFirst().contains { !blank($0[i]) } }
        guard !keep.isEmpty else { throw TrainingError.invalid("CSV rows must have the same number of columns as the header.") }
        let names = keep.map { blank(first[$0]) ? "Column \($0 + 1)" : first[$0] }
        return [names] + rows.dropFirst().map { row in keep.map { row[$0] } }
    }

    /// Rows are read by column name, so each name may appear once.
    static func requireDistinctColumns(_ keys: [String], titles: [String]) throws {
        var seen = Set<String>()
        for (key, title) in zip(keys, titles) where !seen.insert(key).inserted { throw TrainingError.invalid("The header has two \(title.trimmingCharacters(in: .whitespaces)) columns.") }
    }

    /// A number written with a decimal point or a decimal comma ("102.5", "102,5"). A comma that could be grouping
    /// thousands ("1,000") is refused rather than guessed: it reads 1000 in one locale and 1 in another.
    static func number(_ text: String) -> Double? {
        guard !groupsThousands(text) else { return nil }
        return Double(text.replacingOccurrences(of: ",", with: "."))
    }
    static func groupsThousands(_ text: String) -> Bool { text.range(of: #"^-?[1-9][0-9]{0,2}(,[0-9]{3})+$"#, options: .regularExpression) != nil }

    static func escape(_ text: String) -> String {
        let first = text.first(where: { !$0.isWhitespace })
        // A negative number, such as an assisted set's load, cannot run as a formula and stays a number in a spreadsheet.
        let formula = first.map({ "=+-@".contains($0) }) == true && text.range(of: #"^-[0-9]+(\.[0-9]+)?$"#, options: .regularExpression) == nil
        let protected = text.first == "'" || formula || text.first == "\t" || text.first == "\r" ? "'" + text : text
        return "\"" + protected.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    public static func render(_ rows: [[String]]) -> Data {
        return Data(rows.map { $0.map(escape).joined(separator: ",") }.joined(separator: "\r\n").utf8)
    }

    /// A muscle as a CSV lists it, between `|` separators; one named with a `|` from an earlier build stays one.
    static func muscleName(_ name: String) -> String { name.replacingOccurrences(of: "|", with: "/") }

    public static func unprotect(_ text: String) -> String {
        guard text.first == "'" else { return text }
        let remaining = String(text.dropFirst())
        let first = remaining.first(where: { !$0.isWhitespace })
        if remaining.first == "'" || first.map({ "=+-@".contains($0) }) == true || remaining.first == "\t" || remaining.first == "\r" { return remaining }
        return text
    }
}

/// An imported CSV, read by its header: a day or program, a logged-set CSV, or another app's history, which goes
/// to the column mapper.
public enum CSVImport: Sendable {
    case routines(RoutineBundle), history(HistoryBundle), external(Data)

    public static func read(_ bytes: Data) throws -> CSVImport {
        let raw = try CSVCodec.header(bytes), detected = ExternalHistoryCSV.detect(raw)
        let header = Set(raw.map(columnKey))
        // A day file from this app has these columns; a hand-made one has days and exercises. Neither has dates: a
        // dated log is history, its date column one the mapper finds or one named like Workout Date.
        let dated = detected.columns[.date] != nil || header.contains { $0.hasPrefix("date") || $0.hasSuffix("date") }
        if !dated && (!header.isDisjoint(with: ["format", "record_type", "exercise_order"]) || header.isSuperset(of: ["day", "exercise"])) {
            return .routines(try RoutineCSV.decode(bytes))
        }
        // This app's own logged-set CSV says what is wrong with it; read by the mapper, its workouts would come in a
        // second time under new ids.
        let own = header.contains("session_exercise_id")
        if header.isSuperset(of: ["date", "workout", "exercise", "weight_kg"]), own || !mapperReadsMore(detected) {
            do { return .history(try HistoryCSV.decode(bytes)) }
            catch { if own { throw error } }
        }
        return .external(bytes)
    }

    /// Whether the mapper reads a column the logged-set reader passes over, such as set_type or distance_km: such a
    /// file is another app's log, and the logged-set reader would lose what that column says.
    private static func mapperReadsMore(_ detected: ExternalCSVOptions) -> Bool {
        detected.columns.values.contains { !HistoryCSV.headers.contains(columnKey($0)) }
    }

    /// A column's name as Setform's own CSVs name it: trimmed, lowercased, with spaces as underscores.
    static func columnKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: " ", with: "_")
    }
}

struct CSVRow {
    /// All rows share one column lookup. A long log can contain tens of
    /// thousands of sets with the same dozens of field names.
    let columns: [String: Int]
    let fields: [String]
    let number: Int
    func text(_ key: String, default fallback: String = "") -> String {
        guard let index = columns[key], fields.indices.contains(index) else { return fallback }
        return CSVCodec.unprotect(fields[index])
    }
    /// A named choice such as a mode, set type or variant; a blank cell reads as a missing column.
    func choice(_ key: String, default fallback: String) -> String {
        let value = text(key).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? fallback : value
    }
    /// Loads may be negative (assisted bodyweight), so they pass `minimum: -maximum`.
    func double(_ key: String, default fallback: Double? = nil, minimum: Double = 0, maximum: Double = 10_000_000) throws -> Double? {
        let value = text(key).trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return fallback }
        guard let parsed = CSVCodec.number(value), parsed.isFinite, parsed >= minimum, parsed <= maximum else { throw TrainingError.invalid("Invalid \(key) on CSV row \(number). Use a number from \(minimum.formatted(.number.grouping(.never))) to \(maximum.formatted(.number.grouping(.never))).") }
        return parsed
    }
    func int(_ key: String, default fallback: Int? = nil) throws -> Int? {
        guard let value = try double(key, default: fallback.map(Double.init)) else { return nil }
        guard value.rounded() == value else { throw TrainingError.invalid("\(key) must be a whole number on row \(number).") }
        return Int(value)
    }
    func uuid(_ key: String) throws -> UUID? {
        let value = text(key)
        if value.isEmpty { return nil }
        guard let id = UUID(uuidString: value) else { throw TrainingError.invalid("Invalid \(key) on CSV row \(number).") }
        return id
    }
    /// An exercise's own weight unit, "lb" or "kg"; empty is the app's unit.
    func weightUnit(_ key: String) throws -> WeightUnit? {
        let value = text(key).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return nil }
        guard let unit = WeightUnit(rawValue: value) else { throw TrainingError.invalid("Invalid \(key) on CSV row \(number). Use lb or kg.") }
        return unit
    }
    /// Entries written with "|" between them, each trimmed, with blank ones left out; nil when none is left.
    func list(_ key: String) -> [String]? {
        let entries = text(key).components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return entries.isEmpty ? nil : entries
    }
    func bool(_ key: String) throws -> Bool {
        switch text(key).lowercased() { case "", "false", "0", "no": return false; case "true", "1", "yes": return true; default: throw TrainingError.invalid("Invalid \(key) on CSV row \(number).") }
    }
}
