import Foundation

public struct LoadResult {
    public var data: TrainingData
    public var recoveredBackup: Bool
}

public struct LocalRepository {
    public let url: URL
    public var backupURL: URL { url.appendingPathExtension("previous") }
    /// The file at `url` as this process last read or wrote it, when it held a valid library.
    private let known = KnownFile()
    public init(url: URL) { self.url = url }
    public static func encode(_ data: TrainingData) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .millisecondsSince1970
        return try encoder.encode(data.validated())
    }
    public static func decode(_ bytes: Data) throws -> TrainingData {
        guard bytes.count <= 100_000_000 else { throw TrainingError.invalid("The backup is too large.") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        var data = try decoder.decode(TrainingData.self, from: bytes)
        data.separateSharedPlans()
        return try data.validated()
    }
    public func load() throws -> LoadResult? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            if FileManager.default.fileExists(atPath: backupURL.path) { return LoadResult(data: try Self.decode(Data(contentsOf: backupURL)), recoveredBackup: true) }
            return nil
        }
        do {
            let data = try Self.decode(Data(contentsOf: url))
            known.record(url)
            return LoadResult(data: data, recoveredBackup: false)
        }
        catch {
            guard let backup = try? Self.decode(Data(contentsOf: backupURL)) else { throw TrainingError.invalid("Local data could not be read. Your files were preserved. Import a valid backup to recover.") }
            return LoadResult(data: backup, recoveredBackup: true)
        }
    }
    public func save(_ data: TrainingData) throws {
        let bytes = try Self.encode(data)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The current file becomes `.previous` only when it holds a valid library. One this process read or wrote
        // is known to; anything else is decoded first, so a damaged file never replaces a good copy.
        if let old = try? Data(contentsOf: url), known.matches(url) || (try? Self.decode(old)) != nil { try old.write(to: backupURL, options: .atomic) }
        try bytes.write(to: url, options: .atomic)
        known.record(url)
    }
    public static func csv(_ data: TrainingData) -> Data {
        HistoryCSV.export(data)
    }
}

/// A file's size and modification date when it was last read or written as a valid library. Shared by copies of
/// a repository, so the save queue knows what the store loaded.
private final class KnownFile: @unchecked Sendable {
    private let lock = NSLock()
    private var stamp: [FileAttributeKey: AnyHashable]?
    private static func stamp(_ url: URL) -> [FileAttributeKey: AnyHashable]? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber, let date = attributes[.modificationDate] as? Date else { return nil }
        return [.size: size, .modificationDate: date]
    }
    func record(_ url: URL) { let current = Self.stamp(url); lock.lock(); stamp = current; lock.unlock() }
    func matches(_ url: URL) -> Bool {
        guard let current = Self.stamp(url) else { return false }
        lock.lock(); defer { lock.unlock() }
        return stamp == current
    }
}
