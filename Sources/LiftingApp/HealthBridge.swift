import Foundation
import LiftingCore
#if canImport(HealthKit) && os(iOS)
import HealthKit
import WatchConnectivity

/// Reads workouts from Apple Health and, when saving is on, writes Setform's own.
/// Workouts from an Apple Watch or another app are only read; Setform deletes only workouts it saved.
@MainActor
final class HealthBridge {
    static var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }
    private static let bpm = HKUnit.count().unitDivided(by: .minute())
    private let store = HKHealthStore()
    private let energy = HKQuantityType(.activeEnergyBurned)
    private let heartRate = HKQuantityType(.heartRate)
    private var observer: HKObserverQuery?
    private let watch = WatchPairing()

    init() { watch.start() }

    func requestAccess(write: Bool) async throws {
        try await store.requestAuthorization(toShare: write ? [HKObjectType.workoutType()] : [], read: [HKObjectType.workoutType(), energy, heartRate])
    }
    /// Apple Health reports whether Setform may save workouts; read access is never revealed.
    var canSave: Bool { store.authorizationStatus(for: HKObjectType.workoutType()) == .sharingAuthorized }
    /// True when no Apple Watch is paired, so no watch workout is on its way. False until that is known.
    var noWatch: Bool { watch.noWatch }

    /// Calls `changed` whenever workouts change in Apple Health while Setform is running.
    func observe(_ changed: @escaping @Sendable () -> Void) {
        guard observer == nil else { return }
        let query = HKObserverQuery(sampleType: HKObjectType.workoutType(), predicate: nil) { _, completion, error in
            if error == nil { changed() }
            completion()
        }
        observer = query
        store.execute(query)
    }
    func stopObserving() {
        if let observer { store.stop(observer) }
        observer = nil
    }

    /// The newest 2,000 workouts that overlap `range`, in time order. Heart rate is looked up separately only for
    /// workouts near a session.
    func workouts(in range: DateInterval, near windows: [DateInterval]) async throws -> [HealthWorkout] {
        let predicate = HKQuery.predicateForSamples(withStart: range.start, end: range.end, options: [])
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(predicate)], sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 2000)
        return try await read(descriptor.result(for: store), near: windows).sorted { $0.start < $1.start }
    }

    /// Setform's own workouts with these ids that Health still has.
    func ownWorkouts(_ ids: [UUID], near windows: [DateInterval]) async throws -> [HealthWorkout] {
        guard !ids.isEmpty else { return [] }
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObjects(with: Set(ids)))], sortDescriptors: [SortDescriptor(\.startDate)])
        return try await read(descriptor.result(for: store), near: windows).filter(\.isOwn)
    }

    private func read(_ workouts: [HKWorkout], near windows: [DateInterval]) async throws -> [HealthWorkout] {
        let own = HKSource.default().bundleIdentifier
        var result: [HealthWorkout] = []
        for workout in workouts {
            let isOwn = workout.sourceRevision.source.bundleIdentifier == own
            let sessionID = (workout.metadata?[HKMetadataKeyExternalUUID] as? String).flatMap(UUID.init(uuidString:))
            let kcal = workout.statistics(for: energy)?.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? LegacyWorkoutEnergy.kilocalories(workout)
            var rate = workout.statistics(for: heartRate)?.averageQuantity()?.doubleValue(for: Self.bpm)
            let span = DateInterval(start: workout.startDate, end: max(workout.startDate, workout.endDate))
            let near = windows.filter { $0.intersects(span) }.count
            if rate == nil, !isOwn, near > 0 { rate = try? await averageHeartRate(from: workout.startDate, to: workout.endDate) }
            // A workout kept running across two sessions is split by when its energy was burned.
            let segments = !isOwn && near > 1 ? try? await energySegments(of: workout) : nil
            result.append(HealthWorkout(id: workout.uuid, start: workout.startDate, end: workout.endDate, sourceName: Self.sourceName(workout), isOwn: isOwn,
                                        sessionID: isOwn ? sessionID : nil, activityName: Self.activityName(workout.workoutActivityType),
                                        activeKcal: kcal.flatMap { $0 > 0 ? $0 : nil }, averageHeartRate: rate.flatMap { (20...300).contains($0) ? $0 : nil },
                                        energySegments: segments))
        }
        return result
    }

    /// Saves a workout for part or all of a session, tagged with the session so Setform can find it again.
    func save(_ request: HealthSave) async throws -> UUID {
        let configuration = HKWorkoutConfiguration()
        configuration.activityType = Self.activityType(request.activity)
        configuration.locationType = request.activity == .strength ? .indoor : .unknown
        let builder = HKWorkoutBuilder(healthStore: store, configuration: configuration, device: .local())
        try await builder.beginCollection(at: request.start)
        try await builder.addMetadata([HKMetadataKeyExternalUUID: request.sessionID.uuidString])
        // Paused time is left out of the workout's duration.
        let events = request.pauses.flatMap { pause in
            [HKWorkoutEvent(type: .pause, dateInterval: DateInterval(start: pause.start, duration: 0), metadata: nil),
             HKWorkoutEvent(type: .resume, dateInterval: DateInterval(start: pause.end, duration: 0), metadata: nil)]
        }
        if !events.isEmpty { try await builder.addWorkoutEvents(events) }
        try await builder.endCollection(at: request.end)
        guard let workout = try await builder.finishWorkout() else { throw TrainingError.invalid("Apple Health did not save the workout.") }
        return workout.uuid
    }

    /// Deletes workouts Setform saved. Anything from another source is skipped, even if asked for.
    func delete(_ ids: [UUID]) async throws {
        guard !ids.isEmpty else { return }
        let descriptor = HKSampleQueryDescriptor(predicates: [.workout(HKQuery.predicateForObjects(with: Set(ids)))], sortDescriptors: [])
        let own = HKSource.default().bundleIdentifier
        let mine = try await descriptor.result(for: store).filter { $0.sourceRevision.source.bundleIdentifier == own }
        if !mine.isEmpty { try await store.delete(mine) }
    }

    private func energySegments(of workout: HKWorkout) async throws -> [HealthSegment] {
        let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: energy, predicate: HKQuery.predicateForObjects(from: workout))], sortDescriptors: [SortDescriptor(\.startDate)], limit: 10_000)
        return try await descriptor.result(for: store).map { HealthSegment(start: $0.startDate, end: $0.endDate, kcal: $0.quantity.doubleValue(for: .kilocalorie())) }
    }

    private func averageHeartRate(from start: Date, to end: Date) async throws -> Double? {
        let samples = HKSamplePredicate.quantitySample(type: heartRate, predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate))
        return try await HKStatisticsQueryDescriptor(predicate: samples, options: .discreteAverage).result(for: store)?.averageQuantity()?.doubleValue(for: Self.bpm)
    }

    private static func sourceName(_ workout: HKWorkout) -> String {
        if workout.device?.model == "Watch" || workout.sourceRevision.productType?.hasPrefix("Watch") == true { return "Apple Watch" }
        return workout.sourceRevision.source.name
    }

    private static func activityType(_ activity: HealthActivity) -> HKWorkoutActivityType {
        switch activity {
        case .strength: return .traditionalStrengthTraining
        case .running: return .running
        case .walking: return .walking
        case .cycling: return .cycling
        case .rowing: return .rowing
        case .stairs: return .stairClimbing
        case .elliptical: return .elliptical
        case .swimming: return .swimming
        case .mixedCardio: return .mixedCardio
        }
    }

    private static func activityName(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .traditionalStrengthTraining: return "Strength training"
        case .functionalStrengthTraining: return "Functional strength training"
        case .highIntensityIntervalTraining: return "HIIT"
        case .crossTraining: return "Cross training"
        case .coreTraining: return "Core training"
        case .walking: return "Walk"
        case .running: return "Run"
        case .cycling: return "Cycling"
        case .elliptical: return "Elliptical"
        case .rowing: return "Rowing"
        case .stairClimbing: return "Stairs"
        case .mixedCardio: return "Cardio"
        case .swimming: return "Swim"
        default: return "Workout"
        }
    }
}

