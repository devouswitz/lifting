import Foundation
import SwiftUI
import LiftingCore

struct FolderSyncConfiguration: Codable {
    var bookmark: Data?
    var name = ""
    var automaticBackup = false
    var deviceSync = false
    var deviceID = UUID()
    /// The same value as the marker file beside this one, which device backups leave out. A copy of this file
    /// restored or moved to another device finds no marker there. Nil in a configuration an earlier build wrote.
    var installMarker: UUID?
    static let fileName = "folder-sync.json"
    /// Whether the configuration saved in `directory` has device sync on, read before the library loads.
    static func deviceSyncSaved(in directory: URL) -> Bool {
        let saved = try? JSONDecoder().decode(Self.self, from: Data(contentsOf: directory.appendingPathComponent(fileName)))
        return saved?.deviceSync == true
    }
}

/// The sync pass under way, and what the last one left, so a pass over a library and folder that have not changed
/// since is skipped.
struct FolderSyncMemory {
    var running = false
    /// The library and day the last pass wrote everything for, and the device files it read, by name and date.
    var data: TrainingData?
    var day = ""
    var replicas: [String: Date]?
    /// The replica as last written on this device.
    var savedState: DeviceSyncState?
    /// Whether the replica has taken up this device's own copy in the folder since the app opened or sync was set up.
    /// Until it has, it captures and publishes nothing: a copy restored from an older backup would write over the
    /// newer copy the install it came from left there, and number its edits at revisions that install already wrote.
    var resumed = false
    /// When the automatic backup was last written, and whether the last pass held it back during a workout.
    var backup: Date?
    var backupHeld = false
}

