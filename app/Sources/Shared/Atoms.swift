import SwiftUI

/// A 1 point line. `strong` uses the ink, otherwise the quiet hairline.
struct Rule: View {
    var strong = false

    var body: some View {
        Rectangle()
            .fill(strong ? Color.ink : Color.hairline)
            .frame(height: 1)
    }
}

/// An icon of the kit, in its square, tinted like text.
struct Icon: View {
    #if os(macOS)
    static let standardSize: CGFloat = 16
    #else
    /// Fingers and longer distances: a little larger than on the Mac.
    static let standardSize: CGFloat = 18
    #endif

    let image: ImageResource
    var size = standardSize

    init(_ image: ImageResource, size: CGFloat = standardSize) {
        self.image = image
        self.size = size
    }

    var body: some View {
        Image(image)
            .resizable()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// A thin bar that empties: the life left to a code.
struct ProgressBar: View {
    /// From 0 to 1.
    let fraction: Double

    var body: some View {
        Rectangle()
            .fill(Color.hairline)
            .overlay {
                // Drawn narrower, not laid out narrower.
                Rectangle().fill(Color.ink).scaleEffect(x: min(max(fraction, 0), 1), y: 1, anchor: .leading)
            }
            .accessibilityHidden(true)
    }
}
