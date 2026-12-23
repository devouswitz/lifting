import Foundation

public struct SyncRevision: Codable, Equatable, Comparable, Sendable {
    public var counter: Int64
    public var device: UUID
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.counter == rhs.counter ? lhs.device.uuidString < rhs.device.uuidString : lhs.counter < rhs.counter }
}

public struct SyncRecord: Codable, Equatable, Sendable {
    public var revision: SyncRevision
    public var payload: Data?
}

/// Each device writes only its own replica. Tombstones prevent old offline copies
/// from resurrecting deleted records. Whole records resolve by logical revision.
public struct DeviceSyncState: Codable, Equatable, Sendable {
    private static let lastRevision = Int64.max - 2
    private static let recordLimit = 500_000
    private var supported: Bool {
        version == 1 && (0...Self.lastRevision).contains(clock) && records.count <= Self.recordLimit
    }
    public var version: Int = 1
    public var deviceID: UUID
    public var clock: Int64 = 0
    public var records: [String: SyncRecord] = [:]
    /// The value each record's payload was encoded from, so a capture encodes only what changed and a merge
    /// decodes only what another device changed. Kept in memory, not in the replica.
    private var captured: [String: any Sendable] = [:]
    public init(deviceID: UUID = UUID()) { self.deviceID = deviceID }
    enum CodingKeys: String, CodingKey { case version, deviceID, clock, records }
    public static func == (a: Self, b: Self) -> Bool { a.version == b.version && a.deviceID == b.deviceID && a.clock == b.clock && a.records == b.records }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]; encoder.dateEncodingStrategy = .millisecondsSince1970; return encoder
    }
    private static func decoder() -> JSONDecoder { let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .millisecondsSince1970; return decoder }
    /// The record kinds this build writes. Records of other kinds come from a newer build and are left as they are.
    static let kinds: Set<String> = ["exercise", "variant", "routine", "program", "session", "warmup", "settype", "bodyweight", "import", "cycle", "weekPreset", "gym", "gymWeights"]
    static func kind(of key: String) -> String { String(key.prefix { $0 != "/" }) }
    /// The workouts this replica holds, deleted ones left out.
    public var sessionIDs: Set<UUID> {
        Set(records.compactMap { key, record in
            guard record.payload != nil, Self.kind(of: key) == "session" else { return nil }
            return UUID(uuidString: String(key.dropFirst("session/".count)))
        })
    }
    /// The workouts this replica holds that `library` lacks. A capture of `library` records the deletion of each,
    /// which every other device then applies.
    public func workoutsMissing(from library: TrainingData) -> Set<UUID> {
        sessionIDs.subtracting(library.sessions.map(\.id))
    }
    /// Untouched starter records are seeds, even on a device that already has
    /// unrelated edits. They must lose to any real edit regardless of device ID.
    private static let starters = [TrainingData.starter(unit: .lb), TrainingData.starter(unit: .kg)]

    /// `staged` is the replica a merge wrote before saving the library, left when the app stopped before the merge
    /// reached this replica. A changed record it holds as the library does, at a revision newer than this replica's,
    /// takes that revision, so the merge never comes back as an edit made here. Any other record is captured as usual.
    public mutating func capture(_ data: TrainingData, adopting staged: DeviceSyncState? = nil) throws {
        try capture(data, keeping: [], adopting: staged)
    }
    /// A capture that records no deletion of the workouts in `kept`.
    private mutating func capture(_ data: TrainingData, keeping kept: Set<UUID>, adopting staged: DeviceSyncState?) throws {
        guard data.needsSyncRecovery != true else {
            throw TrainingError.invalid("Waiting for device sync to recover the library.")
        }
        _ = try data.validated()
        // Starter records are seeds only on a replica's very first capture. A merge staged before it was written took in
        // revisions, so the lifter's edits after it are edits.
        let first = records.isEmpty && max(clock, staged?.clock ?? 0) == 0
        var seeds = Set<String>()
        let encoder = Self.encoder(), decoder = Self.decoder()
        var payloads: [String: Data] = [:], values: [String: any Sendable] = [:], adopted: [String: SyncRecord] = [:]
        func add<T: Codable & Equatable & Sendable>(_ items: [T], kind: String, id: (T) -> UUID) throws {
            for item in items {
                let key = "\(kind)/\(id(item).uuidString)"
                // A value the same as the one last captured keeps the payload already recorded for it.
                if let old = captured[key] as? T, Self.same(old, item), let payload = records[key]?.payload { payloads[key] = payload }
                else {
                    var payload = try encoder.encode(item)
                    // With nothing remembered, as after a relaunch, a recorded payload that still reads as this value
                    // is kept too. It can hold fields a newer app version wrote that this build does not read.
                    if captured[key] == nil, let recorded = records[key]?.payload, recorded != payload,
                       let value = try? decoder.decode(T.self, from: recorded), Self.same(value, item) { payload = recorded }
                    payloads[key] = payload
                }
                if staged != nil, records[key]?.payload != payloads[key], let copy = stagedCopy(of: key, in: staged, where: { payload in
                    payload.flatMap { try? decoder.decode(T.self, from: $0) }.map { Self.same($0, item) } ?? false
                }) { adopted[key] = copy }
                if first, Self.isStarter(item) { seeds.insert(key) }
                values[key] = item
            }
        }
        try add(data.exercises, kind: "exercise", id: \.id); try add(data.variants, kind: "variant", id: \.id)
        try add(data.routines, kind: "routine", id: \.id); try add(data.programs, kind: "program", id: \.id); try add(data.withoutHealthData.sessions, kind: "session", id: \.id)
        try add(data.warmupPresets, kind: "warmup", id: \.id); try add(data.customSetTypes, kind: "settype", id: \.id); try add(data.bodyWeights, kind: "bodyweight", id: \.id)
        try add(data.cycles, kind: "cycle", id: \.id)
        try add(data.weekPresets, kind: "weekPreset", id: \.id)
        try add(data.gyms, kind: "gym", id: \.id)
        try add(data.gymWeights, kind: "gymWeights", id: \.id)
        try add(data.historyImports, kind: "import", id: \.sourceVariantID)
        // A kind this build does not write has no payload here; comparing it would turn it into a deletion.
        let changed = Set(payloads.keys).union(records.keys.filter { Self.kinds.contains(Self.kind(of: $0)) }).filter { records[$0]?.payload != payloads[$0] }
            .subtracting(kept.map { "session/\($0.uuidString)" })
        // A merge saved without its replica raised the clock; a later edit comes after every revision it took in.
        let stagedClock = staged?.clock ?? 0
        guard !changed.isEmpty else { clock = max(clock, stagedClock); captured = values; return }
        for key in changed where payloads[key] == nil { adopted[key] = stagedCopy(of: key, in: staged, where: { $0 == nil }) }
        let edited = changed.subtracting(adopted.keys)
        let base = max(clock, adopted.values.map(\.revision.counter).max() ?? 0, stagedClock)
        guard edited.isEmpty || base < Self.lastRevision else { throw TrainingError.invalid("Sync revision limit reached.") }
        let count = changed.reduce(into: records.count) { if records[$1] == nil { $0 += 1 } }
        guard count <= Self.recordLimit else { throw TrainingError.invalid("Too many sync records.") }
        records.merge(adopted) { $1 }
        clock = base
        if !edited.isEmpty { clock += 1 }
        for key in edited {
            let revision = SyncRevision(counter: seeds.contains(key) ? 0 : clock, device: deviceID)
            records[key] = SyncRecord(revision: revision, payload: payloads[key])
        }
        captured = values
    }

    /// Whether this replica describes `library`: capturing it would change nothing. A merge saved without its replica
    /// left that replica staged, and the library it was saved for is the one it describes.
    public func describes(_ library: TrainingData) -> Bool {
        var probe = self
        probe.captured = [:]
        guard (try? probe.capture(library)) != nil else { return false }
        return probe.clock == clock && probe.records == records
    }

    /// Takes in what a merge saved to `library` before this replica was written: each record `staged` holds as the
    /// library does, at a newer revision, the staged clock, and the identity the pass moved this device to when another
    /// install wrote under its own. Records the library holds otherwise stay as they are here, for the next capture to
    /// compare.
    public mutating func adopt(_ staged: DeviceSyncState, heldBy library: TrainingData) {
        deviceID = staged.deviceID
        var probe = self
        probe.captured = [:]
        if (try? probe.capture(library, adopting: staged)) != nil {
            for (key, record) in staged.records where probe.records[key] == record && records[key] != record { records[key] = record }
        }
        clock = max(clock, staged.clock)
    }

    /// The record `staged` holds for `key`, when its revision is newer than this replica's and its payload `matches`.
    private func stagedCopy(of key: String, in staged: DeviceSyncState?, where matches: (Data?) -> Bool) -> SyncRecord? {
        guard let copy = staged?.records[key], records[key].map({ $0.revision < copy.revision }) ?? true, matches(copy.payload) else { return nil }
        return copy
    }

    /// Whether two values of a record are the same edit. A workout's body weight is left out: every device sets it
    /// from the weigh-ins, which sync as records of their own, so a weigh-in is not an edit of the workouts it covers.
    private static func same<T: Equatable>(_ a: T, _ b: T) -> Bool {
        guard let a = a as? Session, let b = b as? Session else { return a == b }
        return a.withoutBodyWeight == b.withoutBodyWeight
    }

    private static func isStarter<T>(_ item: T) -> Bool {
        switch item {
        case let exercise as Exercise: return starters.contains { $0.exercise(exercise.id) == exercise }
        case let variant as Variant: return starters.contains { $0.variant(variant.id) == variant }
        case let routine as Routine: return starters.contains { $0.routine(routine.id) == routine }
        case let program as TrainingProgram: return starters.contains { $0.program(program.id) == program }
        default: return false
        }
    }

    /// Captures the library and merges `replicas` into it. A library waiting for recovery is an older copy plus the
    /// edits made since, so it is reconciled instead of captured. A failed read or merge leaves both the marker and
    /// revisions intact. `staged` is as in `capture(_:adopting:)`.
    public mutating func synchronize(_ snapshot: TrainingData, with replicas: [DeviceSyncState], adopting staged: DeviceSyncState? = nil) throws -> TrainingData {
        var next = self
        let tookUpCopy = next.resume(from: replicas)
        var local = snapshot
        if local.needsSyncRecovery == true {
            guard local.activeSession == nil else { throw TrainingError.invalid("Device merge waits until the workout ends.") }
            let baseline = local.syncRecoveryBaseline
            local.clearSyncRecovery()
            // A library an earlier build marked has no baseline; nothing in it then counts as changed.
            try next.reconcile(local, since: baseline ?? Self.digests(of: local), with: replicas)
        } else {
            // The lifter confirms the deletion of workouts the library lacks against the replica this device held. A copy
            // taken up from the folder was never counted, so the workouts only it holds stay and the merge brings them back.
            try next.capture(local, keeping: tookUpCopy ? next.workoutsMissing(from: local) : [], adopting: staged)
        }
        let merged = try next.merge(replicas, into: local)
        self = next
        return merged
    }

    /// Records what a recovered library changed since `baseline`, the digests of its records when it was recovered.
    /// A record this replica or another holds at a real revision keeps that copy's version, deletions included,
    /// unless it changed since. Changed and new records are recorded as edits and records deleted since as deletions.
    /// Unchanged records no copy holds at a real revision are added, untouched starter records as seeds, as on a
    /// first sync: a plan trained on either device wins over the other's untouched copy.
    private mutating func reconcile(_ local: TrainingData, since baseline: [String: String], with replicas: [DeviceSyncState]) throws {
        // Every record as the library holds it now; a first capture gives untouched starter records revision 0.
        var current = DeviceSyncState(deviceID: deviceID)
        try current.capture(local)
        let copies = [self] + replicas
        func held(_ key: String) -> Bool { copies.contains { ($0.records[key]?.revision.counter ?? 0) > 0 } }
        guard clock < Self.lastRevision else { throw TrainingError.invalid("Sync revision limit reached.") }
        let counter = clock + 1
        let encoder = Self.encoder()
        var changed = false
        for (key, record) in current.records {
            let edited = try Self.isEdited(key, record.payload, current.captured[key], since: baseline, encoder: encoder)
            guard edited || !held(key), records[key]?.payload != record.payload else { continue }
            let seed = !edited && record.revision.counter == 0 && records[key] == nil
            records[key] = SyncRecord(revision: SyncRevision(counter: seed ? 0 : counter, device: deviceID), payload: record.payload)
            captured[key] = current.captured[key]
            changed = true
        }
        for key in baseline.keys where current.records[key] == nil && copies.contains(where: { $0.records[key]?.payload != nil }) {
            records[key] = SyncRecord(revision: SyncRevision(counter: counter, device: deviceID), payload: nil)
            captured[key] = nil
            changed = true
        }
        if changed { clock = counter }
    }

    /// The digest of each record `data` holds, by sync key, of the payload a capture encodes for it. A workout with a
    /// body weight also has the digest of its payload without one, under a key no record has, which an earlier build
    /// never looks up.
    static func digests(of data: TrainingData) throws -> [String: String] {
        var library = data
        library.clearSyncRecovery()
        var state = DeviceSyncState()
        try state.capture(library)
        var digests = state.records.compactMapValues { $0.payload.map(digest) }
        let encoder = Self.encoder()
        for session in library.withoutHealthData.sessions where session.bodyWeight != nil {
            digests[withoutBodyWeightKey(session.id)] = try digestWithoutBodyWeight(session, encoder: encoder)
        }
        return digests
    }
    /// Whether a record changed since `baseline`. A workout whose body weight alone changed did not, as in `same`.
    private static func isEdited(_ key: String, _ payload: Data?, _ value: (any Sendable)?, since baseline: [String: String], encoder: JSONEncoder) throws -> Bool {
        guard baseline[key] != payload.map(digest) else { return false }
        guard let session = value as? Session else { return true }
        // A workout with no body weight in the baseline has only its whole digest, which is the one without.
        return (baseline[withoutBodyWeightKey(session.id)] ?? baseline[key]) != (try digestWithoutBodyWeight(session, encoder: encoder))
    }
    private static func withoutBodyWeightKey(_ id: UUID) -> String { "session/\(id.uuidString)/without-body-weight" }
    private static func digestWithoutBodyWeight(_ session: Session, encoder: JSONEncoder) throws -> String {
        digest(try encoder.encode(session.withoutBodyWeight))
    }
    /// 64-bit FNV-1a of a payload, in hexadecimal.
    static func digest(_ payload: Data) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in payload { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16)
    }
    /// Takes up this device's own replica as the folder holds it, before a pass that reads the folder captures.
    /// A replica that starts over, because its file was lost or could not be read, resumes from that copy: records
    /// this device has not changed keep their revisions, and its edits are numbered above every revision it published.
    /// A copy further ahead than this replica was written by another install with the same identity, such as an old
    /// phone beside a restored copy of it. This device then goes on under a new identity, above that copy's counters,
    /// and the copy merges as another device's. Returns whether the replica took up the copy.
    @discardableResult public mutating func resume(from replicas: [DeviceSyncState]) -> Bool {
        guard let own = replicas.first(where: { $0.deviceID == deviceID }) else { return false }
        if records.isEmpty { self = own; return true }
        if own.clock > clock { deviceID = UUID(); clock = own.clock }
        return false
    }
    public mutating func merge(_ incoming: [DeviceSyncState], into local: TrainingData) throws -> TrainingData {
        var next = self
        for remote in incoming {
            guard remote.supported else { throw TrainingError.invalid("Unsupported or oversized sync file.") }
            next.clock = max(next.clock, remote.clock)
            for (key, record) in remote.records {
                guard record.revision.counter >= 0, record.revision.counter <= remote.clock else { throw TrainingError.invalid("Invalid sync revision.") }
                if let current = next.records[key] {
                    if current.revision == record.revision, current.payload != record.payload { throw TrainingError.invalid("Conflicting sync revisions. Local data was preserved.") }
                    if current.revision < record.revision { next.records[key] = record; next.captured[key] = nil }
                } else { next.records[key] = record; next.captured[key] = nil }
            }
        }
        guard next.supported else { throw TrainingError.invalid("Unsupported or oversized sync file.") }
        let decoder = Self.decoder(); var result = local
        func values<T: Decodable & Identifiable & Sendable>(_ kind: String, as type: T.Type) throws -> [T] where T.ID == UUID {
            try next.records.keys.sorted().filter { $0.hasPrefix(kind + "/") }.compactMap { key in
                guard let payload = next.records[key]?.payload else { return nil }
                // A record no other device changed still holds the value this device captured.
                if let known = next.captured[key] as? T { return known }
                let value = try decoder.decode(type, from: payload)
                guard key == "\(kind)/\(value.id.uuidString)" else { throw TrainingError.invalid("Sync record identity mismatch.") }
                // Remembered as read, so the next capture keeps the other device's payload, fields this build does
                // not know included, unless the value really changes here.
                next.captured[key] = value
                return value
            }
        }
        // Kinds from a newer app version are kept in the replica but not read, so older devices keep syncing.
        guard next.records.keys.allSatisfy({ key in let parts = key.split(separator: "/"); return parts.count == 2 && UUID(uuidString: String(parts[1])) != nil }) else { throw TrainingError.invalid("Unknown sync record.") }
        result.exercises = try values("exercise", as: Exercise.self); result.variants = try values("variant", as: Variant.self)
        result.routines = try values("routine", as: Routine.self); result.programs = try values("program", as: TrainingProgram.self)
        result.warmupPresets = try values("warmup", as: WarmupPreset.self)
        result.customSetTypes = try values("settype", as: CustomSetType.self)
        result.bodyWeights = try values("bodyweight", as: BodyWeightEntry.self).sorted { $0.date < $1.date }
        result.cycles = try values("cycle", as: Cycle.self)
        result.weekPresets = try values("weekPreset", as: WeekPreset.self)
        result.gyms = try values("gym", as: Gym.self)
        result.gymWeights = try values("gymWeights", as: GymWeights.self)
        // Apple Health values never travel through the shared folder; keep this device's own.
        let health = Dictionary(local.sessions.compactMap { session in session.health.map { (session.id, $0) } }, uniquingKeysWith: { first, _ in first })
        result.sessions = try values("session", as: Session.self).map { session in var value = session; value.health = health[session.id]; return value }.sorted { $0.startedAt < $1.startedAt }
        // Drop exact duplicate imports: a workout one device imported on Build 46 and another on a later build, unedited
        // since, is kept once, under the later id.
        let importedTwice = ExternalHistoryCSV.exactDuplicateImports(in: result.sessions)
        result.sessions.removeAll { importedTwice.contains($0.id) }
        // Workouts this device saved to Apple Health for sessions another device deleted go too.
        let remaining = Set(result.sessions.map(\.id))
        let orphaned = local.sessions.filter { !remaining.contains($0.id) }.flatMap { $0.health?.savedWorkoutIDs ?? [] }
        if !orphaned.isEmpty { result.healthCopiesToDelete = (local.healthCopiesToDelete ?? []) + orphaned }
        result.historyImports = try next.records.keys.sorted().filter { $0.hasPrefix("import/") }.compactMap { key in
            guard let payload = next.records[key]?.payload else { return nil }
            let value = try decoder.decode(HistoryImportLink.self, from: payload)
            guard key == "import/\(value.sourceVariantID.uuidString)" else { throw TrainingError.invalid("Sync import identity mismatch.") }
            next.captured[key] = value; return value
        }
        // Another device deleted the current program: the first of the rest in this device's order takes its place,
        // as when it is deleted here.
        if result.activeProgramID.flatMap(result.program) == nil { result.activeProgramID = Self.ordered(result.programs, like: local.programs, by: \.id).first?.id }
        // The device that deleted an exercise has no copy of its own; another device's replica still holds one.
        let kept = result.keepDeletedInUse(variant: { local.variant($0) ?? Self.lastCopy(of: $0, kind: "variant", in: incoming, as: Variant.self) },
                                           exercise: { local.exercise($0) ?? Self.lastCopy(of: $0, kind: "exercise", in: incoming, as: Exercise.self) })
        result.refreshSessionBodyWeights()
        result.tidyAfterReading()
        result.settleConcurrentEdits()
        // This device's changes for a next workout follow what the others did to its plans.
        for old in local.variants { if let new = result.variant(old.id) { result.carryDayChanges(from: old, to: new) } }
        result.pruneDayChanges()
        result.settleCycles()
        // Anything still broken is a damaged replica, not two ordinary edits. Reject that merge
        // atomically instead of discarding a workout or silently repairing history.
        do { result = try result.validated() }
        catch { throw TrainingError.invalid("Sync needs review because devices edited related records. All device copies and local data were preserved.") }
        // Records are read in key order, so every device settles the steps above the same way. The lists then
        // go back to this device's order, which is the order the lifter arranged programs and saved days in;
        // records new to this device follow.
        result.exercises = Self.ordered(result.exercises, like: local.exercises, by: \.id)
        result.variants = Self.ordered(result.variants, like: local.variants, by: \.id)
        result.routines = Self.ordered(result.routines, like: local.routines, by: \.id)
        result.programs = Self.ordered(result.programs, like: local.programs, by: \.id)
        result.warmupPresets = Self.ordered(result.warmupPresets, like: local.warmupPresets, by: \.id)
        result.customSetTypes = Self.ordered(result.customSetTypes, like: local.customSetTypes, by: \.id)
        result.cycles = Self.ordered(result.cycles, like: local.cycles, by: \.id)
        result.weekPresets = Self.ordered(result.weekPresets, like: local.weekPresets, by: \.id)
        result.gyms = Self.ordered(result.gyms, like: local.gyms, by: \.id)
        result.gymWeights = Self.ordered(result.gymWeights, like: local.gymWeights, by: \.id)
        result.historyImports = Self.ordered(result.historyImports, like: local.historyImports, by: \.sourceVariantID)
        // What came back is recorded in the same merge, newer than its deletion, so the replica this device writes
        // never pairs the deletion with a use of it. A workout imported twice is recorded as deleted, so every device
        // drops that copy.
        if kept || !importedTwice.isEmpty { try next.capture(result) }
        self = next
        return result
    }
    /// The newest copy of a record that any of `replicas` still holds.
    private static func lastCopy<T: Decodable & Identifiable>(of id: UUID, kind: String, in replicas: [DeviceSyncState], as type: T.Type) -> T? where T.ID == UUID {
        let key = "\(kind)/\(id.uuidString)"
        guard let payload = replicas.compactMap({ $0.records[key] }).filter({ $0.payload != nil }).max(by: { $0.revision < $1.revision })?.payload,
              let value = try? decoder().decode(type, from: payload), value.id == id else { return nil }
        return value
    }
    /// `merged` with the records `local` has in `local`'s order, and the rest after them in the order they came.
    private static func ordered<T>(_ merged: [T], like local: [T], by id: (T) -> UUID) -> [T] {
        let place = Dictionary(local.enumerated().map { (id($0.element), $0.offset) }, uniquingKeysWith: { first, _ in first })
        let known = merged.filter { place[id($0)] != nil }.sorted { place[id($0)]! < place[id($1)]! }
        return known + merged.filter { place[id($0)] == nil }
    }
    /// A replica larger than other devices read is refused here, before it is written.
    public func encoded(limit: Int = LocalRepository.sizeLimit) throws -> Data {
        try validateRevisions()
        let bytes = try Self.encoder().encode(self)
        guard bytes.count <= limit else { throw TrainingError.invalid("Sync file is too large.") }
        return bytes
    }
    public static func decode(_ bytes: Data, limit: Int = LocalRepository.sizeLimit) throws -> DeviceSyncState {
        guard bytes.count <= limit else { throw TrainingError.invalid("Sync file is too large.") }
        let state = try decoder().decode(Self.self, from: bytes)
        try state.validateRevisions()
        return state
    }
    /// The replica `bytes` hold, or nil when they are damaged. Bytes this build refuses because a newer build may
    /// write them, past its size limit, its number of records or its version, are not damaged: they throw, so the
    /// copy is kept for a build that reads it.
    public static func decodeUnlessDamaged(_ bytes: Data, limit: Int = LocalRepository.sizeLimit) throws -> DeviceSyncState? {
        do { return try decode(bytes, limit: limit) } catch {
            guard bytes.count <= limit, !isNewer(bytes) else { throw error }
            return nil
        }
    }
    private static func isNewer(_ bytes: Data) -> Bool {
        struct Header: Decodable { let version: Int }
        if let header = try? decoder().decode(Header.self, from: bytes), header.version != 1 { return true }
        return ((try? decoder().decode(Self.self, from: bytes))?.records.count ?? 0) > recordLimit
    }
    private func validateRevisions() throws {
        guard supported, records.values.allSatisfy({ (0...clock).contains($0.revision.counter) }) else {
            throw TrainingError.invalid("Unsupported or invalid sync file.")
        }
    }
}

