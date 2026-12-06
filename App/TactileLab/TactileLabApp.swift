import AppKit
import SwiftUI

@main
struct TactileLabApp: App {
    @NSApplicationDelegateAdaptor(LabAppDelegate.self) private var delegate
    @State private var session = LabSession()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        Window("Tactile Lab", id: "lab") {
            LabRootView(session: session)
                .labOnboarding(session: session)
                .frame(minWidth: LabLayout.minimumWindow.width, minHeight: LabLayout.minimumWindow.height)
                .preferredColorScheme(ProcessInfo.processInfo.arguments.contains("--dark") ? .dark : (ProcessInfo.processInfo.arguments.contains("--light") ? .light : nil))
                .tint(LabPalette.accent)
                .task {
                    delegate.session = session
                    session.profiles = .shared
                    session.sounds = .shared
                    await session.start()
                }
                .onChange(of: scenePhase) { _, phase in if phase == .active { session.refreshPermissions() } }
        }
        .keyboardShortcut("0", modifiers: .command)
        .defaultSize(ProcessInfo.processInfo.arguments.contains("--minimum-window") ? LabLayout.minimumWindow : LabLayout.defaultWindow)
        // Unit tests host the app but never need its window.
        .defaultLaunchBehavior(LabEnvironment.isUnitTesting ? .suppressed : .presented)
        .restorationBehavior(ProcessInfo.processInfo.arguments.contains("--simulate") ? .disabled : .automatic)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Export Session…") { session.exportReport() }.keyboardShortcut("e", modifiers: [.command, .shift])
            }
            CommandMenu("Controller") {
                Button("Stop All") { Task { await session.stopAll() } }.keyboardShortcut(".", modifiers: .command)
                Button("Retry Connection") { Task { await session.reconnect() } }.keyboardShortcut("r", modifiers: [.command, .shift])
                Divider()
                // ⌘1–⌘9 for the first nine sections (⌘0 opens the window).
                ForEach(Array(LabTab.allCases.enumerated()), id: \.element.id) { index, tab in
                    if index < 9 {
                        Button { session.tab = tab } label: { Text(tab.title) }
                            .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    } else {
                        Button { session.tab = tab } label: { Text(tab.title) }
                    }
                }
            }
        }

        Settings {
            LabSettingsView(sounds: .shared)
                .tint(LabPalette.accent)
        }

        MenuBarExtra {
            LabMenuBarContent(session: session)
        } label: {
            LabMenuBarLabel(session: session)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Two independent tasks race to reply. No task-group scope can hold Cmd-Q
/// open while an uncooperative driver request is still finishing.
@MainActor
final class LabAppDelegate: NSObject, NSApplicationDelegate {
    weak var session: LabSession?
    private var terminating = false
    private var replied = false
    private var cleanup: Task<Void, Never>?
    private var deadline: Task<Void, Never>?

    // Under unit tests the host has no window of its own; offscreen render
    // windows closing must not quit it mid-run.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !LabEnvironment.isUnitTesting }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminating else { return .terminateLater }
        terminating = true
        cleanup = Task { await session?.shutdown(); finish(sender) }
        deadline = Task {
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            cleanup?.cancel()
            finish(sender)
        }
        return .terminateLater
    }
    private func finish(_ sender: NSApplication) {
        guard !replied else { return }
        replied = true
        deadline?.cancel()
        sender.reply(toApplicationShouldTerminate: true)
    }
}

/// Facts about how the app was launched.
enum LabEnvironment {
    /// True inside the unit-test host (no window, no audio device).
    static let isUnitTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
}
