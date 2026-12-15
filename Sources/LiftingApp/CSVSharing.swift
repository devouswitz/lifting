import SwiftUI
import UniformTypeIdentifiers
import LiftingCore

struct CSVExportRequest {
    var bytes: Data
    var name: String
    static func day(_ id: UUID, in data: TrainingData) throws -> Self {
        Self(bytes: try RoutineCSV.export(data, dayID: id), name: data.routine(id)?.name ?? "Day")
    }
    static func program(_ id: UUID, in data: TrainingData) throws -> Self {
        Self(bytes: try RoutineCSV.export(data, programID: id), name: data.program(id)?.name ?? "Program")
    }
}

struct CSVExportModifier: ViewModifier {
    @EnvironmentObject var store: AppStore
    @Binding var request: CSVExportRequest?
    func body(content: Content) -> some View {
        content.fileExporter(isPresented: Binding(get: { request != nil }, set: { if !$0 { request = nil } }), document: BackupDocument(bytes: request?.bytes ?? Data()), contentType: .commaSeparatedText, defaultFilename: safeName(request?.name ?? "Setform")) { result in
            if case .failure(let error) = result { store.error = error.localizedDescription }
            request = nil
        }
    }
    func safeName(_ value: String) -> String {
        String(value.map { "/\\:\n\r".contains($0) ? "-" : $0 }.prefix(100))
    }
}

struct CSVPreview: Identifiable, Sendable {
    enum File: Sendable { case routines(RoutineBundle), history(HistoryBundle), external(bytes: Data, headers: [String]) }
    let id = UUID()
    let file: File
    init(url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard (try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 25_000_000 else {
            throw TrainingError.invalid("CSV files must be under 25 MB.")
        }
        try self.init(bytes: Data(contentsOf: url), json: url.pathExtension.lowercased() == "json")
    }

    /// Reads a day or program CSV, a logged-set CSV, or another app's export (CSV or JSON).
    init(bytes: Data, json: Bool = false) throws {
        switch try CSVImport.read(json ? try ExternalHistoryJSON.csv(bytes) : bytes) {
        case .routines(let bundle): file = .routines(bundle)
        case .history(let bundle): file = .history(bundle)
        case .external(let bytes): file = .external(bytes: bytes, headers: try ExternalHistoryCSV.mappingHeaders(bytes))
        }
    }
}

struct CSVImportModifier: ViewModifier {
    @EnvironmentObject var store: AppStore
    @Binding var isPresented: Bool
    /// Opens the CSV text in the `SETFORM_IMPORT_CSV` environment variable at launch, so UI tests reach
    /// the import preview without the system file picker.
    var opensLaunchFile = false
    @State private var preview: CSVPreview?
    @State private var reading = false
    func body(content: Content) -> some View {
        content.disabled(reading).overlay { if reading { SwiftUI.ProgressView().controlSize(.large) } }.background {
        Color.clear.frame(width: 1, height: 1).allowsHitTesting(false)
        .fileImporter(isPresented: $isPresented, allowedContentTypes: [.commaSeparatedText, .plainText, .json], allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                read { try CSVPreview(url: url) }
            } catch { store.error = "Import failed. \(error.localizedDescription)" }
        }
        .task {
            guard opensLaunchFile, let text = ProcessInfo.processInfo.environment["SETFORM_IMPORT_CSV"] else { return }
            read { try CSVPreview(bytes: Data(text.utf8)) }
        }
        .sheet(item: $preview) { item in
            Group {
                switch item.file {
                case .routines(let bundle): CSVImportPreview(routines: bundle)
                case .history(let bundle): CSVImportPreview(history: bundle)
                case .external(let bytes, let headers): ExternalImportSetup(bytes: bytes, headers: headers, unit: store.data.settings.unit)
                }
            }.environmentObject(store).sheetSize()
        }
        }
    }
    /// File providers may need to download the export. Keep both the file
    /// access and decoding off the main thread.
    private func read(_ load: @escaping @Sendable () throws -> CSVPreview) {
        guard !reading else { return }
        reading = true
        Task {
            do { preview = try await Task.detached(priority: .userInitiated, operation: load).value }
            catch { store.error = "Import failed. \(error.localizedDescription)" }
            reading = false
        }
    }
}