enum SyncFolderIO {
    #if os(macOS)
    static let bookmarkOptions: URL.BookmarkCreationOptions = [.withSecurityScope]
    #else
    static let bookmarkOptions: URL.BookmarkCreationOptions = [.minimalBookmark]
    #endif
    /// The chosen folder, with a new bookmark for it when the saved one is stale, as after the folder is renamed or moved.
    static func resolve(_ configuration: FolderSyncConfiguration) throws -> (url: URL, renewed: Data?) {
        guard let bookmark = configuration.bookmark else { throw TrainingError.invalid("Choose a backup folder.") }
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = [.withoutUI]
        #endif
        let url = try URL(resolvingBookmarkData: bookmark, options: options, relativeTo: nil, bookmarkDataIsStale: &stale)
        // A folder deleted in Files still resolves, to Recently Deleted; backups written there go when it is emptied.
        guard !url.pathComponents.contains(where: { $0 == ".Trash" || $0 == ".Trashes" }) else { throw TrainingError.invalid("Choose the backup folder again to renew access.") }
        guard stale else { return (url, nil) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return (url, try? url.bookmarkData(options: bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil))
    }
    static func coordinated<T>(_ folder: URL, writing: Bool, _ action: (URL) throws -> T) throws -> T {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        let coordinator = NSFileCoordinator(); var error: NSError?, result: Result<T, Error>?
        if writing { coordinator.coordinate(writingItemAt: folder, options: .forMerging, error: &error) { url in result = Result { try action(url) } } }
        else { coordinator.coordinate(readingItemAt: folder, options: [], error: &error) { url in result = Result { try action(url) } } }
        if let error { throw error }
        guard let result else { throw TrainingError.invalid("The backup folder is unavailable.") }
        return try result.get()
    }
    /// Every device's replica in the folder, or nil when its files are the ones `seen` lists, by name and date.
    static func read(_ configuration: FolderSyncConfiguration, unless seen: [String: Date]?) throws -> (replicas: [DeviceSyncState], seen: [String: Date])? {
        let folder = try resolve(configuration).url
        return try coordinated(folder, writing: false) { root in
            let directory = root.appendingPathComponent("Lifting Sync/Devices", isDirectory: true)
            let keys: [URLResourceKey] = [.fileSizeKey, .ubiquitousItemDownloadingStatusKey, .contentModificationDateKey]
            let files = FileManager.default.fileExists(atPath: directory.path) ? try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) : []
            // Only replicas count toward the limit, so other files in the folder, such as Finder's, never stop sync.
            let replicaFiles = files.filter { $0.pathExtension == "json" || $0.lastPathComponent.hasSuffix(".json.icloud") }
            guard replicaFiles.count <= 100 else { throw TrainingError.invalid("Too many device sync files in Lifting Sync/Devices.") }
            let replicas = try replicaFiles.map { ($0, try $0.resourceValues(forKeys: Set(keys))) }
            let dates = Dictionary(replicas.map { ($0.0.lastPathComponent, $0.1.contentModificationDate ?? .distantPast) }, uniquingKeysWith: { first, _ in first })
            if dates == seen { return nil }
            // Every file still in iCloud Drive starts downloading on this pass, not one a pass.
            var waiting = false
            for (file, values) in replicas where values.ubiquitousItemDownloadingStatus == .notDownloaded || file.pathExtension == "icloud" {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file); waiting = true
            }
            if waiting { throw TrainingError.invalid("Waiting for iCloud Drive to download device data.") }
            return (try replicas.map { file, values in
                guard (values.fileSize ?? 0) <= 100_000_000 else { throw TrainingError.invalid("Sync file is too large.") }
                return try DeviceSyncState.decode(Data(contentsOf: file))
            }, dates)
        }
    }
    /// This device's own copy in the folder, for a pass that could not read the rest. None when there is no copy or it
    /// is damaged; this device's replica then replaces it. A copy that can't be read now is not known to be damaged,
    /// and one a newer build may have written is kept for it, so those throw and a later pass tries again.
    static func own(_ configuration: FolderSyncConfiguration) throws -> [DeviceSyncState] {
        let folder = try resolve(configuration).url
        return try coordinated(folder, writing: false) { root in
            let directory = root.appendingPathComponent("Lifting Sync/Devices", isDirectory: true), name = "\(configuration.deviceID.uuidString).json"
            let file = directory.appendingPathComponent(name)
            let values = try? file.resourceValues(forKeys: [.fileSizeKey, .ubiquitousItemDownloadingStatusKey])
            if values?.ubiquitousItemDownloadingStatus == .notDownloaded || FileManager.default.fileExists(atPath: directory.appendingPathComponent(".\(name).icloud").path) {
                try? FileManager.default.startDownloadingUbiquitousItem(at: file)
                throw TrainingError.invalid("Waiting for iCloud Drive to download device data.")
            }
            guard FileManager.default.fileExists(atPath: file.path) else { return [] }
            guard (values?.fileSize ?? 0) <= LocalRepository.sizeLimit else { throw TrainingError.invalid("Sync file is too large.") }
            return try DeviceSyncState.decodeUnlessDamaged(Data(contentsOf: file)).map { [$0] } ?? []
        }
    }
    /// Writes this device's files. Returns a new bookmark for the folder, with its name, when the saved one was stale,
    /// and the date of this device's replica in the folder when it was given one.
    @discardableResult static func write(_ configuration: FolderSyncConfiguration, state: Data?, backup: Data?, recovery: Data?) throws -> (folder: (bookmark: Data, name: String)?, replica: Date?) {
        guard state != nil || backup != nil || recovery != nil else { return (nil, nil) }
        let (folder, renewed) = try resolve(configuration)
        let replica = try coordinated(folder, writing: true) { root -> Date? in
            let base = root.appendingPathComponent("Lifting Sync", isDirectory: true)
            func write(_ bytes: Data, _ path: String, onlyIfMissing: Bool = false) throws {
                let file = base.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: file.path) {
                    if onlyIfMissing { return }
                    if (try? Data(contentsOf: file)) == bytes { return }
                }
                try bytes.write(to: file, options: .atomic)
            }
            let id = configuration.deviceID.uuidString
            if let state { try write(state, "Devices/\(id).json") }
            if let backup {
                try write(backup, "Backups/\(id)-latest.json")
                try write(backup, "Backups/\(id)-daily-\(day()).json", onlyIfMissing: true)
                try prune(base.appendingPathComponent("Backups"), prefix: id + "-daily-", keeping: 14)
            }
            if let recovery {
                try write(recovery, "Recovery/\(id)-\(Int64(Date().timeIntervalSince1970 * 1000)).json")
                try prune(base.appendingPathComponent("Recovery"), prefix: id, keeping: 30)
            }
            guard state != nil else { return nil }
            return try? base.appendingPathComponent("Devices/\(id).json").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        }
        return (renewed.map { ($0, folder.lastPathComponent) }, replica)
    }
    /// The date where the lifter is, as backups are named: "2026-12-10".
    static func day(_ date: Date = Date()) -> String {
        let format = ISO8601DateFormatter(); format.timeZone = .current; format.formatOptions = [.withFullDate]
        return format.string(from: date)
    }
    private static func prune(_ folder: URL, prefix: String, keeping: Int) throws {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for file in files.dropFirst(keeping) { try FileManager.default.removeItem(at: file) }
    }
}

