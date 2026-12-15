import SwiftUI
import LiftingCore

@main
struct SetformApp: App {
    @StateObject private var store = AppStore.shared
    @Environment(\.scenePhase) private var phase
    // Notifications need their delegate before launch finishes, or the tap that launched the app may never arrive.
    init() { AppStore.shared.prepareNotificationDelegate() }
    var body: some Scene {
        WindowGroup("Setform") {
            RootView().environmentObject(store)
                #if os(macOS)
                .frame(minWidth: 360, idealWidth: 440, minHeight: 600, idealHeight: 840)
                #endif
                .task { store.prepareNotifications(); await store.startHealth() }
                .task { await store.runSyncLoop() }
                // Older libraries, and restored backups, get the catalog exercises' specific muscles once.
                .onChange(of: store.musclesNeedRefining, initial: true) { _, pending in if pending { store.refineMusclesOnce() } }
                // Every lift reads in the Settings unit; a lift given its own by build 27 or 28, here or synced in, takes it again.
                .onChange(of: store.exerciseUnitsNeedClearing, initial: true) { _, pending in if pending { store.clearExerciseUnits() } }
                .onOpenURL { store.open($0) }
                .onChange(of: phase) { _, value in
                    if value == .active {
                        // A library the phone kept locked at launch opens now that the phone is unlocked.
                        store.openLockedLibrary()
                        // A save that failed, as on a full disk, is tried again, and one that still fails says so.
                        store.refreshLiveActivity(); store.watchForForgottenWorkout()
                        Task { await store.retryFailedSave(); await store.syncNow(); await store.refreshHealth() }
                    }
                    // Edits are written in the background; finish before the app can be suspended, with any text still being typed.
                    else {
                        store.commitPendingText(); try? store.saver?.flush()
                        #if os(iOS)
                        if value == .background { store.syncBeforeSuspend() }
                        #endif
                    }
                }
        }
        #if os(macOS)
        .defaultSize(width: 440, height: 840)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}
