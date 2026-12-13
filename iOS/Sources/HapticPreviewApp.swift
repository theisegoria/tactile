// Haptic Preview: plays Tactile patterns, Haptic Composer's baked clips and
// trigger effects on a DualSense paired to the iPhone, through Apple's
// GameController driver and Core Haptics.

import SwiftUI

@main
struct HapticPreviewApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onOpenURL { model.importItems([$0]) }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leaving the app sets both triggers off and stops the engine.
            if phase != .active { model.stopAll() }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView {
            Tab("Controller", systemImage: "gamecontroller") { screen { ControllerView() } }
            Tab("Library", systemImage: "square.stack") { screen { LibraryView() } }
            Tab("Trigger", systemImage: "slider.horizontal.below.rectangle") { screen { TriggerView() } }
            Tab("Calibration", systemImage: "arrow.left.arrow.right") { screen { CalibrationView() } }
            Tab("More", systemImage: "ellipsis.circle") { screen { MoreView() } }
        }
        .sheet(isPresented: Binding(get: { !model.hasSeenFirstRun }, set: { model.hasSeenFirstRun = !$0 })) {
            FirstRunView()
        }
        .alert("Haptic Preview", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }

    /// Every screen sits in a navigation stack with Stop All under it, one tap away.
    private func screen(@ViewBuilder _ content: () -> some View) -> some View {
        NavigationStack { content() }
            .safeAreaInset(edge: .bottom) { StopAllBar() }
    }
}

struct StopAllBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button(role: .destructive) {
            model.stopAll()
        } label: {
            Label("Stop All", systemImage: "stop.fill").frame(maxWidth: .infinity)
        }
        .buttonStyle(.borderedProminent)
        .tint(.red)
        .padding(.horizontal)
        .padding(.vertical, 6)
        .background(.bar)
        .accessibilityIdentifier("stopAll")
    }
}