private extension Session {
    var withoutBodyWeight: Session { var session = self; session.bodyWeight = nil; return session }
}

extension TrainingData {
    /// Marks a library that may be older than this device's synced copy, as one loaded from `.previous`, so device
    /// sync reconciles it at the next pull instead of capturing it. A library already marked keeps its baseline, so
    /// what was changed after the first recovery still counts as changed.
    public mutating func markForSyncRecovery() {
        guard needsSyncRecovery != true || syncRecoveryBaseline == nil else { return }
        syncRecoveryBaseline = try? DeviceSyncState.digests(of: self)
        needsSyncRecovery = true
    }
    /// Ends a recovery without reconciling, as when device sync is off or a backup is restored. The library is then
    /// captured like any other.
    public mutating func clearSyncRecovery() {
        needsSyncRecovery = nil
        syncRecoveryBaseline = nil
    }

    /// An exercise one device deleted while another put it in a day or a workout stays: the exercise, and any plan
    /// of it in use, come back from the copies `variant` and `exercise` find, on the device that used it and on the
    /// one that deleted it. Returns whether anything came back.
    mutating func keepDeletedInUse(variant copy: (UUID) -> Variant?, exercise copyOfExercise: (UUID) -> Exercise?) -> Bool {
        let items = (sessions + [activeSession].compactMap { $0 }).flatMap(\.exercises)
        var kept = false
        // A plan that comes back can name another deleted plan as the one it was swapped in for.
        while true {
            let plans = Set(variants.map(\.id))
            let usedPlans = Set(routines.flatMap(\.slots).map(\.variantID) + items.map(\.variantID) + historyImports.map(\.variantID) + variants.compactMap(\.substitutionSourceID))
            let missing = usedPlans.subtracting(plans).sorted { $0.uuidString < $1.uuidString }.compactMap(copy)
            guard !missing.isEmpty else { break }
            variants += missing; kept = true
        }
        let library = Set(exercises.map(\.id))
        let usedExercises = Set(variants.map(\.exerciseID) + items.map(\.exerciseID) + historyImports.map(\.exerciseID))
        let missing = usedExercises.subtracting(library).sorted { $0.uuidString < $1.uuidString }.compactMap(copyOfExercise)
        exercises += missing
        return kept || !missing.isEmpty
    }

