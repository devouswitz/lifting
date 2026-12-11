import SwiftUI

/// Settings > Privacy Policy: the policy as plain text, so it reads without a connection. It says what the hosted
/// policy page says; only the page carries the effective date and the email address. Change both together.
struct PrivacyPolicyView: View {
    @Environment(\.palette) private var palette
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(PrivacyPolicy.sections) { section in
                    if let title = section.title { SectionTitle(title: title).accessibilityAddTraits(.isHeader) }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(section.blocks.enumerated()), id: \.offset) { _, block in
                            switch block {
                            case .text(let text): Text(PrivacyPolicy.styled(text))
                            case .list(let items):
                                VStack(alignment: .leading, spacing: 6) {
                                    ForEach(items, id: \.self) { item in
                                        HStack(alignment: .firstTextBaseline, spacing: 8) { Text("•").foregroundStyle(.secondary).accessibilityHidden(true); Text(PrivacyPolicy.styled(item)) }
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).card(padding: 16)
                }
            }
            .padding(16).padding(.bottom, tabBarRoom).readableWidth()
        }
        .background(palette.background).navigationTitle("Privacy Policy").inlineTitle()
    }
}

/// The policy's text. `**` marks the few words set in bold.
enum PrivacyPolicy {
    enum Block { case text(String), list([String]) }
    struct Section: Identifiable {
        let title: String?
        let blocks: [Block]
        var id: String { title ?? "" }
    }

    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    static let sections: [Section] = [
        Section(title: nil, blocks: [
            .text("Setform is a workout log for iPhone and iPad made by an individual developer, the seller named on its App Store page (\"I\" and \"me\" below). This policy explains what happens to your information when you use the Setform app and its website."),
        ]),
        Section(title: "Summary", blocks: [
            .list([
                "Setform does not collect your data. Your workouts, programs, body weight entries and settings are stored on your device. I do not receive them, and neither does anyone else.",
                "Setform has no account, no servers, no ads, no analytics, no crash reporting service, no tracking and no third-party code. Setform itself makes no internet connections.",
                "Copies of your data leave your device only through things you choose to use: a backup and sync folder you pick, files you export, and your device's own backups.",
            ]),
        ]),
        Section(title: "What Setform stores on your device", blocks: [
            .text("Setform keeps your library in a file in the app's private storage on your iPhone or iPad. The library holds:"),
            .list([
                "your exercises, programs, days and their plans;",
                "your workouts, with their sets, times, notes and records;",
                "the body weight entries you log;",
                "your settings, such as units, plate sizes, rest times and colors;",
                "if you turn on Add Calories from Apple Health, the values described under Apple Health below.",
            ]),
            .text("Next to that file, on the same device, Setform keeps safety copies: the previous save, a copy made before you restore a backup, and a copy made before a sync merge changes your library. If you use a backup and sync folder, it also keeps which folder you chose and that folder's sync state."),
            .text("Setform remembers your choices on its screens, such as tabs, ranges, filters and the exercise last shown, in the app's own preferences storage in iOS."),
            .text("These files stay on the device, and iOS encrypts them as it does other apps' data. If you back up your device with iCloud Backup or to a computer, iOS includes them in that backup, as it does for every app's data. Deleting Setform deletes them from the device."),
        ]),
        Section(title: "Apple Health", blocks: [
            .text("Setform works with Apple Health only if you turn it on in Setform's Settings, under Apple Health. iOS then asks for your permission, and you can allow or refuse each type of data."),
            .text("**What Setform reads.** With Add Calories from Apple Health on, Setform reads these types of data from Apple Health:"),
            .list(["Workouts", "Active energy (calories)", "Heart rate"]),
            .text("It reads them only while Setform is running, such as when you open it, after you finish a workout, and when Apple Health reports a change. Each time, it reads the workouts recorded from shortly before your earliest Setform workout of the last 60 days up to now. For a workout recorded at the same time as a Setform workout, it may also read the heart rate and active energy samples recorded during it, to work out the average heart rate and which calories belong to which Setform workout. It keeps the results, not the samples."),
            .text("When a workout recorded by another source, such as an Apple Watch, matches a Setform workout in time, Setform copies into that Setform workout the active calories, the average heart rate, the name of the source (for example \"Apple Watch\"), and the matched Apple Health workout's identifier, activity type, start time and length. Setform uses these values only to show them in your workout log. Nothing is kept from workouts that match no Setform workout."),
            .text("**What Setform writes.** With Save Workouts to Apple Health on, Setform saves a workout to Apple Health for a finished Setform workout, covering only the time nothing else recorded. The saved workout has an activity type (strength training, or a cardio type such as a run for a workout of only cardio), a start and end time, and the Setform workout's identifier so Setform can find its own entry later. Apple Health also records that Setform saved it and on which device. Setform does not write calories, heart rate or any other type of data. It deletes only workouts it saved itself: when you delete the Setform workout, or when another recording for the same time appears later. It never changes or deletes data from other apps or devices."),
            .text("**How Setform handles this data.**"),
            .list([
                "It is not sent to me or to anyone else. Setform has no server to send it to.",
                "It is never used for advertising, marketing or data mining, and it is never sold or shared.",
                "Setform does not write it to the backup and sync folder, which may be in iCloud Drive. Each device reads its own values from Apple Health.",
                "The values Setform copied are part of the library file on your device, so they are included in your device backups along with the rest of that file.",
                "Files you export yourself include them: Export Backup and Export Logged Sets as CSV contain each workout's calories, average heart rate and source name. Where those files go is up to you.",
                "Workouts Setform saves become part of your Apple Health data, which Apple handles under its own privacy policy, including syncing it through iCloud if you have that turned on.",
            ]),
            .text("**Turning it off.** Switch off Add Calories from Apple Health or Save Workouts to Apple Health in Setform's Settings, or change Setform's access in the Health app (tap your profile picture, then Apps under Privacy, then Setform). Values Setform already copied stay in your log until you remove them: in History, open a workout's edit screen and tap Remove Apple Health Match to delete the copied values from that workout. Workouts Setform saved stay in Apple Health if you delete Setform; you can delete them in the Health app under Browse, Activity, Workouts, Show All Data, Edit."),
        ]),
        Section(title: "Backup and sync folder", blocks: [
            .text("This is off until you choose a folder in Setform's Settings, under Backup and sync, and turn on Automatic Backup or Sync Between Devices."),
            .text("Setform then writes files into a folder named \"Lifting Sync\" inside the folder you chose:"),
            .list([
                "Devices: with Sync Between Devices on, one file for each device, holding that device's copy of your exercises, programs, days, finished workouts and body weight entries. Setform reads the other devices' files to merge them into your library.",
                "Backups: with Automatic Backup on, the latest backup and up to 14 daily backups of your library for each device, including a workout in progress and your settings.",
                "Recovery: a copy of your library made before a sync merge changes it, up to 30 for each device.",
            ]),
            .text("These files contain your library without the values read from Apple Health. Setform names each device's files with a random identifier it creates; the identifier is not linked to you, your Apple Account or your device's hardware. Setform does not add its own encryption to these files, so anyone who can open that folder can read them."),
            .text("The folder is wherever you chose to put it. In iCloud Drive, Apple stores it in your iCloud account under Apple's privacy policy. In another provider's folder, that provider's terms apply. In On My iPhone, it stays on the device. I never receive these files."),
            .text("Disconnect Folder stops Setform from using the folder. It does not delete the files. To remove them, delete the \"Lifting Sync\" folder in the Files app. Files deleted in the Files app stay in Recently Deleted for 30 days unless you remove them from there sooner."),
        ]),
        Section(title: "Files you export or import", blocks: [
            .list([
                "Export Backup saves a complete copy of your library as a JSON file, including the values read from Apple Health and your settings.",
                "Export Logged Sets as CSV saves your logged sets as a spreadsheet file, including each workout's calories, average heart rate and source name when it has them.",
                "Export CSV, on a day's or a program's screen, saves that day or program.",
            ]),
            .text("iOS asks where to save each file. Setform keeps no other copy and sends the file nowhere. Restore Backup and Import Workout Data read a file you pick, such as a Setform backup or an export from another workout app, and change your library on your device only."),
        ]),
        Section(title: "Notifications, Live Activity, Siri and Shortcuts", blocks: [
            .list([
                "**Notifications.** If you allow them, Setform schedules notifications on your device: when a rest ends, when a workout has been left running or paused (the notification shows the workout's name), and when a set you log from the Lock Screen is a new record (the notification names the exercise, weight and reps). No server sends them. They appear on your Lock Screen according to your iOS notification settings.",
                "**Live Activity.** During a workout, Setform shows the workout's name, the next exercise and set, your progress and the rest timer on the Lock Screen and in the Dynamic Island, and iOS may also show it on a paired Apple Watch. Anyone who can see your Lock Screen can see it, and its buttons (skip rest, change the rest, complete set) work without unlocking the phone. It is updated on your device only. You can turn Live Activities off in iOS Settings, under Setform.",
                "**Siri and Shortcuts.** Setform offers Start Next Workout, Resume Workout and Log Body Weight. If you use them with Siri, Apple processes your request under Apple's privacy policy, and Setform receives only the action and, for Log Body Weight, the weight.",
            ]),
        ]),
        Section(title: "What I collect", blocks: [
            .text("Nothing through the app. Setform sends no data to me or to anyone else, so I have no app data to share, sell or use for advertising, and no third party receives your data from Setform."),
            .text("Apple handles your download and any purchase from the App Store under Apple's privacy policy. If you turned on Share With App Developers in iOS Settings (Privacy & Security, Analytics & Improvements), Apple may share crash reports and statistics about app use with me. Apple decides what those contain; Setform adds nothing to them."),
            .text("**Email.** If you email me, I receive your email address and what you send. I use it only to reply to you, I do not share it, and I delete it within 12 months of our last message. It is stored with my email provider."),
            .text("**Ko-fi.** On the United States App Store, the last section of Setform's Settings has a link to Setform's Ko-fi page. To decide whether to show it, Setform reads your App Store country through Apple's StoreKit; it keeps nothing and sends nothing to me. The link opens ko-fi.com in your browser, and Setform sends nothing to Ko-fi. If you give through Ko-fi, Ko-fi and its payment providers handle that under their own privacy policies, and Ko-fi shares with me the supporter details it shares with creators. I use those details only to thank or reply to you, and I do not share them."),
        ]),
        Section(title: "Setform's website", blocks: [
            .text("Setform's website uses no cookies, analytics, advertising or content from other websites. It is hosted on GitHub Pages, and GitHub logs visitors' IP addresses for security, as described in the GitHub Privacy Statement."),
        ]),
        Section(title: "Do Not Track", blocks: [
            .text("Setform and its website do not track you across other apps or websites, and no other party collects information about your activity across websites through them. A browser's Do Not Track signal therefore changes nothing."),
        ]),
        Section(title: "Children", blocks: [
            .text("Setform is a general-audience fitness app and is not directed at children under 13. It collects no personal information from anyone, including children. If I learn that an email came from a child under 13, I will use the address only to reply once and then delete the message and the address."),
        ]),
        Section(title: "Keeping and deleting your data", blocks: [
            .text("Your Setform data is on your devices and in places you choose, not with me, so you can delete all of it yourself:"),
            .list([
                "**Setform on your device: library, safety copies, screen choices.** Kept until you delete it. Delete workouts and entries in the app, or delete the Setform app to remove everything it stored on that device.",
                "**Your device backups (iCloud Backup or a computer).** Kept as long as your backups keep it. Delete or replace the backup in iOS Settings or on your computer.",
                "**Backup and sync folder.** The latest backup, up to 14 daily backups and up to 30 recovery copies for each device; older ones are deleted as new ones are written. Everything stays until you delete it. Delete the \"Lifting Sync\" folder in the Files app, then remove it from Recently Deleted.",
                "**Files you exported.** Kept until you delete them. Delete them where you saved them.",
                "**Workouts Setform saved to Apple Health.** Kept until you delete them. In the Health app: Browse, Activity, Workouts, Show All Data, Edit.",
                "**Email you sent me.** Kept up to 12 months after our last message. Ask me to delete it sooner.",
                "**Supporter details from Ko-fi.** Kept in my Ko-fi account, under Ko-fi's terms. Ask me to delete my copy; Ko-fi's privacy policy covers theirs.",
            ]),
        ]),
        Section(title: "Your choices", blocks: [
            .list([
                "Apple Health: the two switches in Setform's Settings, and Setform's access in the Health app.",
                "Backup and sync: turn off Automatic Backup and Sync Between Devices, or tap Disconnect Folder.",
                "Notifications: Unfinished Workout Reminders in Setform's Settings, and Setform's notification settings in iOS Settings.",
                "Live Activities: iOS Settings, under Setform.",
                "Siri: the Siri options for Setform in iOS Settings.",
            ]),
        ]),
        Section(title: "If you are in the European Economic Area, the United Kingdom or Switzerland", blocks: [
            .text("The only personal data I handle is email you send me and, if you give through Ko-fi, the supporter details Ko-fi shares with me. I am the controller of that data, and I use it to answer or thank you, on the basis of my legitimate interest in replying. My email provider may store it outside your country. You can ask me for a copy of it, to correct it, to delete it, or object to my use of it, and you can complain to the data protection authority where you live."),
        ]),
        Section(title: "Washington consumer health data", blocks: [
            .text("Washington residents: my consumer health data privacy policy under Washington's My Health My Data Act is on its own page, linked from the home page of Setform's website."),
        ]),
        Section(title: "Security", blocks: [
            .text("iOS protects Setform's files on your device as it does other apps' data. Files in the backup and sync folder are protected by the folder's provider, not by Setform."),
        ]),
        Section(title: "Changes to this policy", blocks: [
            .text("If this policy changes, I will update it on Setform's website, with its effective date, and here in the next version of Setform. If a Setform update changes what the app does with your data, the policy will be updated before that version is released, and the App Store notes for that version will say what changed."),
        ]),
        Section(title: "Contact", blocks: [
            .text("Email me at the address on Setform's support page, which its App Store page links to, with any question about this policy or your data."),
        ]),
    ]
}
