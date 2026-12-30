import ChjaveKit
import SwiftUI

/// A sheet that does one thing, which takes time and can fail: its button
/// waits while it is done, and the reason of a failure shows under it.
@MainActor
protocol SheetModel: AnyObject {
    var work: Work { get }
}

extension SheetModel {
    var isWorking: Bool { work.isRunning }
    var failure: Failure? { work.failure }
}

/// The way out of a sheet, `ESC` too. Greyed while what it was opened for is
/// being done.
struct CancelButton: View {
    var title: LocalizedStringResource = .editCancel
    let model: ManagerModel

    var body: some View {
        ActionButton(title: title, kind: .secondary, key: "ESC") { model.closeSheet() }
            .disabled(model.isSheetWorking)
    }
}

extension [String] {
    /// The one that takes the place of `name` when it goes: the next, else
    /// the one before.
    func neighbour(of name: String) -> String? {
        guard let index = firstIndex(of: name) else { return first }
        return indices.contains(index + 1) ? self[index + 1] : self[..<index].last
    }
}
