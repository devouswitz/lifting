import Foundation

public struct LoadResult {
    public var data: TrainingData
    public var recoveredBackup: Bool
    /// True when the file's library was waiting for a sync recovery that this load ended because device sync is off,
    /// so the library differs from the file until it is saved.
    public var endedSyncRecovery = false
}

public struct LocalRepository {
    public let url: URL
    public var backupURL: URL { url.appendingPathExtension("previous") }
    /// The file at `url` as this process last read or wrote it, when it held a valid library.
    private let known = KnownFile()
    public init(url: URL) { self.url = url }
    /// The largest library file that is read, and so the largest that is written: a save never leaves a file
    /// the next launch refuses. Compact JSON keeps about 10,000 long workouts under it.
    public static let sizeLimit = 100_000_000
    public static func encode(_ data: TrainingData, limit: Int = sizeLimit) throws -> Data {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .millisecondsSince1970
        let bytes = try encoder.encode(data.validated())
        guard bytes.count <= limit else { throw TrainingError.invalid("The library is too large to save. Export your history as CSV, then delete old workouts.") }
        return bytes
    }
    public static func decode(_ bytes: Data, limit: Int = sizeLimit) throws -> TrainingData {
        guard bytes.count <= limit else { throw TrainingError.invalid("The backup is too large.") }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970
        var data = try decoder.decode(TrainingData.self, from: bytes)
        data.tidyAfterReading()
        return try data.validated()
    }
    /// With device sync on, a library recovered from `.previous` waits for the next pull to reconcile it, and one
    /// still waiting from an earlier launch goes on waiting. With it off nothing waits, so turning sync on later
    /// captures the library like any other.
    private static func loaded(_ library: TrainingData, recovered: Bool, deviceSync: Bool) -> LoadResult {
        var result = LoadResult(data: library, recoveredBackup: recovered)
        if !deviceSync {
            result.endedSyncRecovery = library.needsSyncRecovery != nil || library.syncRecoveryBaseline != nil
            result.data.clearSyncRecovery()
        } else if recovered || library.needsSyncRecovery == true { result.data.markForSyncRecovery() }
        return result
    }
    /// `deviceSync` says whether this device syncs with others, as its saved sync configuration does. Throws `Locked`
    /// while the files can't be opened yet.
    public func load(deviceSync: Bool = true) throws -> LoadResult? {
        guard FileManager.default.fileExists(atPath: url.path) else {
            guard FileManager.default.fileExists(atPath: backupURL.path) else { return nil }
            return try recovered(deviceSync: deviceSync)
        }
        if let data = try Self.library(in: url) {
            known.record(url)
            return Self.loaded(data, recovered: false, deviceSync: deviceSync)
        }
        // The next save or restore writes over the file this build refused; a copy stays for a build that reads it.
        Self.keepUnreadable(url)
        return try recovered(deviceSync: deviceSync)
    }
    /// The library in `.previous`, for a file that is missing or was refused. A `.previous` refused too is kept aside.
    private func recovered(deviceSync: Bool) throws -> LoadResult {
        guard let backup = try Self.library(in: backupURL) else {
            Self.keepUnreadable(backupURL)
            throw Self.unreadable
        }
        return Self.loaded(backup, recovered: true, deviceSync: deviceSync)
    }
    /// The library in `file`, or nil when it can't be read or decoded. A file the system will not open yet throws
    /// `Locked`: nothing is wrong with it.
    private static func library(in file: URL) throws -> TrainingData? {
        let bytes: Data
        do { bytes = try Data(contentsOf: file) } catch where Locked.denies(error) { throw Locked() } catch { return nil }
        return try? decode(bytes)
    }
    private static let unreadable = TrainingError.invalid("Local data could not be read. Your files were preserved. Use Restore Backup in Settings to recover.")
    /// The library's files can't be opened yet, as before the phone is first unlocked after it restarts: until then
    /// the app's files stay locked. They are left as they are, to be read once they open.
    public struct Locked: LocalizedError {
        public init() {}
        public var errorDescription: String? { "Your data can't be opened until this iPhone is unlocked." }
        /// Whether a read failed for want of permission, as a locked file's does.
        static func denies(_ error: Error) -> Bool {
            let error = error as NSError
            if error.domain == NSCocoaErrorDomain, error.code == NSFileReadNoPermissionError { return true }
            let posix = error.domain == NSPOSIXErrorDomain ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
            guard let posix, posix.domain == NSPOSIXErrorDomain else { return false }
            return posix.code == Int(EPERM) || posix.code == Int(EACCES)
        }
    }
    /// Copies a file that was refused when read next to it, under a name no save or restore writes: its own name and
    /// its modification time, so a file refused at every launch is kept once and a copy is never written over.
    public static func keepUnreadable(_ file: URL) {
        guard let modified = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return }
        try? FileManager.default.copyItem(at: file, to: file.appendingPathExtension("unreadable-\(Int64(modified.timeIntervalSince1970 * 1000))"))
    }
    public func save(_ data: TrainingData) throws {
        try save(encoded: Self.encode(data))
    }
    fileprivate func save(encoded bytes: Data) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The current file becomes `.previous` only when it holds a valid library. One this process read or wrote
        // is known to; anything else is decoded first, so a damaged file never replaces a good copy.
        if let old = try? Data(contentsOf: url), known.matches(url) || (try? Self.decode(old)) != nil { try old.write(to: backupURL, options: .atomic) }
        try bytes.write(to: url, options: .atomic)
        known.record(url)
    }
    /// The library a file picked in Restore Backup holds. A library backup has `schemaVersion` at its top level and
    /// a sync replica has `deviceID`, so each is read by its own decoder and a refused backup gives its own reason.
    /// A replica holds only the records devices share: the library is the replica's, and this device's settings,
    /// list order and Apple Health links stay as `local` has them.
    public static func restoring(_ bytes: Data, onto local: TrainingData) throws -> TrainingData {
        guard bytes.count <= sizeLimit else { throw TrainingError.invalid("The backup is too large.") }
        guard (try? JSONDecoder().decode(BackupFileKind.self, from: bytes))?.isReplica == true else { return try decode(bytes) }
        let replica = try DeviceSyncState.decode(bytes)
        // A replica carries no running workout, so the restored library has none. A restore ends any recovery.
        var base = local; base.activeSession = nil; base.restDeadline = nil; base.clearSyncRecovery()
        var restoring = DeviceSyncState()
        var restored = try restoring.merge([replica], into: base)
        // Workouts the replica lacks are replaced, not deleted on another device, so their Apple Health copies stay.
        restored.healthCopiesToDelete = local.healthCopiesToDelete
        return restored
    }
}

