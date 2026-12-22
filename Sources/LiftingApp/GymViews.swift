import SwiftUI
import LiftingCore

/// The gyms, the current one checked: a tap makes another current, and a swipe renames or deletes one.
struct GymsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.palette) private var palette
    @State private var adding = false
    @State private var renaming: Gym?
    @State private var deleting: Gym?
    @State private var name = ""

    var body: some View {
        ThemedForm {
            Section {
                ForEach(store.data.gyms) { gym in
                    let current = store.data.currentGym?.id == gym.id
                    Button { store.chooseGym(gym.id) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(gym.name).foregroundStyle(Color.primary)
                                Text(counted(store.data.sessions(inProgram: gym.id).filter { $0.skipped != true }.count, "workout")).font(.caption).foregroundStyle(Color.secondary)
                            }
                            Spacer()
                            if current { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(palette.action) }
                        }.contentShape(Rectangle())
                    }
                    .accessibilityAddTraits(current ? .isSelected : []).accessibilityIdentifier("gym.\(gym.name)")
                    .swipeActions(edge: .trailing) { Button("Delete") { deleting = gym }.tint(.red) }
                    .swipeActions(edge: .leading) { Button("Rename") { name = gym.name; renaming = gym }.tint(palette.action) }
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") { name = gym.name; renaming = gym }
                        DestructiveMenuButton(title: "Delete", systemImage: "trash") { deleting = gym }
                    }
                }
                AddRow(title: "Add Gym") { name = ""; adding = true }.accessibilityIdentifier("gym.add")
            }
            if !store.data.gyms.isEmpty {
                Section {
                    Picker("Separate History", selection: Binding(get: { store.data.settings.sharesFreeWeightsBetweenGyms }, set: { value in store.perform { $0.settings.sharesFreeWeightsBetweenGyms = value } })) {
                        Text("All Exercises").tag(false)
                        Text("Machines and Cables").tag(true)
                    }.accessibilityIdentifier("gym.separate")
                }
            }
        }.formStyle(.grouped).navigationTitle("Gyms").inlineTitle()
        .modifier(NewGymAlert(isPresented: $adding, choose: false))
        .alert("Rename Gym", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Save") { if let renaming { store.perform { try $0.renameGym(renaming.id, to: name) } }; renaming = nil }.disabled(!isValidName(name))
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Delete \(deleting?.name ?? "gym")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete Gym", role: .destructive) { if let deleting { withAnimation(.snappy) { _ = store.perform { $0.deleteGym(deleting.id) } } }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            if let heir = deleting.flatMap({ store.data.gym(afterDeleting: $0.id) }) { Text("Its workouts stay in History and count as \(heir.name)'s.") } else { Text("Its workouts stay in History.") }
        }
    }
}

struct NewGymAlert: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @Binding var isPresented: Bool
    /// Whether the new gym becomes the current one.
    let choose: Bool
    @State private var name = ""
    func body(content: Content) -> some View {
        content.alert("New Gym", isPresented: $isPresented) {
            TextField("Name", text: $name)
            Button("Add") { store.perform { try $0.addGym(named: name, choose: choose) }; name = "" }.disabled(!isValidName(name))
            Button("Cancel", role: .cancel) { name = "" }
        }
    }
}

/// The gyms to choose from in a menu, with New Gym last.
struct GymPicker: View {
    @EnvironmentObject private var store: AppStore
    let add: () -> Void
    var body: some View {
        Picker("Gym", selection: Binding(get: { store.data.currentGym?.id }, set: { if let id = $0 { store.chooseGym(id) } })) {
            ForEach(store.data.gyms) { Text($0.name).tag(UUID?.some($0.id)) }
        }.pickerStyle(.inline).labelsHidden()
        Button("New Gym…", systemImage: "plus", action: add)
    }
}

/// The current gym on Train, once there is one.
struct GymMenu: View {
    @EnvironmentObject private var store: AppStore
    @State private var adding = false
    var body: some View {
        if let gym = store.data.currentGym {
            Menu { GymPicker { adding = true } } label: {
                HStack(spacing: 4) {
                    Text(gym.name).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }.font(.subheadline).frame(minHeight: 44).contentShape(Rectangle())
            }.accessibilityLabel("Gym, \(gym.name)").accessibilityIdentifier("train.gym")
            .modifier(NewGymAlert(isPresented: $adding, choose: true))
        }
    }
}