/// Whether an Apple Watch is paired with this iPhone. An iPad has none.
private final class WatchPairing: NSObject, WCSessionDelegate {
    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }
    var noWatch: Bool {
        guard WCSession.isSupported() else { return true }
        return WCSession.default.activationState == .activated && !WCSession.default.isPaired
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
}

/// Workouts entered by hand in the Health app may carry calories only in the older total-energy field.
private protocol LegacyWorkoutEnergySource { var totalEnergyBurned: HKQuantity? { get } }
extension HKWorkout: LegacyWorkoutEnergySource {}
private enum LegacyWorkoutEnergy {
    static func kilocalories(_ workout: HKWorkout) -> Double? {
        (workout as LegacyWorkoutEnergySource).totalEnergyBurned?.doubleValue(for: .kilocalorie())
    }
}

extension AppStore {
    var healthSettings: HealthSettings { data.settings.health ?? HealthSettings() }

    /// Starts watching Apple Health when reading is on, then matches recent workouts.
    func startHealth() async {
        guard let health, healthSettings.read else { return }
        health.observe { [weak self] in Task { @MainActor in await self?.refreshHealth() } }
        await refreshHealth()
    }

    func setHealthRead(_ on: Bool) async {
        guard let health else { return }
        if on {
            do { try await health.requestAccess(write: false) } catch { self.error = error.localizedDescription; return }
            perform { d in var value = d.settings.health ?? HealthSettings(); value.read = true; d.settings.health = value }
            await startHealth()
        } else {
            health.stopObserving()
            perform { d in d.settings.health = HealthSettings() }
            healthStatus = nil
        }
    }

