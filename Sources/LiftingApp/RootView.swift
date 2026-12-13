import SwiftUI
import LiftingCore

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.colorScheme) var scheme
    @Environment(\.colorSchemeContrast) var contrast
    var resolved: Palette {
        Palette(colors: store.data.settings.colors ?? ColorTheme(), dark: scheme == .dark, increased: contrast == .increased, setTypes: store.data.customSetTypes)
    }
    /// The tab open last, kept across launches.
    @AppStorage(RootView.tabKey) private var selected = 0
    private static let tabKey = "root.tab"
    /// Test and demo launches start on Train, or on Progress with `--progress`, whatever tab a run before left open.
    private static let launchTab: Void = {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--progress") { UserDefaults.standard.set(2, forKey: tabKey) }
        else if ["--showcase", "--demo", "--data-directory"].contains(where: arguments.contains) { UserDefaults.standard.set(0, forKey: tabKey) }
    }()
    init() { _ = Self.launchTab }
    var body: some View {
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                // Only Train pushes values onto a path; other tabs get a fresh one.
                NavigationStack(path: selected == 0 ? $store.trainPath : .constant(NavigationPath())) {
                    switch selected {
                    case 1: HistoryView()
                    case 2: ProgressView()
                    case 3: SettingsView()
                    default: TrainView()
                    }
                }.id([selected, store.trainRevision, store.restoreRevision])
                ResumeBar(accessory: false)
                Divider()
                HStack(spacing: 0) {
                    navigationTab("Train", symbol: "dumbbell", index: 0)
                    navigationTab("History", symbol: "calendar", index: 1)
                    navigationTab("Progress", symbol: "chart.xyaxis.line", index: 2)
                    navigationTab("Settings", symbol: "gearshape", index: 3)
                }.padding(.vertical, 6).background(resolved.card)
            }
            #else
            tabs
            #endif
        }
        .disabled(store.pendingSave == .restore)
        .overlay { if store.pendingSave == .restore { SwiftUI.ProgressView().controlSize(.large) } }
        .tint(resolved.action)
        .preferredColorScheme(store.data.settings.theme == "system" ? nil : store.data.settings.theme == "dark" ? .dark : .light)
        .modifier(WorkoutPresentation())
        .modifier(CSVImportModifier(isPresented: .constant(false), opensLaunchFile: true))
        .modifier(NoticeBanner(enabled: !store.workoutPresented))
        .modifier(ForgottenWorkoutPrompt(enabled: !store.workoutPresented))
        .storeErrorAlert()
        .onChange(of: store.trainRevision) { selected = 0 }
        .onChange(of: selected) { store.screenChanged() }
        .environment(\.palette, resolved)
    }
    #if os(iOS)
    var showResume: Bool { store.data.activeSession != nil && !store.workoutPresented }
    @ViewBuilder var tabs: some View {
        let view = TabView(selection: $selected) {
            tab(0, "Train", "dumbbell", id: [store.trainRevision, store.restoreRevision], path: $store.trainPath) { TrainView() }
            tab(1, "History", "calendar", id: [store.restoreRevision]) { HistoryView() }
            tab(2, "Progress", "chart.xyaxis.line", id: [store.restoreRevision]) { ProgressView() }
            tab(3, "Settings", "gearshape") { SettingsView() }
        }
        if #available(iOS 26.1, *) {
            // Active workout lives in the system accessory slot above the tab bar, like a mini player.
            view.tabViewBottomAccessory(isEnabled: showResume) { ResumeBar(accessory: true) }.tabBarMinimizeBehavior(.onScrollDown)
        } else { view }
    }
    @ViewBuilder func tab<Content: View>(_ tag: Int, _ title: String, _ symbol: String, id: [Int] = [], path: Binding<NavigationPath> = .constant(NavigationPath()), @ViewBuilder content: () -> Content) -> some View {
        let stack = NavigationStack(path: path) { content() }.id(id)
        if #available(iOS 26.1, *) { stack.tabItem { Label(title, systemImage: symbol) }.tag(tag) }
        else { stack.safeAreaInset(edge: .bottom, spacing: 0) { ResumeBar(accessory: false) }.tabItem { Label(title, systemImage: symbol) }.tag(tag) }
    }
    #endif
    #if os(macOS)
    func navigationTab(_ title: String, symbol: String, index: Int) -> some View {
        Button { selected = index } label: {
            VStack(spacing: 4) { Image(systemName: symbol).font(.title3); Text(title).font(.caption) }.frame(maxWidth: .infinity, minHeight: 44)
        }.buttonStyle(.plain).foregroundStyle(selected == index ? resolved.action : Color.secondary).accessibilityAddTraits(selected == index ? .isSelected : []).accessibilityIdentifier("tab.\(title)")
    }
    #endif
}