    /// Two devices can each make a valid edit that the other's contradicts: one deletes a program's day while the
    /// other finishes that program's workout, or both create a set type with the same name. A merge settles these
    /// the same way on every device, so sync never stops over them.
    mutating func settleConcurrentEdits() {
        // A program keeps the days that still exist; its next day stays the same day, or the one after it.
        let dayIDs = Set(routines.map(\.id))
        for p in programs.indices {
            let program = programs[p]
            let kept = program.dayIDs.enumerated().filter { dayIDs.contains($0.element) }
            guard kept.count != program.dayIDs.count || !(program.dayIDs.isEmpty || program.dayIDs.indices.contains(program.nextDayIndex)) else { continue }
            programs[p].dayIDs = kept.map(\.element)
            programs[p].nextDayIndex = kept.firstIndex { $0.offset >= program.nextDayIndex } ?? 0
        }
        // Custom set types with one name become the one with the lowest id, wherever they are used.
        var replaced: [UUID: UUID] = [:]
        for same in Dictionary(grouping: customSetTypes, by: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).values where same.count > 1 {
            let keeper = same.min { $0.id.uuidString < $1.id.uuidString }!
            for type in same where type.id != keeper.id { replaced[type.id] = keeper.id }
        }
        guard !replaced.isEmpty else { return }
        customSetTypes.removeAll { replaced[$0.id] != nil }
        func remap(_ plan: inout SetPlan) { if let id = plan.customTypeID, let keeper = replaced[id] { plan.customTypeID = keeper } }
        updatePlans { plan in for s in plan.sets.indices { remap(&plan.sets[s]) } }
        for i in sessions.indices { for e in sessions[i].exercises.indices { for s in sessions[i].exercises[e].sets.indices { remap(&sessions[i].exercises[e].sets[s].plan) } } }
        if activeSession != nil { for e in activeSession!.exercises.indices { for s in activeSession!.exercises[e].sets.indices { remap(&activeSession!.exercises[e].sets[s].plan) } } }
        settings.quickAdd = settings.quickAdd?.map { slot in
            guard slot.hasPrefix("type:"), let id = UUID(uuidString: String(slot.dropFirst(5))), let keeper = replaced[id] else { return slot }
            return "type:\(keeper.uuidString)"
        }
    }
}