    func setHealthWrite(_ on: Bool) async {
        guard let health else { return }
        if on {
            do { try await health.requestAccess(write: true) } catch { self.error = error.localizedDescription; return }
            guard health.canSave else { self.error = "Allow Setform to save workouts in the Health app: tap your profile picture, then Privacy > Apps > Setform."; return }
            perform { d in var value = d.settings.health ?? HealthSettings(read: true); value.write = true; value.writeSince = Date(); d.settings.health = value }
            await refreshHealth()
        } else {
            perform { d in var value = d.settings.health ?? HealthSettings(); value.write = false; value.writeSince = nil; d.settings.health = value }
            await refreshHealth()
        }
    }

    /// Matches recent sessions with Apple Health, removes Setform copies that duplicate another recording,
    /// and saves copies that are due. Runs again if Health changes while it works. A refresh asked for while one
    /// runs waits for it to run again, with the shortest save delay either asked for.
    func refreshHealth(saveDelay: TimeInterval? = nil) async {
        guard let health, healthSettings.read, !storageBlocked else { return }
        var delay = saveDelay ?? healthSaveDelay
        if healthRefreshing {
            healthRefreshPending = true
            healthPendingSaveDelay = min(healthPendingSaveDelay ?? delay, delay)
            await withCheckedContinuation { healthRefreshWaiters.append($0) }
            return
        }
        healthRefreshing = true
        defer {
            healthRefreshing = false; healthPendingSaveDelay = nil
            let waiters = healthRefreshWaiters
            healthRefreshWaiters = []
            for waiter in waiters { waiter.resume() }
        }
        repeat {
            healthRefreshPending = false
            let now = Date()
            guard let range = data.healthRange(now: now) else {
                // No recent session to match, but copies of deleted sessions may still be queued.
                if let queued = data.healthCopiesToDelete, !queued.isEmpty { healthStatus = nil; await deleteQueuedHealthCopies(queued) }
                return
            }
            let windows = data.healthWindows(now: now)
            do {
                var workouts = try await health.workouts(in: range, near: windows)
                workouts += try await health.ownWorkouts(data.healthCopiesToLookUp(among: workouts, now: now), near: windows)
                var plan = HealthPlan()
                guard perform({ plan = $0.reconcileHealth(workouts, now: now, saveDelay: delay) }) else { return }
                let queued = plan.deletions.filter { data.healthCopiesToDelete?.contains($0) == true }
                let deletions = plan.deletions.filter { !queued.contains($0) }
                if !deletions.isEmpty { try await health.delete(deletions) }
                for request in plan.saves {
                    let saved = try await health.save(request)
                    perform { $0.recordSavedHealthWorkout(saved, for: request.sessionID) }
                }
                healthStatus = nil
                await deleteQueuedHealthCopies(queued)
            } catch {
                healthStatus = error.localizedDescription
                return
            }
            delay = healthPendingSaveDelay ?? healthSaveDelay
            healthPendingSaveDelay = nil
        } while healthRefreshPending
    }

    /// Deletes queued copies after the saves, one at a time, so a copy Health will not delete never holds up a
    /// save or another deletion. Each stays queued until Health has deleted it.
    private func deleteQueuedHealthCopies(_ ids: [UUID]) async {
        guard let health else { return }
        for id in ids {
            do { try await health.delete([id]); perform { $0.forgetDeletedHealthCopies([id]) } } catch { healthStatus = error.localizedDescription }
        }
    }

    /// Checks right after a workout and again once Setform may save its own copy. With no Apple Watch paired,
    /// no watch workout is on its way, so the copy is saved right away, while iOS still lets Setform run.
    func scheduleHealthCheck() {
        guard let health, healthSettings.read else { return }
        let delay = health.noWatch ? 0 : healthSaveDelay
        Task { [weak self] in
            let time = BackgroundTime("Apple Health")
            await self?.refreshHealth(saveDelay: delay)
            time.end()
            guard delay > 0, (try? await Task.sleep(for: .seconds(delay + 5))) != nil else { return }
            await self?.refreshHealth()
        }
    }

    /// Removes the workouts Setform saved for a deleted session. They stay queued until Apple Health has
    /// deleted them, so a failure here is tried again by the next refresh.
    func deleteHealthCopies(_ workoutIDs: [UUID]) {
        guard let health, !workoutIDs.isEmpty else { return }
        Task {
            guard (try? await health.delete(workoutIDs)) != nil else { return }
            perform { $0.forgetDeletedHealthCopies(workoutIDs) }
        }
    }
}
#else
extension AppStore {
    func startHealth() async {}
    func refreshHealth(saveDelay: TimeInterval? = nil) async {}
    func scheduleHealthCheck() {}
    func deleteHealthCopies(_ workoutIDs: [UUID]) {}
}
#endif
