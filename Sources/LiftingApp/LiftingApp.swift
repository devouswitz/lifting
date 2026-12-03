import SwiftUI
import LiftingCore

@main
struct SetformApp: App {
    @StateObject private var store = AppStore.shared
    @Environment(\.scenePhase) private var phase
    var body: some Scene {
        WindowGroup("Setform") {
            RootView().environmentObject(store)
                #if os(macOS)
                .frame(minWidth: 360, idealWidth: 440, minHeight: 600, idealHeight: 840)
                #endif
                .task { store.prepareNotifications(); await store.startHealth() }
                .task { await store.runSyncLoop() }
                // Older libraries, and restored backups, get the starter exercises' specific muscles once.
                .onChange(of: store.data.settings.muscleRevision == nil, initial: true) { _, pending in if pending { store.refineStarterMusclesOnce() } }
                .onOpenURL { store.open($0) }
                .onChange(of: phase) { _, value in
                    if value == .active { store.refreshLiveActivity(); store.watchForForgottenWorkout(); Task { await store.syncNow(); await store.refreshHealth() } }
                    // Edits are written in the background; finish before the app can be suspended, with any text still being typed.
                    else { store.commitPendingText(); store.saver?.flush() }
                }
        }
        #if os(macOS)
        .defaultSize(width: 440, height: 840)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}
