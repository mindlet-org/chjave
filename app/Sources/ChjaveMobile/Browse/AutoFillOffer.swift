import SwiftUI

/// Offered once, at the top of the list: without AutoFill, a password is
/// copied by hand. The settings keep the way to it.
struct AutoFillOffer: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PhoneVault.self) private var vault
    @AppStorage(Preferences.autoFillOfferedKey) private var wasOffered = false
    @State private var isOff = false

    var body: some View {
        Section {
            if isOff, !wasOffered {
                AlertRow(
                    icon: .Icons.key, title: "Fill your passwords from the keyboard",
                    detail: "iOS asks once whether Chjave may do it.", edge: .highlight
                ) {
                    Task { await turnOn() }
                }
            }
        }
        // Back from the settings of iOS as well.
        .task(id: scenePhase) {
            guard scenePhase == .active, AppGroup.isAvailable, !AutoFill.isSimulator else { return }
            isOff = await !AutoFill.isOn()
        }
    }

    private func turnOn() async {
        if await AutoFill.turnOn() {
            await vault.synchronize()
        } else {
            await AutoFill.openSettings()
        }
        wasOffered = true
    }
}