/// The store's notice, dropped in from the top edge over whatever is on screen. Tap it to dismiss. A change that can be
/// taken back shows as the undo pill at the bottom instead, above the tab bar and the minimized workout.
struct NoticeBanner: ViewModifier {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    /// False on a screen the workout covers, so a notice is shown, felt, and announced once.
    var enabled = true
    /// False on the workout screen, which places the pill itself, above its rest bar.
    var undo = true
    func body(content: Content) -> some View {
        content.overlay(alignment: .top) {
            if enabled, let notice = store.notice {
                HStack(spacing: 10) {
                    Image(systemName: notice.symbol).foregroundStyle(palette.color(notice.role))
                    Text(notice.text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(2).accessibilityIdentifier("notice")
                }
                .padding(.horizontal, 18).padding(.vertical, 10)
                .floatingCapsule()
                .shadow(color: .black.opacity(palette.dark ? 0.5 : 0.12), radius: 16, y: 4)
                .padding(.horizontal, 16).padding(.top, 4)
                .onTapGesture { store.notice = nil }
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(notice.id)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if enabled, undo, let step = store.undoStep, !step.workout {
                    UndoPill(step: step).padding(.bottom, tabBarClearance)
                }
            }.animation(.snappy, value: store.undoStep)
        }
        .animation(.snappy, value: store.notice)
        // A record's set has already been felt as it was logged.
        .sensoryFeedback(.success, trigger: store.notice) { _, new in enabled && new != nil && new?.role != .best && store.data.settings.haptics }
        .onChange(of: store.notice) { _, value in if enabled, let value { AccessibilityNotification.Announcement(value.text).post() } }
    }
    /// Room for the tab bar, and for the minimized workout above it.
    private var tabBarClearance: CGFloat { 64 + (store.data.activeSession != nil ? 56 : 0) }
}

/// Asks what to do with a workout left running: finish it at the moment it was last touched, carry on
/// without the time since, or discard it.
struct ForgottenWorkoutPrompt: ViewModifier {
    @EnvironmentObject var store: AppStore
    /// False on a screen the workout covers, so only the front one asks.
    var enabled = true
    @State private var confirmDiscard = false
    func body(content: Content) -> some View {
        let now = Date()
        let session = store.data.activeSession
        let since = session?.forgottenSince(at: now)
        let kept = spanText(session?.duration(at: since ?? now) ?? 0)
        let presented = Binding(get: { store.forgottenWorkoutPrompt && enabled && since != nil }, set: { showing in
            // Keep Going already cleared the prompt before the alert finishes dismissing.
            if !showing && store.forgottenWorkoutPrompt { store.forgottenWorkoutPrompt = false }
        })
        content.alert("\(session?.name ?? "Workout") is still running", isPresented: presented) {
            if let since, (session?.includingTimedSets(at: since).completedSets ?? 0) > 0 {
                Button("Finish at \(kept)") { Task { await store.finish(forgotten: true) } }
            }
            Button("Keep Going", role: .cancel) { store.resumeForgotten() }
            Button("Discard Workout", role: .destructive) { confirmDiscard = true }
        } message: { Text("No activity for \(spanText(now.timeIntervalSince(since ?? now))).") }
        // Discarding asks first, as it does from the workout's menu; keeping the workout asks the question again.
        .alert("Discard this workout?", isPresented: $confirmDiscard) {
            Button("Discard Workout", role: .destructive) { Task { await store.discard() } }
            Button("Keep Workout", role: .cancel) { store.forgottenWorkoutPrompt = true }
        }
    }
    private func spanText(_ seconds: TimeInterval) -> String { durationText(max(60, seconds)) }
}

/// The active workout, shown above the tab bar while the workout screen is minimized. A running rest counts
/// down at its trailing edge in the Rest color, and reads "Rest done" once it runs out.
struct ResumeBar: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.palette) var palette
    /// True when the system draws the container (the iOS tab bar accessory).
    var accessory: Bool
    var body: some View {
        if let session = store.data.activeSession, !store.workoutPresented {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = store.data.restDeadline.map { $0.timeIntervalSince(context.date) }
                Button { store.workoutPresented = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "figure.strengthtraining.traditional").font(.body.weight(.semibold)).foregroundStyle(palette.action)
                        VStack(alignment: .leading, spacing: 1) {
                            // The day's own name; the program's name before it would be cut off beside a rest.
                            Text(session.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).lineLimit(1)
                            Text("\(session.pausedAt != nil ? "Paused · " : WorkoutReminder.isOverdue(session, at: context.date) ? "Still running · " : "")\(clockText(session.duration(at: context.date)))  \(session.completedSets) of \(session.totalSets) sets").font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if let remaining {
                            Label(remaining > 0 ? clockText(remaining) : "Rest done", systemImage: "timer")
                                .labelStyle(TightLabelStyle()).font(.subheadline.weight(.semibold)).monospacedDigit().lineLimit(1)
                                .foregroundStyle(palette.rest).contentTransition(.numericText(countsDown: true))
                        }
                        Image(systemName: "chevron.up").font(.footnote.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, accessory ? 16 : 18).padding(.vertical, accessory ? 0 : 10)
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                    .modifier(LegacyResumeBackground(enabled: !accessory))
                }.dynamicTypeSize(...DynamicTypeSize.xxxLarge).buttonStyle(.plain).accessibilityLabel("Resume \(session.name)")
                .accessibilityValue(remaining.map { $0 > 0 ? "Rest, \(clockText($0)) left" : "Rest done" } ?? "")
                .accessibilityIdentifier("workout.resume")
            }
        }
    }
}

private struct LegacyResumeBackground: ViewModifier {
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled { content.floatingCapsule().padding(.horizontal, 12).padding(.bottom, 6) } else { content }
    }
}

struct WorkoutPresentation: ViewModifier {
    @EnvironmentObject var store: AppStore
    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(isPresented: $store.workoutPresented, onDismiss: store.workoutDismissed) { WorkoutView().environmentObject(store) }
        #else
        content.sheet(isPresented: $store.workoutPresented, onDismiss: store.workoutDismissed) { WorkoutView().environmentObject(store).frame(minWidth: 420, minHeight: 720) }
        #endif
    }
}
