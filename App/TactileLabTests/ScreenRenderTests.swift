import AppKit
import SwiftUI
import Testing
@testable import Tactile_Lab

/// Renders the key screens offscreen to PNG (light and dark, default and
/// minimum window size) under `build/screens/`, with a simulated connected
/// controller. A window is created to host the views but never ordered on
/// screen. Opt in, since it is slow:
///   xcodebuild test … TEST_RUNNER_TACTILE_RENDER_SCREENS=1 -only-testing:TactileLabTests/ScreenRenderTests
@MainActor
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["TACTILE_RENDER_SCREENS"] == "1"))
struct ScreenRenderTests {
    static let outputDirectory: URL = {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let suffix = ProcessInfo.processInfo.environment["TACTILE_RENDER_SUFFIX"].map { "-\($0)" } ?? ""
        return repo.appendingPathComponent("build/screens\(suffix)")
    }()

    struct Variant { var name: String; var size: CGSize; var appearance: NSAppearance.Name; var locale = Locale(identifier: "en") }
    static let variants = [
        Variant(name: "light", size: LabLayout.defaultWindow, appearance: .aqua),
        Variant(name: "dark", size: LabLayout.defaultWindow, appearance: .darkAqua),
        Variant(name: "light-min", size: LabLayout.minimumWindow, appearance: .aqua),
        Variant(name: "ja", size: LabLayout.defaultWindow, appearance: .aqua, locale: Locale(identifier: "ja")),
    ]

    @Test func renderKeyScreens() async throws {
        try FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)
        let session = LabSession(simulated: true, scenario: "connected")
        await session.start()
        for _ in 0..<100 where session.readings.input == nil { try await Task.sleep(for: .milliseconds(10)) }
        let tabs = ProcessInfo.processInfo.environment["TACTILE_RENDER_TABS"].map { $0.split(separator: ",").map(String.init) }
        for tab in LabTab.allCases where tabs == nil || tabs!.contains(tab.fileName) {
            session.tab = tab
            for v in Self.variants {
                let view = LabRootView(session: session).tint(LabPalette.accent).environment(\.locale, v.locale)
                try await render(view, size: v.size, appearance: v.appearance, name: "\(tab.fileName)-\(v.name)")
            }
        }
        await session.shutdown()
    }

    @Test func renderSettings() async throws {
        try FileManager.default.createDirectory(at: Self.outputDirectory, withIntermediateDirectories: true)
        let sounds = AppSounds(player: SilentSoundPlayer(), defaults: UserDefaults(suiteName: "render-\(UUID())")!,
                               systemUISoundsEnabled: { false })
        for v in Self.variants.prefix(2) {
            try await render(SoundSettings(sounds: sounds).frame(width: 480, height: 420), size: CGSize(width: 480, height: 420),
                             appearance: v.appearance, name: "settings-sounds-\(v.name)", titled: false)
            try await render(GeneralSettings().frame(width: 480, height: 300), size: CGSize(width: 480, height: 300),
                             appearance: v.appearance, name: "settings-general-\(v.name)", titled: false)
        }
    }

    /// Lays `view` out in an offscreen window and writes its pixels.
    private func render(_ view: some View, size: CGSize, appearance: NSAppearance.Name, name: String, titled: Bool = true) async throws {
        let hosting = NSHostingView(rootView: view)
        let style: NSWindow.StyleMask = titled ? [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView] : [.borderless]
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        window.contentView = hosting
        window.setContentSize(size)
        hosting.layoutSubtreeIfNeeded()
        // Let SwiftUI run its update passes (tasks, charts, layout).
        for _ in 0..<6 {
            try await Task.sleep(for: .milliseconds(60))
            hosting.layoutSubtreeIfNeeded()
        }
        let target: NSView = titled ? (hosting.superview ?? hosting) : hosting
        guard let rep = target.bitmapImageRepForCachingDisplay(in: target.bounds) else { return }
        target.cacheDisplay(in: target.bounds, to: rep)
        let png = try #require(rep.representation(using: .png, properties: [:]))
        try png.write(to: Self.outputDirectory.appendingPathComponent("\(name).png"))
        window.contentView = nil
        window.close()
    }
}

extension LabTab {
    var fileName: String { rawValue.lowercased().replacingOccurrences(of: " ", with: "-").replacingOccurrences(of: "&", with: "and") }
}
