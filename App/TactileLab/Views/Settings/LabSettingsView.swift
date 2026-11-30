import SwiftUI

/// The Settings window (⌘,): General and Sounds tabs.
struct LabSettingsView: View {
    var sounds: AppSounds

    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Sounds", systemImage: "speaker.wave.2") { SoundSettings(sounds: sounds) }
        }
        .scenePadding()
        .frame(width: 480)
    }
}

/// Defaults for a new session.
struct GeneralSettings: View {
    @AppStorage(LabSession.defaultDurationKey) private var defaultDuration = 3.0

    var body: some View {
        Form {
            Section {
                LabeledContent("Test length") {
                    HStack(spacing: LabSpacing.xs) {
                        Slider(value: $defaultDuration, in: 0.5...10, step: 0.5)
                            .frame(width: 180)
                            .accessibilityValue(Text(defaultDuration.formatted(.number.precision(.fractionLength(1)))) + Text(" seconds"))
                        Text(Duration.seconds(defaultDuration).formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 1))))
                            .monospacedDigit().frame(width: 48, alignment: .trailing)
                    }
                }
                Button("Reset to 3 s") { defaultDuration = 3 }
                    .disabled(defaultDuration == 3)
            } footer: {
                Text("How long each output test runs when the Lab opens. The toolbar changes it for the current session.")
            }
            Section {
                Button("Show Welcome Again") { OnboardingSheet.reset() }
            } footer: {
                Text("The welcome sheet appears the next time Tactile Lab opens.")
            }
        }
        .formStyle(.grouped)
    }
}

/// "Play sound effects", volume, and why the Lab may be quiet.
struct SoundSettings: View {
    @Bindable var sounds: AppSounds

    var body: some View {
        Form {
            Section {
                Toggle("Play sound effects", isOn: $sounds.isEnabled)
                LabeledContent("Volume") {
                    HStack(spacing: LabSpacing.xs) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                        Slider(value: $sounds.volume, in: 0...1)
                            .accessibilityLabel("Sound effects volume")
                            .accessibilityValue(LabFormat.percent(sounds.volume))
                        Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .frame(width: 220)
                }
                .disabled(!sounds.isEnabled)
                Button("Reset Volume") { sounds.volume = AppSounds.defaultVolume }
                    .disabled(sounds.volume == AppSounds.defaultVolume)
            } footer: {
                Text("Short cues for connections, saves, exports, applied profiles and errors. They play on the Mac's default output, never on the controller.")
            }
            if sounds.followsSystemSilence {
                Section {
                    Label("User interface sound effects are off in System Settings, so the Lab stays quiet. Turning the switch above off and on again plays them anyway.",
                          systemImage: "speaker.slash")
                        .foregroundStyle(.secondary)
                }
            }
            Section {
                Label("Cues pause while system audio drives the haptics (the capture would hear them) and while a pattern, trigger or speaker test plays on the controller.",
                      systemImage: "waveform.badge.minus")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

#Preview("Settings") {
    LabSettingsView(sounds: AppSounds(player: SilentSoundPlayer(), defaults: UserDefaults(suiteName: "preview")!))
}