extension AppStore {
    func scheduleFolderSync() {
        guard syncConfiguration.automaticBackup || syncConfiguration.deviceSync else { return }
        pendingSync?.cancel()
        pendingSync = Task {
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            await syncNow()
        }
    }
    var syncConfigURL: URL? { repository?.url.deletingLastPathComponent().appendingPathComponent(FolderSyncConfiguration.fileName) }
    var syncStateURL: URL? { repository?.url.deletingLastPathComponent().appendingPathComponent("sync-revisions.json") }
    /// The replica a merge writes before the merged library is saved, until the replica itself is written.
    var syncStagingURL: URL? { repository?.url.deletingLastPathComponent().appendingPathComponent("sync-revisions.pending.json") }
    /// Settles a merge a pass saved without its replica, before anything edits the library it read, so an edit made
    /// after the relaunch is never taken for the merge. A library the staged replica describes takes it as its
    /// replica. Otherwise the replica takes in each staged record the library holds, and the staged clock, so later
    /// edits come after the revisions that merge took in. A replica with no records yet first takes up its own copy in
    /// the folder; the pass that does so takes in the staged records then.
    func settleStagedMerge() {
        guard let staging = syncStagingURL, let stateURL = syncStateURL,
              let staged = (try? Data(contentsOf: staging)).flatMap({ try? DeviceSyncState.decode($0) }) else { return }
        let files = FileManager.default
        let replica = files.fileExists(atPath: stateURL.path) ? (try? Data(contentsOf: stateURL)).flatMap { try? DeviceSyncState.decode($0) } : nil
        var settled: DeviceSyncState
        if !staged.records.isEmpty, staged.describes(data) { settled = staged }
        else if let replica, !replica.records.isEmpty { settled = replica; settled.adopt(staged, heldBy: data) }
        else { return }
        guard (try? settled.encoded().write(to: stateURL, options: .atomic)) != nil else { return }
        try? files.removeItem(at: staging)
    }
    /// Empties the staged replica of records that no longer describe the library, keeping its clock. A file that
    /// can't be read or rewritten is removed.
    func keepOnlyStagedClock() {
        guard let staging = syncStagingURL, FileManager.default.fileExists(atPath: staging.path) else { return }
        let clockOnly = (try? Data(contentsOf: staging)).flatMap { try? DeviceSyncState.decode($0) }.map { staged in
            var kept = staged; kept.records = [:]; return kept
        }
        if (try? clockOnly?.encoded().write(to: staging, options: .atomic)) == nil { try? FileManager.default.removeItem(at: staging) }
    }
    /// Starts sync over: a pass still finishing applies nothing, and the next one runs once it ends.
    func restartFolderSync() {
        syncGeneration += 1
        let generation = syncGeneration
        Task {
            guard await waitForFolderSync(), generation == syncGeneration else { return }
            await syncNow()
        }
    }
    /// The install marker. Device backups leave this file out.
    var syncInstallURL: URL? { repository?.url.deletingLastPathComponent().appendingPathComponent("sync-install") }
    /// The workouts this device last synced that `library` lacks, counted from `replica(takingUp: copy)`. Device sync
    /// records a deletion of each, which the other devices apply; before the first sync there are none.
    func syncedWorkoutsMissing(from library: TrainingData, takingUp copy: DeviceSyncState?) -> Int {
        replica(takingUp: copy)?.workoutsMissing(from: library).count ?? 0
    }
    /// This device's own copy in the folder, as a replica that starts over takes it up, because its file was lost or
    /// could not be read. Nil while the replica holds records, and while the copy can't be read; the next sync then
    /// keeps the copy's workouts. Nothing is installed here: a confirmation counts from the copy and installs it only
    /// once confirmed.
    func syncCopyToTakeUp() async -> DeviceSyncState? {
        let configuration = syncConfiguration
        guard syncState?.records.isEmpty ?? true,
              let own = try? await Task.detached(priority: .userInitiated, operation: { try SyncFolderIO.own(configuration) }).value else { return nil }
        var state = DeviceSyncState(deviceID: configuration.deviceID)
        return state.resume(from: own) ? state : nil
    }
    /// The replica once `copy` is taken up: `copy` while the replica still holds no records under the same identity,
    /// otherwise the replica as it is.
    func replica(takingUp copy: DeviceSyncState?) -> DeviceSyncState? {
        guard let copy, syncState?.records.isEmpty ?? true, copy.deviceID == syncConfiguration.deviceID else { return syncState }
        return copy
    }
    /// What turning Sync Between Devices on deletes from the other devices, and the copy that count took up.
    struct DeviceSyncPreview: Sendable {
        let lost: Int
        fileprivate let copy: DeviceSyncState?
    }
    func previewDeviceSync() async -> DeviceSyncPreview {
        let copy = await syncCopyToTakeUp()
        return DeviceSyncPreview(lost: syncedWorkoutsMissing(from: data, takingUp: copy), copy: copy)
    }
    /// Turns Sync Between Devices on once its deletions are confirmed, taking up the copy they were counted from.
    func turnOnDeviceSync(_ preview: DeviceSyncPreview) {
        syncState = replica(takingUp: preview.copy)
        configureSync { $0.deviceSync = true }
    }
    /// Reads the saved backup and sync settings once. Not while the library is locked: they stay locked with it.
    func loadSyncConfigurationOnce() {
        guard !syncConfigurationLoaded, !libraryLocked else { return }
        loadSyncConfiguration(); syncConfigurationLoaded = true
    }
    func loadSyncConfiguration() {
        guard let url = syncConfigURL else { return }
        do {
            let saved = FileManager.default.fileExists(atPath: url.path)
            let read = saved ? savedSyncConfiguration(at: url) : nil
            if let read { syncConfiguration = read }
            if let stateURL = syncStateURL, FileManager.default.fileExists(atPath: stateURL.path) { syncState = try DeviceSyncState.decode(Data(contentsOf: stateURL)) }
            if saved && read == nil { try pauseForUnreadableConfiguration() } else if saved { try checkInstall() }
            if let syncState { guard syncState.deviceID == syncConfiguration.deviceID else { throw TrainingError.invalid("Sync device identity mismatch.") } }
            syncMemory.savedState = syncState
        } catch { syncConfiguration.automaticBackup = false; syncConfiguration.deviceSync = false; syncPaused = "Sync paused: \(error.localizedDescription)" }
    }
    /// A configuration that can't be read starts over without a folder, and stays on disk until the folder is chosen
    /// again, so each launch says so. On this install the replica keeps its identity, so choosing the folder again
    /// continues it and its clock rather than starting another. A device restored or moved from a backup has no
    /// install marker, so its replica takes a new identity, as `checkInstall` gives one.
    private func pauseForUnreadableConfiguration() throws {
        let installed = syncInstallURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        if !installed { syncConfiguration.deviceID = try renewReplicaIdentity() } else if let syncState { syncConfiguration.deviceID = syncState.deviceID }
        syncPaused = "Backup and sync paused: their settings could not be read. Choose the folder and turn them on again."
    }
    /// The saved configuration, or nil when it can't be read; that file is then kept beside it as
    /// `folder-sync.json.unreadable-<time>`.
    private func savedSyncConfiguration(at url: URL) -> FolderSyncConfiguration? {
        guard let saved = try? JSONDecoder().decode(FolderSyncConfiguration.self, from: Data(contentsOf: url)) else {
            LocalRepository.keepUnreadable(url)
            return nil
        }
        return saved
    }
    /// A configuration restored from a device backup, or moved to a new device, would give this device the identity
    /// of the one it came from, and both would write one replica. Its marker is left out of backups, so such a copy
    /// finds none and takes a new identity. The replica keeps its records and its clock, so this device's next edits
    /// are numbered above the counters it had reached and never repeat a revision the other device wrote.
    /// On this install, a replica that names another identity than the configuration comes from a pass that moved
    /// this device to a new identity and stopped before saving both. Build 46 saved the configuration first, so
    /// either file can hold the newer one, and the replica's can be the identity another install still writes under.
    /// It takes a new identity too, which no other install has.
    private func checkInstall() throws {
        // An earlier build's configuration stays with this install.
        guard let installMarker = syncConfiguration.installMarker else { try saveSyncConfiguration(syncConfiguration); return }
        let marker = syncInstallURL.flatMap { try? Data(contentsOf: $0) }.flatMap { UUID(uuidString: String(decoding: $0, as: UTF8.self)) }
        let installed = marker == installMarker
        guard !installed || syncState.map({ $0.deviceID != syncConfiguration.deviceID }) == true else { return }
        // The replica first, then the marker and the configuration: a launch stopped in between takes another identity.
        var next = syncConfiguration; next.deviceID = try renewReplicaIdentity()
        if !installed { next.installMarker = nil }
        try saveSyncConfiguration(next)
    }
    /// A new identity for this device, written to its replica before anything else names it.
    private func renewReplicaIdentity() throws -> UUID {
        let id = UUID()
        if var state = syncState, let stateURL = syncStateURL {
            state.deviceID = id
            try state.encoded().write(to: stateURL, options: .atomic); syncState = state
        }
        return id
    }
    /// Writes the configuration. One without a marker gets a new one, written first, to a file device backups leave out.
    func saveSyncConfiguration(_ configuration: FolderSyncConfiguration) throws {
        guard let url = syncConfigURL, var markerURL = syncInstallURL else { throw TrainingError.invalid("Use a saved library to enable backup and sync.") }
        var next = configuration
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if next.installMarker == nil {
            let marker = UUID()
            try Data(marker.uuidString.utf8).write(to: markerURL, options: .atomic)
            var values = URLResourceValues(); values.isExcludedFromBackup = true
            try markerURL.setResourceValues(values)
            next.installMarker = marker
        }
        try JSONEncoder().encode(next).write(to: url, options: .atomic)
        syncConfiguration = next
        syncPaused = nil
    }
    func configureSync(_ change: (inout FolderSyncConfiguration) -> Void) {
        var next = syncConfiguration; change(&next)
        do {
            try saveSyncConfiguration(next)
            // With device sync off, a library waiting for recovery stops waiting, so turning sync on again later
            // captures it like any other.
            if !next.deviceSync, data.needsSyncRecovery != nil || data.syncRecoveryBaseline != nil { perform { $0.clearSyncRecovery() } }
            // A backup in the previous folder cannot cover the first ten minutes
            // in a new one. Keep only the local replica and any pass still finishing.
            syncMemory = FolderSyncMemory(running: syncMemory.running, savedState: syncMemory.savedState)
            lastFolderSync = nil
            restartFolderSync()
            if !next.automaticBackup && !next.deviceSync { syncStatus = "Off" }
        } catch { self.error = error.localizedDescription }
    }
    func chooseSyncFolder(_ url: URL) {
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let bookmark = try url.bookmarkData(options: SyncFolderIO.bookmarkOptions, includingResourceValuesForKeys: nil, relativeTo: nil)
            configureSync { $0.bookmark = bookmark; $0.name = url.lastPathComponent }
        } catch { self.error = error.localizedDescription }
    }
    /// Saves the configuration with the identity of the replica last written, once a pass has moved this device to a
    /// new one, and returns this device's identity. The replica names it first, as `checkInstall` orders it.
    private func saveReplicaIdentity() throws -> UUID {
        if let id = syncMemory.savedState?.deviceID, id != syncConfiguration.deviceID {
            var next = syncConfiguration; next.deviceID = id; try saveSyncConfiguration(next)
        }
        return syncConfiguration.deviceID
    }
    /// Keeps a bookmark renewed during a pass, with the folder's name, without starting sync over.
    private func renew(_ folder: (bookmark: Data, name: String)?) {
        guard let folder else { return }
        var next = syncConfiguration; next.bookmark = folder.bookmark; next.name = folder.name
        try? saveSyncConfiguration(next)
    }
    private func showSyncStatus(_ text: String) { if syncStatus != text { syncStatus = text } }
    func runSyncLoop() async {
        while !Task.isCancelled {
            loadSyncConfigurationOnce()
            await syncNow()
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
        }
    }
    func waitForFolderSync() async -> Bool {
        while syncMemory.running {
            do { try await Task.sleep(for: .milliseconds(200)) } catch { return false }
        }
        return !Task.isCancelled
    }
    #if os(iOS)
    /// Runs the sync a change scheduled, or the one under way, to its end before the app can be suspended, so a
    /// workout finished just before leaving reaches the folder.
    func syncBeforeSuspend() {
        guard syncConfiguration.automaticBackup || syncConfiguration.deviceSync else { return }
        pendingSync?.cancel()
        let time = BackgroundTime("Folder sync")
        Task {
            if await waitForFolderSync() { await syncNow() }
            time.end()
        }
    }
    #endif
    /// `force` writes everything now, as Sync Now does, even when nothing has changed.
    func syncNow(force: Bool = false) async {
        // A pass under way may only be checking the folder; Sync Now runs when it ends.
        if force {
            let requested = syncGeneration
            guard await waitForFolderSync(), requested == syncGeneration else { return }
        }
        let configuration = syncConfiguration, generation = syncGeneration
        guard !syncMemory.running, !storageBlocked, repository != nil, configuration.bookmark != nil,
              configuration.automaticBackup || configuration.deviceSync else { return }
        let wantsPull = configuration.deviceSync && data.activeSession == nil, today = SyncFolderIO.day()
        // During a workout the backup is written at most every ten minutes. Finishing writes it in full.
        let backup = configuration.automaticBackup && (force || data.activeSession == nil || Date().timeIntervalSince(syncMemory.backup ?? .distantPast) >= 600)
        // A library the last pass wrote everything for has nothing new to write, unless its backup was held back and
        // is due now. With device sync on, the folder is still checked for other devices' changes.
        let unchanged = !force && data == syncMemory.data && today == syncMemory.day && !(syncMemory.backupHeld && backup)
        guard !unchanged || wantsPull else { return }
        syncMemory.running = true
        if !unchanged { syncing = true }
        defer { syncMemory.running = false; if syncing { syncing = false } }
        do {
            let seen = unchanged ? syncMemory.replicas : nil
            let read = try await Task.detached(priority: .utility) { wantsPull ? try SyncFolderIO.read(configuration, unless: seen) : nil }.value
            // Nothing changed here or in the folder since the last pass.
            guard generation == syncGeneration, !unchanged || read != nil else { return }
            if !syncing { syncing = true }
            // Capturing, merging and encoding years of history happen off the main thread, on a snapshot.
            let snapshot = data, pull = wantsPull && snapshot.activeSession == nil, remote = read?.replicas
            let state = syncState ?? DeviceSyncState(deviceID: configuration.deviceID), beforeSync = repository?.url.appendingPathExtension("before-sync"), resumed = syncMemory.resumed
            let staging = syncStagingURL
            let pass = try await Task.detached(priority: .utility) {
                try SyncPass(snapshot: snapshot, state: state, remote: pull ? remote : nil, resumed: resumed, backup: backup, staging: staging)
            }.value
            guard generation == syncGeneration else { return }
            // An edit made meanwhile isn't in the merge; applying it would lose that edit, and keeping the
            // captured state would later replay the older copy over the other device's change. Try again.
            if pass.merged != nil, data != snapshot { scheduleFolderSync(); return }
            if let merged = pass.merged {
                // Only a merge that is applied stages its replica, and before anything can save the merged library,
                // so a library saved with the merge always has its revisions on disk. The library is then saved off the
                // main thread like an edit; the replica that holds the merge is written after it.
                if let staging, let bytes = pass.stateBytes { try bytes.write(to: staging, options: .atomic) }
                data = merged; watchForForgottenWorkout()
                saver?.schedule(merged) { [weak self] error in Task { @MainActor in self?.saveFailed(error) } }
            }
            syncState = pass.state
            if pull, remote != nil { syncMemory.resumed = true }
            var target = syncConfiguration
            let stateURL = syncStateURL, saver = self.saver, saved = syncMemory.savedState
            try await Task.detached(priority: .utility) {
                if let beforeSync, let copy = pass.premerge { try copy.write(to: beforeSync, options: .atomic) }
                try saver?.flush()
                try pass.saveState(to: stateURL, staging: staging, unless: saved)
            }.value
            if pass.stateBytes != nil { syncMemory.savedState = pass.state }
            // A restore or a change of folder meanwhile leaves the folder to the pass it starts.
            guard generation == syncGeneration else { return }
            // Another install wrote under this device's identity, so the pass moved this device to a new one.
            target.deviceID = try saveReplicaIdentity()
            let written = try await Task.detached(priority: .utility) { [target] in
                try SyncFolderIO.write(target, state: target.deviceSync ? pass.stateBytes : nil, backup: pass.backup, recovery: pass.recovery)
            }.value
            guard generation == syncGeneration else { return }
            renew(written.folder)
            if pass.backup != nil { syncMemory.backup = Date() }
            // This device's replica as just written, so the next pass doesn't take it for another device's change.
            var replicas = read?.seen
            if let date = written.replica { replicas?["\(target.deviceID.uuidString).json"] = date }
            syncMemory.data = pass.merged ?? snapshot; syncMemory.day = today; syncMemory.replicas = replicas
            syncMemory.backupHeld = configuration.automaticBackup && !backup
            lastFolderSync = Date()
            showSyncStatus(data.activeSession != nil && configuration.deviceSync ? "Device merge waits until the workout ends." : "Saved")
        } catch {
            guard generation == syncGeneration else { return }
            await syncOwnChanges(after: error.localizedDescription, backup: backup, generation: generation)
        }
    }
    /// What a pass that failed still writes, `message` being why it failed. A folder that can't be read or merged
    /// still gets this device's own changes and its backup; a replica that can't be captured still leaves the backup.
    /// The replica first takes up this device's own copy in the folder, if it hasn't yet; while that copy can't be
    /// read, or the library waits for recovery, only the backup is written.
    private func syncOwnChanges(after message: String, backup: Bool, generation: Int) async {
        if !syncing { syncing = true }
        let configuration = syncConfiguration, snapshot = data, stateURL = syncStateURL, staging = syncStagingURL, saved = syncMemory.savedState, resumed = syncMemory.resumed
        var state = syncState ?? DeviceSyncState(deviceID: configuration.deviceID), resumedNow = false
        do {
            if configuration.deviceSync && !resumed, let own = try? await Task.detached(priority: .utility, operation: { try SyncFolderIO.own(configuration) }).value {
                var resuming = state
                // A copy that holds workouts the library lacks waits for a pass that merges it, which brings them back.
                if !resuming.resume(from: own) || resuming.workoutsMissing(from: snapshot).isEmpty { state = resuming; resumedNow = true }
            }
            let pass = try? await Task.detached(priority: .utility) { [state, resumedNow] in
                try SyncPass(snapshot: snapshot, state: state, remote: nil, resumed: resumed || resumedNow, backup: backup, staging: staging)
            }.value
            guard generation == syncGeneration else { return }
            if let pass {
                syncState = pass.state
                if resumedNow { syncMemory.resumed = true }
            }
            var target = syncConfiguration
            let saver = self.saver
            try await Task.detached(priority: .utility) {
                try saver?.flush()
                try pass?.saveState(to: stateURL, staging: staging, unless: saved)
            }.value
            if let pass, pass.stateBytes != nil { syncMemory.savedState = pass.state }
            guard generation == syncGeneration else { return }
            target.deviceID = try saveReplicaIdentity()
            let written = try await Task.detached(priority: .utility) { [target] in
                let copy = pass == nil && backup ? try LocalRepository.encode(snapshot.withoutHealthData) : pass?.backup
                return try SyncFolderIO.write(target, state: target.deviceSync ? pass?.stateBytes : nil, backup: copy, recovery: nil)
            }.value
            guard generation == syncGeneration else { return }
            renew(written.folder)
            if backup { syncMemory.backup = Date() }
            showSyncStatus(backup ? "Backup saved. Sync: \(message)" : message)
        } catch { showSyncStatus(backup && error.localizedDescription != message ? "\(message) Backup: \(error.localizedDescription)" : message) }
    }
}