/// Whether a file is a sync replica rather than a library backup, read from its top-level keys alone.
private struct BackupFileKind: Decodable {
    let isReplica: Bool
    enum CodingKeys: String, CodingKey { case schemaVersion, deviceID }
    init(from decoder: Decoder) throws {
        let keys = try decoder.container(keyedBy: CodingKeys.self)
        isReplica = !keys.contains(.schemaVersion) && keys.contains(.deviceID)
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

/// Saves the library off the main thread, so an edit never waits while years of history are encoded.
/// Only the newest state is written. `flush` waits for it before the app is suspended, and before a sync writes
/// the replica of a merge; `write` saves at once, for a restore that replaces the library.
public final class SaveQueue: @unchecked Sendable {
    private let repository: LocalRepository
    private let queue = DispatchQueue(label: "training-save", qos: .userInitiated)
    private let lock = NSLock()
    private struct Pending {
        let data: TrainingData
        let failed: @Sendable (Error) -> Void
    }
    private var pending: Pending?
    // Accessed only on queue. Keep the newest failed write for a retry when
    // the app is suspended. An invalid library has no bytes to retry.
    private var lastFailure: (error: Error, encoded: Data?)?
    private var draining = false
    public init(_ repository: LocalRepository) { self.repository = repository }

    public func schedule(_ data: TrainingData, failed: @escaping @Sendable (Error) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        pending = Pending(data: data, failed: failed)
        guard !draining else { return }
        draining = true
        queue.async {
            while let next = self.takePending() {
                var encoded: Data?
                do {
                    let bytes = try LocalRepository.encode(next.data)
                    encoded = bytes
                    try self.repository.save(encoded: bytes)
                    self.lastFailure = nil
                } catch {
                    self.lastFailure = (error, encoded)
                    next.failed(error)
                }
            }
        }
    }
    private func takePending() -> Pending? {
        lock.lock(); defer { lock.unlock() }
        let next = pending; pending = nil
        if next == nil { draining = false }
        return next
    }
    /// Validate and encode a candidate change off the main thread, behind
    /// pending edits. The store can then check that the candidate is still
    /// current before replacing the file and updating the screen together.
    public struct PreparedSave: Sendable {
        fileprivate let bytes: Data
    }
    public func prepare(_ data: TrainingData) async throws -> PreparedSave {
        try await withCheckedThrowingContinuation { result in
            queue.async {
                result.resume(with: Result { try PreparedSave(bytes: LocalRepository.encode(data)) })
            }
        }
    }
    public func write(_ save: PreparedSave) throws {
        try queue.sync {
            try repository.save(encoded: save.bytes)
            lastFailure = nil
        }
    }
    /// A confirmed restore keeps the entire old library apart from rolling recovery, each in a copy of its own, so a
    /// second restore never writes over the library the first one replaced. The newest three copies are kept. Nil
    /// means the on-disk file couldn't be decoded at launch.
    public func restore(_ replacement: PreparedSave, preserving previous: PreparedSave?) throws {
        try queue.sync {
            let url = repository.url
            let snapshot = url.appendingPathExtension("\(Self.preImportPrefix)\(Int64(Date().timeIntervalSince1970 * 1000))")
            if let previous {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try previous.bytes.write(to: snapshot, options: .atomic)
            } else if FileManager.default.fileExists(atPath: url.path) {
                try Data(contentsOf: url).write(to: snapshot, options: .atomic)
            }
            try repository.save(encoded: replacement.bytes)
            lastFailure = nil
            removeOldPreImportCopies(of: url)
        }
    }
    private static let preImportPrefix = "before-import-"
    private static let preImportCopiesKept = 3
    private func removeOldPreImportCopies(of url: URL) {
        let prefix = url.lastPathComponent + "." + Self.preImportPrefix
        let copies = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        let dated = copies.compactMap { copy in
            copy.lastPathComponent.hasPrefix(prefix) ? Int64(copy.lastPathComponent.dropFirst(prefix.count)).map { (copy, $0) } : nil
        }
        for (copy, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.preImportCopiesKept) { try? FileManager.default.removeItem(at: copy) }
    }
    /// A synchronous replacement waits for earlier edits. If it fails, those edits
    /// still reached disk and the caller retains its previous in-memory state.
    public func write(_ data: TrainingData) throws {
        try queue.sync {
            try repository.save(data)
            lastFailure = nil
        }
    }
    /// Waits for pending edits and writes the newest one whose write failed. Throws when it still fails, or when that
    /// edit could not be encoded.
    public func flush() throws {
        try queue.sync {
            if let failure = lastFailure, failure.encoded == nil { throw failure.error }
            try writeFailedEdit()
        }
    }
    /// Writes the newest edit whose write failed, as on a full disk, without blocking the caller. Throws when it still
    /// fails. An edit that could not be encoded has nothing to write, and its failure was reported when it happened.
    public func retryFailedWrite() async throws {
        try await withCheckedThrowingContinuation { (result: CheckedContinuation<Void, Error>) in
            queue.async { result.resume(with: Result { try self.writeFailedEdit() }) }
        }
    }
    private func writeFailedEdit() throws {
        guard let bytes = lastFailure?.encoded else { return }
        try repository.save(encoded: bytes)
        lastFailure = nil
    }
}
