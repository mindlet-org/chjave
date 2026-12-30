import ChjaveKit
import SwiftUI

/// The content of the main window. It only decides which of the five faces
/// to show; each one is its own view.
struct ManagerView: View {
    /// Small enough for half a screen: sheets and columns scroll.
    static let minSize = CGSize(width: 960, height: 480)

    let model: ManagerModel

    var body: some View {
        VStack(spacing: 0) {
            // The line under the title bar, which macOS no longer draws.
            Rule()
            switch model.screen {
            case .loading: Color.paper
            case .setup: SetupView(model: model.setup)
            case .blocked:
                if let lock = model.setup.keyringLock { BlockedView(setup: model.setup, lock: lock) }
            case .locked: LockedView(model: model)
            case .main:
                if let importing = model.importing {
                    ImportView(model: model, importing: importing)
                } else {
                    MainView(model: model)
                }
            }
        }
        .background(Color.paper)
        // The model keeps its own list: it follows the vault's.
        .onChange(of: model.vault.entries, initial: true) { model.entriesChanged() }
        .onChange(of: model.vault.sharedSpaces) { model.entriesChanged() }
        .onChange(of: model.vault.news) { model.newsArrived() }
        .onChange(of: model.vault.revision) { model.folderDetail?.storeChanged() }
        .onChange(of: model.screen) { model.screenChanged() }
    }
}

/// The store, in three columns: where you are, what is there, everything
/// about one entry. A footer says what the keyboard does right now.
struct MainView: View {
    let model: ManagerModel

    /// In a narrow window the list gives way first: the detail keeps its share.
    @State private var isNarrow = false