/// One sync's work on a snapshot of the library, done off the main thread: the replica captures the library,
/// merges other devices' replicas when pulling, and everything to be written is encoded.
private struct SyncPass: Sendable {
    var state: DeviceSyncState
    /// The library after a merge that changed it; nil when nothing came from other devices.
    var merged: TrainingData?
    /// The library before that merge, without Apple Health values, for the shared folder, which may be iCloud Drive.
    var recovery: Data?
    /// The library before that merge with them, for this device's own copy beside the library.
    var premerge: Data?
    /// Nil while the replica waits to take up this device's own copy in the folder, and while the library waits for
    /// the pull that reconciles it.
    var stateBytes: Data?
    var backup: Data?

    /// `resumed` says the replica already took up this device's own copy in the folder, as a pass given `remote` does.
    /// `staging` is where an applied merge's replica waits for the merged library to be saved; one left there by a pass
    /// that stopped before writing its replica gives the capture the revisions that merge saved to the library. A pass
    /// writes no file: what it made may never be applied.
    init(snapshot: TrainingData, state: DeviceSyncState, remote: [DeviceSyncState]?, resumed: Bool, backup: Bool, staging: URL?) throws {
        var state = state
        let waiting = remote == nil && (!resumed || snapshot.needsSyncRecovery == true)
        // An unreadable staged replica is left out, and replaced or removed with the next replica written.
        let staged = staging.flatMap { try? DeviceSyncState.decode(Data(contentsOf: $0)) }
        if let remote {
            let merged = try state.synchronize(snapshot, with: remote, adopting: staged)
            if merged != snapshot {
                self.merged = merged
                premerge = try LocalRepository.encode(snapshot)
                recovery = try LocalRepository.encode(snapshot.withoutHealthData)
            }
        } else if !waiting {
            try state.capture(snapshot, adopting: staged)
        }
        self.state = state
        stateBytes = waiting ? nil : try state.encoded()
        self.backup = backup ? try LocalRepository.encode((merged ?? snapshot).withoutHealthData) : nil
    }

    /// Writes the replica, once the library is saved, unless `saved` is what the file already holds, and removes the
    /// staged replica it replaces.
    func saveState(to stateURL: URL?, staging: URL?, unless saved: DeviceSyncState?) throws {
        guard let stateURL, let stateBytes else { return }
        if state != saved { try stateBytes.write(to: stateURL, options: .atomic) }
        if let staging { try? FileManager.default.removeItem(at: staging) }
    }
}
