import SwiftUI

/// The first launch, the lock, or the vault.
struct RootView: View {
    @Environment(PhoneVault.self) private var vault
    @Environment(\.scenePhase) private var scenePhase
    @State private var cover = PrivacyCover()

    var body: some View {
        ZStack {
            switch vault.stage {
            case .setup:
                SetupView(vault: vault)
            case .locked:
                LockedView()
            case .open:
                MainView()
            }
        }
        .animation(.default, value: vault.stage)
        .onChange(of: scenePhase, initial: true) { cover.isShown = scenePhase != .active }
        // Kept until the vault opens.
        .onOpenURL { url in
            guard vault.stage != .setup else { return }
            vault.received = ReceivedCode(uri: url.absoluteString)
        }
    }
}