    var body: some View {
        HStack(spacing: 0) {
            SidebarView(model: model)
            VStack(spacing: 0) {
                if model.section == .sync {
                    SyncView(model: model)
                } else if model.section == .health {
                    HealthView(model: model)
                } else if let history = model.history {
                    HStack(spacing: 0) {
                        HistoryListView(model: model, history: history)
                        VersionDetailView(model: model, history: history)
                    }
                } else {
                    HStack(spacing: 0) {
                        EntryListView(model: model)
                        if let form = model.form {
                            EditView(model: model, form: form)
                        } else if let folder = model.folderDetail {
                            FolderView(model: model, folder: folder)
                        } else {
                            DetailView(model: model)
                        }
                    }
                }
                FooterView(model: model)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 1040 } action: { isNarrow = $0 }
        .environment(\.listWidth, isNarrow ? 250 : 320)
        // Under a sheet the window is only a backdrop.
        .allowsHitTesting(model.sheet == nil)
        .accessibilityHidden(model.sheet != nil)
        .overlay {
            if let sheet = model.sheet {
                GeometryReader { window in
                    ZStack(alignment: .top) {
                        backdrop
                        content(of: sheet)
                            .padding(.top, top(of: sheet, in: window.size.height))
                            .padding([.horizontal, .bottom], 24)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
            }
        }
    }

    @ViewBuilder
    private func content(of sheet: ManagerModel.Sheet) -> some View {
        switch sheet {
        case .new(let new): NewEntrySheet(model: model, new: new)
        case .delete(let delete): DeleteSheet(model: model, delete: delete)
        case .restore(let history): RestoreSheet(model: model, history: history)
        case .conflict(let conflict): ConflictSheet(model: model, conflict: conflict)
        case .imported(let done): ImportDoneSheet(model: model, done: done)
        case .addPerson(let add): AddPersonSheet(model: model, add: add)
        case .removePerson(let remove): RemovePersonSheet(model: model, remove: remove)
        case .moveFolder(let move): MoveFolderSheet(model: model, move: move)
        case .tidy(let tidy): TidySheet(model: model, tidy: tidy)
        case .addSpace(let add): AddSpaceSheet(model: model, add: add)
        case .invite(let invite): InviteSheet(model: model, invite: invite)
        case .leaveSpace(let leave): LeaveSpaceSheet(model: model, leave: leave)
        case .file(let file): FileSheetView(model: model, file: file)
        }
    }

    /// How far a sheet hangs from the top: a short one lower, where the eye
    /// is. In a low window every one goes up, to show the most of it.
    private func top(of sheet: ManagerModel.Sheet, in height: CGFloat) -> CGFloat {
        guard height >= 760 else { return 24 }
        return switch sheet {
        case .new, .conflict, .addPerson, .tidy, .addSpace: 62
        case .imported, .removePerson: 90
        case .restore: 110
        case .file(.add): 90
        case .delete, .moveFolder, .invite, .leaveSpace, .file: 150
        }
    }

    private var backdrop: some View {
        Color.scrim.opacity(0.28)
            .contentShape(Rectangle())
            .onTapGesture { model.closeSheet() }
    }
}

/// The footer of the main view: the keys that work here and now. After a
/// copy it turns into the confirmation, until the clipboard is cleared.
struct FooterView: View {
    let model: ManagerModel

    var body: some View {
        if let banner = model.services.clipboard.banner, model.form == nil {
            CopiedFooter(clipboard: model.services.clipboard, banner: banner)
        } else {
            HStack(spacing: 16) {
                // The first hints matter most: in a narrow window the last
                // ones go, whole, rather than each one being cut.
                WholeItems(spacing: 16) { hints }.clipped()
                if model.isDecrypting {
                    SystemLabel(.panelWorking, color: .ink)
                } else if model.form == nil, model.services.hotKey.isFree {
                    // The global shortcut, as chosen in the settings. Not shown when macOS did not grant it.
                    KeyHint(key: model.services.hotKey.current.label.uppercased(), action: .footerQuickSearch)
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(height: 35)
            .background(Color.surface)
            .overlay(alignment: .top) { Rule() }
        }
    }

    @ViewBuilder
    private var hints: some View {
        if model.form != nil {
            KeyHint(key: "⇥", action: .footerNextField)
            KeyHintButton(key: "⌘G", label: .footerGenerate) { model.form?.password.generate(with: model.services.generator) }
            KeyHintButton(key: "⌘R", label: model.form?.password.isRevealed == true ? .detailHide : .footerReveal) {
                model.form?.password.isRevealed.toggle()
            }
            KeyHintButton(key: "⌘↵", label: .footerSave) { model.save() }
            KeyHintButton(key: "ESC", label: .footerCancel) { model.cancelEdit() }
        } else if let history = model.history {
            KeyHint(key: "↑↓", action: .footerBrowseVersions)
            if history.selectedSecret != nil {
                KeyHintButton(key: "↵", label: .footerCopyVersionPassword) { model.copyVersionPassword() }
                KeyHintButton(key: "⌘R", label: history.reveal.isOn ? .detailHide : .footerReveal) { history.toggleReveal() }
            }
            if !history.isCurrent, history.selectedSecret != nil {
                KeyHintButton(key: "⌘⇧R", label: .footerRestore) { model.askRestore() }
            }
            KeyHintButton(key: "ESC", label: .footerBack) { model.closeHistory() }
        } else if model.section == .health {
            KeyHint(key: "↑↓", action: .footerBrowse)
            if let point = model.health.selectedPoint, point.action != nil {
                KeyHintButton(key: "↵", label: .footerHealthAct) { model.act(on: point) }
            }
            KeyHintButton(key: "⌘R", label: .footerHealthAnalyze) { Task { await model.health.analyze() } }
        } else if model.section == .sync {
            KeyHint(key: "↑↓", action: .footerBrowse)
            KeyHintButton(key: "↵", label: model.journal.canPutBack ? .footerPutBack : .footerOpenEntry) { model.openJournalSelection() }
            if model.vault.syncBadge != .localOnly {
                KeyHintButton(key: "⌘S", label: model.vault.syncBadge == .conflict ? .footerSettle : isOffline ? .footerRetry : .footerSync) {
                    model.synchronize()
                }
            }
        } else if let folder = model.folderDetail {
            KeyHint(key: "↑↓", action: .footerBrowse)
            switch folder.selectedLine {
            case .entry, .change: KeyHintButton(key: "↵", label: .footerOpenEntry) { model.open(folder.selectedLine) }
            case .place: KeyHintButton(key: "↵", label: .overviewOpenFolder) { model.open(folder.selectedLine) }
            case .person, nil: EmptyView()
            }
            if let site = model.folderSite {
                KeyHintButton(key: "⌘O", label: .overviewOpenSite) { model.openSite(of: site) }
            }
            if folder.canBecomeSpace {
                KeyHintButton(key: "⌘⇧E", label: .spaceMake) { model.openAddSpace(.share) }
            }
            if folder.canAddPerson {
                KeyHintButton(key: "⌘⇧A", label: folder.repository == nil ? .shareAddPerson : .spaceInvite) { model.openAddPerson() }
            }
            if !folder.folder.isEmpty {
                KeyHintButton(key: "⌘E", label: .folderMove) { model.openMoveFolder() }
            }
            if let person = folder.selectedPerson, folder.canRemove(person) {
                KeyHintButton(key: "⌘⌫", label: .shareRemove) { model.askRemovePerson() }
            }
            if !model.entryRows.isEmpty {
                KeyHintButton(key: "⇥", label: .shareFolderEntries) { model.moveSelection(by: 1) }
            }
        } else if let file = model.activeFile {
            FileHints(model: model, file: file)
        } else if let entry = model.selectedEntry {
            KeyHint(key: "↑↓", action: .footerBrowse)
            if model.section == .otp {
                KeyHintButton(key: "⌘↵", label: .footerCopyCode) { model.copyCode() }
                KeyHintButton(key: "↵", label: .footerPassword) { model.copyPassword() }
            } else {
                KeyHintButton(key: "↵", label: .footerPassword) { model.copyPassword() }
                if entry.hasOtp == true { KeyHintButton(key: "⌘↵", label: .footerOtp) { model.copyCode() } }
            }
            KeyHintButton(key: "⌘E", label: .footerEdit) { model.beginEdit() }
            KeyHintButton(key: "⌘⌫", label: .footerDelete) { model.askDelete() }
            FilesHint(model: model)
            backToHealth
            KeyHintButton(key: "⌘D", label: .favoritesKey) { model.toggleFavorite() }
        } else {
            KeyHintButton(key: "⌘N", label: .menuNew) { model.newEntry() }
            backToHealth
        }
    }

    /// A list the health asked for goes back to it; an entry of a folder,
    /// to the folder.
    @ViewBuilder
    private var backToHealth: some View {
        if case .found = model.section {
            KeyHintButton(key: "ESC", label: .footerBack) { model.section = .health }
        } else if case .folder = model.section {
            KeyHintButton(key: "ESC", label: .shareBackToFolder) { model.showFolder() }
        }
    }

    private var isOffline: Bool {
        if case .offline = model.vault.syncBadge { true } else { false }
    }
}

/// A row that shows as many of its items as fit, each one whole. The
/// others are left out, starting from the last.
struct WholeItems: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: proposal.width ?? ideal, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var isFull = false
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            isFull = isFull || x + size.width > bounds.maxX
            // Out of the row, where the caller's clipping hides it.
            let place = CGPoint(x: isFull ? bounds.maxX + 10_000 : x, y: bounds.midY)
            subview.place(at: place, anchor: .leading, proposal: .unspecified)
            x += size.width + spacing
        }
    }
}

/// The footer after a copy: what is in the clipboard, where it comes from,
/// and how long it stays. Inverse contrast: it is the news of the window.
private struct CopiedFooter: View {
    let clipboard: ClipboardModel
    let banner: ClipboardModel.Banner

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Rectangle().fill(Color.highlightOnInverse).frame(width: 10, height: 10)
                SystemLabel(banner.title, color: .onInverse)
                detail.frame(maxWidth: .infinity, alignment: .leading)
                if banner.copy?.expiresAt != nil {
                    Button {
                        clipboard.clearIfOurs()
                    } label: {
                        HStack(spacing: 6) {
                            KeyCap(key: "⌘⇧⌫", color: .onInverse)
                            SystemLabel(.footerClearNow, color: .onInverseSecondary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedStyle())
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, 12)
            .frame(height: 33)
            bar.frame(height: 3)
        }
        .background(Color.inverse)
    }

    /// Its place is what the title and the button leave: a number that changes
    /// moves nothing around it.
    @ViewBuilder
    private var detail: some View {
        if let end = banner.copy?.expiresAt {
            Color.clear.overlay(alignment: .leading) {
                TimelineView(.countdown(to: end)) { timeline in words(at: timeline.date) }
            }
        } else {
            words(at: .now)
        }
    }

    private func words(at now: Date) -> some View {
        Text(banner.detail(at: now))
            .font(Theme.sans(12.5))
            .foregroundStyle(Color.onInverseSecondary)
            .lineLimit(1)
            .truncationMode(.middle)
            .monospacedDigit()
    }

    /// Full for what stays in the clipboard, empty once it was cleared.
    @ViewBuilder
    private var bar: some View {
        if let copy = banner.copy, let end = copy.expiresAt {
            DrainingBar(start: copy.copiedAt, end: end, color: .highlightOnInverse, track: .onInverseSecondary)
        } else {
            banner.copy == nil ? Color.onInverseSecondary : Color.highlightOnInverse
        }
    }
}
