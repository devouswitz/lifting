import SwiftUI
import LiftingCore
import StoreKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import UserNotifications
#endif

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    @Environment(\.scenePhase) private var phase
    @State private var exporting = false
    @State private var importing = false
    @State private var importingCSV = false
    @State private var document = BackupDocument()
    @State private var contentType = UTType.json
    /// A picked backup waiting to be confirmed, for a sync replica the library it was merged onto, and the workouts
    /// it deletes from the other devices with Sync Between Devices on.
    private struct PendingRestore: Sendable { let library: TrainingData; let base: TrainingData?; var lost = 0 }
    @State private var importPreview: PendingRestore?
    @State private var confirmingImport = false
    /// The workouts turning on Sync Between Devices deletes from the other devices, while that waits to be confirmed.
    @State private var deviceSyncLoss: Int?
    @State private var exportName = "Setform-backup"
    /// True while an export's bytes are made or a picked backup is read, which can take a moment with years of history.
    @State private var preparingFile = false
    @State private var notificationStatus = ""
    #if os(iOS)
    /// The Home Screen icon, read from iOS, which keeps it; nil is the app's own.
    @State private var appIcon = UIApplication.shared.alternateIconName
    #endif
    @State private var choosingSyncFolder = false
    @State private var choosingMacFolder = false
    /// The App Store allows a link to tips outside it only on the United States storefront. Hidden until StoreKit
    /// says that is this one.
    @State private var showsTipLink = false
    /// What This Week showed when it was switched off, so switching it on brings that back.
    @AppStorage("train.summaryWhenHidden") private var hiddenSummary = TrainSummary.days.rawValue
    /// Progress > Muscles draws each muscle's weekly target behind its sets or its volume. Off until switched on.
    @AppStorage("muscles.targets") private var weeklySetTargets = false
    /// Progress > Cardio > Distance: the figures in a running track, or over the bars.
    @AppStorage(CardioTrackStyle.key) private var cardioTrack = CardioTrackStyle.standard
    /// The main muscles' weekly target. Empty is none; 10 to 20 is stored as nil, the default.
    func setDefaultTarget(_ target: MuscleTarget?) {
        let stored: MuscleTarget? = target == nil ? MuscleTarget.noTarget : target == MuscleTarget.standard ? nil : target
        store.perform { $0.settings.muscleTargetDefault = stored }
    }
    func setting<T>(_ key: WritableKeyPath<LiftingCore.Settings, T>) -> Binding<T> { Binding(get: { store.data.settings[keyPath: key] }, set: { value in store.perform { $0.settings[keyPath: key] = value } }) }
    var body: some View {
        ThemedForm {
            Section("General") {
                LabeledContent {
                    Picker("Weight unit", selection: Binding(get: { store.data.settings.unit }, set: { value in store.perform { $0.setAppUnit(value) } })) { ForEach(WeightUnit.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden().frame(width: 110)
                } label: { TileLabel(title: "Weight Unit", symbol: "scalemass.fill", color: .gray) }
                LabeledContent {
                    Picker("Distance unit", selection: Binding(get: { store.data.settings.distance }, set: { value in store.perform { $0.settings.distanceUnit = value } })) {
                        // Imperial first, as in the weight unit above.
                        ForEach([DistanceUnit.mi, .km]) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 110)
                } label: { TileLabel(title: "Distance Unit", symbol: "figure.run", role: .rest) }
                Picker(selection: setting(\.theme)) { Text("System").tag("system"); Text("Light").tag("light"); Text("Dark").tag("dark") } label: { TileLabel(title: "Appearance", symbol: "circle.lefthalf.filled", color: .indigo) }
                NavigationLink { ColorSettingsView() } label: { HStack { TileLabel(title: "Colors", symbol: "paintpalette.fill", role: .technique); Spacer(); ColorSwatches() } }.accessibilityIdentifier("settings.colors")
                #if os(iOS)
                if UIApplication.shared.supportsAlternateIcons {
                    NavigationLink { AppIconPicker(current: $appIcon) } label: {
                        Label { Text("App Icon").foregroundStyle(Color.primary) } icon: { AppIconArtwork(style: .named(appIcon), size: 28) }
                    }.accessibilityIdentifier("settings.appIcon")
                }
                #endif
                // Whether the card shows. What it shows, training days or volume, is chosen in its heading on Train
                // and comes back as it was when the card is switched on again.
                Toggle(isOn: Binding(get: { store.data.settings.trainSummary != .off }, set: { on in
                    let showing = store.data.settings.trainSummary ?? .days
                    guard on != (showing != .off) else { return }
                    if !on { hiddenSummary = showing.rawValue }
                    let restored = TrainSummary(rawValue: hiddenSummary) ?? .days
                    store.perform { $0.settings.trainSummary = on ? (restored == .volume ? .volume : nil) : .off }
                })) { TileLabel(title: "This Week on Train", symbol: "calendar", role: .completed) }.accessibilityIdentifier("settings.thisWeek")
            }
            Section {
                NavigationLink { WarmupPresetLibrary() } label: { TileLabel(title: "Warm-up Presets", symbol: "flame.fill", role: .warmup) }.accessibilityIdentifier("settings.warmups")
                NavigationLink { SetTypesView() } label: { TileLabel(title: "Set Types", symbol: "square.stack.3d.up.fill", role: .technique) }.accessibilityIdentifier("settings.settypes")
                Toggle(isOn: setting(\.autoRest)) { TileLabel(title: "Start Rest Timer Automatically", symbol: "timer", role: .rest) }
                RestStepPicker(tiled: true)
                Picker(selection: setting(\.warmupRestDefault)) {
                    ForEach([30, 45, 60, 90, 120, 180], id: \.self) { Text(clockText(Double($0))).tag($0) }
                } label: { TileLabel(title: "Rest After Warm-ups", symbol: "flame.fill", role: .warmup) }
                Picker(selection: setting(\.failRest)) {
                    Text("Off").tag(Int?.none)
                    ForEach([120, 180, 240, 300, 420], id: \.self) { Text(clockText(Double($0))).tag(Int?.some($0)) }
                } label: { TileLabel(title: "Rest After a Missed Target", symbol: "arrow.uturn.down", role: .failure) }
            } header: { Text("Workout") }
            Section {
                Toggle(isOn: setting(\.completesSetOnReps)) { TileLabel(title: "Complete Set When Reps Are Entered", symbol: "checkmark.square.fill", role: .completed) }.accessibilityIdentifier("settings.completeOnReps")
                Toggle(isOn: setting(\.fillsRepsOnCheck)) { TileLabel(title: "Fill Reps When a Set Is Checked", symbol: "number.square.fill", role: .completed) }.accessibilityIdentifier("settings.fillReps")
            }
            Section {
                Toggle(isOn: setting(\.ordersExercisesAsLogged)) { TileLabel(title: "Order Exercises as You Go", symbol: "arrow.up.arrow.down", role: .action) }
                Toggle(isOn: Binding(get: { store.data.settings.showsWarmupVolume == true }, set: { value in store.perform { $0.settings.showsWarmupVolume = value ? true : nil } })) {
                    TileLabel(title: "Show Warm-up Volume", symbol: "scalemass", role: .warmup)
                }
                Toggle(isOn: $weeklySetTargets.animation(.snappy(duration: 0.35))) { TileLabel(title: "Weekly Targets", symbol: "target", role: .action) }.accessibilityIdentifier("settings.setTargets")
                if weeklySetTargets {
                    // The target of the main muscles unless one has its own, set by holding it on Muscles.
                    let standard = store.data.settings.defaultMuscleTarget
                    TargetRows(target: standard.isNone ? nil : standard, low: "Default Low", high: "Default High", indented: true, identifier: "settings.target") { setDefaultTarget($0) }
                }
                // How a top set's drops and a MYO activation's minis add to Muscles' weekly sets.
                Picker(selection: Binding(get: { store.data.settings.clusterSets ?? .each }, set: { value in
                    store.perform { $0.settings.clusterSets = value == .each ? nil : value }
                })) {
                    ForEach(ClusterCount.allCases) { Text($0.title).tag($0) }
                } label: { TileLabel(title: "Drop and MYO Sets", symbol: "square.stack", role: .action) }
                .accessibilityIdentifier("settings.clusterSets")
                Picker(selection: $cardioTrack) { ForEach(CardioTrackStyle.allCases) { Text($0.title).tag($0) } } label: {
                    TileLabel(title: "Cardio Track", symbol: "figure.track.and.field", role: .rest)
                }.accessibilityIdentifier("settings.cardioTrack")
                #if os(iOS)
                Button {
                    Task {
                        let center = UNUserNotificationCenter.current()
                        if await center.notificationSettings().authorizationStatus == .denied {
                            if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
                        } else {
                            do { _ = try await center.requestAuthorization(options: [.alert, .sound]) }
                            catch { store.error = error.localizedDescription }
                            await updateNotificationStatus()
                            store.refreshWorkoutReminders()
                        }
                    }
                } label: { HStack { TileLabel(title: "Workout & Rest Alerts", symbol: "bell.badge.fill", role: .failure); Spacer(); Text(notificationStatus.isEmpty ? "Allow" : notificationStatus).foregroundStyle(notificationStatus.isEmpty ? palette.action : .secondary) } }
                .task { await updateNotificationStatus() }
                .onChange(of: phase) { _, value in if value == .active { Task { await updateNotificationStatus() } } }
                #endif
                Toggle(isOn: Binding(get: { store.data.settings.remindsAboutUnfinishedWorkouts }, set: { value in store.perform { $0.settings.workoutReminders = value }; if value { store.requestWorkoutAlerts() } })) { TileLabel(title: "Unfinished Workout Reminders", symbol: "bell.fill", role: .rest) }
                Toggle(isOn: Binding(get: { store.data.settings.collapsesCompletedExercises }, set: { value in store.perform { $0.settings.autoCollapseCompleted = value } })) { TileLabel(title: "Collapse Finished Exercises", symbol: "rectangle.compress.vertical", role: .completed) }
                Toggle(isOn: setting(\.haptics)) { TileLabel(title: "Haptics", symbol: "hand.tap.fill", color: .pink) }
                Toggle(isOn: setting(\.keepAwake)) { TileLabel(title: "Keep Screen On During Workouts", symbol: "sun.max.fill", color: .orange) }
            }
            Section("Plates") {
                NumberRow("Bar Weight (\(store.data.settings.unit.rawValue))", value: Binding(get: { store.data.settings.barWeight }, set: { value in store.perform { $0.settings.barWeight = value } }), factor: store.data.settings.unit.kilograms(1))
                NavigationLink { PlateInventoryView() } label: { TileLabel(title: "Plate Sizes", symbol: "circle.circle.fill", color: .gray) }
                NavigationLink { PlateCalculatorView() } label: { TileLabel(title: "Plate Calculator", symbol: "plus.forwardslash.minus", role: .action) }.accessibilityIdentifier("settings.plateCalculator")
            }
            #if canImport(HealthKit) && os(iOS)
            if store.health != nil { healthSection }
            #endif
            folderSyncSection
            Section {
                Button {
                    let name = "Setform-\(SyncFolderIO.day())"
                    if store.storageBlocked, let repository = store.repository {
                        // The library could not be read, so the backup is the preserved file itself, unchanged.
                        let file = repository.url, previous = repository.backupURL
                        export(.json, name: name) {
                            if let raw = try? Data(contentsOf: file), !raw.isEmpty { return raw }
                            return try Data(contentsOf: previous)
                        }
                    } else {
                        let snapshot = store.data
                        export(.json, name: name) { try LocalRepository.encode(snapshot) }
                    }
                } label: { TileLabel(title: "Export Backup", symbol: "square.and.arrow.up.fill", role: .completed) }.disabled(preparingFile).accessibilityIdentifier("settings.export")
                Button { let snapshot = store.data; export(.commaSeparatedText, name: "Setform-sets") { LocalRepository.csv(snapshot) } } label: { TileLabel(title: "Export Logged Sets as CSV", symbol: "tablecells.fill", role: .completed) }
                    .disabled(preparingFile || store.storageBlocked)
                Button { importingCSV = true } label: { TileLabel(title: "Import Workout Data", symbol: "square.and.arrow.down.fill", role: .action) }.accessibilityIdentifier("settings.importCSV")
                Button { importing = true } label: { TileLabel(title: "Restore Backup", symbol: "clock.arrow.circlepath", role: .warmup) }.disabled(preparingFile || store.pendingSave != nil).accessibilityIdentifier("settings.import")
                if store.storageBlocked { Text("Your local files were preserved. Restore a valid backup to recover.").foregroundStyle(.red) }
            } header: { Text("Data") } footer: {
                if let date = store.data.settings.lastBackupAt { Text("Last exported \(date.formatted(date: .abbreviated, time: .omitted)).") }
            }
            Section {
                if showsTipLink {
                    Link(destination: URL(string: "https://ko-fi.com/devouswitz")!) {
                        HStack { TileLabel(title: "Support Setform on Ko-fi", symbol: "heart.fill", color: .pink); Spacer(); webArrow }
                    }.accessibilityIdentifier("settings.kofi")
                }
                Link(destination: URL(string: "https://devouswitz.github.io/lifting-log/privacy.html")!) {
                    HStack { TileLabel(title: "Privacy Policy", symbol: "hand.raised.fill", color: .blue); Spacer(); webArrow }
                }.accessibilityIdentifier("settings.privacy")
                LabeledContent("Version", value: appVersion)
            }
        }.formStyle(.grouped).tabBarClearance().navigationTitle("Settings")
        .task { showsTipLink = await Storefront.current?.countryCode == "USA" }
        .fileExporter(isPresented: $exporting, document: document, contentType: contentType, defaultFilename: exportName) { result in
            switch result { case .success: if contentType == .json, !store.storageBlocked { store.perform { $0.settings.lastBackupAt = Date() } }; case .failure(let error): store.error = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            do { if let url = try result.get().first { readBackup(url) } } catch { store.error = "Import failed. \(error.localizedDescription)" }
        }
        .alert("Replace all data with this backup?", isPresented: $confirmingImport) {
            Button("Replace All Data", role: .destructive) {
                if let importPreview {
                    Task { if await store.importBackup(importPreview.library, mergedOnto: importPreview.base) { store.announce("Backup restored") } }
                }
                importPreview = nil
            }
            Button("Cancel", role: .cancel) { importPreview = nil }
        } message: {
            Text(restoreMessage)
        }
        .alert("Turn on Sync Between Devices?", isPresented: Binding(get: { deviceSyncLoss != nil }, set: { if !$0 { deviceSyncLoss = nil } })) {
            Button("Turn On", role: .destructive) { setDeviceSync(true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deviceSyncMessage)
        }
        .modifier(CSVImportModifier(isPresented: $importingCSV))
        .background {
            Color.clear.frame(width: 1, height: 1).fileImporter(isPresented: $choosingSyncFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                do { if let url = try result.get().first { store.chooseSyncFolder(url) } } catch { store.syncStatus = error.localizedDescription }
            }
        }
    }

    /// Makes an export's bytes off the main thread, so years of history never hold up the screen, then opens the exporter.
    private func export(_ type: UTType, name: String, _ bytes: @escaping @Sendable () throws -> Data) {
        preparingFile = true
        Task {
            defer { preparingFile = false }
            do {
                document = BackupDocument(bytes: try await Task.detached(priority: .userInitiated) { try bytes() }.value)
                contentType = type; exportName = name; exporting = true
            } catch { store.error = error.localizedDescription }
        }
    }
    /// Reads and decodes a picked backup off the main thread, then asks before it replaces the library.
    private func readBackup(_ url: URL) {
        store.commitPendingText()
        let local = store.data
        preparingFile = true
        Task {
            defer { preparingFile = false }
            do {
                var preview = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                    guard size <= 100_000_000 else { throw TrainingError.invalid("The backup is too large.") }
                    let bytes = try Data(contentsOf: url)
                    let restored = try LocalRepository.restoring(bytes, onto: local)
                    return PendingRestore(library: restored.library, base: restored.isReplica ? local : nil)
                }.value
                if store.syncConfiguration.deviceSync {
                    await store.resumeSyncReplica()
                    preview.lost = store.syncedWorkoutsMissing(from: preview.library)
                }
                importPreview = preview
                confirmingImport = true
            } catch { store.error = "Import failed. \(error.localizedDescription)" }
        }
    }
    /// What the backup holds. With Sync Between Devices on, a restore replaces the other devices' data too, and the
    /// workouts it does not have are deleted from them: the next sync records a deletion for each workout this
    /// device last synced that the backup lacks. The sync state is read even when the library here could not be;
    /// before the first sync there is none, and that sync deletes nothing.
    private var restoreMessage: String {
        let preview = importPreview?.library ?? TrainingData(), lost = importPreview?.lost ?? 0
        let counts = [counted(preview.sessions.count, "workout"), counted(preview.programs.count, "program"), counted(preview.routines.count, "day"), counted(preview.exercises.count, "exercise")].joined(separator: ", ")
        guard store.syncConfiguration.deviceSync else { return counts }
        return counts + "\n\nSync Between Devices is on, so this replaces the data on your other devices too."
            + (lost > 0 ? " \(counted(lost, "workout")) not in this backup will be deleted from them." : "")
    }
    /// Turning Sync Between Devices on deletes the workouts this device last synced that the library lacks, as after
    /// a restore with it off, from the other devices. It asks first, as a restore with it on does.
    private func requestDeviceSync(_ on: Bool) {
        guard on else { setDeviceSync(false); return }
        Task {
            await store.resumeSyncReplica()
            let lost = store.syncedWorkoutsMissing(from: store.data)
            if lost > 0 { deviceSyncLoss = lost } else { setDeviceSync(true) }
        }
    }
    private func setDeviceSync(_ on: Bool) { withAnimation(.snappy(duration: 0.35)) { store.configureSync { $0.deviceSync = on } } }
    private var deviceSyncMessage: String {
        let lost = deviceSyncLoss ?? 0
        return "\(counted(lost, "workout")) this device synced before \(lost == 1 ? "is" : "are") not in this library and will be deleted from your other devices."
    }

    /// The arrow on a row that opens a web page. Grey from Color.primary: inside a Link, `.tertiary` alone takes the tint.
    private var webArrow: some View {
        Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.primary.tertiary)
    }

    /// "1.0 (17)": the version and build the bundle was made with.
    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        return (info?["CFBundleVersion"] as? String).map { "\(version) (\($0))" } ?? version
    }

    #if os(iOS)
    private func updateNotificationStatus() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        switch status {
        case .authorized, .provisional, .ephemeral: notificationStatus = "On"
        case .denied: notificationStatus = "iOS Settings"
        default: notificationStatus = ""
        }
    }
    #endif
    #if canImport(HealthKit) && os(iOS)
    private var healthSection: some View {
        Section {
            Toggle(isOn: Binding(get: { store.healthSettings.read }, set: { on in Task { await store.setHealthRead(on) } })) {
                TileLabel(title: "Add Calories from Apple Health", symbol: "heart.fill", color: .pink)
            }.accessibilityIdentifier("settings.healthRead")
            Toggle(isOn: Binding(get: { store.healthSettings.write }, set: { on in Task { await store.setHealthWrite(on) } })) {
                TileLabel(title: "Save Workouts to Apple Health", symbol: "square.and.arrow.down.fill", color: .pink)
            }.disabled(!store.healthSettings.read).accessibilityIdentifier("settings.healthWrite")
            if let status = store.healthStatus { Label(status, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.secondary) }
        } header: { Text("Apple Health") }
    }
    #endif

    private var folderSyncSection: some View {
            Section {
                Button(action: chooseFolder) { HStack { TileLabel(title: "Folder", symbol: "folder.fill", role: .action); Spacer(); Text(store.syncConfiguration.bookmark == nil ? "Choose" : store.syncConfiguration.name).foregroundStyle(store.syncConfiguration.bookmark == nil ? palette.action : .secondary).lineLimit(1) } }
                    .disabled(store.syncing || choosingMacFolder).accessibilityIdentifier("settings.syncFolder")
                Toggle(isOn: Binding(get: { store.syncConfiguration.automaticBackup }, set: { value in withAnimation(.snappy(duration: 0.35)) { store.configureSync { $0.automaticBackup = value } } })) { TileLabel(title: "Automatic Backup", symbol: "externaldrive.fill", color: .gray) }.disabled(store.syncConfiguration.bookmark == nil).accessibilityIdentifier("settings.autoBackup")
                Toggle(isOn: Binding(get: { store.syncConfiguration.deviceSync }, set: requestDeviceSync)) { TileLabel(title: "Sync Between Devices", symbol: "arrow.triangle.2.circlepath", color: .gray) }.disabled(store.syncConfiguration.bookmark == nil).accessibilityIdentifier("settings.deviceSync")
                if store.syncConfiguration.automaticBackup || store.syncConfiguration.deviceSync {
                    Button(store.syncing ? "Syncing…" : "Sync Now") { Task { await store.syncNow(force: true) } }.disabled(store.syncing).accessibilityIdentifier("settings.syncNow")
                    Text(store.syncStatus).font(.caption).foregroundStyle(.secondary)
                    if let date = store.lastFolderSync { Text(date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary) }
                }
                if let paused = store.syncPaused { Text(paused).font(.caption).foregroundStyle(.secondary) }
                if store.syncConfiguration.bookmark != nil {
                    Button("Disconnect Folder", role: .destructive) { withAnimation(.snappy(duration: 0.35)) { store.configureSync { $0.bookmark = nil; $0.name = ""; $0.automaticBackup = false; $0.deviceSync = false } } }
                }
            } header: { Text("Backup and sync") }
    }
    private func chooseFolder() {
        #if os(macOS)
        guard !choosingMacFolder else { return }; choosingMacFolder = true
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true
        panel.canCreateDirectories = true; panel.allowsMultipleSelection = false; panel.prompt = "Choose"
        let completion: (NSApplication.ModalResponse) -> Void = { response in
            choosingMacFolder = false
            if response == .OK, let url = panel.url { store.chooseSyncFolder(url) }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: completion) }
        else { panel.begin(completionHandler: completion) }
        #else
        choosingSyncFolder = true
        #endif
    }

}

