import SwiftUI

/// Paired Macs. The local link (the shared CompanionLink package) is not part
/// of this build, so the screen says so and points at the routes that work.
struct MacsView: View {
    var body: some View {
        List {
            Section("Local link") {
                Text("Pairing with a Mac is not part of this build.").accessibilityIdentifier("linkUnavailable")
                Text("No Mac is paired and nothing is sent over the network.").foregroundStyle(.secondary)
            }
            Section("Sending files now") {
                Text("To the phone: AirDrop or Files. Open a .tactilepattern, .tactiletrigger or .s8 file with Haptic Preview, or use Import on the Library screen for a folder or a zipped library.")
                Text("To the Mac: the share buttons on the Calibration and More screens send answer files and review bundles by AirDrop or Files.")
            }
        }
        .navigationTitle("Macs")
        .navigationBarTitleDisplayMode(.inline)
    }
}
