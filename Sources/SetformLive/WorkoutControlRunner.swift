extension WorkoutControl {
    /// The system runs LiveActivityIntents in the app's process, so the extension never performs one. It needs
    /// the intent types only to draw the buttons.
    func run() async throws {}
}
