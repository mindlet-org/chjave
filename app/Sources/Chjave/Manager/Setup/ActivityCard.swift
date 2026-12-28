import ChjaveKit
import SwiftUI

/// What Chjave is doing, while the person waits: the one filled block of
/// the screen, where the answer will come. It counts the seconds, so that
/// a slow GnuPG does not look like a frozen window.
struct ActivityCard: View {
    let activity: SetupModel.Activity

    /// Most steps end at once: a block that flashes says nothing.
    private static let patience = Duration.milliseconds(300)

    @State private var start = Date.now
    @State private var isShown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    Text(title)
                        .font(Theme.sans(16, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ElapsedTime(start: start)
                }
                if let detail {
                    Text(detail)
                        .font(Theme.sans(13))
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            WaitingBar(color: .onInverse, track: .onInverse.opacity(0.25))
        }
        .foregroundStyle(Color.onInverse)
        .padding(16)
        .background(Color.inverse)
        // Its place is taken at once: nothing moves when it shows.
        .opacity(isShown ? 1 : 0)
        .accessibilityElement(children: .combine)
        .accessibilityHidden(!isShown)
        .task(id: activity) { await show() }
    }

    private func show() async {
        start = .now
        isShown = false
        do { try await Task.sleep(for: Self.patience) } catch { return }
        isShown = true
        AccessibilityNotification.Announcement(String(localized: title)).post()
    }

    private var title: LocalizedStringResource {
        switch activity {
        case .cloning: .setupActivityCloning
        case .preparingStore: .setupActivityPreparing
        case .creatingKey: .setupActivityCreatingKey
        case .importing: .setupActivityImporting
        case .exporting: .setupActivityExporting
        case .removingLock: .setupActivityRemovingLock
        }
    }

    private var detail: LocalizedStringResource? {
        switch activity {
        case .cloning(let address): .setupActivityCloningDetail(address: address)
        case .importing(let file): .setupActivityImportingDetail(file: file)
        // The dialog of GnuPG may open behind the window.
        case .creatingKey, .exporting: .setupActivityPassphrase
        case .preparingStore, .removingLock: nil
        }
    }
}

/// How long it has been: "12s".
private struct ElapsedTime: View {
    let start: Date

    var body: some View {
        TimelineView(.periodic(from: start, by: 1)) { context in
            let elapsed = Duration.seconds(max(0, context.date.timeIntervalSince(start).rounded()))
            Text(elapsed.formatted(.units(allowed: [.minutes, .seconds], width: .narrow)))
                .font(Theme.mono(12))
                .monospacedDigit()
        }
        .accessibilityHidden(true)
    }
}
