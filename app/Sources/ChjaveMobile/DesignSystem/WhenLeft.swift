import SwiftUI

private struct WhenLeft: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase
    let action: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: scenePhase) {
            if scenePhase == .background { action() }
        }
    }
}

extension View {
    /// Does `action` once the person left the app: what was revealed does not
    /// wait for them on screen.
    func whenLeft(_ action: @escaping () -> Void) -> some View { modifier(WhenLeft(action: action)) }
}
