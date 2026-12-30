import SwiftUI

/// Hides everything while the app is not in front: the app switcher shows the
/// sign, nothing of the vault. In a window of its own, above the others: a
/// sheet, such as an entry being edited, covers all that its window draws.
@MainActor
final class PrivacyCover {
    private var window: UIWindow?

    var isShown: Bool {
        get { window != nil }
        set {
            guard newValue != isShown else { return }
            window = newValue ? Self.makeWindow() : nil
        }
    }

    private static func makeWindow() -> UIWindow? {
        let scenes = UIApplication.shared.connectedScenes
        guard let scene = scenes.lazy.compactMap({ $0 as? UIWindowScene }).first else { return nil }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.rootViewController = UIHostingController(rootView: Cover())
        window.isHidden = false
        return window
    }
}

private struct Cover: View {
    var body: some View {
        Color.paper
            .ignoresSafeArea()
            .overlay { Mark(size: 56) }
            .accessibilityHidden(true)
    }
}