struct PlateInventoryView: View {
    @EnvironmentObject var store: AppStore
    @State private var newSize = ""
    var unit: WeightUnit { store.data.settings.unit }
    var sizes: [Double] { unit == .lb ? store.data.settings.platesLB : store.data.settings.platesKG }
    private var proposedSize: Double? {
        let input = NumericEntry.normalized(newSize.trimmingCharacters(in: .whitespacesAndNewlines))
        guard input.allSatisfy({ "0123456789.".contains($0) }), let size = Double(input),
              (0.001...10_000_000).contains(size), abs(size * 1000 - (size * 1000).rounded()) < 0.000001,
              !sizes.contains(where: { ($0 * 1000).rounded() == (size * 1000).rounded() }) else { return nil }
        return size
    }
    @discardableResult private func save(_ values: [Double]) -> Bool {
        withAnimation(.snappy(duration: 0.35)) {
            store.perform { if unit == .lb { $0.settings.platesLB = values } else { $0.settings.platesKG = values } }
        }
    }
    var body: some View {
        ThemedForm {
            Section("\(unit.rawValue) per plate") {
                ForEach(Set(sizes).sorted(by: >), id: \.self) { value in
                    HStack {
                        Text(number(value, decimals: 3))
                        Spacer()
                        Button(role: .destructive) { save(sizes.filter { $0 != value }) } label: {
                            Image(systemName: "minus.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Remove \(number(value, decimals: 3)) plate")
                    }
                }
                HStack {
                    TextField("Plate size", text: $newSize).labelsHidden()
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Button {
                        if let size = proposedSize, save(sizes + [size]) { newSize = "" }
                    } label: {
                        Text("Add").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }.buttonStyle(.borderless).disabled(proposedSize == nil)
                }
            }
        }.formStyle(.grouped).navigationTitle("Plate Sizes").inlineTitle()
    }
}

/// Plate calculator as a sheet, opened from a workout.
struct PlateView: View {
    @Environment(\.dismiss) var dismiss
    var initialWeight: Double? = nil
    /// The exercise's unit when opened from one; nil is the app's.
    var unit: WeightUnit? = nil
    var body: some View {
        NavigationStack { PlateCalculatorView(initialWeight: initialWeight, exerciseUnit: unit).toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
    }
}

/// Plates per side for a target weight.
struct PlateCalculatorView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    /// The weight to start from, in the display unit. Without one it starts from a loaded bar: 135 lb or 60 kg.
    var initialWeight: Double? = nil
    /// Plates and bar in an exercise's own unit (`Settings.plates(in:)`, `bar(in:)`); nil is the app's unit.
    var exerciseUnit: WeightUnit? = nil
    @State private var target = 135.0
    var unit: WeightUnit { exerciseUnit ?? store.data.settings.unit }
    private var bar: Double { store.data.settings.bar(in: unit) }
    /// The plates the keypad's plates line shows for the same weight, and what they leave out.
    var result: PlateSet.Loading? {
        PlateSet(bar: bar, plates: store.data.settings.plates(in: unit), unit: unit).loading(unit.kilograms(target))
    }
    var body: some View {
        ThemedForm {
            Section {
                NumberRow("Target (\(unit.rawValue))", value: $target)
                // The bar in Settings, typed here as in Bar Weight. A lift in the other unit uses that unit's
                // standard bar (`Settings.bar(in:)`), which is not a setting.
                if unit == store.data.settings.unit {
                    NumberRow("Bar (\(unit.rawValue))", value: Binding(get: { store.data.settings.barWeight }, set: { value in store.perform { $0.settings.barWeight = value } }),
                              factor: unit.kilograms(1))
                } else {
                    LabeledContent("Bar", value: "\(weightNumber(unit.display(bar))) \(unit.rawValue)")
                }
            }
            Section("Per side") {
                if let result {
                    ScrollView(.horizontal) {
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3).fill(.secondary).frame(width: 34, height: 12)
                            ForEach(Array(result.plates.enumerated()), id: \.offset) { _, plate in
                                Text(number(plate, decimals: 3)).font(.caption.weight(.semibold))
                                    .frame(minWidth: 40).frame(height: 50 + min(90, plate * 1.5))
                                    .background(palette.action.opacity(palette.dark ? 0.3 : 0.15), in: RoundedRectangle(cornerRadius: 5))
                            }
                        }.frame(minHeight: 130)
                    }
                    Text(result.plates.isEmpty ? "Bar only" : result.plates.map { number($0, decimals: 3) }.joined(separator: " + ")).accessibilityIdentifier("plates.perSide")
                    if !result.exact { Text("Unloaded: \(number(result.short, decimals: 3)) \(unit.rawValue)").foregroundStyle(palette.warmup) }
                } else if target < unit.display(bar) {
                    Text("Target is below the bar weight.").foregroundStyle(palette.failure)
                } else {
                    Text("Too many plates to display.").foregroundStyle(palette.failure)
                }
            }
        }.formStyle(.grouped).navigationTitle("Plate Calculator").inlineTitle()
        .onAppear { target = initialWeight ?? (unit == .kg ? 60 : 135) }
    }
}
