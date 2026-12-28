import SwiftUI

/// A bar for a wait whose end is not known: a block that goes back and
/// forth. Someone who asked macOS for less motion sees no bar: what stands
/// beside it says that work goes on.
struct WaitingBar: View {
    var color: Color = .ink
    var track: Color = .hairline

    /// The part of the bar the block takes.
    private static let share = 0.25

    @State private var isAtEnd = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if !reduceMotion {
            GeometryReader { area in
                Rectangle()
                    .fill(color)
                    .frame(width: area.size.width * Self.share)
                    .offset(x: isAtEnd ? area.size.width * (1 - Self.share) : 0)
                    .animation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: isAtEnd)
            }
            .frame(height: 4)
            .background(track)
            .accessibilityHidden(true)
            .onAppear { isAtEnd = true }
        }
    }
}