struct CSVImportPreview: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    var routines: RoutineBundle?
    var history: HistoryBundle?
    var onBack: (() -> Void)?
    @State private var createProgram = false
    @State private var programName = "Imported program"
    var body: some View {
        NavigationStack {
            ThemedForm {
                if let bundle = routines {
                    Section {
                        if !bundle.content.programs.isEmpty { LabeledContent("Programs", value: "\(bundle.content.programs.count)") }
                        LabeledContent("Days", value: "\(bundle.dayCount)")
                        LabeledContent("Sets", value: "\(bundle.setCount)")
                    }
                    Section {
                        Button(bundle.content.programs.isEmpty ? "Add to Saved Days" : "Add to Programs") { add(bundle, load: false) }.accessibilityIdentifier("csv.add")
                        if !bundle.content.programs.isEmpty {
                            Button("Add and Make Current Program") { add(bundle, load: true) }.accessibilityIdentifier("csv.addAndLoad")
                        }
                    }
                    ForEach(bundle.content.programs) { program in
                        Section(program.name) {
                            ForEach(program.dayIDs, id: \.self) { id in if let day = bundle.content.routine(id) { dayPreview(day, in: bundle.content) } }
                        }
                    }
                    if !bundle.content.dayTemplates.isEmpty {
                        Section("Saved Days") { ForEach(bundle.content.dayTemplates) { day in dayPreview(day, in: bundle.content) } }
                    }
                }
                if let bundle = history {
                    let additions = store.data.historyAdditions(in: bundle), count = additions.workouts.count
                    Section {
                        LabeledContent("Workouts to add", value: "\(count)")
                        if count != bundle.content.sessions.count { LabeledContent("Already imported", value: "\(bundle.content.sessions.count - count)") }
                        if additions.daySets > 0 { LabeledContent("Sets to add to imported workouts", value: "\(additions.daySets)") }
                        if additions.daysLeftOut > 0 {
                            Text("\(counted(additions.daysLeftOut, "imported workout")) \(additions.daysLeftOut == 1 ? "differs" : "differ") from the file, so the file's later sets for \(additions.daysLeftOut == 1 ? "it" : "them") are left out.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ForEach(bundle.warnings, id: \.self) { Text($0).font(.footnote).foregroundStyle(.secondary) }
                    }
                    // Keep the controls together, above a potentially years-long preview.
                    // A program is built only along with history to add.
                    let building = createProgram && !additions.isEmpty
                    Section {
                        if !additions.isEmpty {
                            Toggle("Build program from latest workouts", isOn: $createProgram)
                                .accessibilityIdentifier("csv.buildProgram")
                        }
                        if building { TextField("Program name", text: $programName) }
                        Button(building ? "Add History and Program" : "Add to History") {
                            add(bundle, program: building ? programName : nil)
                        }.disabled(additions.isEmpty || building && programName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .accessibilityIdentifier("csv.addHistory")
                    }
                    Section {
                        ForEach(bundle.content.sessions) { session in
                            DisclosureGroup {
                                ForEach(session.exercises) { exercise in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(exercise.name).font(.headline)
                                        Text(setsText(exercise, unit: store.data.settings.unit)).font(.subheadline).monospacedDigit()
                                        if !exercise.notes.isEmpty { Text(exercise.notes).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            } label: { LabeledContent(bundle.content.title(for: session), value: session.startedAt.formatted(date: .abbreviated, time: .shortened)) }
                        }
                    }
                }
            }.formStyle(.grouped).navigationTitle("Import Workout Data").inlineTitle()
            .toolbar { ToolbarItem(placement: .cancellationAction) { if let onBack { Button("Back", action: onBack) } else { Button("Cancel") { dismiss() } } } }
        }
        .disabled(store.pendingSave != nil)
        .interactiveDismissDisabled(store.pendingSave == .importCSV)
        .overlay { if store.pendingSave == .importCSV { SwiftUI.ProgressView().controlSize(.large) } }
        .storeErrorAlert()
    }
    func dayPreview(_ day: Routine, in data: TrainingData) -> some View {
        DisclosureGroup {
            if day.slots.isEmpty { Text("No exercises").foregroundStyle(.secondary) }
            ForEach(day.slots) { slot in
                if let variant = data.variant(slot.variantID), let exercise = data.exercise(variant.exerciseID) {
                    VStack(alignment: .leading, spacing: 4) { Text(exercise.name); Text(planSummary(variant, mode: exercise.mode, unit: store.data.settings.unit)).font(.caption).foregroundStyle(.secondary) }
                }
            }
        } label: { HStack { Text(day.name); Spacer(); Text(counted(day.slots.count, "exercise")).foregroundStyle(.secondary) } }
    }
    private func add(_ bundle: RoutineBundle, load: Bool) {
        Task {
            let added = await store.saveAndPublish(.importCSV) { data in
                let ids = try data.importRoutines(bundle, loadFirst: load)
                if ids.count == 1, let name = data.program(ids[0])?.name { return name }
                return ids.isEmpty ? counted(bundle.dayCount, "saved day") : counted(ids.count, "program")
            }
            guard let added else { return }
            dismiss()
            store.announce("Added \(added)")
        }
    }
    private func add(_ bundle: HistoryBundle, program: String?) {
        Task {
            let added = await store.importHistory { data in
                let additions = data.historyAdditions(in: bundle)
                guard !additions.isEmpty else { return nil }
                let workouts = try data.importHistory(bundle)
                var what = [workouts > 0 ? counted(workouts, "workout") : nil, additions.daySets > 0 ? counted(additions.daySets, "set") : nil].compactMap { $0 }
                if let program {
                    try data.createProgramFromHistory(bundle, name: program)
                    if let name = data.activeProgram?.name { what.append(name) }
                }
                return ListFormatter.localizedString(byJoining: what)
            }
            if added { dismiss() }
        }
    }
}
