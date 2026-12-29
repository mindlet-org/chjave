import SwiftUI

/// AutoFill: whether iOS offers the entries of Chjave above the keyboard,
/// and the way to its own settings, where that is decided.
struct AutoFillSection: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(PhoneVault.self) private var vault
    @State private var isOn: Bool?
    /// iOS did not turn it on: it does not always ask the person.
    @State private var needsSettings = false

    var body: some View {
        Section {
            if let isOn {
                LabeledContent("Status") {
                    Text(isOn ? "On" : "Off")
                }
                if isOn || needsSettings {
                    Button("Open the AutoFill settings") {
                        Task { await AutoFill.openSettings() }
                    }
                } else {
                    Button("Turn AutoFill on") {
                        Task { await turnOn() }
                    }
                }
            }
        } header: {
            SystemLabel("AutoFill")
        } footer: {
            if isOn == true {
                Text("On the same page of iOS, “Set Up Codes In” can send new 2FA codes to Chjave.")
            }
        }
        // Back from the settings of iOS as well.
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            isOn = await AutoFill.isOn()
        }
    }

    private func turnOn() async {
        let accepted = await AutoFill.turnOn()
        isOn = accepted
        needsSettings = !accepted
        // Tells iOS the entries at once.
        if accepted { await vault.synchronize() }
    }
}
